/*
 * BlacksmithApp/src/bs_app_patrons.c
 * Sealed opaque pure-C23 Patron Load-Order & Capability-Graph Manager.
 *
 * Delegates static `.patron` bundle & `.bsmith`/`.dylib` inspection (zero dlopen)
 * and stem normalization to Shopkeep's single-owner `bs_shopkeep_patron_manifest`
 * and `bs_shopkeep_policy` APIs exported by `blacksmith.bsmith`.
 */
#include "bs_app_patrons.h"

#include "bs_app_installer.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"
#include "bs_forge_services_contract.h"
#include "bs_shopkeep_host.h"
#include "bs_shopkeep_patron_manifest.h"
#include "bs_shopkeep_policy.h"
#include "bs_shopkeep_version.h"

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define BS_APP_PATRONS_MAX       64u
#define BS_APP_PATRONS_MAX_PINS  32u
#define BS_APP_PATRONS_PATH_MAX 512u
#define BS_APP_PATRONS_CONF_MAX 65536u

typedef struct conf_entry {
    char     stem[32];
    uint32_t enabled;
} conf_entry_t;

typedef struct conf_pin_line {
    char line[128];
} conf_pin_line_t;

struct bs_app_patrons {
    char                 patrons_dir[BS_APP_PATRONS_PATH_MAX];
    char                 conf_path[BS_APP_PATRONS_PATH_MAX];
    bs_app_patron_item_t items[BS_APP_PATRONS_MAX];
    uint32_t             count;
    conf_pin_line_t      pins[BS_APP_PATRONS_MAX_PINS];
    uint32_t             pin_count;
};

static int ap_is_space(char ch) {
    return (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') ? 1 : 0;
}

static void ap_copy_str(char *dst, size_t cap, const char *src) {
    if (!dst || cap == 0u) return;
    if (!src) { dst[0] = '\0'; return; }
    size_t n = strlen(src);
    if (n >= cap) n = cap - 1u;
    if (n > 0u) (void)bs_mem_copy(NULL, dst, cap, src, n);
    dst[n] = '\0';
}

typedef struct scan_ctx {
    bs_app_patron_item_t *found;
    uint32_t              count;
} scan_ctx_t;

static int ap_scan_patron_cb(const bs_patron_manifest_t *pm, const char *full_path, void *user_ctx) {
    scan_ctx_t *ctx = (scan_ctx_t *)user_ctx;
    if (!ctx || !pm || ctx->count >= BS_APP_PATRONS_MAX) return 1;
    bs_app_patron_item_t *it = &ctx->found[ctx->count];
    (void)bs_mem_zero(NULL, it, sizeof(*it));
    ap_copy_str(it->stem, sizeof(it->stem), pm->stem);
    ap_copy_str(it->filename, sizeof(it->filename), pm->filename);
    ap_copy_str(it->display_name, sizeof(it->display_name), pm->display_name);
    ap_copy_str(it->version, sizeof(it->version), pm->version[0] ? pm->version : "0.1.0.0");
    ap_copy_str(it->sdk_min_version, sizeof(it->sdk_min_version), pm->sdk_min_version);
    ap_copy_str(it->full_path, sizeof(it->full_path), full_path);
    it->enabled        = 1u;
    it->sdk_abi        = pm->sdk_abi;
    it->is_bundle      = pm->is_bundle;
    it->provides_count = (pm->provides_count <= BS_APP_PATRON_MAX_CAPS)
                             ? pm->provides_count : BS_APP_PATRON_MAX_CAPS;
    it->requires_count = (pm->requires_count <= BS_APP_PATRON_MAX_CAPS)
                             ? pm->requires_count : BS_APP_PATRON_MAX_CAPS;
    for (uint32_t i = 0u; i < it->provides_count; i++) {
        ap_copy_str(it->provides[i], sizeof(it->provides[i]), pm->provides[i]);
    }
    for (uint32_t i = 0u; i < it->requires_count; i++) {
        ap_copy_str(it->requires[i], sizeof(it->requires[i]), pm->requires[i]);
    }
    bs_patron_test_spec_t ts;
    (void)bs_mem_zero(NULL, &ts, sizeof(ts));
    if (bs_shopkeep_patron_inspect_test(full_path, &ts) == BS_PATRON_MANIFEST_OK && ts.has_test) {
        it->has_test       = 1u;
        it->test_stage_ms  = ts.stage_ms;
        it->test_show_huds = ts.show_huds;
        ap_copy_str(it->test_kind, sizeof(it->test_kind), ts.kind);
        ap_copy_str(it->test_name, sizeof(it->test_name), ts.name);
        ap_copy_str(it->test_cap, sizeof(it->test_cap), ts.capability);
        ap_copy_str(it->test_desc, sizeof(it->test_desc), ts.description);
        it->test_requires_count = (ts.requires_count <= BS_APP_PATRON_MAX_CAPS)
                                      ? ts.requires_count : BS_APP_PATRON_MAX_CAPS;
        for (uint32_t i = 0u; i < it->test_requires_count; i++) {
            ap_copy_str(it->test_requires[i], sizeof(it->test_requires[i]), ts.requires[i]);
        }
    }
    ctx->count++;
    return 0;
}

static void ap_trim_slice(const char *src, size_t len, char *out, size_t cap) {
    size_t a = 0u, b = len;
    while (a < b && ap_is_space(src[a])) a++;
    while (b > a && ap_is_space(src[b - 1u])) b--;
    size_t n = b - a;
    if (n >= cap) n = cap - 1u;
    if (n > 0u) (void)bs_mem_copy(NULL, out, cap, src + a, n);
    out[n] = '\0';
}

static void ap_parse_conf(bs_app_patrons_t *m, conf_entry_t *ents, uint32_t *ent_cnt) {
    *ent_cnt     = 0u;
    m->pin_count = 0u;
    size_t len   = 0u;
    char *buf = (char *)bs_os_read_file_alloc(NULL, m->conf_path, BS_APP_PATRONS_CONF_MAX, &len);
    if (!buf) return;

    size_t pos = 0u;
    while (pos < len) {
        size_t start = pos;
        while (pos < len && buf[pos] != '\n') pos++;
        size_t llen = pos - start;
        for (size_t i = 0u; i < llen; i++) {
            if (buf[start + i] == '#' ||
                (buf[start + i] == '/' && i + 1u < llen && buf[start + i + 1u] == '/')) {
                llen = i;
                break;
            }
        }
        char trimmed[128];
        ap_trim_slice(buf + start, llen, trimmed, sizeof(trimmed));
        if (trimmed[0]) {
            if (strchr(trimmed, '=') != NULL) {
                if (m->pin_count < BS_APP_PATRONS_MAX_PINS) {
                    ap_copy_str(m->pins[m->pin_count].line, sizeof(m->pins[0].line), trimmed);
                    m->pin_count++;
                }
            } else {
                int dis = (trimmed[0] == '-' || trimmed[0] == '!') ? 1 : 0;
                const char *raw = dis ? (trimmed + 1) : trimmed;
                while (*raw && ap_is_space(*raw)) raw++;
                char stem[32];
                if (bs_shopkeep_policy_normalize(raw, stem, sizeof(stem))) {
                    uint32_t dup = *ent_cnt;
                    for (uint32_t i = 0u; i < *ent_cnt; i++) {
                        if (strcmp(ents[i].stem, stem) == 0) { dup = i; break; }
                    }
                    if (dup < *ent_cnt) {
                        ents[dup].enabled = dis ? 0u : 1u;
                    } else if (*ent_cnt < BS_APP_PATRONS_MAX) {
                        ap_copy_str(ents[*ent_cnt].stem, sizeof(ents[0].stem), stem);
                        ents[*ent_cnt].enabled = dis ? 0u : 1u;
                        (*ent_cnt)++;
                    }
                }
            }
        }
        if (pos < len && buf[pos] == '\n') pos++;
    }
    bs_mem_host_free(NULL, buf);
}

static void ap_reindex(bs_app_patrons_t *m) {
    for (uint32_t i = 0u; i < m->count; i++) m->items[i].rank = i;
}

static int ap_item_provides(const bs_app_patron_item_t *it, const char *cap_name) {
    for (uint32_t i = 0u; i < it->provides_count; i++) {
        if (strcmp(it->provides[i], cap_name) == 0) return 1;
    }
    return 0;
}

static int ap_item_is_overlay(const bs_app_patron_item_t *it) {
    if (strcmp(it->stem, "overlay") == 0) return 1;
    return ap_item_provides(it, "feature.overlay");
}

static int ap_item_requires_item(const bs_app_patron_item_t *dep, const bs_app_patron_item_t *prov) {
    for (uint32_t r = 0u; r < dep->requires_count; r++) {
        if (ap_item_provides(prov, dep->requires[r])) return 1;
    }
    return 0;
}

bs_app_patrons_t *bs_app_patrons_create(const char *patrons_dir, const char *conf_path) {
    if (!patrons_dir || !patrons_dir[0] || !conf_path || !conf_path[0]) return NULL;
    bs_app_patrons_t *m = (bs_app_patrons_t *)bs_mem_host_calloc(NULL, 1u, sizeof(*m));
    if (!m) return NULL;
    ap_copy_str(m->patrons_dir, sizeof(m->patrons_dir), patrons_dir);
    ap_copy_str(m->conf_path, sizeof(m->conf_path), conf_path);
    (void)bs_app_patrons_reload(m);
    return m;
}

void bs_app_patrons_destroy(bs_app_patrons_t *mgr) {
    if (!mgr) return;
    bs_mem_host_free(NULL, mgr);
}

int bs_app_patrons_reload(bs_app_patrons_t *m) {
    if (!m) return BS_APP_ERR_INVALID;
    bs_app_patron_item_t *disc =
        (bs_app_patron_item_t *)bs_mem_host_calloc(NULL, BS_APP_PATRONS_MAX, sizeof(*disc));
    conf_entry_t *ents =
        (conf_entry_t *)bs_mem_host_calloc(NULL, BS_APP_PATRONS_MAX, sizeof(*ents));
    uint8_t *used = (uint8_t *)bs_mem_host_calloc(NULL, BS_APP_PATRONS_MAX, sizeof(*used));
    if (!disc || !ents || !used) {
        bs_mem_host_free(NULL, disc);
        bs_mem_host_free(NULL, ents);
        bs_mem_host_free(NULL, used);
        return BS_APP_ERR_NOMEM;
    }

    scan_ctx_t sctx = { disc, 0u };
    (void)bs_shopkeep_patron_scan_dir(m->patrons_dir, ap_scan_patron_cb, &sctx);

    uint32_t ent_cnt = 0u;
    ap_parse_conf(m, ents, &ent_cnt);

    m->count = 0u;
    for (uint32_t e = 0u; e < ent_cnt && m->count < BS_APP_PATRONS_MAX; e++) {
        for (uint32_t d = 0u; d < sctx.count; d++) {
            if (!used[d] && strcmp(disc[d].stem, ents[e].stem) == 0) {
                (void)bs_mem_copy(NULL, &m->items[m->count], sizeof(m->items[0]),
                                  &disc[d], sizeof(disc[0]));
                m->items[m->count].enabled = ents[e].enabled;
                m->count++;
                used[d] = 1u;
                break;
            }
        }
    }
    for (uint32_t d = 0u; d < sctx.count && m->count < BS_APP_PATRONS_MAX; d++) {
        if (!used[d]) {
            (void)bs_mem_copy(NULL, &m->items[m->count], sizeof(m->items[0]),
                              &disc[d], sizeof(disc[0]));
            m->items[m->count].enabled = 1u;
            m->count++;
        }
    }
    ap_reindex(m);

    bs_mem_host_free(NULL, disc);
    bs_mem_host_free(NULL, ents);
    bs_mem_host_free(NULL, used);
    return BS_APP_OK;
}

uint32_t bs_app_patrons_count(const bs_app_patrons_t *m) {
    return m ? m->count : 0u;
}

int bs_app_patrons_get(const bs_app_patrons_t *m, uint32_t idx, bs_app_patron_item_t *out) {
    if (!m || !out || idx >= m->count) return BS_APP_ERR_INVALID;
    (void)bs_mem_copy(NULL, out, sizeof(*out), &m->items[idx], sizeof(m->items[idx]));
    return BS_APP_OK;
}

int bs_app_patrons_move(bs_app_patrons_t *m, uint32_t from_idx, uint32_t to_idx) {
    if (!m || from_idx >= m->count || to_idx >= m->count) return BS_APP_ERR_INVALID;
    if (from_idx == to_idx) return BS_APP_OK;
    bs_app_patron_item_t moving;
    (void)bs_mem_copy(NULL, &moving, sizeof(moving), &m->items[from_idx], sizeof(moving));
    if (from_idx < to_idx) {
        for (uint32_t i = from_idx; i < to_idx; i++) {
            (void)bs_mem_copy(NULL, &m->items[i], sizeof(m->items[0]),
                              &m->items[i + 1u], sizeof(m->items[0]));
        }
    } else {
        for (uint32_t i = from_idx; i > to_idx; i--) {
            (void)bs_mem_copy(NULL, &m->items[i], sizeof(m->items[0]),
                              &m->items[i - 1u], sizeof(m->items[0]));
        }
    }
    (void)bs_mem_copy(NULL, &m->items[to_idx], sizeof(m->items[0]), &moving, sizeof(moving));
    ap_reindex(m);
    return BS_APP_OK;
}

int bs_app_patrons_set_enabled(bs_app_patrons_t *m, uint32_t idx, uint32_t enabled) {
    if (!m || idx >= m->count) return BS_APP_ERR_INVALID;
    m->items[idx].enabled = enabled ? 1u : 0u;
    return BS_APP_OK;
}

static size_t ap_append(char *dst, size_t cap, size_t pos, const char *s) {
    size_t n = strlen(s);
    if (pos + n >= cap) n = (pos < cap) ? (cap - 1u - pos) : 0u;
    if (n > 0u) (void)bs_mem_copy(NULL, dst + pos, cap - pos, s, n);
    dst[pos + n] = '\0';
    return pos + n;
}

int bs_app_patrons_save(const bs_app_patrons_t *m) {
    if (!m || !m->conf_path[0]) return BS_APP_ERR_INVALID;
    char dir[BS_APP_PATRONS_PATH_MAX];
    ap_copy_str(dir, sizeof(dir), m->conf_path);
    char *slash = strrchr(dir, '/');
    if (slash && slash > dir) {
        *slash = '\0';
        (void)bs_os_mkdir_p(dir);
    }

    const size_t cap = 16384u;
    char *out = (char *)bs_mem_host_calloc(NULL, 1u, cap);
    if (!out) return BS_APP_ERR_NOMEM;

    size_t pos = 0u;
    pos = ap_append(out, cap, pos, "# Blacksmith Patron Load Authority (top = highest authority)\n");
    pos = ap_append(out, cap, pos, "# Managed by Blacksmith.app — prefix with '-' to disable.\n");
    for (uint32_t i = 0u; i < m->count; i++) {
        if (!m->items[i].enabled) pos = ap_append(out, cap, pos, "-");
        pos = ap_append(out, cap, pos, m->items[i].stem);
        pos = ap_append(out, cap, pos, "\n");
    }
    for (uint32_t i = 0u; i < m->pin_count; i++) {
        pos = ap_append(out, cap, pos, m->pins[i].line);
        pos = ap_append(out, cap, pos, "\n");
    }

    int rc = bs_os_write_file_atomic(m->conf_path, out, pos);
    bs_mem_host_free(NULL, out);
    return (rc == 0) ? BS_APP_OK : BS_APP_ERR_STAGE_FAILED;
}

int bs_app_patrons_conf_path(const bs_app_patrons_t *m, char *out, size_t cap) {
    if (!m || !out || cap == 0u) return BS_APP_ERR_INVALID;
    ap_copy_str(out, cap, m->conf_path);
    return BS_APP_OK;
}

static void ap_record_conflict(bs_app_patron_conflict_t *out, uint32_t cap,
                               uint32_t *total, uint32_t p_idx, uint32_t prov_idx,
                               bs_app_conflict_kind_t kind,
                               const bs_app_patron_item_t *p,
                               const bs_app_patron_item_t *prov,
                               const char *req_cap) {
    uint32_t slot = *total;
    (*total)++;
    if (!out || slot >= cap) return;
    bs_app_patron_conflict_t *c = &out[slot];
    (void)bs_mem_zero(NULL, c, sizeof(*c));
    c->patron_idx   = p_idx;
    c->provider_idx = prov_idx;
    c->kind         = kind;
    ap_copy_str(c->patron_stem, sizeof(c->patron_stem), p->stem);
    if (prov) ap_copy_str(c->provider_stem, sizeof(c->provider_stem), prov->stem);
    ap_copy_str(c->required_cap, sizeof(c->required_cap), req_cap);
    if (kind == BS_APP_CONFLICT_MISSING) {
        (void)snprintf(c->message, sizeof(c->message),
                       "%s requires capability '%s', which no installed Patron provides.",
                       p->display_name, req_cap);
    } else if (kind == BS_APP_CONFLICT_DISABLED && prov) {
        (void)snprintf(c->message, sizeof(c->message),
                       "%s requires '%s' from %s, which is currently disabled.",
                       p->display_name, req_cap, prov->display_name);
    } else if (kind == BS_APP_CONFLICT_ORDER && prov) {
        (void)snprintf(c->message, sizeof(c->message),
                       "%s must load after %s ('%s'). Drag it below or click Fix Order Automatically.",
                       p->display_name, prov->display_name, req_cap);
    }
}

static void ap_record_abi_conflict(bs_app_patron_conflict_t *out, uint32_t cap,
                                   uint32_t *total, uint32_t p_idx,
                                   const bs_app_patron_item_t *p,
                                   const char *req_tag, const char *msg) {
    uint32_t slot = *total;
    (*total)++;
    if (!out || slot >= cap) return;
    bs_app_patron_conflict_t *c = &out[slot];
    (void)bs_mem_zero(NULL, c, sizeof(*c));
    c->patron_idx   = p_idx;
    c->provider_idx = UINT32_MAX;
    c->kind         = BS_APP_CONFLICT_ABI_MISMATCH;
    ap_copy_str(c->patron_stem, sizeof(c->patron_stem), p->stem);
    ap_copy_str(c->required_cap, sizeof(c->required_cap), req_tag);
    ap_copy_str(c->message, sizeof(c->message), msg);
}

static void ap_check_patron_abi(const bs_version_info_t *hvi, uint32_t p_idx,
                                const bs_app_patron_item_t *p,
                                bs_app_patron_conflict_t *out, uint32_t cap,
                                uint32_t *out_count) {
    char msg[256];
    const char *host_str = hvi->text[0] ? hvi->text : BS_VER_STRING;
    if (p->sdk_abi != 0u && p->sdk_abi != BS_FORGE_ABI_VERSION) {
        (void)snprintf(msg, sizeof(msg),
                       "%s targets Forge ABI v%u (incompatible with active Blacksmith %s ABI v%u).",
                       p->display_name, p->sdk_abi, host_str, BS_FORGE_ABI_VERSION);
        ap_record_abi_conflict(out, cap, out_count, p_idx, p, "forge.abi", msg);
        return;
    }
    if (!p->sdk_min_version[0]) return;
    bs_version_t req_ver;
    (void)bs_mem_zero(NULL, &req_ver, sizeof(req_ver));
    if (bs_shopkeep_version_parse(p->sdk_min_version, &req_ver) != BS_VER_COMPAT_OK) {
        (void)snprintf(msg, sizeof(msg),
                       "%s declares malformed min_sdk_version '%s' (expected M.A.F.P).",
                       p->display_name, p->sdk_min_version);
        ap_record_abi_conflict(out, cap, out_count, p_idx, p, p->sdk_min_version, msg);
        return;
    }
    int compat = bs_shopkeep_version_check_compat(&hvi->ver, &req_ver);
    if (compat == BS_VER_COMPAT_ERR_ABI_SPLIT) {
        (void)snprintf(msg, sizeof(msg),
                       "%s targets Blacksmith SDK %s (ABI split; active host is %s).",
                       p->display_name, p->sdk_min_version, host_str);
        ap_record_abi_conflict(out, cap, out_count, p_idx, p, p->sdk_min_version, msg);
    } else if (compat == BS_VER_COMPAT_ERR_FEATURE_MIN) {
        (void)snprintf(msg, sizeof(msg),
                       "%s requires Blacksmith %s or newer (active host is %s).",
                       p->display_name, p->sdk_min_version, host_str);
        ap_record_abi_conflict(out, cap, out_count, p_idx, p, p->sdk_min_version, msg);
    }
}

int bs_app_patrons_validate(const bs_app_patrons_t *m,
                            bs_app_patron_conflict_t *out, uint32_t cap,
                            uint32_t *out_count) {
    if (!m || !out_count) return BS_APP_ERR_INVALID;
    *out_count = 0u;
    bs_version_info_t hvi;
    (void)bs_mem_zero(NULL, &hvi, sizeof(hvi));
    bs_host_get_version(&hvi);
    for (uint32_t i = 0u; i < m->count; i++) {
        const bs_app_patron_item_t *p = &m->items[i];
        if (!p->enabled) continue;
        ap_check_patron_abi(&hvi, i, p, out, cap, out_count);
        for (uint32_t r = 0u; r < p->requires_count; r++) {
            const char *req = p->requires[r];
            uint32_t enabled_before = UINT32_MAX;
            uint32_t enabled_after  = UINT32_MAX;
            uint32_t disabled_prov  = UINT32_MAX;
            for (uint32_t j = 0u; j < m->count; j++) {
                if (j == i || !ap_item_provides(&m->items[j], req)) continue;
                if (m->items[j].enabled) {
                    if (j < i && enabled_before == UINT32_MAX) enabled_before = j;
                    if (j > i && enabled_after == UINT32_MAX) enabled_after = j;
                } else if (disabled_prov == UINT32_MAX) {
                    disabled_prov = j;
                }
            }
            if (enabled_before != UINT32_MAX) continue;
            if (enabled_after != UINT32_MAX) {
                ap_record_conflict(out, cap, out_count, i, enabled_after,
                                   BS_APP_CONFLICT_ORDER, p, &m->items[enabled_after], req);
            } else if (disabled_prov != UINT32_MAX) {
                ap_record_conflict(out, cap, out_count, i, disabled_prov,
                                   BS_APP_CONFLICT_DISABLED, p, &m->items[disabled_prov], req);
            } else {
                ap_record_conflict(out, cap, out_count, i, UINT32_MAX,
                                   BS_APP_CONFLICT_MISSING, p, NULL, req);
            }
        }
    }
    return BS_APP_OK;
}

int bs_app_patrons_autofix(bs_app_patrons_t *m) {
    if (!m) return BS_APP_ERR_INVALID;
    if (m->count == 0u) return BS_APP_OK;

    /* 1. Transitive re-enable of disabled providers required by enabled Patrons. */
    for (uint32_t pass = 0u; pass < m->count; pass++) {
        int changed = 0;
        for (uint32_t i = 0u; i < m->count; i++) {
            if (!m->items[i].enabled) continue;
            for (uint32_t r = 0u; r < m->items[i].requires_count; r++) {
                const char *req = m->items[i].requires[r];
                int has_enabled = 0;
                uint32_t first_dis = UINT32_MAX;
                for (uint32_t j = 0u; j < m->count; j++) {
                    if (j == i || !ap_item_provides(&m->items[j], req)) continue;
                    if (m->items[j].enabled) { has_enabled = 1; break; }
                    if (first_dis == UINT32_MAX) first_dis = j;
                }
                if (!has_enabled && first_dis != UINT32_MAX) {
                    m->items[first_dis].enabled = 1u;
                    changed = 1;
                }
            }
        }
        if (!changed) break;
    }

    /* 2. Stable topological placement: providers first, overlay last when unrequired. */
    bs_app_patron_item_t *sorted =
        (bs_app_patron_item_t *)bs_mem_host_calloc(NULL, m->count, sizeof(*sorted));
    uint8_t *placed = (uint8_t *)bs_mem_host_calloc(NULL, m->count, sizeof(*placed));
    if (!sorted || !placed) {
        bs_mem_host_free(NULL, sorted);
        bs_mem_host_free(NULL, placed);
        return BS_APP_ERR_NOMEM;
    }

    uint32_t out_n = 0u;
    while (out_n < m->count) {
        uint32_t pick = UINT32_MAX;
        uint32_t pick_prio = 3u; /* 0 = normal ready, 1 = overlay ready, 2 = cycle fallback */
        for (uint32_t i = 0u; i < m->count; i++) {
            if (placed[i]) continue;
            int blocked = 0;
            for (uint32_t j = 0u; j < m->count; j++) {
                if (j == i || placed[j]) continue;
                if (ap_item_requires_item(&m->items[i], &m->items[j])) {
                    blocked = 1;
                    break;
                }
            }
            if (!blocked) {
                uint32_t prio = ap_item_is_overlay(&m->items[i]) ? 1u : 0u;
                if (prio < pick_prio) {
                    pick = i;
                    pick_prio = prio;
                    if (prio == 0u) break;
                }
            }
        }
        if (pick == UINT32_MAX) {
            for (uint32_t i = 0u; i < m->count; i++) {
                if (!placed[i]) { pick = i; break; }
            }
        }
        (void)bs_mem_copy(NULL, &sorted[out_n], sizeof(sorted[0]),
                          &m->items[pick], sizeof(m->items[0]));
        placed[pick] = 1u;
        out_n++;
    }
    (void)bs_mem_copy(NULL, m->items, sizeof(m->items), sorted, m->count * sizeof(sorted[0]));
    ap_reindex(m);

    bs_mem_host_free(NULL, sorted);
    bs_mem_host_free(NULL, placed);
    return BS_APP_OK;
}

int bs_app_patrons_import(bs_app_patrons_t *m, const char *src_path,
                          char *err_buf, size_t err_cap) {
    if (err_buf && err_cap > 0u) err_buf[0] = '\0';
    if (!m || !src_path || !src_path[0]) {
        ap_copy_str(err_buf, err_cap, "Invalid Patron path.");
        return BS_APP_ERR_INVALID;
    }

    bs_patron_manifest_t pm;
    (void)bs_mem_zero(NULL, &pm, sizeof(pm));
    if (bs_shopkeep_patron_inspect(src_path, &pm) != BS_PATRON_MANIFEST_OK || !pm.filename[0]) {
        ap_copy_str(err_buf, err_cap, "Selected item is not a valid .patron bundle or .bsmith/.dylib plugin.");
        return BS_APP_ERR_INVALID;
    }

    if (bs_os_mkdir_p(m->patrons_dir) != 0) {
        ap_copy_str(err_buf, err_cap, "Could not create Patrons directory.");
        return BS_APP_ERR_STAGE_FAILED;
    }

    char dst_path[BS_APP_PATRONS_PATH_MAX];
    int n = snprintf(dst_path, sizeof(dst_path), "%s/%s", m->patrons_dir, pm.filename);
    if (n <= 0 || (size_t)n >= sizeof(dst_path)) {
        ap_copy_str(err_buf, err_cap, "Destination Patron path too long.");
        return BS_APP_ERR_INVALID;
    }

    if (strcmp(src_path, dst_path) != 0) {
        if (bs_os_path_exists(dst_path)) {
            (void)bs_os_remove_tree(dst_path);
        }
        bs_os_stat_t st;
        (void)bs_mem_zero(NULL, &st, sizeof(st));
        if (bs_os_stat(src_path, &st) != 0) {
            ap_copy_str(err_buf, err_cap, "Source Patron disappeared before copy.");
            return BS_APP_ERR_STAGE_FAILED;
        }
        int crc = -1;
        if (st.is_dir) {
            const char *argv[5] = { "/bin/cp", "-R", src_path, dst_path, NULL };
            crc = bs_os_run_quiet(argv);
        } else {
            crc = bs_os_copy_file(src_path, dst_path);
        }
        if (crc != 0) {
            ap_copy_str(err_buf, err_cap, "Failed to copy Patron into Patrons directory.");
            return BS_APP_ERR_STAGE_FAILED;
        }
    }

    (void)bs_app_patrons_reload(m);
    (void)bs_app_patrons_save(m);
    return BS_APP_OK;
}

int bs_app_patrons_remove(bs_app_patrons_t *m, uint32_t idx,
                          char *err_buf, size_t err_cap) {
    if (err_buf && err_cap > 0u) err_buf[0] = '\0';
    if (!m || idx >= m->count) {
        ap_copy_str(err_buf, err_cap, "Invalid Patron index.");
        return BS_APP_ERR_INVALID;
    }

    const char *fname = m->items[idx].filename;
    if (!fname[0] || strchr(fname, '/') != NULL || strstr(fname, "..") != NULL) {
        ap_copy_str(err_buf, err_cap, "Refusing to remove unsafe Patron filename.");
        return BS_APP_ERR_INVALID;
    }

    char target[BS_APP_PATRONS_PATH_MAX];
    int n = snprintf(target, sizeof(target), "%s/%s", m->patrons_dir, fname);
    if (n <= 0 || (size_t)n >= sizeof(target)) {
        ap_copy_str(err_buf, err_cap, "Patron path overflow.");
        return BS_APP_ERR_INVALID;
    }
    if (bs_os_remove_tree(target) != 0) {
        ap_copy_str(err_buf, err_cap, "Could not remove Patron bundle from disk.");
        return BS_APP_ERR_STAGE_FAILED;
    }

    for (uint32_t i = idx; i + 1u < m->count; i++) {
        (void)bs_mem_copy(NULL, &m->items[i], sizeof(m->items[0]),
                          &m->items[i + 1u], sizeof(m->items[0]));
    }
    m->count--;
    ap_reindex(m);
    return bs_app_patrons_save(m);
}

int bs_app_patrons_restore_order(bs_app_patrons_t *m,
                                 const char *const *stems,
                                 const uint32_t *enabled,
                                 uint32_t count) {
    if (!m || (!stems && count > 0u) || (!enabled && count > 0u)) return BS_APP_ERR_INVALID;
    if (m->count == 0u) return BS_APP_OK;

    bs_app_patron_item_t *rebuilt =
        (bs_app_patron_item_t *)bs_mem_host_calloc(NULL, m->count, sizeof(*rebuilt));
    uint8_t *used = (uint8_t *)bs_mem_host_calloc(NULL, m->count, sizeof(*used));
    if (!rebuilt || !used) {
        bs_mem_host_free(NULL, rebuilt);
        bs_mem_host_free(NULL, used);
        return BS_APP_ERR_NOMEM;
    }

    uint32_t out_n = 0u;
    for (uint32_t s = 0u; s < count && out_n < m->count; s++) {
        if (!stems[s]) continue;
        for (uint32_t i = 0u; i < m->count; i++) {
            if (!used[i] && strcmp(m->items[i].stem, stems[s]) == 0) {
                (void)bs_mem_copy(NULL, &rebuilt[out_n], sizeof(rebuilt[0]),
                                  &m->items[i], sizeof(m->items[0]));
                rebuilt[out_n].enabled = enabled[s] ? 1u : 0u;
                used[i] = 1u;
                out_n++;
                break;
            }
        }
    }
    for (uint32_t i = 0u; i < m->count && out_n < m->count; i++) {
        if (!used[i]) {
            (void)bs_mem_copy(NULL, &rebuilt[out_n], sizeof(rebuilt[0]),
                              &m->items[i], sizeof(m->items[0]));
            out_n++;
        }
    }
    (void)bs_mem_copy(NULL, m->items, sizeof(m->items), rebuilt, out_n * sizeof(rebuilt[0]));
    m->count = out_n;
    ap_reindex(m);

    bs_mem_host_free(NULL, rebuilt);
    bs_mem_host_free(NULL, used);
    return bs_app_patrons_save(m);
}
