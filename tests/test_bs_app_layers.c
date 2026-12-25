/*
 * BlacksmithApp/tests/test_bs_app_layers.c
 * Real-boundary sandbox contract test for bs_app_layers (empty-by-default App Data
 * Root, Cast install/scan/remove, Shelf install/scan/remove, and Wine + MIT FEX
 * import/bridge/shelf_wine1123 generation).
 */
#include "bs_app_installer.h"
#include "bs_app_layers.h"
#include "bs_app_runtime.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int g_fails = 0;

#define CHECK(cond, ...)                                                       \
    do {                                                                       \
        if (cond) {                                                            \
            printf("[PASS] ");                                                 \
            printf(__VA_ARGS__);                                               \
            printf("\n");                                                      \
        } else {                                                               \
            fprintf(stderr, "[FAIL] ");                                        \
            fprintf(stderr, __VA_ARGS__);                                      \
            fprintf(stderr, "\n");                                             \
            g_fails++;                                                         \
        }                                                                      \
    } while (0)

static int write_bytes(const char *path, const void *buf, size_t len) {
    return bs_os_write_file_atomic(path, buf, len);
}

static int write_str(const char *path, const char *txt) {
    return write_bytes(path, txt, strlen(txt));
}

static int file_contains(const char *path, const char *needle) {
    size_t len = 0u;
    char *buf = (char *)bs_os_read_file_alloc(NULL, path, 65536u, &len);
    if (!buf) return 0;
    int hit = (strstr(buf, needle) != NULL);
    bs_mem_host_free(NULL, buf);
    return hit;
}

static void populate_mock_self_app(const char *self_app) {
    char p[768];
    const char *dirs[] = {
        "Contents/Resources/runtime/bin/arm64ec",
        "Contents/Resources/runtime/bin/i386",
        "Contents/Resources/wine-setup/fex",
    };
    for (size_t i = 0u; i < sizeof(dirs) / sizeof(dirs[0]); i++) {
        snprintf(p, sizeof(p), "%s/%s", self_app, dirs[i]);
        (void)bs_os_mkdir_p(p);
    }
    const char *files[] = {
        "Contents/Resources/runtime/bin/bs_forge_ingress.so",
        "Contents/Resources/runtime/bin/blacksmith.bsmith",
        "Contents/Resources/runtime/bin/arm64ec/vulkan-1.dll",
        "Contents/Resources/runtime/bin/i386/vulkan-1.dll",
        "Contents/Resources/wine-setup/bs_setup_wine.py",
        "Contents/Resources/wine-setup/fex/libwow64fex.so",
        "Contents/Resources/wine-setup/fex/libarm64ecfex.so",
        "Contents/Resources/wine-setup/fex/libwow64fex.dll",
        "Contents/Resources/wine-setup/fex/libarm64ecfex.dll",
    };
    for (size_t i = 0u; i < sizeof(files) / sizeof(files[0]); i++) {
        snprintf(p, sizeof(p), "%s/%s", self_app, files[i]);
        (void)write_str(p, "MOCK_PAYLOAD");
    }
}

int main(void) {
    char root[256];
    snprintf(root, sizeof(root), "/tmp/bs_app_layers_test_%u", (unsigned)bs_os_pid());
    (void)bs_os_remove_tree(root);
    (void)bs_os_mkdir_p(root);

    char app_data[384], self_app[384], p[640], err[256];
    snprintf(app_data, sizeof(app_data), "%s/AppData", root);
    snprintf(self_app, sizeof(self_app), "%s/Blacksmith.app", root);
    populate_mock_self_app(self_app);

    /* L1: ensure_dirs creates empty-by-default Patrons/Shelves/Casts/Runners/Config */
    int rc = bs_app_layers_ensure_dirs(app_data);
    int dirs_ok = (rc == BS_APP_OK);
    const char *subs[5] = { "Patrons", "Shelves", "Casts", "Runners", "Config" };
    for (size_t i = 0u; i < 5u; i++) {
        snprintf(p, sizeof(p), "%s/%s", app_data, subs[i]);
        if (!bs_os_path_exists(p)) dirs_ok = 0;
    }
    CHECK(dirs_ok, "L1 ensure_dirs created all 5 App Data subdirectories");

    /* L2: Cast validation (reject non-.bsmith & non-Mach-O), install, scan, remove */
    char casts_dir[448], bad_cast[448], good_cast[448];
    snprintf(casts_dir, sizeof(casts_dir), "%s/Casts", app_data);
    snprintf(bad_cast, sizeof(bad_cast), "%s/fake.bsmith", root);
    snprintf(good_cast, sizeof(good_cast), "%s/vol.bsmith", root);
    (void)write_str(bad_cast, "NOT_MACHO");
    uint32_t macho_hdr[4] = { 0xFEEDFACFu, 0x0100000Cu, 0u, 6u };
    (void)write_bytes(good_cast, macho_hdr, sizeof(macho_hdr));

    bs_app_cast_item_t casts[8];
    uint32_t ccnt = 99u;
    int rc_empty = bs_app_layers_scan_casts(casts_dir, casts, 8u, &ccnt);
    int rc_bad_ext = bs_app_layers_install_cast(app_data, "/tmp/nope.dylib", err, sizeof(err));
    int rc_bad_mag = bs_app_layers_install_cast(app_data, bad_cast, err, sizeof(err));
    int rc_inst = bs_app_layers_install_cast(app_data, good_cast, err, sizeof(err));
    uint32_t ccnt2 = 0u;
    (void)bs_app_layers_scan_casts(casts_dir, casts, 8u, &ccnt2);
    int rc_bad_rm = bs_app_layers_remove_cast(app_data, "../escape.bsmith", err, sizeof(err));
    int rc_rm = bs_app_layers_remove_cast(app_data, "vol.bsmith", err, sizeof(err));
    uint32_t ccnt3 = 99u;
    (void)bs_app_layers_scan_casts(casts_dir, casts, 8u, &ccnt3);
    CHECK(rc_empty == BS_APP_OK && ccnt == 0u &&
          rc_bad_ext == BS_APP_ERR_INVALID && rc_bad_mag == BS_APP_ERR_INVALID &&
          rc_inst == BS_APP_OK && ccnt2 == 1u &&
          strcmp(casts[0].filename, "vol.bsmith") == 0 &&
          strcmp(casts[0].stem, "vol") == 0 && casts[0].byte_size >= 16u &&
          rc_bad_rm == BS_APP_ERR_INVALID && rc_rm == BS_APP_OK && ccnt3 == 0u,
          "L2 Cast empty-scan + Mach-O validation + install/scan/unsafe-rm/remove exact");

    /* L3: Shelf validation, install (from dir & direct shelf.conf), scan, remove */
    char src_shelf[448], src_shelf_conf[512], shelves_dir[448];
    snprintf(src_shelf, sizeof(src_shelf), "%s/src_my_shelf", root);
    snprintf(src_shelf_conf, sizeof(src_shelf_conf), "%s/shelf.conf", src_shelf);
    snprintf(shelves_dir, sizeof(shelves_dir), "%s/Shelves", app_data);
    (void)bs_os_mkdir_p(src_shelf);
    int rc_no_conf = bs_app_layers_install_shelf(app_data, src_shelf, err, sizeof(err));
    (void)write_str(src_shelf_conf,
                    "id = shelf_custom_rt\ntitle = Custom Runtime\nkind = runtime\nversion = 2.0\nabi = x64\n");
    int rc_shf_inst = bs_app_layers_install_shelf(app_data, src_shelf_conf, err, sizeof(err));
    bs_app_shelf_item_t shfs[8];
    uint32_t scnt = 0u;
    (void)bs_app_scan_shelves(shelves_dir, 0u, shfs, 8u, &scnt);
    int rc_shf_bad_rm = bs_app_layers_remove_shelf(app_data, "../Shelves", err, sizeof(err));
    int rc_shf_rm = bs_app_layers_remove_shelf(app_data, "shelf_custom_rt", err, sizeof(err));
    uint32_t scnt2 = 99u;
    (void)bs_app_scan_shelves(shelves_dir, 0u, shfs, 8u, &scnt2);
    CHECK(rc_no_conf == BS_APP_ERR_INVALID && rc_shf_inst == BS_APP_OK &&
          scnt == 1u && strcmp(shfs[0].id, "shelf_custom_rt") == 0 &&
          rc_shf_bad_rm == BS_APP_ERR_INVALID && rc_shf_rm == BS_APP_OK && scnt2 == 0u,
          "L3 Shelf validation + direct shelf.conf install + scan + unsafe-rm + remove exact");

    /* L4: Wine probe (empty -> staged patches/FEX), invalid import rejected, valid import + bridge + shelf_wine1123 */
    bs_app_wine_status_t wst;
    int rc_pw0 = bs_app_layers_probe_wine(app_data, self_app, &wst);
    int rc_bad_wine = bs_app_layers_import_wine_app(app_data, self_app, root, err, sizeof(err));

    char src_wine[448], ldr_dir[640], ldr_exe[700];
    snprintf(src_wine, sizeof(src_wine), "%s/SrcBlacksmithWINE.app", root);
    snprintf(ldr_dir, sizeof(ldr_dir),
             "%s/Contents/SharedSupport/CrossOver/lib/wine/aarch64-unix/wine.app/Contents/MacOS", src_wine);
    snprintf(ldr_exe, sizeof(ldr_exe), "%s/wine", ldr_dir);
    (void)bs_os_mkdir_p(ldr_dir);
    (void)write_str(ldr_exe, "#!/bin/sh\nexit 0\n");
    (void)bs_os_chmod(ldr_exe, 0755u);
    /* Stage Vineyard-cached wineblacksmith driver under AppData/Runners/drv/ */
    const char *vdrv[3] = {
        "Runners/drv/aarch64-unix/wineblacksmith.so",
        "Runners/drv/aarch64-windows/wineblacksmith.drv",
        "Runners/drv/i386-windows/wineblacksmith.drv",
    };
    for (size_t i = 0u; i < 3u; i++) {
        char dp[640], dd[640];
        snprintf(dp, sizeof(dp), "%s/%s", app_data, vdrv[i]);
        snprintf(dd, sizeof(dd), "%s", dp);
        char *sl = strrchr(dd, '/');
        if (sl) { *sl = '\0'; (void)bs_os_mkdir_p(dd); }
        (void)write_str(dp, "MOCK_VINEYARD_DRV");
    }

    int rc_imp = bs_app_layers_import_wine_app(app_data, self_app, src_wine, err, sizeof(err));
    bs_app_wine_status_t wst2, wst3;
    int rc_pw1 = bs_app_layers_probe_wine(app_data, self_app, &wst2);
    char lsc_so[640];
    snprintf(lsc_so, sizeof(lsc_so),
             "%s/Runners/BlacksmithWINE.app/Contents/SharedSupport/CrossOver/lib/wine/aarch64-unix/lsteamclient.so",
             app_data);
    (void)write_str(lsc_so, "MOCK_LSC");
    int rc_pw2 = bs_app_layers_probe_wine(app_data, self_app, &wst3);

    char fex_xtajit[640], pe_vk[640], shf_w[640];
    snprintf(fex_xtajit, sizeof(fex_xtajit),
             "%s/Runners/BlacksmithWINE.app/Contents/SharedSupport/CrossOver/lib/wine/aarch64-windows/xtajit64.dll",
             app_data);
    snprintf(pe_vk, sizeof(pe_vk),
             "%s/Runners/BlacksmithWINE.app/Contents/SharedSupport/CrossOver/lib/wine/aarch64-windows/vulkan-1.dll",
             app_data);
    snprintf(shf_w, sizeof(shf_w), "%s/Shelves/shelf_wine1123/shelf.conf", app_data);
    CHECK(rc_pw0 == BS_APP_OK && wst.wine_installed == 0 && wst.bridge_synced == 0 &&
          wst.fex_staged_in_app == 1 && wst.patches_staged_in_app == 1 &&
          rc_bad_wine == BS_APP_ERR_INVALID && rc_imp == BS_APP_OK &&
          rc_pw1 == BS_APP_OK && wst2.wine_installed == 1 && wst2.bridge_synced == 1 &&
          wst2.lsteamclient_ready == 0 && rc_pw2 == BS_APP_OK && wst3.lsteamclient_ready == 1 &&
          bs_os_path_exists(fex_xtajit) && bs_os_path_exists(pe_vk) &&
          file_contains(shf_w, "id = shelf_wine1123") &&
          file_contains(shf_w, "Runners/BlacksmithWINE.app/Contents/SharedSupport/CrossOver"),
          "L4 Wine probe + invalid reject + import + MIT FEX/bridge overlay + shelf_wine1123 exact");
    int deps_consistent = (wst.bison_ready && wst.pkgconf_ready && wst.wine_libs_ready)
                              ? (wst.missing_wine_deps[0] == '\0')
                              : (wst.missing_wine_deps[0] != '\0');
    int brew_consistent = wst.brew_ready ? (wst.brew_bin[0] != '\0') : (wst.brew_bin[0] == '\0');
    CHECK(deps_consistent && brew_consistent,
          "L4b Wine build/runtime dep probe consistent (brew=%d bison=%d pkgconf=%d libs=%d media=%d missing='%s')",
          wst.brew_ready, wst.bison_ready, wst.pkgconf_ready,
          wst.wine_libs_ready, wst.media_libs_ready, wst.missing_wine_deps);

    /* L5: Switching active default runner Shelf toggles default=1/0 across runner Shelves */
    char alt_dir[448], alt_conf[512];
    snprintf(alt_dir, sizeof(alt_dir), "%s/Shelves/shelf_wine_alt", app_data);
    snprintf(alt_conf, sizeof(alt_conf), "%s/shelf.conf", alt_dir);
    (void)bs_os_mkdir_p(alt_dir);
    (void)write_str(alt_conf, "id = shelf_wine_alt\ntitle = Alt Wine Runner\nkind = runner\ndefault = 0\n");
    int rc_sw = bs_app_layers_set_default_runner_shelf(app_data, "shelf_wine_alt", err, sizeof(err));
    uint32_t rsc = 0u;
    (void)bs_app_scan_shelves(shelves_dir, 0u, shfs, 8u, &rsc);
    int alt_def = 0, orig_def = 1;
    for (uint32_t i = 0u; i < rsc; i++) {
        if (strcmp(shfs[i].id, "shelf_wine_alt") == 0) alt_def = (int)shfs[i].is_default;
        if (strcmp(shfs[i].id, "shelf_wine1123") == 0) orig_def = (int)shfs[i].is_default;
    }
    CHECK(rc_sw == BS_APP_OK && alt_def == 1 && orig_def == 0,
          "L5 set_default_runner_shelf switched active default runner (alt=%d orig=%d)", alt_def, orig_def);

    /* L6: ensure_native_runner_shelf creates shelf_native_darwin without replacing default runner */
    int rc_nat = bs_app_layers_ensure_native_runner_shelf(app_data, err, sizeof(err));
    uint32_t rsc2 = 0u;
    (void)bs_app_scan_shelves(shelves_dir, 0u, shfs, 8u, &rsc2);
    int has_nat = 0, nat_def = -1;
    for (uint32_t i = 0u; i < rsc2; i++) {
        if (strcmp(shfs[i].id, "shelf_native_darwin") == 0) {
            has_nat = (strstr(shfs[i].abi, "darwin_arm64") != NULL && strcmp(shfs[i].kind, "runner") == 0);
            nat_def = (int)shfs[i].is_default;
        }
    }
    CHECK(rc_nat == BS_APP_OK && has_nat == 1 && nat_def == 0,
          "L6 ensure_native_runner_shelf registers darwin_arm64 runner with default=0 (%s)", err);

    /* L7: launch_executable dispatches native & Windows runners through bs_shopkeep_runner */
    char rt_bin[600], rt_st[600], f_b[640], f_s[640], f_r[640], f_run[640], f_exe[640], f_log[640];
    snprintf(rt_bin, sizeof(rt_bin), "%s/Runtime/bin", app_data);
    snprintf(rt_st, sizeof(rt_st), "%s/Runtime/steam-tool", app_data);
    (void)bs_os_mkdir_p(rt_bin);
    (void)bs_os_mkdir_p(rt_st);
    snprintf(f_b, sizeof(f_b), "%s/blacksmith.bsmith", rt_bin);
    snprintf(f_s, sizeof(f_s), "%s/bs_forge_ingress.so", rt_bin);
    snprintf(f_r, sizeof(f_r), "%s/bs_shopkeep_runner", rt_bin);
    snprintf(f_run, sizeof(f_run), "%s/run", rt_st);
    snprintf(f_exe, sizeof(f_exe), "%s/sample_target", root);
    snprintf(f_log, sizeof(f_log), "%s/launch_probe.log", root);
    (void)write_str(f_b, "B"); (void)write_str(f_s, "S"); (void)write_str(f_run, "R"); (void)write_str(f_exe, "E");
    (void)write_str(f_r, "#!/bin/sh\nprintf 'COMPAT=%s|ARGS=%s\\n' \"$STEAM_COMPAT_DATA_PATH\" \"$*\"\nexit 0\n");
    (void)bs_os_chmod(f_r, 0755u);

    const char *args1[2] = { "--flag", "val" };
    bs_app_launch_req_t lreq;
    bs_mem_zero(NULL, &lreq, sizeof(lreq));
    lreq.app_data_dir = app_data; lreq.runner_id = "shelf_native_darwin"; lreq.executable_path = f_exe;
    lreq.args = args1; lreq.arg_count = 2u; lreq.log_path = f_log; lreq.is_native_darwin = 1;
    int ec = -1;
    int rc_l1 = bs_app_layers_launch_executable(&lreq, &ec, err, sizeof(err));
    size_t rlen = 0u;
    char *log1 = (char *)bs_os_read_file_alloc(NULL, f_log, 4096u, &rlen);
    CHECK(rc_l1 == BS_APP_OK && ec == 0 && log1 && strstr(log1, "COMPAT=|") != NULL &&
          strstr(log1, "--direct-wine") == NULL && strstr(log1, "--runner shelf_native_darwin") != NULL &&
          strstr(log1, "--flag val") != NULL, "L7a native launch_executable clean args & env (%s)", log1 ? log1 : "");
    bs_mem_host_free(NULL, log1);

    (void)bs_os_unlink(f_log);
    lreq.runner_id = "shelf_wine1123"; lreq.is_native_darwin = 0; lreq.arg_count = 0u;
    ec = -1;
    int rc_l2 = bs_app_layers_launch_executable(&lreq, &ec, err, sizeof(err));
    char *log2 = (char *)bs_os_read_file_alloc(NULL, f_log, 4096u, &rlen);
    CHECK(rc_l2 == BS_APP_OK && ec == 0 && log2 && strstr(log2, "launch-prefixes/shelf_wine1123") != NULL &&
          strstr(log2, "--direct-wine") != NULL && strstr(log2, "--runner shelf_wine1123") != NULL,
          "L7b Windows launch_executable sets compat prefix & --direct-wine (%s)", log2 ? log2 : "");
    bs_mem_host_free(NULL, log2);

    (void)bs_os_remove_tree(root);
    printf("BS_APP_LAYERS_TEST_SUMMARY: fails=%d\n", g_fails);
    return (g_fails == 0) ? 0 : 1;
}
