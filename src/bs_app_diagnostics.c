/*
 * BlacksmithApp/src/bs_app_diagnostics.c
 * Layer-1 pure-C23 Game Discovery, `.nibble` Archive Inspector, and Per-Game
 * Cache Manager backed strictly by `blacksmith.bsmith`.
 */
#include "bs_app_diagnostics.h"

#include "bs_app_config.h"
#include "bs_app_installer.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"
#include "bs_nibbler.h"

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static void dg_copy_str(char *dst, size_t cap, const char *src) {
    if (!dst || cap == 0u) return;
    if (!src) { dst[0] = '\0'; return; }
    size_t n = strlen(src);
    if (n >= cap) n = cap - 1u;
    if (n > 0u) (void)bs_mem_copy(NULL, dst, cap, src, n);
    dst[n] = '\0';
}

static int dg_has_suffix(const char *s, const char *suf) {
    size_t sl = strlen(s), fl = strlen(suf);
    return (sl >= fl && strcmp(s + sl - fl, suf) == 0) ? 1 : 0;
}

static void dg_inspect_nibble_meta(const char *path, uint32_t *out_entries, uint32_t *out_frames) {
    *out_entries = 0u;
    *out_frames  = 0u;
    bs_nibbler_archive_t *ar = bs_nibbler_archive_read_open(NULL, path);
    if (!ar) return;
    uint32_t cnt = bs_nibbler_archive_entry_count(ar);
    *out_entries = cnt;
    char seen_frames[32][32];
    uint32_t fcnt = 0u;
    for (uint32_t i = 0u; i < cnt; i++) {
        bs_nibbler_archive_entry_t ent;
        if (bs_nibbler_archive_entry_info(ar, i, &ent) != 0) continue;
        if (strncmp(ent.name, "frames/", 7u) == 0) {
            const char *sub = ent.name + 7u;
            const char *sl  = strchr(sub, '/');
            size_t flen     = sl ? (size_t)(sl - sub) : strlen(sub);
            if (flen > 0u && flen < 31u) {
                char tag[32];
                (void)bs_mem_copy(NULL, tag, sizeof(tag), sub, flen);
                tag[flen] = '\0';
                int dup = 0;
                for (uint32_t k = 0u; k < fcnt; k++) {
                    if (strcmp(seen_frames[k], tag) == 0) { dup = 1; break; }
                }
                if (!dup && fcnt < 32u) {
                    dg_copy_str(seen_frames[fcnt++], sizeof(seen_frames[0]), tag);
                }
            }
        }
    }
    *out_frames = fcnt;
    bs_nibbler_archive_read_close(ar);
}

typedef struct nib_scan_ctx {
    bs_app_nibble_info_t *out;
    uint32_t              cap;
    uint32_t              count;
} nib_scan_ctx_t;

static int dg_is_text_entry(const char *name) {
    if (!name || !name[0]) return 0;
    return (dg_has_suffix(name, ".log") || dg_has_suffix(name, ".txt") ||
            dg_has_suffix(name, ".json") || dg_has_suffix(name, ".conf") ||
            dg_has_suffix(name, ".md") || dg_has_suffix(name, ".csv")) ? 1 : 0;
}

static int dg_nib_cb(const char *name, const char *full_path, void *user_ctx) {
    nib_scan_ctx_t *ctx = (nib_scan_ctx_t *)user_ctx;
    if (!ctx || !name || name[0] == '.' || ctx->count >= ctx->cap) return 0;
    int is_arc = dg_has_suffix(name, ".nibble");
    int is_log = dg_has_suffix(name, ".log") || dg_has_suffix(name, ".txt");
    if (!is_arc && !is_log) return 0;
    for (uint32_t i = 0u; i < ctx->count; i++) {
        if (strcmp(ctx->out[i].full_path, full_path) == 0) return 0;
    }
    bs_os_stat_t st;
    if (bs_os_stat(full_path, &st) != 0 || st.is_dir) return 0;

    bs_app_nibble_info_t *it = &ctx->out[ctx->count++];
    (void)bs_mem_zero(NULL, it, sizeof(*it));
    dg_copy_str(it->filename, sizeof(it->filename), name);
    dg_copy_str(it->full_path, sizeof(it->full_path), full_path);
    it->byte_size  = st.byte_size;
    it->mtime_sec  = st.mtime_sec;
    it->is_archive = is_arc ? 1u : 0u;
    if (is_arc) {
        dg_inspect_nibble_meta(full_path, &it->entry_count, &it->frame_count);
    } else {
        it->entry_count = 1u;
    }
    return 0;
}

static void dg_sort_nibbles(bs_app_nibble_info_t *out, uint32_t count) {
    for (uint32_t i = 1u; i < count; i++) {
        bs_app_nibble_info_t key;
        (void)bs_mem_copy(NULL, &key, sizeof(key), &out[i], sizeof(key));
        uint32_t j = i;
        while (j > 0u &&
               (out[j - 1u].mtime_sec < key.mtime_sec ||
                (out[j - 1u].mtime_sec == key.mtime_sec &&
                 strcmp(out[j - 1u].filename, key.filename) < 0))) {
            (void)bs_mem_copy(NULL, &out[j], sizeof(out[0]), &out[j - 1u], sizeof(out[0]));
            j--;
        }
        (void)bs_mem_copy(NULL, &out[j], sizeof(out[0]), &key, sizeof(key));
    }
}

int bs_app_diag_scan_nibbles(const char *nibbler_dir,
                             bs_app_nibble_info_t *out, uint32_t cap,
                             uint32_t *out_count) {
    if (!out_count) return BS_APP_ERR_INVALID;
    *out_count = 0u;
    if (!nibbler_dir || !nibbler_dir[0] || !out || cap == 0u) return BS_APP_OK;
    if (!bs_os_path_exists(nibbler_dir)) return BS_APP_OK;

    nib_scan_ctx_t ctx = { out, cap, 0u };
    (void)bs_os_dir_scan_all(nibbler_dir, dg_nib_cb, &ctx);
    dg_sort_nibbles(out, ctx.count);
    *out_count = ctx.count;
    return BS_APP_OK;
}

int bs_app_diag_scan_game_logs(const char *blacksmith_dir,
                               bs_app_nibble_info_t *out, uint32_t cap,
                               uint32_t *out_count) {
    if (!out_count) return BS_APP_ERR_INVALID;
    *out_count = 0u;
    if (!blacksmith_dir || !blacksmith_dir[0] || !out || cap == 0u) return BS_APP_OK;
    if (!bs_os_path_exists(blacksmith_dir)) return BS_APP_OK;

    nib_scan_ctx_t ctx = { out, cap, 0u };
    static const char *const kSubDirs[4] = { "Nibbler", "runs", "Captures", "Logs" };
    for (size_t i = 0u; i < 4u && ctx.count < cap; i++) {
        char sub[560];
        int n = snprintf(sub, sizeof(sub), "%s/%s", blacksmith_dir, kSubDirs[i]);
        if (n > 0 && (size_t)n < sizeof(sub) && bs_os_path_exists(sub)) {
            (void)bs_os_dir_scan_all(sub, dg_nib_cb, &ctx);
        }
    }
    if (ctx.count < cap) {
        (void)bs_os_dir_scan_all(blacksmith_dir, dg_nib_cb, &ctx);
    }
    dg_sort_nibbles(out, ctx.count);
    *out_count = ctx.count;
    return BS_APP_OK;
}

int bs_app_diag_list_nibble_entries(const char *path,
                                    bs_app_nibble_entry_t *out, uint32_t cap,
                                    uint32_t *out_count) {
    if (!out_count) return BS_APP_ERR_INVALID;
    *out_count = 0u;
    if (!path || !path[0] || !out || cap == 0u) return BS_APP_ERR_INVALID;
    if (!dg_has_suffix(path, ".nibble")) return BS_APP_OK;

    bs_nibbler_archive_t *ar = bs_nibbler_archive_read_open(NULL, path);
    if (!ar) return BS_APP_ERR_STAGE_FAILED;
    uint32_t total = bs_nibbler_archive_entry_count(ar);
    uint32_t written = 0u;
    for (uint32_t i = 0u; i < total && written < cap; i++) {
        bs_nibbler_archive_entry_t ent;
        if (bs_nibbler_archive_entry_info(ar, i, &ent) != 0) continue;
        bs_app_nibble_entry_t *dst = &out[written++];
        (void)bs_mem_zero(NULL, dst, sizeof(*dst));
        dg_copy_str(dst->name, sizeof(dst->name), ent.name);
        dst->raw_bytes  = ent.uncomp_size;
        dst->comp_bytes = ent.comp_size;
        dst->is_text    = (uint32_t)dg_is_text_entry(ent.name);
    }
    bs_nibbler_archive_read_close(ar);
    *out_count = written;
    return BS_APP_OK;
}

int bs_app_diag_read_nibble_entry(const char *path, const char *entry_name,
                                  char **out_text, size_t *out_len) {
    if (out_text) *out_text = NULL;
    if (out_len) *out_len = 0u;
    if (!path || !path[0] || !entry_name || !entry_name[0] || !out_text || !out_len) {
        return BS_APP_ERR_INVALID;
    }
    if (!dg_has_suffix(path, ".nibble")) return BS_APP_ERR_INVALID;

    bs_nibbler_archive_t *ar = bs_nibbler_archive_read_open(NULL, path);
    if (!ar) return BS_APP_ERR_STAGE_FAILED;
    void *raw = NULL;
    size_t rlen = 0u;
    int rc = bs_nibbler_archive_extract(ar, entry_name, NULL, &raw, &rlen);
    bs_nibbler_archive_read_close(ar);
    if (rc != 0 || !raw) return BS_APP_ERR_STAGE_FAILED;

    char *nul = (char *)bs_mem_host_alloc(NULL, rlen + 1u, 1u);
    if (!nul) {
        bs_mem_host_free(NULL, raw);
        return BS_APP_ERR_NOMEM;
    }
    if (rlen > 0u) (void)bs_mem_copy(NULL, nul, rlen + 1u, raw, rlen);
    nul[rlen] = '\0';
    bs_mem_host_free(NULL, raw);
    *out_text = nul;
    *out_len  = rlen;
    return BS_APP_OK;
}

int bs_app_diag_read_nibble_log(const char *path,
                                char **out_text, size_t *out_len,
                                uint32_t *out_entries, uint32_t *out_frames) {
    if (out_text) *out_text = NULL;
    if (out_len) *out_len = 0u;
    if (out_entries) *out_entries = 0u;
    if (out_frames) *out_frames = 0u;
    if (!path || !path[0] || !out_text || !out_len) return BS_APP_ERR_INVALID;

    if (dg_has_suffix(path, ".nibble")) {
        uint32_t ec = 0u, fc = 0u;
        dg_inspect_nibble_meta(path, &ec, &fc);
        if (out_entries) *out_entries = ec;
        if (out_frames) *out_frames = fc;

        bs_nibbler_archive_t *ar = bs_nibbler_archive_read_open(NULL, path);
        if (!ar) return BS_APP_ERR_STAGE_FAILED;

        void *raw = NULL;
        size_t rlen = 0u;
        int rc = bs_nibbler_archive_extract(ar, "nibble128.log", NULL, &raw, &rlen);
        if (rc != 0) {
            rc = bs_nibbler_archive_extract(ar, "manifest.json", NULL, &raw, &rlen);
        }
        bs_nibbler_archive_read_close(ar);
        if (rc != 0 || !raw) return BS_APP_ERR_STAGE_FAILED;

        char *nul = (char *)bs_mem_host_alloc(NULL, rlen + 1u, 1u);
        if (!nul) {
            bs_mem_host_free(NULL, raw);
            return BS_APP_ERR_NOMEM;
        }
        if (rlen > 0u) (void)bs_mem_copy(NULL, nul, rlen + 1u, raw, rlen);
        nul[rlen] = '\0';
        bs_mem_host_free(NULL, raw);
        *out_text = nul;
        *out_len  = rlen;
        return BS_APP_OK;
    }

    size_t flen = 0u;
    char *buf = (char *)bs_os_read_file_alloc(NULL, path, 4u * 1024u * 1024u, &flen);
    if (!buf) return BS_APP_ERR_STAGE_FAILED;
    if (out_entries) *out_entries = 1u;
    *out_text = buf;
    *out_len  = flen;
    return BS_APP_OK;
}

int bs_app_diag_prune_nibbles(const char *nibbler_dir, uint32_t keep_newest,
                              uint32_t *out_removed) {
    if (out_removed) *out_removed = 0u;
    if (!nibbler_dir || !nibbler_dir[0]) return BS_APP_ERR_INVALID;
    bs_app_nibble_info_t *items = (bs_app_nibble_info_t *)bs_mem_host_calloc(
        NULL, BS_APP_DIAG_MAX_NIBBLES, sizeof(*items));
    if (!items) return BS_APP_ERR_NOMEM;

    uint32_t count = 0u;
    (void)bs_app_diag_scan_nibbles(nibbler_dir, items, BS_APP_DIAG_MAX_NIBBLES, &count);
    uint32_t removed = 0u;
    for (uint32_t i = keep_newest; i < count; i++) {
        if (bs_os_unlink(items[i].full_path) == 0) removed++;
    }
    bs_mem_host_free(NULL, items);
    if (out_removed) *out_removed = removed;
    return BS_APP_OK;
}

static const char *dg_classify_cache(const char *name) {
    if (dg_has_suffix(name, ".bsbin") || dg_has_suffix(name, ".air") ||
        strstr(name, "-ir.bin") != NULL) {
        return "Smelter AIR Shader Cache";
    }
    if (dg_has_suffix(name, ".epoch")) return "PSO Archive Cache Epoch";
    if (dg_has_suffix(name, ".metallib") || dg_has_suffix(name, ".mtllib") ||
        dg_has_suffix(name, ".archive") || dg_has_suffix(name, ".bin")) {
        return "Metal 4 Binary PSO Archive";
    }
    if (dg_has_suffix(name, ".json") || dg_has_suffix(name, ".conf")) return "Runtime Metadata Snapshot";
    return "Blacksmith Cache Artifact";
}

typedef struct cache_scan_ctx {
    const char          *sub_prefix;
    bs_app_cache_file_t *out;
    uint32_t             cap;
    uint32_t             count;
} cache_scan_ctx_t;

static int dg_cache_cb(const char *name, const char *full_path, void *user_ctx) {
    cache_scan_ctx_t *ctx = (cache_scan_ctx_t *)user_ctx;
    if (!ctx || !name || name[0] == '.' || ctx->count >= ctx->cap) return 0;
    bs_os_stat_t st;
    if (bs_os_stat(full_path, &st) != 0 || st.is_dir) return 0;
    bs_app_cache_file_t *cf = &ctx->out[ctx->count++];
    (void)bs_mem_zero(NULL, cf, sizeof(*cf));
    (void)snprintf(cf->rel_path, sizeof(cf->rel_path), "%s/%s", ctx->sub_prefix, name);
    dg_copy_str(cf->category, sizeof(cf->category), dg_classify_cache(name));
    cf->byte_size = st.byte_size;
    cf->mtime_sec = st.mtime_sec;
    return 0;
}

int bs_app_diag_scan_cache(const char *blacksmith_dir,
                           bs_app_cache_file_t *out, uint32_t cap,
                           uint32_t *out_count) {
    if (!out_count) return BS_APP_ERR_INVALID;
    *out_count = 0u;
    if (!blacksmith_dir || !blacksmith_dir[0] || !out || cap == 0u) return BS_APP_OK;

    cache_scan_ctx_t ctx = { "", out, cap, 0u };
    char sub_dir[512];
    int n = snprintf(sub_dir, sizeof(sub_dir), "%s/Cache", blacksmith_dir);
    if (n > 0 && (size_t)n < sizeof(sub_dir) && bs_os_path_exists(sub_dir)) {
        ctx.sub_prefix = "Cache";
        (void)bs_os_dir_scan_all(sub_dir, dg_cache_cb, &ctx);
    } else {
        n = snprintf(sub_dir, sizeof(sub_dir), "%s/cache", blacksmith_dir);
        if (n > 0 && (size_t)n < sizeof(sub_dir) && bs_os_path_exists(sub_dir)) {
            ctx.sub_prefix = "cache";
            (void)bs_os_dir_scan_all(sub_dir, dg_cache_cb, &ctx);
        }
    }
    n = snprintf(sub_dir, sizeof(sub_dir), "%s/shader_cache", blacksmith_dir);
    if (n > 0 && (size_t)n < sizeof(sub_dir) && bs_os_path_exists(sub_dir)) {
        ctx.sub_prefix = "shader_cache";
        (void)bs_os_dir_scan_all(sub_dir, dg_cache_cb, &ctx);
    }
    *out_count = ctx.count;
    return BS_APP_OK;
}

int bs_app_diag_purge_cache_file(const char *blacksmith_dir, const char *rel_path) {
    if (!blacksmith_dir || !blacksmith_dir[0] || !rel_path || !rel_path[0]) {
        return BS_APP_ERR_INVALID;
    }
    if (rel_path[0] == '/' || strstr(rel_path, "..") != NULL) return BS_APP_ERR_INVALID;
    if (strncmp(rel_path, "Cache/", 6u) != 0 &&
        strncmp(rel_path, "cache/", 6u) != 0 &&
        strncmp(rel_path, "shader_cache/", 13u) != 0) {
        return BS_APP_ERR_INVALID;
    }

    char full[512];
    int n = snprintf(full, sizeof(full), "%s/%s", blacksmith_dir, rel_path);
    if (n <= 0 || (size_t)n >= sizeof(full)) return BS_APP_ERR_INVALID;

    bs_os_stat_t lst;
    if (bs_os_lstat(full, &lst) != 0 || lst.is_symlink || lst.is_dir) {
        return BS_APP_ERR_INVALID;
    }
    return (bs_os_unlink(full) == 0) ? BS_APP_OK : BS_APP_ERR_STAGE_FAILED;
}

typedef struct game_disc_ctx {
    bs_app_game_t *out;
    uint32_t       cap;
    uint32_t       count;
} game_disc_ctx_t;

static void dg_add_game(game_disc_ctx_t *ctx, const char *name, const char *bs_dir,
                        uint32_t is_custom, const char *custom_path) {
    if (!ctx || !name || !bs_dir || ctx->count >= ctx->cap) return;
    for (uint32_t i = 0u; i < ctx->count; i++) {
        if (strcmp(ctx->out[i].blacksmith_dir, bs_dir) == 0) return;
    }
    bs_os_stat_t st;
    if (bs_os_stat(bs_dir, &st) != 0 || !st.is_dir) return;

    bs_app_game_t *g = &ctx->out[ctx->count++];
    (void)bs_mem_zero(NULL, g, sizeof(*g));
    dg_copy_str(g->name, sizeof(g->name), name);
    dg_copy_str(g->blacksmith_dir, sizeof(g->blacksmith_dir), bs_dir);
    g->is_custom = is_custom ? 1u : 0u;
    if (custom_path && custom_path[0]) {
        dg_copy_str(g->custom_path, sizeof(g->custom_path), custom_path);
    }
    (void)snprintf(g->id, sizeof(g->id), "game_%u", ctx->count);

    char nib_a[512], nib_r[512], nib_b[512], nib_c[512];
    (void)snprintf(nib_a, sizeof(nib_a), "%s/Nibbler", bs_dir);
    (void)snprintf(nib_r, sizeof(nib_r), "%s/runs", bs_dir);
    (void)snprintf(nib_b, sizeof(nib_b), "%s/Captures", bs_dir);
    (void)snprintf(nib_c, sizeof(nib_c), "%s/Logs", bs_dir);
    if (bs_os_path_exists(nib_a)) dg_copy_str(g->nibbler_dir, sizeof(g->nibbler_dir), nib_a);
    else if (bs_os_path_exists(nib_r)) dg_copy_str(g->nibbler_dir, sizeof(g->nibbler_dir), nib_r);
    else if (bs_os_path_exists(nib_b)) dg_copy_str(g->nibbler_dir, sizeof(g->nibbler_dir), nib_b);
    else if (bs_os_path_exists(nib_c)) dg_copy_str(g->nibbler_dir, sizeof(g->nibbler_dir), nib_c);
    else dg_copy_str(g->nibbler_dir, sizeof(g->nibbler_dir), bs_dir);

    bs_app_nibble_info_t *nibs = (bs_app_nibble_info_t *)bs_mem_host_calloc(
        NULL, BS_APP_DIAG_MAX_NIBBLES, sizeof(*nibs));
    if (nibs) {
        uint32_t ncnt = 0u;
        (void)bs_app_diag_scan_game_logs(g->blacksmith_dir, nibs, BS_APP_DIAG_MAX_NIBBLES, &ncnt);
        g->nibble_count = ncnt;
        for (uint32_t i = 0u; i < ncnt; i++) g->nibble_total_bytes += nibs[i].byte_size;
        bs_mem_host_free(NULL, nibs);
    }

    bs_app_cache_file_t *cfs = (bs_app_cache_file_t *)bs_mem_host_calloc(
        NULL, BS_APP_DIAG_MAX_CACHE, sizeof(*cfs));
    if (cfs) {
        uint32_t ccnt = 0u;
        (void)bs_app_diag_scan_cache(g->blacksmith_dir, cfs, BS_APP_DIAG_MAX_CACHE, &ccnt);
        g->cache_file_count = ccnt;
        for (uint32_t i = 0u; i < ccnt; i++) g->cache_total_bytes += cfs[i].byte_size;
        bs_mem_host_free(NULL, cfs);
    }
}

static int dg_common_game_cb(const char *name, const char *full_path, void *user_ctx) {
    game_disc_ctx_t *ctx = (game_disc_ctx_t *)user_ctx;
    if (!ctx || !name || name[0] == '.' || ctx->count >= ctx->cap) return 0;
    char bs_dir[512];
    int n = snprintf(bs_dir, sizeof(bs_dir), "%s/Blacksmith", full_path);
    if (n > 0 && (size_t)n < sizeof(bs_dir) && bs_os_path_exists(bs_dir)) {
        dg_add_game(ctx, name, bs_dir, 0u, NULL);
    }
    return 0;
}

static void dg_scan_steam_common(game_disc_ctx_t *ctx, const char *lib_root) {
    char common[512];
    int n = snprintf(common, sizeof(common), "%s/steamapps/common", lib_root);
    if (n > 0 && (size_t)n < sizeof(common) && bs_os_path_exists(common)) {
        (void)bs_os_dir_scan_all(common, dg_common_game_cb, ctx);
    }
}

static void dg_parse_steam_library_vdf(game_disc_ctx_t *ctx, const char *vdf_path) {
    size_t len = 0u;
    char *buf = (char *)bs_os_read_file_alloc(NULL, vdf_path, 131072u, &len);
    if (!buf) return;

    const char *p = buf;
    while ((p = strstr(p, "\"path\"")) != NULL) {
        p += 6u;
        while (*p && *p != '\"' && *p != '\n') p++;
        if (*p != '\"') continue;
        p++;
        char raw_path[512];
        size_t o = 0u;
        while (*p && *p != '\"' && *p != '\n' && o + 1u < sizeof(raw_path)) {
            if (*p == '\\' && p[1] == '\\') p++;
            raw_path[o++] = *p++;
        }
        raw_path[o] = '\0';
        if (raw_path[0] == '/') dg_scan_steam_common(ctx, raw_path);
    }
    bs_mem_host_free(NULL, buf);
}

static void dg_parse_extra_dirs(game_disc_ctx_t *ctx, const char *conf_path) {
    if (!conf_path || !conf_path[0]) return;
    size_t len = 0u;
    char *buf = (char *)bs_os_read_file_alloc(NULL, conf_path, 32768u, &len);
    if (!buf) return;

    size_t pos = 0u;
    while (pos < len) {
        size_t start = pos;
        while (pos < len && buf[pos] != '\n') pos++;
        size_t llen = pos - start;
        while (llen > 0u && (buf[start + llen - 1u] == '\r' || buf[start + llen - 1u] == '/')) llen--;
        if (llen > 0u && llen < 500u && buf[start] == '/') {
            char dir[512];
            (void)bs_mem_copy(NULL, dir, sizeof(dir), buf + start, llen);
            dir[llen] = '\0';
            char sub[512];
            int n = snprintf(sub, sizeof(sub), "%s/Blacksmith", dir);
            const char *base = strrchr(dir, '/');
            const char *label = (base && base[1]) ? (base + 1) : dir;
            if (n > 0 && (size_t)n < sizeof(sub) && bs_os_path_exists(sub)) {
                dg_add_game(ctx, label, sub, 1u, dir);
            } else if (bs_os_path_exists(dir)) {
                dg_add_game(ctx, label, dir, 1u, dir);
            }
        }
        if (pos < len && buf[pos] == '\n') pos++;
    }
    bs_mem_host_free(NULL, buf);
}

int bs_app_diag_discover_games(const char *home_dir,
                               const char *extra_dirs_conf,
                               bs_app_game_t *out, uint32_t cap,
                               uint32_t *out_count) {
    if (!out || !out_count || cap == 0u) return BS_APP_ERR_INVALID;
    *out_count = 0u;
    game_disc_ctx_t ctx = { out, cap, 0u };

    if (home_dir && home_dir[0]) {
        char steam_root[512], vdf_path[512];
        int n1 = snprintf(steam_root, sizeof(steam_root),
                          "%s/Library/Application Support/Steam", home_dir);
        if (n1 > 0 && (size_t)n1 < sizeof(steam_root)) {
            dg_scan_steam_common(&ctx, steam_root);
            int n2 = snprintf(vdf_path, sizeof(vdf_path),
                              "%s/steamapps/libraryfolders.vdf", steam_root);
            if (n2 > 0 && (size_t)n2 < sizeof(vdf_path)) {
                dg_parse_steam_library_vdf(&ctx, vdf_path);
            }
        }
    }
    dg_parse_extra_dirs(&ctx, extra_dirs_conf);

    if (home_dir && home_dir[0]) {
        const char *env_home = bs_os_getenv("HOME");
        char sbox_root[512];
        sbox_root[0] = '\0';
        const char *ovr = NULL;
        if (!env_home || strcmp(env_home, home_dir) != 0) {
            int nr = snprintf(sbox_root, sizeof(sbox_root),
                              "%s/Library/Application Support/Blacksmith", home_dir);
            if (nr > 0 && (size_t)nr < sizeof(sbox_root)) ovr = sbox_root;
        }
        bs_config_paths_t cfg;
        if (bs_app_config_resolve(ovr, &cfg) == BS_APP_OK &&
            cfg.dirs[BS_CONFIG_DIR_LOGS][0] && bs_os_path_exists(cfg.dirs[BS_CONFIG_DIR_LOGS])) {
            dg_add_game(&ctx, "Blacksmith Logs", cfg.dirs[BS_CONFIG_DIR_LOGS], 0u, NULL);
        }
        char sys_logs[512];
        int n = snprintf(sys_logs, sizeof(sys_logs), "%s/Library/Logs/Blacksmith", home_dir);
        if (n > 0 && (size_t)n < sizeof(sys_logs) && bs_os_path_exists(sys_logs)) {
            dg_add_game(&ctx, "Blacksmith System Logs", sys_logs, 0u, NULL);
        }
    }

    *out_count = ctx.count;
    return BS_APP_OK;
}

static size_t dg_norm_dir_len(const char *s, size_t len) {
    while (len > 1u && (s[len - 1u] == '/' || s[len - 1u] == '\r' || s[len - 1u] == '\n')) len--;
    return len;
}

static int dg_conf_has_exact_dir(const char *buf, size_t len, const char *dir, size_t dlen) {
    size_t pos = 0u;
    while (pos < len) {
        size_t s = pos;
        while (pos < len && buf[pos] != '\n') pos++;
        size_t l = dg_norm_dir_len(buf + s, pos - s);
        if (l == dlen && bs_mem_cmp(buf + s, dir, dlen) == 0) return 1;
        if (pos < len && buf[pos] == '\n') pos++;
    }
    return 0;
}

int bs_app_diag_add_game_dir(const char *extra_dirs_conf, const char *dir_path) {
    if (!extra_dirs_conf || !extra_dirs_conf[0] || !dir_path || dir_path[0] != '/') {
        return BS_APP_ERR_INVALID;
    }
    char parent[512];
    dg_copy_str(parent, sizeof(parent), extra_dirs_conf);
    char *sl = strrchr(parent, '/');
    if (sl && sl > parent) {
        *sl = '\0';
        (void)bs_os_mkdir_p(parent);
    }

    size_t cur_len = 0u;
    char *cur = (char *)bs_os_read_file_alloc(NULL, extra_dirs_conf, 32768u, &cur_len);
    size_t dlen = dg_norm_dir_len(dir_path, strlen(dir_path));
    if (cur && dg_conf_has_exact_dir(cur, cur_len, dir_path, dlen)) {
        bs_mem_host_free(NULL, cur);
        return BS_APP_OK;
    }
    size_t next_cap = cur_len + dlen + 4u;
    char *next = (char *)bs_mem_host_calloc(NULL, 1u, next_cap);
    if (!next) {
        bs_mem_host_free(NULL, cur);
        return BS_APP_ERR_NOMEM;
    }
    size_t pos = 0u;
    if (cur && cur_len > 0u) {
        (void)bs_mem_copy(NULL, next, next_cap, cur, cur_len);
        pos = cur_len;
        if (next[pos - 1u] != '\n') next[pos++] = '\n';
    }
    (void)bs_mem_copy(NULL, next + pos, next_cap - pos, dir_path, dlen);
    pos += dlen;
    next[pos++] = '\n';
    int rc = bs_os_write_file_atomic(extra_dirs_conf, next, pos);
    bs_mem_host_free(NULL, cur);
    bs_mem_host_free(NULL, next);
    return (rc == 0) ? BS_APP_OK : BS_APP_ERR_STAGE_FAILED;
}

int bs_app_diag_remove_game_dir(const char *extra_dirs_conf, const char *dir_path) {
    if (!extra_dirs_conf || !extra_dirs_conf[0] || !dir_path || dir_path[0] != '/') {
        return BS_APP_ERR_INVALID;
    }
    size_t cur_len = 0u;
    char *cur = (char *)bs_os_read_file_alloc(NULL, extra_dirs_conf, 32768u, &cur_len);
    if (!cur) return BS_APP_OK;

    size_t dlen = dg_norm_dir_len(dir_path, strlen(dir_path));
    char *next = (char *)bs_mem_host_calloc(NULL, 1u, cur_len + 4u);
    if (!next) {
        bs_mem_host_free(NULL, cur);
        return BS_APP_ERR_NOMEM;
    }
    size_t pos = 0u, w = 0u;
    while (pos < cur_len) {
        size_t s = pos;
        while (pos < cur_len && cur[pos] != '\n') pos++;
        size_t raw_l = pos - s;
        size_t norm_l = dg_norm_dir_len(cur + s, raw_l);
        if (pos < cur_len && cur[pos] == '\n') pos++;
        if (norm_l == 0u || (norm_l == dlen && bs_mem_cmp(cur + s, dir_path, dlen) == 0)) {
            continue;
        }
        (void)bs_mem_copy(NULL, next + w, cur_len + 4u - w, cur + s, norm_l);
        w += norm_l;
        next[w++] = '\n';
    }
    int rc = bs_os_write_file_atomic(extra_dirs_conf, next, w);
    bs_mem_host_free(NULL, cur);
    bs_mem_host_free(NULL, next);
    return (rc == 0) ? BS_APP_OK : BS_APP_ERR_STAGE_FAILED;
}
