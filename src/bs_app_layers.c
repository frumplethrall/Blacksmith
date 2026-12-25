/*
 * BlacksmithApp/src/bs_app_layers.c
 * Pure-C23 App Data Root layer manager for Casts, Shelves, and Wine + MIT FEX bridge.
 *
 * 100% bs_mem_ops host memory + Bellows OS primitives (`blacksmith.bsmith`),
 * zero raw libc memory/file bypasses, zero mutable globals, all functions <= 80L.
 */
#include "bs_app_layers.h"
#include "bs_app_config.h"
#include "bs_app_installer.h"

#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"
#include "bs_shopkeep_config.h"
#include "bs_shopkeep_policy.h"

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static void ly_copy(char *dst, size_t cap, const char *src) {
    if (!dst || cap == 0u) return;
    if (!src) { dst[0] = '\0'; return; }
    size_t n = strlen(src);
    if (n >= cap) n = cap - 1u;
    if (n > 0u) (void)bs_mem_copy(NULL, dst, cap, src, n);
    dst[n] = '\0';
}

static void ly_err(char *buf, size_t cap, const char *msg) {
    if (buf && cap > 0u) (void)snprintf(buf, cap, "%s", msg ? msg : "");
}

static int ly_safe_name(const char *name) {
    if (!name || !name[0]) return 0;
    if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) return 0;
    for (size_t i = 0u; name[i]; i++) {
        if (name[i] == '/' || name[i] == '\\') return 0;
    }
    return 1;
}

static int ly_is_dir(const char *p) {
    bs_os_stat_t st;
    return (p && p[0] && bs_os_stat(p, &st) == 0 && st.is_dir) ? 1 : 0;
}

static int ly_copy_dir_contents(const char *src_dir, const char *dst_dir) {
    if (!ly_is_dir(src_dir)) return 0;
    (void)bs_os_mkdir_p(dst_dir);
    char src_glob[600];
    if (snprintf(src_glob, sizeof(src_glob), "%s/.", src_dir) >= (int)sizeof(src_glob)) return -1;
    const char *cp_clone[5] = { "/bin/cp", "-cR", src_glob, dst_dir, NULL };
    if (bs_os_run_quiet(cp_clone) == 0) return 0;
    const char *cp_full[5] = { "/bin/cp", "-R", src_glob, dst_dir, NULL };
    return bs_os_run_quiet(cp_full);
}

int bs_app_layers_ensure_dirs(const char *app_data_dir) {
    if (!app_data_dir || !app_data_dir[0]) return BS_APP_ERR_INVALID;
    bs_config_paths_t cfg;
    if (bs_app_config_resolve(app_data_dir, &cfg) != BS_APP_OK) return BS_APP_ERR_INVALID;
    return (bs_shopkeep_config_ensure_dirs(&cfg) == BS_CONFIG_OK) ? BS_APP_OK : BS_APP_ERR_STAGE_FAILED;
}

typedef struct cast_scan_ctx {
    bs_app_cast_item_t *out;
    uint32_t            cap;
    uint32_t            count;
} cast_scan_ctx_t;

static int ly_cast_scan_cb(const char *name, const char *full_path, void *user_ctx) {
    cast_scan_ctx_t *ctx = (cast_scan_ctx_t *)user_ctx;
    if (!ctx || !name || ctx->count >= ctx->cap) return 0;
    bs_os_stat_t st;
    if (bs_os_stat(full_path, &st) != 0 || st.is_dir) return 0;
    bs_app_cast_item_t *it = &ctx->out[ctx->count++];
    (void)bs_mem_zero(NULL, it, sizeof(*it));
    ly_copy(it->filename, sizeof(it->filename), name);
    (void)bs_shopkeep_policy_normalize(name, it->stem, sizeof(it->stem));
    ly_copy(it->full_path, sizeof(it->full_path), full_path);
    it->byte_size = st.byte_size;
    return 0;
}

int bs_app_layers_scan_casts(const char *casts_dir,
                             bs_app_cast_item_t *out, uint32_t cap,
                             uint32_t *out_count) {
    if (!out_count) return BS_APP_ERR_INVALID;
    *out_count = 0u;
    if (!casts_dir || !casts_dir[0] || !out || cap == 0u || !ly_is_dir(casts_dir)) {
        return BS_APP_OK;
    }
    cast_scan_ctx_t ctx = { out, cap, 0u };
    (void)bs_os_dir_scan(casts_dir, ".bsmith", ly_cast_scan_cb, &ctx);
    *out_count = ctx.count;
    return BS_APP_OK;
}

int bs_app_layers_install_cast(const char *app_data_dir, const char *src_bsmith_path,
                               char *err_buf, size_t err_cap) {
    ly_err(err_buf, err_cap, "");
    if (!app_data_dir || !app_data_dir[0] || !src_bsmith_path || !src_bsmith_path[0]) {
        ly_err(err_buf, err_cap, "Invalid Cast path");
        return BS_APP_ERR_INVALID;
    }
    const char *slash = strrchr(src_bsmith_path, '/');
    const char *base  = slash ? (slash + 1) : src_bsmith_path;
    size_t blen = strlen(base);
    if (!ly_safe_name(base) || blen <= 7u || strcmp(base + blen - 7u, ".bsmith") != 0) {
        ly_err(err_buf, err_cap, "Cast file must end with .bsmith");
        return BS_APP_ERR_INVALID;
    }
    uint8_t hdr[4];
    size_t got = bs_os_read_prefix(src_bsmith_path, hdr, sizeof(hdr));
    if (got < 4u) {
        ly_err(err_buf, err_cap, "Unable to read Cast .bsmith file");
        return BS_APP_ERR_INVALID;
    }
    uint32_t magic = 0u;
    (void)bs_mem_copy(NULL, &magic, sizeof(magic), hdr, sizeof(magic));
    if (magic != 0xFEEDFACFu && magic != 0xCFFAEDFEu) {
        ly_err(err_buf, err_cap, "File is not a valid 64-bit Mach-O .bsmith library");
        return BS_APP_ERR_INVALID;
    }
    bs_config_paths_t cfg;
    if (bs_app_config_resolve(app_data_dir, &cfg) != BS_APP_OK ||
        bs_shopkeep_config_ensure_dirs(&cfg) != BS_CONFIG_OK) {
        ly_err(err_buf, err_cap, "Failed to create Blacksmith Casts folder");
        return BS_APP_ERR_STAGE_FAILED;
    }
    char dst[640];
    if (snprintf(dst, sizeof(dst), "%s/%s", cfg.dirs[BS_CONFIG_DIR_CASTS], base) >= (int)sizeof(dst)) {
        return BS_APP_ERR_INVALID;
    }
    if (bs_os_copy_file(src_bsmith_path, dst) != 0) {
        ly_err(err_buf, err_cap, "Failed to copy Cast into App Data Casts folder");
        return BS_APP_ERR_STAGE_FAILED;
    }
    const char *sign_argv[6] = { "/usr/bin/codesign", "--force", "--sign", "-", dst, NULL };
    (void)bs_os_run_quiet(sign_argv);
    return BS_APP_OK;
}

int bs_app_layers_remove_cast(const char *app_data_dir, const char *filename,
                              char *err_buf, size_t err_cap) {
    ly_err(err_buf, err_cap, "");
    if (!app_data_dir || !app_data_dir[0] || !ly_safe_name(filename)) {
        ly_err(err_buf, err_cap, "Invalid Cast filename");
        return BS_APP_ERR_INVALID;
    }
    bs_config_paths_t cfg;
    if (bs_app_config_resolve(app_data_dir, &cfg) != BS_APP_OK) return BS_APP_ERR_INVALID;
    char dst[640];
    if (snprintf(dst, sizeof(dst), "%s/%s", cfg.dirs[BS_CONFIG_DIR_CASTS], filename) >= (int)sizeof(dst)) {
        return BS_APP_ERR_INVALID;
    }
    if (!bs_os_path_exists(dst)) return BS_APP_OK;
    if (bs_os_unlink(dst) != 0) {
        ly_err(err_buf, err_cap, "Failed to remove Cast file");
        return BS_APP_ERR_STAGE_FAILED;
    }
    return BS_APP_OK;
}

static int ly_read_shelf_id(const char *conf_path, char *out_id, size_t cap) {
    out_id[0] = '\0';
    size_t len = 0u;
    char *buf = (char *)bs_os_read_file_alloc(NULL, conf_path, 32768u, &len);
    if (!buf) return 0;
    size_t pos = 0u;
    while (pos < len) {
        size_t s = pos;
        while (pos < len && buf[pos] != '\n') pos++;
        size_t l = pos - s;
        for (size_t i = 0u; i < l; i++) { if (buf[s + i] == '#') { l = i; break; } }
        static const char kEq = '=';
        const char *eq = (const char *)bs_mem_find(buf + s, (uint64_t)l, &kEq, 1u);
        if (eq) {
            const char *ks = buf + s, *ke = eq;
            while (ks < ke && (*ks == ' ' || *ks == '\t')) ks++;
            while (ke > ks && (ke[-1] == ' ' || ke[-1] == '\t')) ke--;
            if ((size_t)(ke - ks) == 2u && ks[0] == 'i' && ks[1] == 'd') {
                const char *vs = eq + 1, *ve = buf + s + l;
                while (vs < ve && (*vs == ' ' || *vs == '\t')) vs++;
                while (ve > vs && (ve[-1] == ' ' || ve[-1] == '\t' || ve[-1] == '\r')) ve--;
                size_t vn = (size_t)(ve - vs);
                if (vn >= cap) vn = cap - 1u;
                if (vn > 0u) (void)bs_mem_copy(NULL, out_id, cap, vs, vn);
                out_id[vn] = '\0';
                break;
            }
        }
        if (pos < len && buf[pos] == '\n') pos++;
    }
    bs_mem_host_free(NULL, buf);
    return ly_safe_name(out_id) ? 1 : 0;
}

int bs_app_layers_install_shelf(const char *app_data_dir, const char *src_shelf_path,
                                char *err_buf, size_t err_cap) {
    ly_err(err_buf, err_cap, "");
    if (!app_data_dir || !app_data_dir[0] || !src_shelf_path || !src_shelf_path[0]) {
        ly_err(err_buf, err_cap, "Invalid Shelf path");
        return BS_APP_ERR_INVALID;
    }
    char src_dir[512], conf_path[640];
    ly_copy(src_dir, sizeof(src_dir), src_shelf_path);
    size_t slen = strlen(src_dir);
    while (slen > 1u && src_dir[slen - 1u] == '/') src_dir[--slen] = '\0';

    if (!ly_is_dir(src_dir)) {
        const char *bn = strrchr(src_dir, '/');
        if (!bn || strcmp(bn + 1, "shelf.conf") != 0) {
            ly_err(err_buf, err_cap, "Drop a Shelf folder containing shelf.conf (or a shelf.conf file)");
            return BS_APP_ERR_INVALID;
        }
        src_dir[bn - src_dir] = '\0';
    }
    if (snprintf(conf_path, sizeof(conf_path), "%s/shelf.conf", src_dir) >= (int)sizeof(conf_path) ||
        !bs_os_path_exists(conf_path)) {
        ly_err(err_buf, err_cap, "Selected folder does not contain a valid shelf.conf");
        return BS_APP_ERR_INVALID;
    }
    char shelf_id[64];
    if (!ly_read_shelf_id(conf_path, shelf_id, sizeof(shelf_id))) {
        const char *bn = strrchr(src_dir, '/');
        ly_copy(shelf_id, sizeof(shelf_id), bn ? (bn + 1) : src_dir);
    }
    if (!ly_safe_name(shelf_id)) {
        ly_err(err_buf, err_cap, "Shelf id in shelf.conf is invalid");
        return BS_APP_ERR_INVALID;
    }
    bs_config_paths_t cfg;
    if (bs_app_config_resolve(app_data_dir, &cfg) != BS_APP_OK ||
        bs_shopkeep_config_ensure_dirs(&cfg) != BS_CONFIG_OK) return BS_APP_ERR_STAGE_FAILED;

    char dst_dir[640], stage_dir[700];
    if (snprintf(dst_dir, sizeof(dst_dir), "%s/%s", cfg.dirs[BS_CONFIG_DIR_SHELVES], shelf_id) >= (int)sizeof(dst_dir) ||
        snprintf(stage_dir, sizeof(stage_dir), "%s/.%s.tmp.%u",
                 cfg.dirs[BS_CONFIG_DIR_SHELVES], shelf_id, (unsigned)bs_os_pid()) >= (int)sizeof(stage_dir)) {
        return BS_APP_ERR_INVALID;
    }
    (void)bs_os_remove_tree(stage_dir);
    if (ly_copy_dir_contents(src_dir, stage_dir) != 0) {
        (void)bs_os_remove_tree(stage_dir);
        ly_err(err_buf, err_cap, "Failed to copy Shelf folder");
        return BS_APP_ERR_STAGE_FAILED;
    }
    (void)bs_os_remove_tree(dst_dir);
    if (bs_os_rename(stage_dir, dst_dir) != 0) {
        (void)bs_os_remove_tree(stage_dir);
        ly_err(err_buf, err_cap, "Failed to finalize Shelf installation");
        return BS_APP_ERR_STAGE_FAILED;
    }
    return BS_APP_OK;
}

int bs_app_layers_remove_shelf(const char *app_data_dir, const char *shelf_id,
                               char *err_buf, size_t err_cap) {
    ly_err(err_buf, err_cap, "");
    if (!app_data_dir || !app_data_dir[0] || !ly_safe_name(shelf_id)) {
        ly_err(err_buf, err_cap, "Invalid Shelf ID");
        return BS_APP_ERR_INVALID;
    }
    bs_config_paths_t cfg;
    if (bs_app_config_resolve(app_data_dir, &cfg) != BS_APP_OK) return BS_APP_ERR_INVALID;
    char dst[640];
    if (snprintf(dst, sizeof(dst), "%s/%s", cfg.dirs[BS_CONFIG_DIR_SHELVES], shelf_id) >= (int)sizeof(dst)) {
        return BS_APP_ERR_INVALID;
    }
    if (!bs_os_path_exists(dst)) return BS_APP_OK;
    if (bs_os_remove_tree(dst) != 0) {
        ly_err(err_buf, err_cap, "Failed to remove Shelf directory");
        return BS_APP_ERR_STAGE_FAILED;
    }
    return BS_APP_OK;
}

static int ly_find_llvm_mingw(const char *cache_dir, char *out_bin, size_t cap) {
    out_bin[0] = '\0';
    char env_bin[512], cached_bin[640];
    env_bin[0] = '\0';
    cached_bin[0] = '\0';
    const char *ev = bs_os_getenv("BLACKSMITH_LLVM_MINGW_DIR");
    if (ev && ev[0]) (void)snprintf(env_bin, sizeof(env_bin), "%s/bin", ev);
    if (cache_dir && cache_dir[0]) {
        (void)snprintf(cached_bin, sizeof(cached_bin), "%s/wine-build/llvm-mingw/bin", cache_dir);
    }
    const char *cands[6] = {
        ev ? ev : "", env_bin, cached_bin,
        "/opt/llvm-mingw/bin",
        "/opt/homebrew/opt/llvm-mingw/bin",
        "/usr/local/opt/llvm-mingw/bin",
    };
    for (size_t i = 0u; i < 6u; i++) {
        if (!cands[i][0]) continue;
        char probe[700];
        if (snprintf(probe, sizeof(probe), "%s/arm64ec-w64-mingw32-gcc", cands[i]) < (int)sizeof(probe) &&
            bs_os_path_executable(probe)) {
            ly_copy(out_bin, cap, cands[i]);
            return 1;
        }
    }
    return 0;
}

static int ly_has_xcode_clt(void) {
    /* /usr/bin/clang is an Apple shim on fresh macOS even without CLT installed;
     * verify active developer dir via xcode-select -p and real clang via xcrun. */
    const char *sel_argv[3] = { "/usr/bin/xcode-select", "-p", NULL };
    if (bs_os_run_quiet(sel_argv) != 0) return 0;
    const char *xc_argv[4] = { "/usr/bin/xcrun", "--find", "clang", NULL };
    return (bs_os_run_quiet(xc_argv) == 0) ? 1 : 0;
}

static void ly_append_csv(char *dst, size_t cap, const char *tok) {
    if (!dst || cap == 0u || !tok || !tok[0]) return;
    size_t len = strlen(dst), tlen = strlen(tok);
    size_t sep = (len > 0u) ? 2u : 0u;
    if (len + sep + tlen >= cap) return;
    if (sep) { (void)bs_mem_copy(NULL, dst + len, cap - len, ", ", 2u); len += 2u; }
    (void)bs_mem_copy(NULL, dst + len, cap - len, tok, tlen);
    dst[len + tlen] = '\0';
}

static int ly_bison_v3(const char *path) {
    if (!path || !path[0] || !bs_os_path_executable(path)) return 0;
    const char *argv[3] = { path, "--version", NULL };
    char buf[256];
    (void)bs_mem_zero(NULL, buf, sizeof(buf));
    size_t got = 0u;
    if (bs_os_run_capture(argv, 3000u, buf, sizeof(buf), &got) != 0 || got == 0u) return 0;
    const char *p = strstr(buf, "GNU Bison)");
    p = p ? (p + 10) : buf;
    while (*p && (*p < '0' || *p > '9')) p++;
    uint32_t maj = 0u;
    while (*p >= '0' && *p <= '9' && maj < 1000u) {
        maj = maj * 10u + (uint32_t)(*p - '0');
        p++;
    }
    return (maj >= 3u) ? 1 : 0;
}

static int ly_has_brew_lib(const char *prefix, const char *soname) {
    char p[512];
    return (snprintf(p, sizeof(p), "%s/lib/%s", prefix, soname) < (int)sizeof(p) &&
            bs_os_path_exists(p)) ? 1 : 0;
}

static void ly_probe_wine_deps(bs_app_wine_status_t *out) {
    static const struct { const char *brew; const char *prefix; } kBrews[2] = {
        { "/opt/homebrew/bin/brew", "/opt/homebrew" },
        { "/usr/local/bin/brew",    "/usr/local" },
    };
    const char *prefix = bs_os_path_exists("/opt/homebrew/lib") ? "/opt/homebrew" : "/usr/local";
    for (size_t i = 0u; i < 2u; i++) {
        if (bs_os_path_executable(kBrews[i].brew)) {
            out->brew_ready = 1;
            ly_copy(out->brew_bin, sizeof(out->brew_bin), kBrews[i].brew);
            prefix = kBrews[i].prefix;
            break;
        }
    }
    char p[512];
    if ((snprintf(p, sizeof(p), "%s/opt/bison/bin/bison", prefix) < (int)sizeof(p) && ly_bison_v3(p)) ||
        (snprintf(p, sizeof(p), "%s/bin/bison", prefix) < (int)sizeof(p) && ly_bison_v3(p))) {
        out->bison_ready = 1;
    } else {
        ly_append_csv(out->missing_wine_deps, sizeof(out->missing_wine_deps), "bison");
    }
    if ((snprintf(p, sizeof(p), "%s/bin/pkg-config", prefix) < (int)sizeof(p) && bs_os_path_executable(p)) ||
        (snprintf(p, sizeof(p), "%s/bin/pkgconf", prefix) < (int)sizeof(p) && bs_os_path_executable(p))) {
        out->pkgconf_ready = 1;
    } else {
        ly_append_csv(out->missing_wine_deps, sizeof(out->missing_wine_deps), "pkgconf");
    }
    int has_ft  = ly_has_brew_lib(prefix, "libfreetype.6.dylib");
    int has_tls = ly_has_brew_lib(prefix, "libgnutls.30.dylib");
    int has_sdl = ly_has_brew_lib(prefix, "libSDL2-2.0.0.dylib");
    if (!has_ft)  ly_append_csv(out->missing_wine_deps, sizeof(out->missing_wine_deps), "freetype");
    if (!has_tls) ly_append_csv(out->missing_wine_deps, sizeof(out->missing_wine_deps), "gnutls");
    if (!has_sdl) ly_append_csv(out->missing_wine_deps, sizeof(out->missing_wine_deps), "sdl2");
    out->wine_libs_ready  = (has_ft && has_tls && has_sdl) ? 1 : 0;
    out->media_libs_ready = (ly_has_brew_lib(prefix, "libgstreamer-1.0.0.dylib") &&
                             ly_has_brew_lib(prefix, "libavcodec.dylib") &&
                             ly_has_brew_lib(prefix, "libusb-1.0.0.dylib")) ? 1 : 0;
}

int bs_app_layers_probe_wine(const char *app_data_dir, const char *self_app_path,
                             bs_app_wine_status_t *out) {
    if (!out) return BS_APP_ERR_INVALID;
    (void)bs_mem_zero(NULL, out, sizeof(*out));
    if (!app_data_dir || !app_data_dir[0]) return BS_APP_ERR_INVALID;

    bs_config_paths_t cfg;
    if (bs_app_config_resolve(app_data_dir, &cfg) != BS_APP_OK) return BS_APP_ERR_INVALID;
    (void)snprintf(out->wine_app_path, sizeof(out->wine_app_path),
                   "%s/BlacksmithWINE.app", cfg.dirs[BS_CONFIG_DIR_WINE]);
    char loader[768], ing[768], bsm[768], drv[768], lsc[768], shf[768];
    if (snprintf(loader, sizeof(loader),
                 "%s/Contents/SharedSupport/CrossOver/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine",
                 out->wine_app_path) < (int)sizeof(loader)) {
        out->wine_installed = bs_os_path_executable(loader) ? 1 : 0;
    }
    if (snprintf(ing, sizeof(ing),
                 "%s/Contents/SharedSupport/CrossOver/lib/wine/aarch64-unix/bs_forge_ingress.so",
                 out->wine_app_path) < (int)sizeof(ing) &&
        snprintf(bsm, sizeof(bsm),
                 "%s/Contents/SharedSupport/CrossOver/lib/wine/aarch64-unix/blacksmith.bsmith",
                 out->wine_app_path) < (int)sizeof(bsm) &&
        snprintf(drv, sizeof(drv),
                 "%s/Contents/SharedSupport/CrossOver/lib/wine/aarch64-unix/wineblacksmith.so",
                 out->wine_app_path) < (int)sizeof(drv) &&
        snprintf(shf, sizeof(shf), "%s/shelf_wine1123/shelf.conf", cfg.dirs[BS_CONFIG_DIR_SHELVES]) < (int)sizeof(shf)) {
        out->bridge_synced = (out->wine_installed && bs_os_path_exists(ing) &&
                              bs_os_path_exists(bsm) && bs_os_path_exists(drv) &&
                              bs_os_path_exists(shf)) ? 1 : 0;
    }
    if (snprintf(lsc, sizeof(lsc),
                 "%s/Contents/SharedSupport/CrossOver/lib/wine/aarch64-unix/lsteamclient.so",
                 out->wine_app_path) < (int)sizeof(lsc)) {
        out->lsteamclient_ready = (out->wine_installed && bs_os_path_exists(lsc)) ? 1 : 0;
    }
    if (self_app_path && self_app_path[0]) {
        char f1[768], f2[768];
        (void)snprintf(out->setup_script_path, sizeof(out->setup_script_path),
                       "%s/Contents/Resources/wine-setup/bs_setup_wine.py", self_app_path);
        (void)snprintf(f1, sizeof(f1),
                       "%s/Contents/Resources/wine-setup/fex/libwow64fex.dll", self_app_path);
        (void)snprintf(f2, sizeof(f2),
                       "%s/Contents/Resources/wine-setup/fex/libarm64ecfex.dll", self_app_path);
        out->patches_staged_in_app = bs_os_path_exists(out->setup_script_path) ? 1 : 0;
        out->fex_staged_in_app     = (bs_os_path_exists(f1) && bs_os_path_exists(f2)) ? 1 : 0;
    }
    out->clang_ready      = ly_has_xcode_clt();
    out->llvm_mingw_ready = ly_find_llvm_mingw(cfg.dirs[BS_CONFIG_DIR_CACHE], out->llvm_mingw_bin, sizeof(out->llvm_mingw_bin));
    ly_probe_wine_deps(out);
    return BS_APP_OK;
}

static int ly_runtime_dir_valid(const char *rt_dir) {
    if (!rt_dir || !rt_dir[0]) return 0;
    char p_so[768], p_bs[768], p_cli[768], p_run[768];
    if (snprintf(p_so, sizeof(p_so), "%s/bin/bs_forge_ingress.so", rt_dir) >= (int)sizeof(p_so) ||
        snprintf(p_bs, sizeof(p_bs), "%s/bin/blacksmith.bsmith", rt_dir) >= (int)sizeof(p_bs) ||
        snprintf(p_cli, sizeof(p_cli), "%s/bin/bs_shopkeep_runner", rt_dir) >= (int)sizeof(p_cli) ||
        snprintf(p_run, sizeof(p_run), "%s/steam-tool/run", rt_dir) >= (int)sizeof(p_run)) {
        return 0;
    }
    return bs_os_path_exists(p_so) && bs_os_path_exists(p_bs) &&
           bs_os_path_exists(p_cli) && bs_os_path_exists(p_run);
}

int bs_app_layers_resolve_runtime_dir(const char *app_data_dir, const char *self_app_path,
                                      char *out_dir, size_t out_cap) {
    if (out_dir && out_cap > 0u) out_dir[0] = '\0';
    char cand[768];
    bs_config_paths_t cfg;
    if (app_data_dir && app_data_dir[0] != '\0' &&
        bs_app_config_resolve(app_data_dir, &cfg) == BS_APP_OK &&
        ly_runtime_dir_valid(cfg.dirs[BS_CONFIG_DIR_FORGE])) {
        if (out_dir && out_cap > 0u) (void)snprintf(out_dir, out_cap, "%s", cfg.dirs[BS_CONFIG_DIR_FORGE]);
        return BS_APP_OK;
    }
    if (self_app_path && self_app_path[0] != '\0' &&
        snprintf(cand, sizeof(cand), "%s/Contents/Resources/runtime", self_app_path) < (int)sizeof(cand) &&
        ly_runtime_dir_valid(cand)) {
        if (out_dir && out_cap > 0u) (void)snprintf(out_dir, out_cap, "%s", cand);
        return BS_APP_OK;
    }
    return BS_APP_ERR_RUNTIME_MISSING;
}

static int ly_copy_if_exists(const char *src, const char *dst) {
    if (!bs_os_path_exists(src)) return 0;
    return bs_os_copy_file(src, dst);
}

int bs_app_layers_apply_wine_bridge(const char *app_data_dir, const char *self_app_path,
                                    char *err_buf, size_t err_cap) {
    ly_err(err_buf, err_cap, "");
    if (!app_data_dir || !app_data_dir[0] || !self_app_path || !self_app_path[0]) {
        ly_err(err_buf, err_cap, "Invalid Wine bridge arguments");
        return BS_APP_ERR_INVALID;
    }
    char rt_root[640];
    if (bs_app_layers_resolve_runtime_dir(app_data_dir, self_app_path,
                                          rt_root, sizeof(rt_root)) != BS_APP_OK) {
        (void)snprintf(rt_root, sizeof(rt_root), "%s/Contents/Resources/runtime", self_app_path);
    }
    bs_config_paths_t cfg;
    if (bs_app_config_resolve(app_data_dir, &cfg) != BS_APP_OK) return BS_APP_ERR_INVALID;
    char cx[640], ux[700], a64[700], i386[700], rt[700], fex[640];
    if (snprintf(cx, sizeof(cx), "%s/BlacksmithWINE.app/Contents/SharedSupport/CrossOver",
                 cfg.dirs[BS_CONFIG_DIR_WINE]) >= (int)sizeof(cx) ||
        snprintf(ux, sizeof(ux), "%s/lib/wine/aarch64-unix", cx) >= (int)sizeof(ux) ||
        snprintf(a64, sizeof(a64), "%s/lib/wine/aarch64-windows", cx) >= (int)sizeof(a64) ||
        snprintf(i386, sizeof(i386), "%s/lib/wine/i386-windows", cx) >= (int)sizeof(i386) ||
        snprintf(rt, sizeof(rt), "%s/bin", rt_root) >= (int)sizeof(rt) ||
        snprintf(fex, sizeof(fex), "%s/Contents/Resources/wine-setup/fex", self_app_path) >= (int)sizeof(fex)) {
        return BS_APP_ERR_INVALID;
    }
    if (!ly_is_dir(cx)) {
        ly_err(err_buf, err_cap, "BlacksmithWINE.app is not installed in App Data Runners/");
        return BS_APP_ERR_RUNTIME_MISSING;
    }
    (void)bs_os_mkdir_p(ux);
    (void)bs_os_mkdir_p(a64);
    (void)bs_os_mkdir_p(i386);

    static const char *const kMap[5][2] = {
        { "bs_forge_ingress.so",              "bs_forge_ingress.so"  },
        { "blacksmith.bsmith",                "blacksmith.bsmith"    },
        { "drv/aarch64-unix/wineblacksmith.so", "wineblacksmith.so"  },
        { "drv/aarch64-windows/wineblacksmith.drv", "wineblacksmith.drv" },
        { "drv/i386-windows/wineblacksmith.drv",    "wineblacksmith.drv" },
    };
    const char *dst_dirs[5] = { ux, ux, ux, a64, i386 };
    for (size_t i = 0u; i < 5u; i++) {
        char s[768], d[768];
        if (snprintf(d, sizeof(d), "%s/%s", dst_dirs[i], kMap[i][1]) >= (int)sizeof(d)) continue;
        int has_rt = (snprintf(s, sizeof(s), "%s/%s", rt, kMap[i][0]) < (int)sizeof(s) && bs_os_path_exists(s));
        if (!has_rt && i >= 2u) {
            has_rt = (snprintf(s, sizeof(s), "%s/%s", cfg.dirs[BS_CONFIG_DIR_WINE], kMap[i][0]) < (int)sizeof(s) &&
                      bs_os_path_exists(s));
        }
        if (has_rt && bs_os_copy_file(s, d) != 0) {
            ly_err(err_buf, err_cap, "Failed to copy Blacksmith Wine bridge binary");
            return BS_APP_ERR_STAGE_FAILED;
        }
    }
    char pe64[700], pe32[700];
    if (snprintf(pe64, sizeof(pe64), "%s/arm64ec", rt) < (int)sizeof(pe64)) (void)ly_copy_dir_contents(pe64, a64);
    if (snprintf(pe32, sizeof(pe32), "%s/i386", rt) < (int)sizeof(pe32))    (void)ly_copy_dir_contents(pe32, i386);

    static const char *const kFex[6][2] = {
        { "libwow64fex.so",    "libwow64fex.so"    },
        { "libarm64ecfex.so",  "libarm64ecfex.so"  },
        { "libwow64fex.dll",   "libwow64fex.dll"   },
        { "libarm64ecfex.dll", "libarm64ecfex.dll" },
        { "libwow64fex.dll",   "xtajit.dll"        },
        { "libarm64ecfex.dll", "xtajit64.dll"      },
    };
    const char *fex_dsts[6] = { ux, ux, a64, a64, a64, a64 };
    for (size_t i = 0u; i < 6u; i++) {
        char s[768], d[768];
        if (snprintf(s, sizeof(s), "%s/%s", fex, kFex[i][0]) < (int)sizeof(s) &&
            snprintf(d, sizeof(d), "%s/%s", fex_dsts[i], kFex[i][1]) < (int)sizeof(d)) {
            (void)ly_copy_if_exists(s, d);
        }
    }
    static const char *const kSign[3] = { "bs_forge_ingress.so", "blacksmith.bsmith", "wineblacksmith.so" };
    for (size_t i = 0u; i < 3u; i++) {
        char d[768];
        if (snprintf(d, sizeof(d), "%s/%s", ux, kSign[i]) < (int)sizeof(d) && bs_os_path_exists(d)) {
            const char *cs[6] = { "/usr/bin/codesign", "--force", "--sign", "-", d, NULL };
            (void)bs_os_run_quiet(cs);
        }
    }

    char shf_dir[640], shf_conf[700], body[1024];
    if (snprintf(shf_dir, sizeof(shf_dir), "%s/shelf_wine1123", cfg.dirs[BS_CONFIG_DIR_SHELVES]) >= (int)sizeof(shf_dir) ||
        snprintf(shf_conf, sizeof(shf_conf), "%s/shelf.conf", shf_dir) >= (int)sizeof(shf_conf) ||
        bs_os_mkdir_p(shf_dir) != 0) {
        return BS_APP_ERR_STAGE_FAILED;
    }
    int bn = snprintf(body, sizeof(body),
                      "# Blacksmith Managed Runner Shelf: Wine 11.23 + MIT FEX-Emu 2611.1\n"
                      "id = shelf_wine1123\n"
                      "title = Wine 11.23 + FEX-Emu 2611.1 (BlacksmithWINE)\n"
                      "family = wine\n"
                      "version = 11.23\n"
                      "kind = runner\n"
                      "default = 1\n"
                      "abi = x86,x64,guest_window\n"
                      "forbids_abi = arm64_x18,arm64ec_x18\n"
                      "root = %s\n"
                      "loader = lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine\n"
                      "wineserver = bin/wineserver\n", cx);
    if (bn <= 0 || (size_t)bn >= sizeof(body) ||
        bs_os_write_file_atomic(shf_conf, body, (size_t)bn) != 0) {
        ly_err(err_buf, err_cap, "Failed to write shelf_wine1123/shelf.conf");
        return BS_APP_ERR_STAGE_FAILED;
    }
    return BS_APP_OK;
}

int bs_app_layers_import_wine_app(const char *app_data_dir, const char *self_app_path,
                                  const char *src_wine_app,
                                  char *err_buf, size_t err_cap) {
    ly_err(err_buf, err_cap, "");
    if (!app_data_dir || !app_data_dir[0] || !src_wine_app || !src_wine_app[0]) {
        ly_err(err_buf, err_cap, "Invalid BlacksmithWINE.app path");
        return BS_APP_ERR_INVALID;
    }
    char probe_ldr[768];
    if (snprintf(probe_ldr, sizeof(probe_ldr),
                 "%s/Contents/SharedSupport/CrossOver/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine",
                 src_wine_app) >= (int)sizeof(probe_ldr) ||
        !bs_os_path_executable(probe_ldr)) {
        ly_err(err_buf, err_cap, "Selected bundle is not a valid BlacksmithWINE.app runner");
        return BS_APP_ERR_INVALID;
    }
    bs_config_paths_t cfg;
    if (bs_app_config_resolve(app_data_dir, &cfg) != BS_APP_OK ||
        bs_shopkeep_config_ensure_dirs(&cfg) != BS_CONFIG_OK) return BS_APP_ERR_STAGE_FAILED;

    char dst_app[640], stage_app[700];
    if (snprintf(dst_app, sizeof(dst_app), "%s/BlacksmithWINE.app", cfg.dirs[BS_CONFIG_DIR_WINE]) >= (int)sizeof(dst_app) ||
        snprintf(stage_app, sizeof(stage_app), "%s/.BlacksmithWINE.app.tmp.%u",
                 cfg.dirs[BS_CONFIG_DIR_WINE], (unsigned)bs_os_pid()) >= (int)sizeof(stage_app)) {
        return BS_APP_ERR_INVALID;
    }
    char r_src[1024], r_dst[1024];
    int same = (bs_os_realpath(src_wine_app, r_src, sizeof(r_src)) == 0 &&
                bs_os_realpath(dst_app, r_dst, sizeof(r_dst)) == 0 &&
                strcmp(r_src, r_dst) == 0);
    if (!same) {
        (void)bs_os_remove_tree(stage_app);
        const char *cp_clone[5] = { "/bin/cp", "-cR", src_wine_app, stage_app, NULL };
        if (bs_os_run_quiet(cp_clone) != 0) {
            (void)bs_os_remove_tree(stage_app);
            const char *cp_full[5] = { "/bin/cp", "-R", src_wine_app, stage_app, NULL };
            if (bs_os_run_quiet(cp_full) != 0) {
                (void)bs_os_remove_tree(stage_app);
                ly_err(err_buf, err_cap, "Failed to copy BlacksmithWINE.app into App Data Runners/");
                return BS_APP_ERR_STAGE_FAILED;
            }
        }
        (void)bs_os_remove_tree(dst_app);
        if (bs_os_rename(stage_app, dst_app) != 0) {
            (void)bs_os_remove_tree(stage_app);
            ly_err(err_buf, err_cap, "Failed to move BlacksmithWINE.app into place");
            return BS_APP_ERR_STAGE_FAILED;
        }
    }
    if (self_app_path && self_app_path[0]) {
        return bs_app_layers_apply_wine_bridge(app_data_dir, self_app_path, err_buf, err_cap);
    }
    return BS_APP_OK;
}

static int ly_rewrite_shelf_default_flag(const char *conf_path, int make_default, int *out_is_runner) {
    *out_is_runner = 0;
    size_t len = 0u;
    char *src = (char *)bs_os_read_file_alloc(NULL, conf_path, 32768u, &len);
    if (!src) return -1;
    char *dst = (char *)bs_mem_host_alloc(NULL, len + 64u, 8u);
    if (!dst) { bs_mem_host_free(NULL, src); return -1; }

    size_t pos = 0u, w = 0u;
    int is_runner = 0, saw_def = 0;
    while (pos < len) {
        size_t s = pos;
        while (pos < len && src[pos] != '\n') pos++;
        size_t llen = pos - s;
        int nl = (pos < len && src[pos] == '\n') ? 1 : 0;
        if (nl) pos++;

        size_t eff = llen;
        for (size_t i = 0u; i < eff; i++) { if (src[s + i] == '#') { eff = i; break; } }
        static const char kEq = '=';
        const char *eq = (const char *)bs_mem_find(src + s, (uint64_t)eff, &kEq, 1u);
        int replaced = 0;
        if (eq) {
            const char *ks = src + s, *ke = eq;
            while (ks < ke && (*ks == ' ' || *ks == '\t')) ks++;
            while (ke > ks && (ke[-1] == ' ' || ke[-1] == '\t')) ke--;
            size_t klen = (size_t)(ke - ks);
            const char *vs = eq + 1, *ve = src + s + eff;
            while (vs < ve && (*vs == ' ' || *vs == '\t')) vs++;
            while (ve > vs && (ve[-1] == ' ' || ve[-1] == '\t' || ve[-1] == '\r')) ve--;
            if (klen == 4u && strncmp(ks, "kind", 4u) == 0 &&
                (size_t)(ve - vs) == 6u && strncmp(vs, "runner", 6u) == 0) {
                is_runner = 1;
            } else if (klen == 7u && strncmp(ks, "default", 7u) == 0) {
                int wr = snprintf(dst + w, len + 64u - w, "default = %d%s", make_default ? 1 : 0, nl ? "\n" : "");
                if (wr > 0) w += (size_t)wr;
                saw_def = 1;
                replaced = 1;
            }
        }
        if (!replaced) {
            size_t cn = llen + (nl ? 1u : 0u);
            if (w + cn < len + 64u) {
                (void)bs_mem_copy(NULL, dst + w, len + 64u - w, src + s, cn);
                w += cn;
            }
        }
    }
    *out_is_runner = is_runner;
    int rc = 0;
    if (is_runner) {
        if (!saw_def) {
            if (w > 0u && dst[w - 1u] != '\n' && w + 1u < len + 64u) dst[w++] = '\n';
            int wr = snprintf(dst + w, len + 64u - w, "default = %d\n", make_default ? 1 : 0);
            if (wr > 0) w += (size_t)wr;
        }
        rc = bs_os_write_file_atomic(conf_path, dst, w);
    }
    bs_mem_host_free(NULL, dst);
    bs_mem_host_free(NULL, src);
    return rc;
}

typedef struct runner_def_ctx {
    const char *target_id;
    int         found_target;
    int         err;
} runner_def_ctx_t;

static int ly_set_runner_def_cb(const char *name, const char *full_path, void *user_ctx) {
    runner_def_ctx_t *ctx = (runner_def_ctx_t *)user_ctx;
    if (!ctx || !name || name[0] == '.' || !ly_is_dir(full_path)) return 0;
    char conf[640], sid[64];
    if (snprintf(conf, sizeof(conf), "%s/shelf.conf", full_path) >= (int)sizeof(conf) ||
        !bs_os_path_exists(conf)) {
        return 0;
    }
    if (!ly_read_shelf_id(conf, sid, sizeof(sid))) ly_copy(sid, sizeof(sid), name);
    int match = (strcmp(sid, ctx->target_id) == 0 || strcmp(name, ctx->target_id) == 0);
    int is_runner = 0;
    if (ly_rewrite_shelf_default_flag(conf, match ? 1 : 0, &is_runner) != 0) {
        ctx->err = 1;
    } else if (match && is_runner) {
        ctx->found_target = 1;
    }
    return 0;
}

int bs_app_layers_set_default_runner_shelf(const char *app_data_dir, const char *shelf_id,
                                           char *err_buf, size_t err_cap) {
    ly_err(err_buf, err_cap, "");
    if (!app_data_dir || !app_data_dir[0] || !ly_safe_name(shelf_id)) {
        ly_err(err_buf, err_cap, "Invalid runner Shelf ID");
        return BS_APP_ERR_INVALID;
    }
    bs_config_paths_t cfg;
    if (bs_app_config_resolve(app_data_dir, &cfg) != BS_APP_OK ||
        !ly_is_dir(cfg.dirs[BS_CONFIG_DIR_SHELVES])) {
        ly_err(err_buf, err_cap, "Shelves directory does not exist");
        return BS_APP_ERR_RUNTIME_MISSING;
    }
    runner_def_ctx_t ctx = { shelf_id, 0, 0 };
    (void)bs_os_dir_scan_all(cfg.dirs[BS_CONFIG_DIR_SHELVES], ly_set_runner_def_cb, &ctx);
    if (ctx.err) {
        ly_err(err_buf, err_cap, "Failed to update runner shelf.conf");
        return BS_APP_ERR_STAGE_FAILED;
    }
    if (!ctx.found_target) {
        ly_err(err_buf, err_cap, "Matching runner Shelf not found");
        return BS_APP_ERR_INVALID;
    }
    return BS_APP_OK;
}

int bs_app_layers_ensure_native_runner_shelf(const char *app_data_dir,
                                             char *err_buf, size_t err_cap) {
    ly_err(err_buf, err_cap, "");
    if (!app_data_dir || !app_data_dir[0]) {
        ly_err(err_buf, err_cap, "Invalid App Data directory");
        return BS_APP_ERR_INVALID;
    }
    bs_config_paths_t cfg;
    if (bs_app_config_resolve(app_data_dir, &cfg) != BS_APP_OK ||
        bs_shopkeep_config_ensure_dirs(&cfg) != BS_CONFIG_OK) {
        ly_err(err_buf, err_cap, "Failed to prepare Shelves directory");
        return BS_APP_ERR_STAGE_FAILED;
    }
    char dir_p[640], conf_p[700];
    if (snprintf(dir_p, sizeof(dir_p), "%s/shelf_native_darwin",
                 cfg.dirs[BS_CONFIG_DIR_SHELVES]) >= (int)sizeof(dir_p) ||
        snprintf(conf_p, sizeof(conf_p), "%s/shelf.conf", dir_p) >= (int)sizeof(conf_p)) {
        return BS_APP_ERR_INVALID;
    }
    if (bs_os_mkdir_p(dir_p) != 0) {
        ly_err(err_buf, err_cap, "Failed to create shelf_native_darwin folder");
        return BS_APP_ERR_STAGE_FAILED;
    }
    static const char kNativeShelfConf[] =
        "# Blacksmith Native macOS Runner Shelf (Apple Silicon)\n"
        "id = shelf_native_darwin\n"
        "title = Native macOS (Apple Silicon)\n"
        "family = native\n"
        "version = 1.0\n"
        "kind = runner\n"
        "default = 0\n"
        "abi = darwin_arm64\n"
        "forbids_abi = x86,x64,guest_window,arm64_x18,arm64ec_x18\n";
    if (bs_os_write_file_atomic(conf_p, kNativeShelfConf, sizeof(kNativeShelfConf) - 1u) != 0) {
        ly_err(err_buf, err_cap, "Failed to write native runner shelf.conf");
        return BS_APP_ERR_STAGE_FAILED;
    }
    return BS_APP_OK;
}

static void ly_parent_dir(const char *path, char *out, size_t cap) {
    if (!out || cap == 0u) return;
    out[0] = '\0';
    if (!path || !path[0]) return;
    const char *sl = strrchr(path, '/');
    if (!sl) return;
    size_t n = (sl == path) ? 1u : (size_t)(sl - path);
    if (n >= cap) n = cap - 1u;
    (void)bs_mem_copy(NULL, out, cap, path, n);
    out[n] = '\0';
}

static char **ly_build_launch_env(const bs_app_launch_req_t *req, const bs_config_paths_t *cfg,
                                  const char *exe_dir) {
    if (req->is_native_darwin) return NULL;
    char pfx_dir[640], kv_data[700], kv_inst[640];
    if (snprintf(pfx_dir, sizeof(pfx_dir), "%s/launch-prefixes/%s",
                 cfg->dirs[BS_CONFIG_DIR_CACHE], req->runner_id) >= (int)sizeof(pfx_dir)) {
        return NULL;
    }
    (void)bs_os_mkdir_p(pfx_dir);
    if (snprintf(kv_data, sizeof(kv_data), "STEAM_COMPAT_DATA_PATH=%s", pfx_dir) >= (int)sizeof(kv_data) ||
        snprintf(kv_inst, sizeof(kv_inst), "STEAM_COMPAT_INSTALL_PATH=%s", exe_dir) >= (int)sizeof(kv_inst)) {
        return NULL;
    }
    const char *ov[2] = { kv_data, kv_inst };
    return bs_os_env_build_merged(ov, 2u);
}

int bs_app_layers_launch_executable(const bs_app_launch_req_t *req,
                                    int *out_exit_code,
                                    char *err_buf, size_t err_cap) {
    ly_err(err_buf, err_cap, "");
    if (out_exit_code) *out_exit_code = -1;
    if (!req || !req->app_data_dir || !req->app_data_dir[0] || !ly_safe_name(req->runner_id) ||
        !req->executable_path || !req->executable_path[0] || !bs_os_path_exists(req->executable_path)) {
        ly_err(err_buf, err_cap, "Select a valid Runner Shelf and existing executable");
        return BS_APP_ERR_INVALID;
    }
    bs_config_paths_t cfg;
    if (bs_app_config_resolve(req->app_data_dir, &cfg) != BS_APP_OK) return BS_APP_ERR_INVALID;

    char rt_dir[512], bin_dir[560], runner_bin[600], exe_dir[512];
    if (bs_app_layers_resolve_runtime_dir(req->app_data_dir, req->self_app_path, rt_dir, sizeof(rt_dir)) != BS_APP_OK ||
        snprintf(bin_dir, sizeof(bin_dir), "%s/bin", rt_dir) >= (int)sizeof(bin_dir) ||
        snprintf(runner_bin, sizeof(runner_bin), "%s/bs_shopkeep_runner", bin_dir) >= (int)sizeof(runner_bin) ||
        !bs_os_path_executable(runner_bin)) {
        ly_err(err_buf, err_cap, "Blacksmith Runtime launcher (bs_shopkeep_runner) not installed");
        return BS_APP_ERR_RUNTIME_MISSING;
    }
    ly_parent_dir(req->executable_path, exe_dir, sizeof(exe_dir));

    uint32_t extra = (req->args && req->arg_count > 0u) ? ((req->arg_count > 64u) ? 64u : req->arg_count) : 0u;
    const char *argv[80];
    uint32_t ac = 0u;
    argv[ac++] = runner_bin;
    if (!req->is_native_darwin) argv[ac++] = "--direct-wine";
    argv[ac++] = "--no-app-bundle";
    argv[ac++] = "--no-ui-prompt";
    argv[ac++] = "--strict-app-root";
    argv[ac++] = "--build-dir";    argv[ac++] = bin_dir;
    argv[ac++] = "--app-data-dir"; argv[ac++] = req->app_data_dir;
    argv[ac++] = "--runner";       argv[ac++] = req->runner_id;
    argv[ac++] = "waitforexitandrun";
    argv[ac++] = req->executable_path;
    for (uint32_t i = 0u; i < extra; i++) {
        if (req->args[i] && req->args[i][0]) argv[ac++] = req->args[i];
    }
    argv[ac] = NULL;

    char **envp = ly_build_launch_env(req, &cfg, exe_dir);
    bs_os_proc_desc_t desc;
    (void)bs_mem_zero(NULL, &desc, sizeof(desc));
    desc.argv     = argv;
    desc.envp     = (const char *const *)envp;
    desc.cwd      = (req->working_dir && req->working_dir[0]) ? req->working_dir : (exe_dir[0] ? exe_dir : NULL);
    desc.log_path = (req->log_path && req->log_path[0]) ? req->log_path : NULL;
    desc.flags    = BS_OS_PROC_NEW_PGROUP;

    bs_os_proc_t *proc = bs_os_proc_spawn(&desc);
    if (envp) bs_os_env_free(envp);
    if (!proc) {
        ly_err(err_buf, err_cap, "Failed to spawn bs_shopkeep_runner");
        return BS_APP_ERR_STAGE_FAILED;
    }
    int ec = 0, sig = 0;
    bs_os_proc_wait_rc_t wr = bs_os_proc_wait(proc, 0u, &ec, &sig);
    bs_os_proc_destroy(proc);
    if (wr != BS_OS_PROC_EXITED) {
        ly_err(err_buf, err_cap, "Runner wait interrupted");
        return BS_APP_ERR_STAGE_FAILED;
    }
    if (out_exit_code) *out_exit_code = ec;
    return BS_APP_OK;
}
