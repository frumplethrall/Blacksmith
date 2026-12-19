/*
 * BlacksmithApp/src/bs_app_dev.c
 * Layer-1 pure-C23 Blacksmith SDK installer/auditor, Mach-O sealed-symbol
 * verifier, compile-time Forge C23 Doorway Registry, and dev_flags.conf owner.
 *
 * ZERO raw libc memory/heap primitives (100% Bellows bs_mem_* / bs_os_*),
 * ZERO mutable globals, ZERO hardcoded /Users/ paths.
 */
#include "bs_app_dev.h"

#include "bs_app_installer.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"
#include "bs_forge_audio_contract.h"
#include "bs_forge_binding_contract.h"
#include "bs_forge_config_contract.h"
#include "bs_forge_display_contract.h"
#include "bs_forge_frame_contract.h"
#include "bs_forge_polish_contract.h"
#include "bs_forge_pso_contract.h"
#include "bs_forge_resource_contract.h"
#include "bs_forge_services_contract.h"
#include "bs_forge_shader_contract.h"
#include "bs_forge_sync_contract.h"
#include "bs_forge_temper_contract.h"
#include "bs_forge_window_contract.h"
#include "bs_shopkeep_host.h"

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define DEV_MAX_COPY_DEPTH 16u

static void dev_copy_str(char *dst, size_t cap, const char *src) {
    if (!dst || cap == 0u) return;
    if (!src) { dst[0] = '\0'; return; }
    size_t n = strlen(src);
    if (n >= cap) n = cap - 1u;
    if (n > 0u) (void)bs_mem_copy(NULL, dst, cap, src, n);
    dst[n] = '\0';
}

static void dev_set_err(char *buf, size_t cap, const char *msg) {
    if (buf && cap > 0u) dev_copy_str(buf, cap, msg);
}

static int dev_join_path(char *out, size_t cap, const char *a, const char *b) {
    if (!out || cap == 0u || !a || !a[0] || !b || !b[0]) return -1;
    size_t alen = strlen(a);
    while (alen > 1u && a[alen - 1u] == '/') alen--;
    int n = snprintf(out, cap, "%.*s/%s", (int)alen, a, b);
    if (n <= 0 || (size_t)n >= cap) {
        out[0] = '\0';
        return -1;
    }
    return 0;
}

static int dev_has_sdk_markers(const char *dir) {
    if (!dir || !dir[0]) return 0;
    char mk[512], lib[512];
    if (dev_join_path(mk, sizeof(mk), dir, "share/blacksmith-sdk.mk") != 0) return 0;
    if (dev_join_path(lib, sizeof(lib), dir, "lib/blacksmith.bsmith") != 0) return 0;
    return (bs_os_path_exists(mk) && bs_os_path_exists(lib)) ? 1 : 0;
}

static int dev_has_suffix(const char *s, const char *suf) {
    if (!s || !suf) return 0;
    size_t sl = strlen(s), xl = strlen(suf);
    return (sl >= xl && strcmp(s + (sl - xl), suf) == 0) ? 1 : 0;
}

/* ---- Recursive Directory Stats (Header Count + Total Bytes) ---- */

typedef struct dev_walk_stats {
    uint64_t total_bytes;
    uint32_t header_count;
    uint32_t count_headers_here;
    uint32_t depth;
} dev_walk_stats_t;

static int dev_walk_stats_cb(const char *name, const char *full_path, void *user_ctx) {
    dev_walk_stats_t *st = (dev_walk_stats_t *)user_ctx;
    if (!st || !name || name[0] == '.') return 0;
    bs_os_stat_t fst;
    if (bs_os_lstat(full_path, &fst) != 0) return 0;
    if (fst.is_dir && !fst.is_symlink) {
        if (st->depth < DEV_MAX_COPY_DEPTH) {
            dev_walk_stats_t sub = {
                .total_bytes        = 0ull,
                .header_count       = 0u,
                .count_headers_here = (st->depth == 0u && strcmp(name, "include") == 0) ? 1u : st->count_headers_here,
                .depth              = st->depth + 1u,
            };
            (void)bs_os_dir_scan_all(full_path, dev_walk_stats_cb, &sub);
            st->total_bytes  += sub.total_bytes;
            st->header_count += sub.header_count;
        }
    } else if (!fst.is_symlink) {
        st->total_bytes += fst.byte_size;
        if (st->count_headers_here &&
            (dev_has_suffix(name, ".h") || dev_has_suffix(name, ".hpp"))) {
            st->header_count++;
        }
    }
    return 0;
}

static void dev_parse_pc_version(const char *sdk_dir, const char *fallback_ver,
                                 char *out_ver, size_t cap) {
    dev_copy_str(out_ver, cap, (fallback_ver && fallback_ver[0]) ? fallback_ver : BS_VER_STRING);
    char pc_path[512];
    if (dev_join_path(pc_path, sizeof(pc_path), sdk_dir, "lib/pkgconfig/blacksmith-sdk.pc") != 0) {
        return;
    }
    size_t len = 0u;
    char *buf = (char *)bs_os_read_file_alloc(NULL, pc_path, 16384u, &len);
    if (!buf) return;

    size_t pos = 0u;
    while (pos < len) {
        size_t start = pos;
        while (pos < len && buf[pos] != '\n') pos++;
        size_t llen = pos - start;
        if (llen > 8u && strncmp(buf + start, "Version:", 8u) == 0) {
            size_t v = start + 8u;
            while (v < pos && (buf[v] == ' ' || buf[v] == '\t')) v++;
            size_t e = pos;
            while (e > v && (buf[e - 1u] == ' ' || buf[e - 1u] == '\t' || buf[e - 1u] == '\r')) e--;
            size_t vlen = e - v;
            if (vlen > 0u) {
                if (vlen >= cap) vlen = cap - 1u;
                (void)bs_mem_copy(NULL, out_ver, cap, buf + v, vlen);
                out_ver[vlen] = '\0';
            }
            break;
        }
        if (pos < len && buf[pos] == '\n') pos++;
    }
    bs_mem_host_free(NULL, buf);
}

static int dev_extract_macho_uuid(const char *bin_path, char *out_uuid, size_t cap) {
    if (!out_uuid || cap == 0u) return -1;
    out_uuid[0] = '\0';
    if (!bin_path || !bin_path[0] || !bs_os_path_exists(bin_path)) return -1;

    char *buf = (char *)bs_mem_host_alloc(NULL, 65536u, 16u);
    if (!buf) return -1;
    size_t out_len = 0u;
    const char *argv[4] = { "/usr/bin/otool", "-l", bin_path, NULL };
    int rc = bs_os_run_capture(argv, 4000u, buf, 65536u, &out_len);
    if (rc != 0 || out_len == 0u) {
        bs_mem_host_free(NULL, buf);
        return -1;
    }

    int in_uuid = 0;
    size_t pos = 0u;
    while (pos < out_len) {
        size_t start = pos;
        while (pos < out_len && buf[pos] != '\n') pos++;
        size_t llen = pos - start;
        const char *line = buf + start;
        while (llen > 0u && (*line == ' ' || *line == '\t')) { line++; llen--; }
        if (llen >= 11u && strncmp(line, "cmd LC_UUID", 11u) == 0) {
            in_uuid = 1;
        } else if (in_uuid && llen > 5u && strncmp(line, "uuid ", 5u) == 0) {
            const char *u = line + 5u;
            size_t ulen = llen - 5u;
            while (ulen > 0u && (*u == ' ' || *u == '\t')) { u++; ulen--; }
            while (ulen > 0u && (u[ulen - 1u] == ' ' || u[ulen - 1u] == '\r')) ulen--;
            if (ulen >= cap) ulen = cap - 1u;
            (void)bs_mem_copy(NULL, out_uuid, cap, u, ulen);
            out_uuid[ulen] = '\0';
            bs_mem_host_free(NULL, buf);
            return 0;
        }
        if (pos < out_len && buf[pos] == '\n') pos++;
    }

    bs_mem_host_free(NULL, buf);
    return -1;
}

int bs_app_dev_probe_sdk(const char *sdk_dir, const char *bundled_sdk_dir,
                         const char *host_bsmith_path, bs_app_sdk_info_t *out) {
    if (!out) return BS_APP_ERR_INVALID;
    (void)bs_mem_zero(NULL, out, sizeof(*out));
    bs_version_info_t hvi;
    (void)bs_mem_zero(NULL, &hvi, sizeof(hvi));
    bs_host_get_version(&hvi);
    const char *live_ver    = hvi.text[0] ? hvi.text : BS_VER_STRING;
    out->abi_version        = BS_FORGE_ABI_VERSION;
    out->abi_gen            = hvi.abi_gen ? hvi.abi_gen : BS_ABI_GEN;
    out->abi_support_window = hvi.support_window ? hvi.support_window : BS_ABI_SUPPORT_WINDOW;
    dev_copy_str(out->host_version, sizeof(out->host_version), live_ver);
    dev_copy_str(out->version, sizeof(out->version), live_ver);
    if (sdk_dir && sdk_dir[0]) dev_copy_str(out->install_path, sizeof(out->install_path), sdk_dir);

    out->installed         = (uint32_t)dev_has_sdk_markers(sdk_dir);
    out->bundled_available = (uint32_t)dev_has_sdk_markers(bundled_sdk_dir);

    const char *active_dir = out->installed ? sdk_dir
                           : (out->bundled_available ? bundled_sdk_dir : NULL);
    if (active_dir) {
        dev_walk_stats_t ws = { 0ull, 0u, 0u, 0u };
        (void)bs_os_dir_scan_all(active_dir, dev_walk_stats_cb, &ws);
        out->total_bytes  = ws.total_bytes;
        out->header_count = ws.header_count;
        dev_parse_pc_version(active_dir, live_ver, out->version, sizeof(out->version));
    }

    if (host_bsmith_path && host_bsmith_path[0] && bs_os_path_exists(host_bsmith_path)) {
        dev_copy_str(out->host_lib_path, sizeof(out->host_lib_path), host_bsmith_path);
    } else if (active_dir) {
        (void)dev_join_path(out->host_lib_path, sizeof(out->host_lib_path),
                            active_dir, "lib/blacksmith.bsmith");
    }

    if (out->host_lib_path[0]) {
        (void)dev_extract_macho_uuid(out->host_lib_path, out->host_uuid, sizeof(out->host_uuid));
    }
    return BS_APP_OK;
}

/* ---- Atomic SDK Install / Verify / Uninstall ---- */

typedef struct dev_copy_ctx {
    const char *dst_dir;
    uint32_t    depth;
    int         err;
} dev_copy_ctx_t;

static int dev_copy_tree_cb(const char *name, const char *full_path, void *user_ctx) {
    dev_copy_ctx_t *ctx = (dev_copy_ctx_t *)user_ctx;
    if (!ctx || ctx->err != 0 || !name || name[0] == '.') return 0;

    char dst_path[512];
    if (dev_join_path(dst_path, sizeof(dst_path), ctx->dst_dir, name) != 0) {
        ctx->err = BS_APP_ERR_STAGE_FAILED;
        return 1;
    }

    bs_os_stat_t st;
    if (bs_os_lstat(full_path, &st) != 0) {
        ctx->err = BS_APP_ERR_STAGE_FAILED;
        return 1;
    }

    if (st.is_symlink) {
        char target[512];
        if (bs_os_readlink(full_path, target, sizeof(target)) != 0 ||
            bs_os_symlink(target, dst_path, 1) != 0) {
            ctx->err = BS_APP_ERR_STAGE_FAILED;
            return 1;
        }
        return 0;
    }

    if (st.is_dir) {
        if (ctx->depth >= DEV_MAX_COPY_DEPTH) {
            ctx->err = BS_APP_ERR_STAGE_FAILED;
            return 1;
        }
        if (bs_os_mkdir_p(dst_path) != 0) {
            ctx->err = BS_APP_ERR_STAGE_FAILED;
            return 1;
        }
        dev_copy_ctx_t sub = { dst_path, ctx->depth + 1u, 0 };
        (void)bs_os_dir_scan_all(full_path, dev_copy_tree_cb, &sub);
        if (sub.err != 0) {
            ctx->err = sub.err;
            return 1;
        }
        return 0;
    }

    if (bs_os_copy_file(full_path, dst_path) != 0) {
        ctx->err = BS_APP_ERR_STAGE_FAILED;
        return 1;
    }
    if ((st.mode & 0111u) != 0u) {
        (void)bs_os_chmod(dst_path, st.mode & 0777u);
    }
    return 0;
}

static int dev_rewrite_pc_prefix(const char *stage_dir, const char *final_prefix) {
    char pc_path[512];
    if (dev_join_path(pc_path, sizeof(pc_path), stage_dir, "lib/pkgconfig/blacksmith-sdk.pc") != 0) {
        return 0;
    }
    if (!bs_os_path_exists(pc_path)) return 0;

    size_t len = 0u;
    char *src = (char *)bs_os_read_file_alloc(NULL, pc_path, 16384u, &len);
    if (!src) return -1;

    size_t out_cap = len + strlen(final_prefix) + 64u;
    char *dst = (char *)bs_mem_host_alloc(NULL, out_cap, 16u);
    if (!dst) {
        bs_mem_host_free(NULL, src);
        return -1;
    }

    size_t pos = 0u, w = 0u;
    while (pos < len) {
        size_t start = pos;
        while (pos < len && src[pos] != '\n') pos++;
        size_t llen = pos - start;
        int has_nl = (pos < len && src[pos] == '\n') ? 1 : 0;
        if (has_nl) pos++;

        if (llen >= 7u && strncmp(src + start, "prefix=", 7u) == 0) {
            int wr = snprintf(dst + w, out_cap - w, "prefix=%s%s",
                              final_prefix, has_nl ? "\n" : "");
            if (wr > 0 && (size_t)wr < out_cap - w) w += (size_t)wr;
        } else {
            size_t copy_n = llen + (has_nl ? 1u : 0u);
            if (w + copy_n < out_cap) {
                (void)bs_mem_copy(NULL, dst + w, out_cap - w, src + start, copy_n);
                w += copy_n;
            }
        }
    }

    int rc = bs_os_write_file_atomic(pc_path, dst, w);
    bs_mem_host_free(NULL, dst);
    bs_mem_host_free(NULL, src);
    return rc;
}

static int dev_codesign_verify(const char *bin_path) {
    const char *argv[5] = { "/usr/bin/codesign", "--verify", "--strict", bin_path, NULL };
    return (bs_os_run_quiet(argv) == 0) ? 1 : 0;
}

static int dev_parent_dir(const char *path, char *out, size_t cap) {
    if (!path || path[0] != '/' || !out || cap == 0u) return -1;
    size_t n = strlen(path);
    while (n > 1u && path[n - 1u] == '/') n--;
    const char *slash = NULL;
    for (size_t i = n; i > 0u; i--) {
        if (path[i - 1u] == '/') { slash = path + (i - 1u); break; }
    }
    if (!slash) return -1;
    size_t plen = (slash == path) ? 1u : (size_t)(slash - path);
    if (plen >= cap) return -1;
    (void)bs_mem_copy(NULL, out, cap, path, plen);
    out[plen] = '\0';
    return 0;
}

int bs_app_dev_install_sdk(const char *src_sdk_dir, const char *dst_sdk_dir,
                           char *err_buf, size_t err_cap) {
    if (!src_sdk_dir || !src_sdk_dir[0] || !dst_sdk_dir || dst_sdk_dir[0] != '/' ||
        strcmp(dst_sdk_dir, "/") == 0) {
        dev_set_err(err_buf, err_cap, "Invalid SDK source or destination path.");
        return BS_APP_ERR_INVALID;
    }
    if (!dev_has_sdk_markers(src_sdk_dir)) {
        dev_set_err(err_buf, err_cap, "Source folder is missing share/blacksmith-sdk.mk or lib/blacksmith.bsmith.");
        return BS_APP_ERR_RUNTIME_MISSING;
    }

    /* If source and destination resolve to the exact same directory, verify in-place only. */
    char rp_src[512], rp_dst[512];
    if (bs_os_realpath(src_sdk_dir, rp_src, sizeof(rp_src)) == 0 &&
        bs_os_realpath(dst_sdk_dir, rp_dst, sizeof(rp_dst)) == 0 &&
        strcmp(rp_src, rp_dst) == 0) {
        char host_lib[512], khr_lib[512];
        (void)dev_join_path(host_lib, sizeof(host_lib), dst_sdk_dir, "lib/blacksmith.bsmith");
        if (!dev_codesign_verify(host_lib)) {
            dev_set_err(err_buf, err_cap, "Installed blacksmith.bsmith failed codesign verification.");
            return BS_APP_ERR_STAGE_FAILED;
        }
        if (dev_join_path(khr_lib, sizeof(khr_lib), dst_sdk_dir, "lib/blacksmith_vk_khronos.bsmith") == 0 &&
            bs_os_path_exists(khr_lib) && !dev_codesign_verify(khr_lib)) {
            dev_set_err(err_buf, err_cap, "Installed blacksmith_vk_khronos.bsmith failed codesign verification.");
            return BS_APP_ERR_STAGE_FAILED;
        }
        return BS_APP_OK;
    }

    char parent[512];
    if (dev_parent_dir(dst_sdk_dir, parent, sizeof(parent)) != 0 ||
        bs_os_mkdir_p(parent) != 0) {
        dev_set_err(err_buf, err_cap, "Unable to create parent directory for SDK installation.");
        return BS_APP_ERR_STAGE_FAILED;
    }

    char clean_dst[512];
    dev_copy_str(clean_dst, sizeof(clean_dst), dst_sdk_dir);
    size_t dlen = strlen(clean_dst);
    while (dlen > 1u && clean_dst[dlen - 1u] == '/') clean_dst[--dlen] = '\0';

    char stage_dir[560];
    int sn = snprintf(stage_dir, sizeof(stage_dir), "%s.staging.%u", clean_dst, bs_os_pid());
    if (sn <= 0 || (size_t)sn >= sizeof(stage_dir)) {
        dev_set_err(err_buf, err_cap, "SDK destination path is too long.");
        return BS_APP_ERR_INVALID;
    }
    (void)bs_os_remove_tree(stage_dir);
    if (bs_os_mkdir_p(stage_dir) != 0) {
        dev_set_err(err_buf, err_cap, "Failed to create staging directory (check /Applications permissions).");
        return BS_APP_ERR_STAGE_FAILED;
    }

    dev_copy_ctx_t cctx = { stage_dir, 0u, 0 };
    (void)bs_os_dir_scan_all(src_sdk_dir, dev_copy_tree_cb, &cctx);
    if (cctx.err != 0 || !dev_has_sdk_markers(stage_dir)) {
        (void)bs_os_remove_tree(stage_dir);
        dev_set_err(err_buf, err_cap, "Failed while staging SDK files.");
        return BS_APP_ERR_STAGE_FAILED;
    }

    if (dev_rewrite_pc_prefix(stage_dir, clean_dst) != 0) {
        (void)bs_os_remove_tree(stage_dir);
        dev_set_err(err_buf, err_cap, "Failed to update blacksmith-sdk.pc prefix.");
        return BS_APP_ERR_STAGE_FAILED;
    }

    char pack_bin[560], winegen_bin[560], host_lib[560], khr_lib[560];
    if (dev_join_path(pack_bin, sizeof(pack_bin), stage_dir, "bin/bs-patron-pack") == 0 &&
        bs_os_path_exists(pack_bin)) {
        (void)bs_os_chmod(pack_bin, 0755u);
    }
    if (dev_join_path(winegen_bin, sizeof(winegen_bin), stage_dir, "bin/bs-patron-winegen") == 0 &&
        bs_os_path_exists(winegen_bin)) {
        (void)bs_os_chmod(winegen_bin, 0755u);
    }
    if (dev_join_path(host_lib, sizeof(host_lib), stage_dir, "lib/blacksmith.bsmith") != 0 ||
        !dev_codesign_verify(host_lib)) {
        (void)bs_os_remove_tree(stage_dir);
        dev_set_err(err_buf, err_cap, "Staged blacksmith.bsmith failed codesign --verify --strict.");
        return BS_APP_ERR_STAGE_FAILED;
    }
    if (dev_join_path(khr_lib, sizeof(khr_lib), stage_dir, "lib/blacksmith_vk_khronos.bsmith") == 0 &&
        bs_os_path_exists(khr_lib) && !dev_codesign_verify(khr_lib)) {
        (void)bs_os_remove_tree(stage_dir);
        dev_set_err(err_buf, err_cap, "Staged blacksmith_vk_khronos.bsmith failed codesign --verify --strict.");
        return BS_APP_ERR_STAGE_FAILED;
    }

    if (bs_os_path_exists(clean_dst)) {
        if (!dev_has_sdk_markers(clean_dst)) {
            (void)bs_os_remove_tree(stage_dir);
            dev_set_err(err_buf, err_cap, "Refusing to overwrite non-SDK directory at destination.");
            return BS_APP_ERR_STAGE_FAILED;
        }
        if (bs_os_remove_tree(clean_dst) != 0) {
            (void)bs_os_remove_tree(stage_dir);
            dev_set_err(err_buf, err_cap, "Failed to replace previous SDK installation.");
            return BS_APP_ERR_STAGE_FAILED;
        }
    }

    if (bs_os_rename(stage_dir, clean_dst) != 0) {
        (void)bs_os_remove_tree(stage_dir);
        dev_set_err(err_buf, err_cap, "Failed to commit staged SDK directory.");
        return BS_APP_ERR_STAGE_FAILED;
    }
    return BS_APP_OK;
}

int bs_app_dev_uninstall_sdk(const char *dst_sdk_dir, char *err_buf, size_t err_cap) {
    if (!dst_sdk_dir || dst_sdk_dir[0] != '/' || strcmp(dst_sdk_dir, "/") == 0) {
        dev_set_err(err_buf, err_cap, "Invalid SDK directory path.");
        return BS_APP_ERR_INVALID;
    }
    if (!bs_os_path_exists(dst_sdk_dir)) return BS_APP_OK;
    if (!dev_has_sdk_markers(dst_sdk_dir)) {
        dev_set_err(err_buf, err_cap, "Refusing to remove folder without share/blacksmith-sdk.mk.");
        return BS_APP_ERR_INVALID;
    }
    if (bs_os_remove_tree(dst_sdk_dir) != 0) {
        dev_set_err(err_buf, err_cap, "Failed to remove installed SDK directory.");
        return BS_APP_ERR_STAGE_FAILED;
    }
    return BS_APP_OK;
}

/* ---- Real Mach-O Sealed-Symbol & Dependency Verification ---- */

static int dev_starts_with(const char *s, size_t len, const char *pre) {
    size_t pl = strlen(pre);
    return (len >= pl && strncmp(s, pre, pl) == 0) ? 1 : 0;
}

static int dev_is_leaked_patron_sym(const char *sym, size_t len) {
    return dev_starts_with(sym, len, "_p_");
}

static int dev_is_leaked_internal_sym(const char *sym, size_t len) {
    static const char *const kInternalPrefixes[] = {
        "_bs_log_", "_bs_core_internal_", "_bs_mem_facade_", "_bs_core_legacy_"
    };
    for (size_t i = 0u; i < sizeof(kInternalPrefixes) / sizeof(kInternalPrefixes[0]); i++) {
        if (dev_starts_with(sym, len, kInternalPrefixes[i])) return 1;
    }
    return 0;
}

int bs_app_dev_verify_symbols(const char *host_bsmith_path, bs_app_sym_report_t *out) {
    if (!out) return BS_APP_ERR_INVALID;
    (void)bs_mem_zero(NULL, out, sizeof(*out));
    if (!host_bsmith_path || !host_bsmith_path[0] || !bs_os_path_exists(host_bsmith_path)) {
        dev_copy_str(out->summary, sizeof(out->summary),
                     "Host library blacksmith.bsmith not found on disk.");
        return BS_APP_ERR_RUNTIME_MISSING;
    }

    (void)dev_extract_macho_uuid(host_bsmith_path, out->host_uuid, sizeof(out->host_uuid));

    /* 1. Verify Mach-O MH_DYLIB header */
    {
        char hv[4096];
        size_t hv_len = 0u;
        const char *argv[4] = { "/usr/bin/otool", "-hv", host_bsmith_path, NULL };
        if (bs_os_run_capture(argv, 4000u, hv, sizeof(hv), &hv_len) == 0 &&
            hv_len > 0u && strstr(hv, "DYLIB") != NULL) {
            out->dylib_ok = 1;
        }
    }

    /* 2. Verify two-level system-only dynamic dependencies */
    {
        char *deps = (char *)bs_mem_host_alloc(NULL, 32768u, 16u);
        if (deps) {
            size_t dlen = 0u;
            const char *argv[4] = { "/usr/bin/otool", "-L", host_bsmith_path, NULL };
            if (bs_os_run_capture(argv, 4000u, deps, 32768u, &dlen) == 0 && dlen > 0u) {
                int all_ok = 1, has_id = 0;
                size_t pos = 0u, line_idx = 0u;
                while (pos < dlen) {
                    size_t start = pos;
                    while (pos < dlen && deps[pos] != '\n') pos++;
                    size_t llen = pos - start;
                    if (line_idx > 0u && llen > 0u) {
                        const char *p = deps + start;
                        while (llen > 0u && (*p == ' ' || *p == '\t')) { p++; llen--; }
                        size_t tok = 0u;
                        while (tok < llen && p[tok] != ' ' && p[tok] != '\t' && p[tok] != '\r') tok++;
                        if (tok > 0u) {
                            if (dev_starts_with(p, tok, "@rpath/blacksmith.bsmith")) {
                                has_id = 1;
                            }
                            if (!dev_starts_with(p, tok, "/System/") &&
                                !dev_starts_with(p, tok, "/usr/lib/") &&
                                !dev_starts_with(p, tok, "@rpath/") &&
                                !dev_starts_with(p, tok, "@loader_path/")) {
                                all_ok = 0;
                            }
                        }
                    }
                    line_idx++;
                    if (pos < dlen && deps[pos] == '\n') pos++;
                }
                if (all_ok && has_id) out->deps_ok = 1;
            }
            bs_mem_host_free(NULL, deps);
        }
    }

    /* 3. Verify exported symbols via nm -gU (zero leaked Patron or retired symbols) */
    {
        char *syms = (char *)bs_mem_host_alloc(NULL, 131072u, 16u);
        if (syms) {
            size_t slen = 0u;
            const char *argv[4] = { "/usr/bin/nm", "-gU", host_bsmith_path, NULL };
            if (bs_os_run_capture(argv, 4000u, syms, 131072u, &slen) == 0 && slen > 0u) {
                size_t pos = 0u;
                while (pos < slen) {
                    size_t start = pos;
                    while (pos < slen && syms[pos] != '\n') pos++;
                    size_t llen = pos - start;
                    while (llen > 0u && (syms[start + llen - 1u] == '\r' || syms[start + llen - 1u] == ' ')) {
                        llen--;
                    }
                    if (llen > 0u) {
                        size_t tok = llen;
                        while (tok > 0u && syms[start + tok - 1u] != ' ' && syms[start + tok - 1u] != '\t') {
                            tok--;
                        }
                        const char *sym = syms + start + tok;
                        size_t sym_len = llen - tok;
                        if (sym_len > 0u) {
                            out->exported_count++;
                            if (dev_is_leaked_patron_sym(sym, sym_len)) out->leaked_patron_count++;
                            if (dev_is_leaked_internal_sym(sym, sym_len)) out->leaked_internal_count++;
                        }
                    }
                    if (pos < slen && syms[pos] == '\n') pos++;
                }
            }
            bs_mem_host_free(NULL, syms);
        }
    }

    /* 4. Verify strict Apple codesign */
    out->codesign_ok = dev_codesign_verify(host_bsmith_path);

    out->passed = (out->dylib_ok && out->deps_ok && out->codesign_ok &&
                   out->exported_count > 0u &&
                   out->leaked_patron_count == 0u &&
                   out->leaked_internal_count == 0u) ? 1 : 0;

    if (out->passed) {
        (void)snprintf(out->summary, sizeof(out->summary),
                       "Mach-O Check Passed: %u sealed exports · 0 Patron leaks · 0 retired leaks · codesign OK",
                       out->exported_count);
    } else {
        (void)snprintf(out->summary, sizeof(out->summary),
                       "Mach-O Check Failed: dylib=%d deps=%d sign=%d exports=%u patron_leaks=%u internal_leaks=%u",
                       out->dylib_ok, out->deps_ok, out->codesign_ok, out->exported_count,
                       out->leaked_patron_count, out->leaked_internal_count);
    }
    return BS_APP_OK;
}

/* ---- Compile-Time Forge C23 Doorway Registry ---- */

int bs_app_dev_list_doorways(bs_app_doorway_info_t *out, uint32_t cap, uint32_t *out_count) {
    if (!out_count) return BS_APP_ERR_INVALID;
    static const bs_app_doorway_info_t kDoorways[] = {
        { BS_FORGE_SERVICE_RESOURCE_V1, "core_resource (MTLBuffer/Tex/Heap/UMA)",
          (uint32_t)sizeof(bs_forge_resource_contract_v1_t), BS_FORGE_RESOURCE_CONTRACT_ABI_V1 },
        { BS_FORGE_SERVICE_FRAME_V1,    "anvil + core_command (TBDR / MTL4 Enc)",
          (uint32_t)sizeof(bs_forge_frame_contract_v1_t),    BS_FORGE_FRAME_CONTRACT_ABI_V1    },
        { BS_FORGE_SERVICE_SHADER_V1,   "smelter + core_shader (Neutral -> AIR)",
          (uint32_t)sizeof(bs_forge_shader_contract_v1_t),   BS_FORGE_SHADER_CONTRACT_ABI_V1   },
        { BS_FORGE_SERVICE_PSO_V1,      "core_shader (Render/Compute/Mesh/RT/ML)",
          (uint32_t)sizeof(bs_forge_pso_contract_v1_t),      BS_FORGE_PSO_CONTRACT_ABI_V1      },
        { "forge.binding.v1",           "tongs (Tier-2 Descriptors / Arg Tables)",
          (uint32_t)sizeof(bs_forge_binding_contract_v1_t),  BS_FORGE_BINDING_CONTRACT_ABI_V1  },
        { BS_FORGE_SERVICE_POLISH_V1,   "core_polish (MetalFX & PostFX Config)",
          (uint32_t)sizeof(bs_forge_polish_contract_v1_t),   BS_FORGE_POLISH_CONTRACT_ABI_V1   },
        { BS_FORGE_SERVICE_SYNC_V1,     "core_sync (MTLSharedEvent / Serials)",
          (uint32_t)sizeof(bs_forge_sync_contract_v1_t),     BS_FORGE_SYNC_CONTRACT_ABI_V1     },
        { BS_FORGE_SERVICE_DISPLAY_V1,  "core_display (CAMetalLayer / Inspect)",
          (uint32_t)sizeof(bs_forge_display_contract_v1_t),  BS_FORGE_DISPLAY_CONTRACT_ABI_V1  },
        { BS_FORGE_SERVICE_AUDIO_V1,    "bellows (CoreAudio Real-Time PCM Ring)",
          (uint32_t)sizeof(bs_forge_audio_contract_v1_t),    BS_FORGE_AUDIO_CONTRACT_ABI_V1    },
        { BS_FORGE_SERVICE_TEMPER_V1,   "forge_temper (Hardware Profile & Fences)",
          (uint32_t)sizeof(bs_forge_temper_contract_v1_t),   BS_FORGE_TEMPER_CONTRACT_ABI_V1   },
        { BS_FORGE_SERVICE_CONFIG_V1,   "shopkeep (Universal Config Manager)",
          (uint32_t)sizeof(bs_forge_config_contract_v1_t),   BS_FORGE_CONFIG_CONTRACT_ABI_V1   },
        { BS_FORGE_SERVICE_WINDOW_V1,   "shopkeep (Window / Input / Overlay)",
          (uint32_t)sizeof(bs_forge_window_service_v1_t),    BS_FORGE_WINDOW_CONTRACT_ABI_V1   },
    };
    const uint32_t total = (uint32_t)(sizeof(kDoorways) / sizeof(kDoorways[0]));
    *out_count = total;
    if (!out || cap == 0u) return BS_APP_OK;
    uint32_t lim = (total < cap) ? total : cap;
    (void)bs_mem_copy(NULL, out, (size_t)cap * sizeof(*out), kDoorways, (size_t)lim * sizeof(*out));
    return BS_APP_OK;
}

/* ---- Developer Diagnostics Flags Persistence & Env Bridge ---- */

int bs_app_dev_load_flags(const char *conf_path, bs_app_dev_flags_t *out) {
    if (!out) return BS_APP_ERR_INVALID;
    (void)bs_mem_zero(NULL, out, sizeof(*out));
    if (!conf_path || !conf_path[0] || !bs_os_path_exists(conf_path)) return BS_APP_OK;

    size_t len = 0u;
    char *buf = (char *)bs_os_read_file_alloc(NULL, conf_path, 16384u, &len);
    if (!buf) return BS_APP_OK;

    size_t pos = 0u;
    while (pos < len) {
        size_t start = pos;
        while (pos < len && buf[pos] != '\n') pos++;
        size_t llen = pos - start;
        if (llen > 0u && buf[start] != '#') {
            const char *eq = NULL;
            for (size_t i = 0u; i < llen; i++) {
                if (buf[start + i] == '=') { eq = buf + start + i; break; }
            }
            if (eq) {
                size_t klen = (size_t)(eq - (buf + start));
                const char *val = eq + 1;
                uint32_t on = (val < buf + pos && *val == '1') ? 1u : 0u;
                if (klen == 14u && strncmp(buf + start, "BS_CORE_STRICT", 14u) == 0) {
                    out->core_strict = on;
                } else if (klen == 28u && strncmp(buf + start, "BS_CORE_STRICT_COMP_BARRIERS", 28u) == 0) {
                    out->strict_comp_barriers = on;
                } else if (klen == 15u && strncmp(buf + start, "MTL_DEBUG_LAYER", 15u) == 0) {
                    out->metal_validation = on;
                } else if (klen == 18u && strncmp(buf + start, "BLACKSMITH_CAPTURE", 18u) == 0) {
                    out->nibbler_capture = on;
                } else if (klen == 17u && strncmp(buf + start, "BLACKSMITH_TEMPER", 17u) == 0) {
                    const char *vs = val;
                    const char *ve = buf + pos;
                    while (vs < ve && (*vs == ' ' || *vs == '\t')) vs++;
                    while (ve > vs && (ve[-1] == ' ' || ve[-1] == '\t' || ve[-1] == '\r')) ve--;
                    size_t vlen = (size_t)(ve - vs);
                    if (vlen >= sizeof(out->temper_override)) vlen = sizeof(out->temper_override) - 1u;
                    if (vlen > 0u) {
                        (void)bs_mem_copy(NULL, out->temper_override, sizeof(out->temper_override), vs, vlen);
                    }
                    out->temper_override[vlen] = '\0';
                }
            }
        }
        if (pos < len && buf[pos] == '\n') pos++;
    }
    bs_mem_host_free(NULL, buf);
    return BS_APP_OK;
}

int bs_app_dev_save_flags(const char *conf_path, const bs_app_dev_flags_t *flags) {
    if (!conf_path || !conf_path[0] || !flags) return BS_APP_ERR_INVALID;
    char parent[512];
    if (dev_parent_dir(conf_path, parent, sizeof(parent)) == 0) {
        (void)bs_os_mkdir_p(parent);
    }
    char body[1024];
    int n = snprintf(body, sizeof(body),
                     "# Blacksmith Developer Diagnostics Flags\n"
                     "BS_CORE_STRICT=%u\n"
                     "BS_CORE_STRICT_COMP_BARRIERS=%u\n"
                     "MTL_DEBUG_LAYER=%u\n"
                     "BLACKSMITH_CAPTURE=%u\n"
                     "BLACKSMITH_TEMPER=%s\n",
                     flags->core_strict ? 1u : 0u,
                     flags->strict_comp_barriers ? 1u : 0u,
                     flags->metal_validation ? 1u : 0u,
                     flags->nibbler_capture ? 1u : 0u,
                     flags->temper_override);
    if (n <= 0 || (size_t)n >= sizeof(body)) return BS_APP_ERR_STAGE_FAILED;
    return (bs_os_write_file_atomic(conf_path, body, (size_t)n) == 0)
        ? BS_APP_OK : BS_APP_ERR_STAGE_FAILED;
}

void bs_app_dev_apply_live_env(const bs_app_dev_flags_t *flags) {
    if (!flags) return;
    if (flags->core_strict) (void)bs_os_setenv("BS_CORE_STRICT", "1", 1);
    else (void)bs_os_unsetenv("BS_CORE_STRICT");

    if (flags->strict_comp_barriers) (void)bs_os_setenv("BS_CORE_STRICT_COMP_BARRIERS", "1", 1);
    else (void)bs_os_unsetenv("BS_CORE_STRICT_COMP_BARRIERS");

    if (flags->temper_override[0]) (void)bs_os_setenv("BLACKSMITH_TEMPER", flags->temper_override, 1);
    else (void)bs_os_unsetenv("BLACKSMITH_TEMPER");
}

int bs_app_dev_format_env_prefix(const bs_app_dev_flags_t *flags, char *out, size_t cap) {
    if (!flags || !out || cap == 0u) return BS_APP_ERR_INVALID;
    out[0] = '\0';
    size_t w = 0u;
    const struct { uint32_t on; const char *kv; } kItems[] = {
        { flags->core_strict,          "BS_CORE_STRICT=1"               },
        { flags->strict_comp_barriers, "BS_CORE_STRICT_COMP_BARRIERS=1" },
        { flags->metal_validation,     "MTL_DEBUG_LAYER=1"              },
        { flags->nibbler_capture,      "BLACKSMITH_CAPTURE=1"           },
    };
    for (size_t i = 0u; i < sizeof(kItems) / sizeof(kItems[0]); i++) {
        if (!kItems[i].on) continue;
        int wr = snprintf(out + w, cap - w, "%s%s", (w > 0u) ? " " : "", kItems[i].kv);
        if (wr > 0 && (size_t)wr < cap - w) w += (size_t)wr;
    }
    if (flags->temper_override[0]) {
        int has_sp = (strchr(flags->temper_override, ' ') != NULL);
        int wr = snprintf(out + w, cap - w,
                          has_sp ? "%sBLACKSMITH_TEMPER=\"%s\"" : "%sBLACKSMITH_TEMPER=%s",
                          (w > 0u) ? " " : "", flags->temper_override);
        if (wr > 0 && (size_t)wr < cap - w) w += (size_t)wr;
    }
    return BS_APP_OK;
}
