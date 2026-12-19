/*
 * Blacksmith/app/tests/test_bs_app_installer.c
 * Isolated sandbox contract & E2E verification for bs_app_vdf + bs_app_installer.
 *
 * Uses ONLY public headers (bs_app_vdf.h, bs_app_installer.h, bs_bellows_mem_ops.h),
 * 100% bs_mem_ops host memory, zero real /Applications or ~/Library mutations.
 */
#include "bs_app_installer.h"
#include "bs_app_vdf.h"
#include "bs_bellows_mem_ops.h"

#include <errno.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

static void mkdir_p(const char *path) {
    char tmp[768];
    snprintf(tmp, sizeof(tmp), "%s", path);
    for (char *p = tmp + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            mkdir(tmp, 0755);
            *p = '/';
        }
    }
    mkdir(tmp, 0755);
}

static int write_text(const char *path, const char *txt) {
    FILE *f = fopen(path, "wb");
    if (!f) return -1;
    size_t n = strlen(txt);
    int ok = (fwrite(txt, 1u, n, f) == n);
    fclose(f);
    return ok ? 0 : -1;
}

static int file_contains(const char *path, const char *needle) {
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    char buf[8192];
    size_t n = fread(buf, 1u, sizeof(buf) - 1u, f);
    fclose(f);
    buf[n] = '\0';
    return strstr(buf, needle) != NULL;
}

static int file_equals(const char *path, const char *expected) {
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    char buf[8192];
    size_t n = fread(buf, 1u, sizeof(buf) - 1u, f);
    fclose(f);
    buf[n] = '\0';
    return strcmp(buf, expected) == 0;
}

static int steam_flag_cb(void *ctx) {
    return *(int *)ctx;
}

static int spawn_real_cmd(const char *const *argv) {
    pid_t pid = 0;
    if (posix_spawn(&pid, argv[0], NULL, NULL, (char *const *)argv, environ) != 0) return -1;
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) return -1;
    }
    return (WIFEXITED(status) && WEXITSTATUS(status) == 0) ? 0 : -1;
}

typedef struct fail_cmd_ctx {
    int steam_running;
    int skip_cp;
    int fail_rm;
    int cmd_calls;
} fail_cmd_ctx_t;

static int fail_ctx_steam_cb(void *ctx) {
    return ((fail_cmd_ctx_t *)ctx)->steam_running;
}

static int fail_ctx_run_cmd(void *ctx, const char *const *argv, char *err_buf, size_t err_cap) {
    fail_cmd_ctx_t *c = (fail_cmd_ctx_t *)ctx;
    c->cmd_calls++;
    if (c->skip_cp && strcmp(argv[0], "/bin/cp") == 0) {
        return 0; /* Simulate missing/vanished stage dir so rename(stage, target_app) fails */
    }
    if (c->fail_rm && strcmp(argv[0], "/bin/rm") == 0) {
        if (err_buf && err_cap > 0u) snprintf(err_buf, err_cap, "simulated rm failure");
        return -1;
    }
    return spawn_real_cmd(argv);
}

static int test_vdf_codec(const char *root) {
    char vdf[640], bak[640];
    snprintf(vdf, sizeof(vdf), "%s/config.vdf", root);
    snprintf(bak, sizeof(bak), "%s/.orig", root);

    const char *sample =
        "\"InstallConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n"
        "\t\t\t\t\"CompatToolMapping\"\n\t\t\t\t{\n"
        "\t\t\t\t\t\"1250\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"notproton-fex-41073\"\n\t\t\t\t\t\t\"config\"\t\t\"\"\n\t\t\t\t\t\t\"priority\"\t\t\"250\"\n\t\t\t\t\t}\n"
        "\t\t\t\t\t\"0\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"notproton-fex-41073\"\n\t\t\t\t\t\t\"config\"\t\t\"\"\n\t\t\t\t\t\t\"priority\"\t\t\"75\"\n\t\t\t\t\t}\n"
        "\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n";
    if (write_text(vdf, sample) != 0) return 1;

    char name[128];
    int present = 0;
    if (bs_app_vdf_read_default_compat(vdf, name, sizeof(name), &present) != BS_APP_VDF_OK ||
        !present || strcmp(name, "notproton-fex-41073") != 0) {
        fprintf(stderr, "[FAIL] VDF_T1: initial read mismatch present=%d name=%s\n", present, name);
        return 1;
    }
    if (bs_app_vdf_set_default_compat(vdf, bak, "notproton-blacksmith-c4") != BS_APP_VDF_OK) return 1;
    /* Second set must NOT overwrite original backup */
    if (bs_app_vdf_set_default_compat(vdf, bak, "notproton-blacksmith-c4") != BS_APP_VDF_OK) return 1;
    if (bs_app_vdf_read_default_compat(vdf, name, sizeof(name), &present) != BS_APP_VDF_OK ||
        !present || strcmp(name, "notproton-blacksmith-c4") != 0 ||
        !file_contains(vdf, "\"1250\"")) {
        fprintf(stderr, "[FAIL] VDF_T2: hijack failed name=%s\n", name);
        return 1;
    }
    if (bs_app_vdf_restore_default_compat(vdf, bak) != BS_APP_VDF_OK) return 1;
    if (bs_app_vdf_read_default_compat(vdf, name, sizeof(name), &present) != BS_APP_VDF_OK ||
        !present || strcmp(name, "notproton-fex-41073") != 0 || access(bak, F_OK) == 0) {
        fprintf(stderr, "[FAIL] VDF_T3: restore failed present=%d name=%s\n", present, name);
        return 1;
    }
    /* Case 2: missing CompatToolMapping -> inserted cleanly, then removed on restore */
    const char *no_map = "\"InstallConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n\t\t\t\t\"AutoUpdateWindowEnabled\"\t\t\"0\"\n\t\t\t}\n\t\t}\n\t}\n}\n";
    if (write_text(vdf, no_map) != 0) return 1;
    if (bs_app_vdf_set_default_compat(vdf, bak, "notproton-blacksmith-c4") != BS_APP_VDF_OK) return 1;
    if (bs_app_vdf_read_default_compat(vdf, name, sizeof(name), &present) != BS_APP_VDF_OK ||
        !present || strcmp(name, "notproton-blacksmith-c4") != 0) return 1;
    if (bs_app_vdf_restore_default_compat(vdf, bak) != BS_APP_VDF_OK) return 1;
    if (bs_app_vdf_read_default_compat(vdf, name, sizeof(name), &present) != BS_APP_VDF_OK || present != 0) {
        fprintf(stderr, "[FAIL] VDF_T4: absent restore left key 0 behind\n");
        return 1;
    }
    /* Case 3: clear_default_compat_if_matches removes matching key 0 without backup, leaves others alone */
    if (bs_app_vdf_set_default_compat(vdf, bak, "notproton-blacksmith-c4") != BS_APP_VDF_OK) return 1;
    unlink(bak);
    if (bs_app_vdf_clear_default_compat_if_matches(vdf, "other-tool") != BS_APP_VDF_OK) return 1;
    if (bs_app_vdf_read_default_compat(vdf, name, sizeof(name), &present) != BS_APP_VDF_OK ||
        !present || strcmp(name, "notproton-blacksmith-c4") != 0) {
        fprintf(stderr, "[FAIL] VDF_T5: non-matching clear mutated default\n");
        return 1;
    }
    if (bs_app_vdf_clear_default_compat_if_matches(vdf, "notproton-blacksmith-c4") != BS_APP_VDF_OK) return 1;
    if (bs_app_vdf_read_default_compat(vdf, name, sizeof(name), &present) != BS_APP_VDF_OK || present != 0) {
        fprintf(stderr, "[FAIL] VDF_T6: matching clear left key 0 behind\n");
        return 1;
    }
    printf("[PASS] T1_VDF_CODEC: read/hijack/idempotent-backup/restore/absent-insert/clear-if-matches exact\n");
    return 0;
}

static void populate_mock_app(const char *src_app, const char *repo_root) {
    (void)repo_root;
    char p[768];
    /* Thin sealed Blacksmith.app: ZERO bundled Wine, ZERO bundled Shelves/Patrons/Casts */
    snprintf(p, sizeof(p), "%s/Contents/Resources/runtime/bin/arm64ec", src_app); mkdir_p(p);
    snprintf(p, sizeof(p), "%s/Contents/Resources/runtime/bin/drv", src_app); mkdir_p(p);
    snprintf(p, sizeof(p), "%s/Contents/Resources/runtime/steam-tool", src_app); mkdir_p(p);
    snprintf(p, sizeof(p), "%s/Contents/Resources/patrons.conf", src_app); write_text(p, "# default\n");
    snprintf(p, sizeof(p), "%s/Contents/Resources/runtime/bin/bs_forge_ingress.so", src_app); write_text(p, "SO");
    snprintf(p, sizeof(p), "%s/Contents/Resources/runtime/bin/blacksmith.bsmith", src_app); write_text(p, "BSMITH");
    snprintf(p, sizeof(p), "%s/Contents/Resources/runtime/bin/bs_shopkeep_runner", src_app); write_text(p, "#!/bin/sh\nexit 0\n"); chmod(p, 0755);
    snprintf(p, sizeof(p), "%s/Contents/Resources/runtime/steam-tool/run", src_app); write_text(p, "#!/bin/sh\nexit 0\n"); chmod(p, 0755);
    snprintf(p, sizeof(p), "%s/Contents/Resources/runtime/steam-tool/toolmanifest.vdf", src_app); write_text(p, "\"manifest\"\n{\n  \"version\" \"2\"\n  \"commandline\" \"/run %verb%\"\n}\n");
    snprintf(p, sizeof(p), "%s/Contents/Resources/notproton-setup", src_app); mkdir_p(p);
    snprintf(p, sizeof(p), "%s/Contents/Resources/notproton-setup/bs_setup_notproton.py", src_app); write_text(p, "#!/usr/bin/env python3\n");
}

static void populate_mock_notproton_hook(const char *home, const char *apps, const char *ver) {
    char p[768];
    snprintf(p, sizeof(p), "%s/Steam.app/Contents/MacOS", apps); mkdir_p(p);
    snprintf(p, sizeof(p), "%s/Steam.app/Contents/MacOS/notproton.dylib", apps); write_text(p, "NP_DYLIB");
    snprintf(p, sizeof(p), "%s/Steam.app/Contents/Info.plist", apps);
    write_text(p,
               "<plist><dict><key>LSEnvironment</key><dict>"
               "<key>DYLD_INSERT_LIBRARIES</key>"
               "<string>/Applications/Steam.app/Contents/MacOS/notproton.dylib</string>"
               "</dict></dict></plist>\n");
    snprintf(p, sizeof(p), "%s/NotProton.app/Contents", apps); mkdir_p(p);
    snprintf(p, sizeof(p), "%s/NotProton.app/Contents/Info.plist", apps);
    char plist_body[256];
    snprintf(plist_body, sizeof(plist_body),
             "<plist><dict><key>CFBundleShortVersionString</key><string>%s</string></dict></plist>\n", ver);
    write_text(p, plist_body);
    snprintf(p, sizeof(p), "%s/Library/Application Support/notproton/bridge/aarch64-unix", home); mkdir_p(p);
    snprintf(p, sizeof(p), "%s/Library/Application Support/notproton/bridge/aarch64-unix/lsteamclient.so", home); write_text(p, "LS");
    snprintf(p, sizeof(p), "%s/Library/Application Support/notproton/dylib.version", home); write_text(p, ver);
}

static int test_installer_sandbox(const char *root, const char *repo_root) {
    char home[640], apps[640], dmg_app[640], p[768];
    snprintf(home, sizeof(home), "%s/home", root);
    snprintf(apps, sizeof(apps), "%s/Applications", root);
    snprintf(dmg_app, sizeof(dmg_app), "%s/dmg/Blacksmith.app", root);
    mkdir_p(home); mkdir_p(apps);
    populate_mock_app(dmg_app, repo_root);

    int steam_running = 0;
    bs_app_installer_deps_t deps;
    bs_mem_zero(NULL, &deps, sizeof(deps));
    deps.home_dir = home;
    deps.applications_dir = apps;
    deps.self_app_path = dmg_app;
    deps.cb_ctx = &steam_running;
    deps.is_steam_running_fn = steam_flag_cb;
    bs_app_installer_t *inst = bs_app_installer_create(&deps);
    if (!inst) return 1;

    char err[256];
    /* 1. Missing Steam config.vdf must be rejected before mutating anything */
    if (bs_app_installer_install(inst, err, sizeof(err)) != BS_APP_ERR_STEAM_MISSING) {
        fprintf(stderr, "[FAIL] INST_T1: expected BS_APP_ERR_STEAM_MISSING\n");
        bs_app_installer_destroy(inst);
        return 1;
    }

    /* Populate ONLY Steam config.vdf (NotProton NOT hooked yet -> must refuse cleanly!) */
    snprintf(p, sizeof(p), "%s/Library/Application Support/Steam/config", home); mkdir_p(p);
    snprintf(p, sizeof(p), "%s/Library/Application Support/Steam/config/config.vdf", home);
    write_text(p, "\"InstallConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n\t\t\t\t\"CompatToolMapping\"\n\t\t\t\t{\n\t\t\t\t\t\"0\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"notproton-fex-41073\"\n\t\t\t\t\t\t\"config\"\t\t\"\"\n\t\t\t\t\t\t\"priority\"\t\t\"75\"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n");

    /* 1b. Unhooked Steam.app (even if NotProton.app sits in /Applications) must return BS_APP_ERR_NOTPROTON_MISSING */
    snprintf(p, sizeof(p), "%s/NotProton.app/Contents", apps); mkdir_p(p);
    snprintf(p, sizeof(p), "%s/NotProton.app/Contents/Info.plist", apps);
    write_text(p, "<plist><dict><key>CFBundleShortVersionString</key><string>1.3.1</string></dict></plist>\n");
    bs_app_status_t st_unhooked;
    bs_app_installer_probe(inst, &st_unhooked);
    if (!st_unhooked.notproton_app_found || st_unhooked.notproton_steam_hooked != 0 ||
        !st_unhooked.notproton_setup_ready || strcmp(st_unhooked.notproton_version, "1.3.1") != 0 ||
        bs_app_installer_install(inst, err, sizeof(err)) != BS_APP_ERR_NOTPROTON_MISSING) {
        fprintf(stderr, "[FAIL] INST_T1b: unhooked Steam gate failed app=%d hooked=%d setup=%d ver='%s'\n",
                st_unhooked.notproton_app_found, st_unhooked.notproton_steam_hooked,
                st_unhooked.notproton_setup_ready, st_unhooked.notproton_version);
        bs_app_installer_destroy(inst);
        return 1;
    }

    /* Activate NotProton hook on sandbox Steam.app */
    populate_mock_notproton_hook(home, apps, "1.3.1");

    /* 2. Steam running must refuse cleanly */
    steam_running = 1;
    if (bs_app_installer_install(inst, err, sizeof(err)) != BS_APP_ERR_STEAM_RUNNING) {
        fprintf(stderr, "[FAIL] INST_T2: expected BS_APP_ERR_STEAM_RUNNING\n");
        bs_app_installer_destroy(inst);
        return 1;
    }

    /* Pre-populate an external vkd3d folder inside compat_dir/bin to verify zero vkd3d mutation */
    char vkd3d_sentinel[768];
    snprintf(vkd3d_sentinel, sizeof(vkd3d_sentinel),
             "%s/Library/Application Support/Steam/compatibilitytools.d/notproton-blacksmith-c4/bin/vkd3d", home);
    mkdir_p(vkd3d_sentinel);
    snprintf(vkd3d_sentinel, sizeof(vkd3d_sentinel),
             "%s/Library/Application Support/Steam/compatibilitytools.d/notproton-blacksmith-c4/bin/vkd3d/keep.txt", home);
    write_text(vkd3d_sentinel, "KEEP_VKD3D");

    /* 3. Clean install on thin app (0 bundled Wine/Shelves) stages app, creates App Data Root, hijacks default */
    steam_running = 0;
    int rc = bs_app_installer_install(inst, err, sizeof(err));
    if (rc != BS_APP_OK) {
        fprintf(stderr, "[FAIL] INST_T3: install rc=%d err=%s\n", rc, err);
        bs_app_installer_destroy(inst);
        return 1;
    }
    bs_app_status_t st;
    bs_app_installer_probe(inst, &st);
    char np_runners[768], compat_vdf[768], app_cfg[768], app_shelves[768], app_casts[768], app_runners[768];
    snprintf(np_runners, sizeof(np_runners), "%s/Library/Application Support/notproton/runners", home);
    snprintf(compat_vdf, sizeof(compat_vdf), "%s/compatibilitytool.vdf", st.compat_tool_dir);
    snprintf(app_cfg, sizeof(app_cfg), "%s/Config/patrons.conf", st.app_data_dir);
    snprintf(app_shelves, sizeof(app_shelves), "%s/Shelves", st.app_data_dir);
    snprintf(app_casts, sizeof(app_casts), "%s/Casts", st.app_data_dir);
    snprintf(app_runners, sizeof(app_runners), "%s/Runners", st.app_data_dir);
    if (!st.app_in_applications || !st.compat_tool_registered || !st.compat_points_to_app ||
        !st.steam_app_found || !st.notproton_steam_hooked || !st.notproton_bridge_ready ||
        strcmp(st.notproton_version, "1.3.1") != 0 ||
        st.bundled_wine_ready != 0 || st.wine_runner_ready != 0 || st.runner_registered != 0 ||
        !st.steam_default_is_blacksmith || !st.has_default_backup ||
        !st.patrons_dir_ready || st.installed_patrons_count != 0u || st.overlay_patron_installed != 0 ||
        strcmp(st.steam_default_name, "notproton-blacksmith-c4") != 0 ||
        !file_contains(compat_vdf, "\"notproton-blacksmith-c4\"") ||
        !file_contains(compat_vdf, "\"Blacksmith C4\"") ||
        !file_equals(vkd3d_sentinel, "KEEP_VKD3D") ||
        access(app_cfg, F_OK) != 0 || access(app_shelves, F_OK) != 0 ||
        access(app_casts, F_OK) != 0 || access(app_runners, F_OK) != 0 ||
        access(np_runners, F_OK) == 0 || !file_contains(compat_vdf, "\"to_oslist\" \"macos\"")) {
        fprintf(stderr,
                "[FAIL] INST_T3: post-install probe incomplete app=%d reg=%d ptr=%d wine=%d run=%d def=%d bak=%d pdir=%d pcnt=%u ovl=%d vkd3d=%d\n",
                st.app_in_applications, st.compat_tool_registered, st.compat_points_to_app,
                st.wine_runner_ready, st.runner_registered, st.steam_default_is_blacksmith, st.has_default_backup,
                st.patrons_dir_ready, st.installed_patrons_count, st.overlay_patron_installed,
                file_equals(vkd3d_sentinel, "KEEP_VKD3D"));
        bs_app_installer_destroy(inst);
        return 1;
    }

    /* 3a. Installing Wine into App Data Runners/ flips wine_runner_ready + runner_registered to 1 */
    snprintf(p, sizeof(p), "%s/Runners/BlacksmithWINE.app/Contents/SharedSupport/CrossOver/lib/wine", st.app_data_dir);
    mkdir_p(p);
    bs_app_installer_probe(inst, &st);
    if (!st.wine_runner_ready || !st.runner_registered) {
        fprintf(stderr, "[FAIL] INST_T3a: Wine runner probe mismatch wine=%d run=%d\n",
                st.wine_runner_ready, st.runner_registered);
        bs_app_installer_destroy(inst);
        return 1;
    }

    /* 3b. Dropping an optional overlay.patron bundle into Patrons/ updates count + Recommended flag */
    snprintf(p, sizeof(p), "%s/overlay.patron/Contents/MacOS", st.patrons_dir_path); mkdir_p(p);
    snprintf(p, sizeof(p), "%s/overlay.patron/Contents/Resources", st.patrons_dir_path); mkdir_p(p);
    snprintf(p, sizeof(p), "%s/overlay.patron/Contents/MacOS/overlay", st.patrons_dir_path); write_text(p, "BIN");
    snprintf(p, sizeof(p), "%s/overlay.patron/Contents/Resources/manifest.conf", st.patrons_dir_path);
    write_text(p, "name = overlay\nexec = overlay\ntitle = Blacksmith Overlay Patron\nprovides = feature.overlay\n");
    bs_app_installer_probe(inst, &st);
    if (st.installed_patrons_count != 1u || st.overlay_patron_installed != 1) {
        fprintf(stderr, "[FAIL] INST_T3b: overlay.patron probe mismatch pcnt=%u ovl=%d\n",
                st.installed_patrons_count, st.overlay_patron_installed);
        bs_app_installer_destroy(inst);
        return 1;
    }

    /* 4. Uninstall restores prior Steam default, removes compat files, and preserves bin/vkd3d */
    if (bs_app_installer_uninstall(inst, err, sizeof(err)) != BS_APP_OK) {
        fprintf(stderr, "[FAIL] INST_T4: uninstall err=%s\n", err);
        bs_app_installer_destroy(inst);
        return 1;
    }
    bs_app_installer_probe(inst, &st);
    if (st.compat_tool_registered || st.runner_registered || st.steam_default_is_blacksmith ||
        strcmp(st.steam_default_name, "notproton-fex-41073") != 0 || st.has_default_backup ||
        !file_equals(vkd3d_sentinel, "KEEP_VKD3D")) {
        fprintf(stderr, "[FAIL] INST_T4: post-uninstall mismatch reg=%d run=%d def=%s bak=%d vkd3d=%d\n",
                st.compat_tool_registered, st.runner_registered, st.steam_default_name, st.has_default_backup,
                file_equals(vkd3d_sentinel, "KEEP_VKD3D"));
        bs_app_installer_destroy(inst);
        return 1;
    }

    /* 4b. Uninstall without backup file still clears CompatToolMapping["0"] if it matches Blacksmith */
    if (bs_app_installer_install(inst, err, sizeof(err)) != BS_APP_OK) return 1;
    snprintf(p, sizeof(p), "%s/Library/Application Support/Steam/config/.blacksmith-orig-default", home);
    unlink(p);
    if (bs_app_installer_uninstall(inst, err, sizeof(err)) != BS_APP_OK) return 1;
    bs_app_installer_probe(inst, &st);
    if (st.steam_default_is_blacksmith || st.steam_default_name[0] != '\0') {
        fprintf(stderr, "[FAIL] INST_T4b: backup-less uninstall left default='%s'\n", st.steam_default_name);
        bs_app_installer_destroy(inst);
        return 1;
    }
    bs_app_installer_destroy(inst);
    printf("[PASS] T2_INSTALLER_SANDBOX: thin-app standalone install + App Data Root + vkd3d preservation + VDF hijack/rollback/backup-less clear exact\n");
    return 0;
}

static int test_vdf_overflow_and_validation(const char *root) {
    char vdf[640], bak[640];
    snprintf(vdf, sizeof(vdf), "%s/config_ovf.vdf", root);
    snprintf(bak, sizeof(bak), "%s/.orig_ovf", root);
    unlink(bak);
    int fails = 0;

    const char *sample =
        "\"InstallConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n"
        "\t\t\t\t\"CompatToolMapping\"\n\t\t\t\t{\n"
        "\t\t\t\t\t\"0\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"notproton-fex-41073\"\n\t\t\t\t\t\t\"config\"\t\t\"\"\n\t\t\t\t\t\t\"priority\"\t\t\"75\"\n\t\t\t\t\t}\n"
        "\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n";
    if (write_text(vdf, sample) != 0) return 1;

    /* (a) 500-char tool_name overflow must reject with BS_APP_VDF_ERR_INVALID and preserve "0" */
    char long_tool[501];
    bs_mem_fill(NULL, long_tool, 'x', 500u);
    long_tool[500] = '\0';
    int rc = bs_app_vdf_set_default_compat(vdf, bak, long_tool);
    char name[128];
    int present = 0;
    (void)bs_app_vdf_read_default_compat(vdf, name, sizeof(name), &present);
    if (rc != BS_APP_VDF_ERR_INVALID || !present || strcmp(name, "notproton-fex-41073") != 0 ||
        access(bak, F_OK) == 0) {
        fprintf(stderr, "[FAIL] VDF_REPRO_A1: 500-char tool_name rc=%d present=%d name='%s' bak_exists=%d\n",
                rc, present, name, access(bak, F_OK) == 0);
        fails++;
    }
    unlink(bak);

    /* (a2) 500-char tool_name when CompatToolMapping is absent must also fail cleanly */
    const char *no_map = "\"InstallConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n\t\t\t\t\"AutoUpdateWindowEnabled\"\t\t\"0\"\n\t\t\t}\n\t\t}\n\t}\n}\n";
    if (write_text(vdf, no_map) != 0) return 1;
    rc = bs_app_vdf_set_default_compat(vdf, bak, long_tool);
    if (rc != BS_APP_VDF_ERR_INVALID || !file_equals(vdf, no_map)) {
        fprintf(stderr, "[FAIL] VDF_REPRO_A2: 500-char no-map rc=%d mutated=%d\n", rc, !file_equals(vdf, no_map));
        fails++;
    }
    unlink(bak);

    /* (c) tool_name containing ", \n, \r, or control chars must be rejected */
    const char *bad_names[] = { "bad\"tool", "bad\ntool", "bad\rtool", "bad\x07tool" };
    for (size_t i = 0u; i < sizeof(bad_names) / sizeof(bad_names[0]); i++) {
        if (write_text(vdf, sample) != 0) return 1;
        unlink(bak);
        rc = bs_app_vdf_set_default_compat(vdf, bak, bad_names[i]);
        if (rc != BS_APP_VDF_ERR_INVALID || !file_equals(vdf, sample)) {
            fprintf(stderr, "[FAIL] VDF_REPRO_C[%zu]: bad tool_name accepted rc=%d mutated=%d\n",
                    i, rc, !file_equals(vdf, sample));
            fails++;
        }
    }

    /* Atomic write preserves file permissions */
    if (write_text(vdf, sample) != 0) return 1;
    unlink(bak);
    if (chmod(vdf, 0600) != 0) return 1;
    rc = bs_app_vdf_set_default_compat(vdf, bak, "notproton-blacksmith-c4");
    struct stat st;
    if (rc != BS_APP_VDF_OK || stat(vdf, &st) != 0 || (st.st_mode & 0777) != 0600) {
        fprintf(stderr, "[FAIL] VDF_MODE: rc=%d mode=%04o\n", rc, (unsigned)(st.st_mode & 0777));
        fails++;
    }
    if (fails == 0) {
        printf("[PASS] T3_VDF_OVERFLOW_VALIDATION: 500-char overflow + quote/newline/ctrl rejection + mode preservation exact\n");
    }
    return fails ? 1 : 0;
}

static int test_vdf_malformed_unclosed_block(const char *root) {
    char vdf[640], bak[640];
    snprintf(vdf, sizeof(vdf), "%s/config_bad.vdf", root);
    snprintf(bak, sizeof(bak), "%s/.orig_bad", root);
    unlink(bak);
    int fails = 0;

    /* (b) Malformed VDF with unclosed '{' block must return BS_APP_VDF_ERR_FORMAT without corrupting file */
    const char *malformed =
        "\"InstallConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n"
        "\t\t\t\t\"CompatToolMapping\"\n\t\t\t\t{\n"
        "\t\t\t\t\t\"0\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"notproton-fex-41073\"\n";
    if (write_text(vdf, malformed) != 0) return 1;

    int rc = bs_app_vdf_set_default_compat(vdf, bak, "notproton-blacksmith-c4");
    if (rc != BS_APP_VDF_ERR_FORMAT || !file_equals(vdf, malformed)) {
        fprintf(stderr, "[FAIL] VDF_REPRO_B1: malformed unclosed block set rc=%d corrupted=%d\n",
                rc, !file_equals(vdf, malformed));
        fails++;
    }
    if (write_text(vdf, malformed) != 0) return 1;
    char name[128];
    int present = 0;
    int rrc = bs_app_vdf_read_default_compat(vdf, name, sizeof(name), &present);
    if (rrc != BS_APP_VDF_ERR_FORMAT) {
        fprintf(stderr, "[FAIL] VDF_REPRO_B2: malformed unclosed block read rc=%d\n", rrc);
        fails++;
    }
    if (fails == 0) {
        printf("[PASS] T4_VDF_MALFORMED: unclosed '{' block rejected with BS_APP_VDF_ERR_FORMAT and file untouched\n");
    }
    return fails ? 1 : 0;
}

static void setup_mock_env(const char *home, const char *apps) {
    char p[768];
    snprintf(p, sizeof(p), "%s/Library/Application Support/Steam/config", home); mkdir_p(p);
    snprintf(p, sizeof(p), "%s/Library/Application Support/Steam/config/config.vdf", home);
    write_text(p, "\"InstallConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n\t\t\t\t\"CompatToolMapping\"\n\t\t\t\t{\n\t\t\t\t\t\"0\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"notproton-fex-41073\"\n\t\t\t\t\t\t\"config\"\t\t\"\"\n\t\t\t\t\t\t\"priority\"\t\t\"75\"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n");
    populate_mock_notproton_hook(home, apps, "1.3.1");
}

static int test_installer_atomic_swap_and_errors(const char *root, const char *repo_root) {
    char home[640], apps[640], dmg_app[640], sentinel[768], old_bak[768];
    snprintf(home, sizeof(home), "%s/swap_home", root);
    snprintf(apps, sizeof(apps), "%s/swap_apps", root);
    snprintf(dmg_app, sizeof(dmg_app), "%s/swap_dmg/Blacksmith.app", root);
    mkdir_p(home); mkdir_p(apps);
    populate_mock_app(dmg_app, repo_root);
    setup_mock_env(home, apps);

    /* Pre-populate existing working /Applications/Blacksmith.app with sentinel */
    snprintf(sentinel, sizeof(sentinel), "%s/Blacksmith.app/Contents", apps);
    mkdir_p(sentinel);
    snprintf(sentinel, sizeof(sentinel), "%s/Blacksmith.app/Contents/sentinel.txt", apps);
    if (write_text(sentinel, "EXISTING_WORKING_V1") != 0) return 1;

    /* (d) Failed swap during install must roll back and preserve existing Blacksmith.app intact */
    fail_cmd_ctx_t ctx;
    bs_mem_zero(NULL, &ctx, sizeof(ctx));
    ctx.skip_cp = 1;
    bs_app_installer_deps_t deps;
    bs_mem_zero(NULL, &deps, sizeof(deps));
    deps.home_dir = home;
    deps.applications_dir = apps;
    deps.self_app_path = dmg_app;
    deps.cb_ctx = &ctx;
    deps.is_steam_running_fn = fail_ctx_steam_cb;
    deps.run_cmd_fn = fail_ctx_run_cmd;
    bs_app_installer_t *inst = bs_app_installer_create(&deps);
    if (!inst) return 1;

    int fails = 0;
    char err[256];
    int rc = bs_app_installer_install(inst, err, sizeof(err));
    snprintf(old_bak, sizeof(old_bak), "%s/Blacksmith.app.old.%ld", apps, (long)getpid());
    if (rc != BS_APP_ERR_STAGE_FAILED || !file_equals(sentinel, "EXISTING_WORKING_V1") ||
        access(old_bak, F_OK) == 0) {
        fprintf(stderr, "[FAIL] INST_REPRO_D: swap-fail rc=%d sentinel_intact=%d old_bak_left=%d\n",
                rc, file_equals(sentinel, "EXISTING_WORKING_V1"), access(old_bak, F_OK) == 0);
        fails++;
    }

    /* Successful upgrade swap over existing Blacksmith.app + stale .old.<pid> backup */
    mkdir_p(old_bak);
    ctx.skip_cp = 0;
    rc = bs_app_installer_install(inst, err, sizeof(err));
    if (rc != BS_APP_OK || access(sentinel, F_OK) == 0 || access(old_bak, F_OK) == 0) {
        fprintf(stderr, "[FAIL] INST_UPGRADE_SWAP: rc=%d old_sentinel=%d old_bak_left=%d\n",
                rc, access(sentinel, F_OK) == 0, access(old_bak, F_OK) == 0);
        fails++;
    }

    /* Uninstall /bin/rm -rf failure must propagate error instead of returning BS_APP_OK */
    ctx.fail_rm = 1;
    rc = bs_app_installer_uninstall(inst, err, sizeof(err));
    if (rc == BS_APP_OK) {
        fprintf(stderr, "[FAIL] INST_REPRO_RM: uninstall ignored /bin/rm failure and returned BS_APP_OK\n");
        fails++;
    }
    bs_app_installer_destroy(inst);

    /* Truncated path check: overlong home_dir must never run commands with truncated paths */
    char long_home[490];
    bs_mem_fill(NULL, long_home, 'a', sizeof(long_home) - 1u);
    long_home[0] = '/';
    long_home[sizeof(long_home) - 1u] = '\0';
    bs_mem_zero(NULL, &ctx, sizeof(ctx));
    deps.home_dir = long_home;
    inst = bs_app_installer_create(&deps);
    if (inst) {
        rc = bs_app_installer_uninstall(inst, err, sizeof(err));
        int calls = ctx.cmd_calls;
        bs_app_installer_destroy(inst);
        if (rc != BS_APP_ERR_INVALID || calls != 0) {
            fprintf(stderr, "[FAIL] INST_REPRO_PATH: overlong path rc=%d cmd_calls=%d\n", rc, calls);
            fails++;
        }
    }
    char huge_home[600];
    bs_mem_fill(NULL, huge_home, 'b', sizeof(huge_home) - 1u);
    huge_home[0] = '/';
    huge_home[sizeof(huge_home) - 1u] = '\0';
    deps.home_dir = huge_home;
    if (bs_app_installer_create(&deps) != NULL) {
        fprintf(stderr, "[FAIL] INST_HUGE_HOME: expected NULL for >=512-byte home_dir\n");
        fails++;
    }
    if (fails == 0) {
        printf("[PASS] T5_INSTALLER_SWAP_ERRORS: failed swap rollback + upgrade swap + rm error propagation + path overflow guards exact\n");
    }
    return fails ? 1 : 0;
}

int main(int argc, char **argv) {
    const char *repo_root = (argc > 1) ? argv[1] : ".";
    char tmpl[] = "/tmp/bs_app_test_XXXXXX";
    char *root = mkdtemp(tmpl);
    if (!root) return 1;
    int fails = 0;
    fails += test_vdf_codec(root);
    fails += test_installer_sandbox(root, repo_root);
    fails += test_vdf_overflow_and_validation(root);
    fails += test_vdf_malformed_unclosed_block(root);
    fails += test_installer_atomic_swap_and_errors(root, repo_root);
    char cmd[640];
    snprintf(cmd, sizeof(cmd), "/bin/rm -rf '%s'", root);
    (void)system(cmd);
    printf("BS_APP_INSTALLER_TEST_SUMMARY: fails=%d\n", fails);
    return fails ? 1 : 0;
}
