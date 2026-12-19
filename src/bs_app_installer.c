/*
 * Blacksmith/app/src/bs_app_installer.c
 * Layer-1 opaque deep module for Blacksmith.app installation, NotProton checks,
 * /Applications/Blacksmith.app staging, App-backed runner registration, and rollback.
 *
 * 100% bs_mem_ops host memory ownership, zero mutable globals, all functions <= 80L.
 */
#include "bs_app_installer.h"
#include "bs_app_config.h"
#include "bs_app_layers.h"
#include "bs_app_vdf.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"
#include "bs_shopkeep_patron_manifest.h"

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct bs_app_installer {
    char                       home_dir[512];
    char                       apps_dir[512];
    char                       self_app[512];
    char                       app_data_dir[512];
    char                       tool_id[128];
    char                       runner_id[128];
    char                       display_name[128];
    void                      *cb_ctx;
    bs_app_is_steam_running_fn is_steam_running_fn;
    bs_app_run_cmd_fn          run_cmd_fn;
};

typedef struct bs_app_paths {
    bs_config_paths_t cfg;
    char target_dir[512];
    char target_app[512];
    char app_data_dir[512];
    char patrons_dir[512];
    char config_dir[512];
    char np_support[512];
    char steam_dir[512];
    char compat_root[512];
    char compat_dir[512];
    char vdf_path[512];
    char bak_path[512];
} bs_app_paths_t;

typedef struct app_err_entry {
    int         code;
    const char *text;
} app_err_entry_t;

static const app_err_entry_t kAppErrTable[] = {
    { BS_APP_OK,                    "OK" },
    { BS_APP_ERR_INVALID,           "Invalid installer arguments" },
    { BS_APP_ERR_NOMEM,             "Out of host memory" },
    { BS_APP_ERR_NOTPROTON_MISSING, "NotProton is not active on Steam.app — download & enable NotProton first" },
    { BS_APP_ERR_STEAM_MISSING,     "Steam config.vdf was not found" },
    { BS_APP_ERR_STEAM_RUNNING,     "Steam is currently running (quit Steam first)" },
    { BS_APP_ERR_RUNTIME_MISSING,   "Blacksmith Core Runtime is not installed (install from Runtimes tab)" },
    { BS_APP_ERR_STAGE_FAILED,      "Failed to install Blacksmith.app into /Applications" },
    { BS_APP_ERR_RUNNER_FAILED,     "Failed to register Blacksmith Steam compatibility tool" },
    { BS_APP_ERR_VDF_FAILED,        "Failed to update Steam config.vdf" },
};

const char *bs_app_err_str(int err) {
    for (size_t i = 0u; i < sizeof(kAppErrTable) / sizeof(kAppErrTable[0]); i++) {
        if (kAppErrTable[i].code == err) return kAppErrTable[i].text;
    }
    return "Unknown installer error";
}

static int path_exists(const char *p) { return bs_os_path_exists(p); }

static int path_lexists(const char *p) {
    bs_os_stat_t st;
    return (p && p[0] && bs_os_lstat(p, &st) == 0);
}

static int path_is_dir(const char *p) {
    bs_os_stat_t st;
    return (p && p[0] && bs_os_stat(p, &st) == 0 && st.is_dir);
}

static int app_fmt_path(char *dst, size_t cap, const char *fmt, ...)
    __attribute__((format(printf, 3, 4)));

static int app_fmt_path(char *dst, size_t cap, const char *fmt, ...) {
    if (!dst || cap == 0u || !fmt) return -1;
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(dst, cap, fmt, ap);
    va_end(ap);
    if (n < 0 || (size_t)n >= cap) {
        dst[0] = '\0';
        return -1;
    }
    return 0;
}

static int copy_str_checked(char *dst, size_t cap, const char *src, const char *fallback) {
    const char *s = (src && src[0]) ? src : fallback;
    return app_fmt_path(dst, cap, "%s", s ? s : "");
}

static void set_err(char *buf, size_t cap, const char *msg) {
    if (buf && cap > 0u) snprintf(buf, cap, "%s", msg ? msg : "");
}

static int default_run_cmd(void *cb_ctx, const char *const *argv,
                           char *err_buf, size_t err_cap) {
    (void)cb_ctx;
    if (!argv || !argv[0]) return -1;
    int rc = bs_os_run_cmd(argv);
    if (rc != 0) {
        if (err_buf && err_cap > 0u) {
            snprintf(err_buf, err_cap, "command %s exited with status %d", argv[0], rc);
        }
        return -1;
    }
    return 0;
}

static int exec_cmd(const bs_app_installer_t *inst, const char *const *argv,
                    char *err_buf, size_t err_cap) {
    if (inst->run_cmd_fn) return inst->run_cmd_fn(inst->cb_ctx, argv, err_buf, err_cap);
    return default_run_cmd(NULL, argv, err_buf, err_cap);
}

static int read_first_line(const char *path, char *out, size_t cap) {
    out[0] = '\0';
    bs_os_file_t *f = bs_os_file_open(path, BS_OS_FILE_READ);
    if (!f) return 0;
    int got = (bs_os_file_gets(f, out, cap) == 0);
    (void)bs_os_file_close(f);
    if (!got) { out[0] = '\0'; return 0; }
    size_t n = strlen(out);
    while (n > 0u && (out[n - 1u] == '\n' || out[n - 1u] == '\r')) out[--n] = '\0';
    return n > 0u;
}

static int build_paths(const bs_app_installer_t *inst, bs_app_paths_t *out) {
    bs_mem_zero(NULL, out, sizeof(*out));
    const char *ovr = inst->app_data_dir[0] ? inst->app_data_dir : NULL;
    char sbox_root[512];
    sbox_root[0] = '\0';
    const char *env_home = bs_os_getenv("HOME");
    if (!ovr && (!env_home || strcmp(env_home, inst->home_dir) != 0)) {
        if (app_fmt_path(sbox_root, sizeof(sbox_root),
                         "%s/Library/Application Support/Blacksmith", inst->home_dir) != 0) {
            return BS_APP_ERR_INVALID;
        }
        ovr = sbox_root;
    }
    if (bs_app_config_resolve(ovr, &out->cfg) != BS_APP_OK) return BS_APP_ERR_INVALID;
    if (app_fmt_path(out->app_data_dir, sizeof(out->app_data_dir), "%s", out->cfg.dirs[BS_CONFIG_DIR_BLACKSMITH]) != 0 ||
        app_fmt_path(out->patrons_dir,  sizeof(out->patrons_dir),  "%s", out->cfg.dirs[BS_CONFIG_DIR_PATRONS]) != 0 ||
        app_fmt_path(out->config_dir,   sizeof(out->config_dir),   "%s", out->cfg.dirs[BS_CONFIG_DIR_CONFIG]) != 0 ||
        app_fmt_path(out->target_dir,   sizeof(out->target_dir),   "%s", inst->apps_dir) != 0 ||
        app_fmt_path(out->target_app,   sizeof(out->target_app),   "%s/Blacksmith.app", inst->apps_dir) != 0 ||
        app_fmt_path(out->np_support,  sizeof(out->np_support),  "%s/Library/Application Support/notproton", inst->home_dir) != 0 ||
        app_fmt_path(out->steam_dir,   sizeof(out->steam_dir),   "%s/Library/Application Support/Steam", inst->home_dir) != 0 ||
        app_fmt_path(out->compat_root, sizeof(out->compat_root), "%s/Library/Application Support/Steam/compatibilitytools.d", inst->home_dir) != 0 ||
        app_fmt_path(out->compat_dir,  sizeof(out->compat_dir),  "%s/Library/Application Support/Steam/compatibilitytools.d/%s",
                     inst->home_dir, inst->tool_id) != 0 ||
        app_fmt_path(out->vdf_path,    sizeof(out->vdf_path),    "%s/Library/Application Support/Steam/config/config.vdf", inst->home_dir) != 0 ||
        app_fmt_path(out->bak_path,    sizeof(out->bak_path),    "%s/Library/Application Support/Steam/config/.blacksmith-orig-default", inst->home_dir) != 0) {
        return BS_APP_ERR_INVALID;
    }
    return BS_APP_OK;
}

static int paths_same_bundle(const char *a, const char *b) {
    if (!a || !b || !a[0] || !b[0]) return 0;
    if (strcmp(a, b) == 0) return 1;
    char ra[1024], rb[1024];
    if (bs_os_realpath(a, ra, sizeof(ra)) == 0 &&
        bs_os_realpath(b, rb, sizeof(rb)) == 0) {
        return strcmp(ra, rb) == 0;
    }
    return 0;
}

bs_app_installer_t *bs_app_installer_create(const bs_app_installer_deps_t *deps) {
    if (!deps || !deps->home_dir || !deps->home_dir[0] ||
        !deps->applications_dir || !deps->applications_dir[0] ||
        !deps->self_app_path || !deps->self_app_path[0]) {
        return NULL;
    }
    bs_app_installer_t *inst = (bs_app_installer_t *)bs_mem_host_calloc(NULL, 1u, sizeof(*inst));
    if (!inst) return NULL;
    if (copy_str_checked(inst->home_dir, sizeof(inst->home_dir), deps->home_dir, "") != 0 ||
        copy_str_checked(inst->apps_dir, sizeof(inst->apps_dir), deps->applications_dir, "") != 0 ||
        copy_str_checked(inst->self_app, sizeof(inst->self_app), deps->self_app_path, "") != 0 ||
        copy_str_checked(inst->app_data_dir, sizeof(inst->app_data_dir), deps->app_data_dir, "") != 0 ||
        copy_str_checked(inst->tool_id, sizeof(inst->tool_id), deps->tool_id, "notproton-blacksmith-c4") != 0 ||
        copy_str_checked(inst->runner_id, sizeof(inst->runner_id), deps->runner_id, "11.23-blacksmith-fex") != 0 ||
        copy_str_checked(inst->display_name, sizeof(inst->display_name), deps->display_name, "Blacksmith C4") != 0) {
        bs_app_installer_destroy(inst);
        return NULL;
    }
    inst->cb_ctx = deps->cb_ctx;
    inst->is_steam_running_fn = deps->is_steam_running_fn;
    inst->run_cmd_fn = deps->run_cmd_fn;
    return inst;
}

void bs_app_installer_destroy(bs_app_installer_t *inst) {
    if (!inst) return;
    bs_mem_zero(NULL, inst, sizeof(*inst));
    bs_mem_host_free(NULL, inst);
}

static int file_contains_token(const char *path, const char *needle) {
    if (!path || !path[0] || !needle || !needle[0]) return 0;
    size_t len = 0u;
    void *buf = bs_os_read_file_alloc(NULL, path, 65536u, &len);
    if (!buf) return 0;
    int hit = (bs_mem_find(buf, (uint64_t)len, needle, (uint64_t)strlen(needle)) != NULL);
    bs_mem_host_free(NULL, buf);
    return hit;
}

static int read_plist_string(const char *plist_path, const char *key,
                             char *out, size_t cap) {
    if (!out || cap == 0u) return 0;
    out[0] = '\0';
    if (!plist_path || !plist_path[0] || !key || !key[0]) return 0;
    char key_tag[96];
    if (app_fmt_path(key_tag, sizeof(key_tag), "<key>%s</key>", key) != 0) return 0;
    size_t len = 0u;
    char *buf = (char *)bs_os_read_file_alloc(NULL, plist_path, 65536u, &len);
    if (!buf) return 0;
    const char *kpos = (const char *)bs_mem_find(buf, (uint64_t)len, key_tag, (uint64_t)strlen(key_tag));
    int ok = 0;
    if (kpos) {
        size_t rem = len - (size_t)(kpos - buf);
        const char *sopen = (const char *)bs_mem_find(kpos, (uint64_t)rem, "<string>", 8u);
        if (sopen) {
            const char *val = sopen + 8;
            size_t vrem = len - (size_t)(val - buf);
            const char *sclose = (const char *)bs_mem_find(val, (uint64_t)vrem, "</string>", 9u);
            if (sclose && sclose > val) {
                size_t vn = (size_t)(sclose - val);
                if (vn >= cap) vn = cap - 1u;
                (void)bs_mem_copy(NULL, out, cap, val, vn);
                out[vn] = '\0';
                ok = 1;
            }
        }
    }
    bs_mem_host_free(NULL, buf);
    return ok;
}

static int probe_notproton_state(const bs_app_installer_t *inst,
                                 const bs_app_paths_t *paths,
                                 bs_app_status_t *out) {
    char np_app[768], np_plist[768], np_exec[768], np_bridge[768], np_ver[768];
    char st_app[768], st_dylib[768], st_plist[768], np_script[768];
    if (app_fmt_path(np_app,    sizeof(np_app),    "%s/NotProton.app", inst->apps_dir) != 0 ||
        app_fmt_path(np_plist,  sizeof(np_plist),  "%s/NotProton.app/Contents/Info.plist", inst->apps_dir) != 0 ||
        app_fmt_path(np_exec,   sizeof(np_exec),   "%s/app-executable", paths->np_support) != 0 ||
        app_fmt_path(np_bridge, sizeof(np_bridge), "%s/bridge/aarch64-unix/lsteamclient.so", paths->np_support) != 0 ||
        app_fmt_path(np_ver,    sizeof(np_ver),    "%s/dylib.version", paths->np_support) != 0 ||
        app_fmt_path(st_app,    sizeof(st_app),    "%s/Steam.app", inst->apps_dir) != 0 ||
        app_fmt_path(st_dylib,  sizeof(st_dylib),  "%s/Steam.app/Contents/MacOS/notproton.dylib", inst->apps_dir) != 0 ||
        app_fmt_path(st_plist,  sizeof(st_plist),  "%s/Steam.app/Contents/Info.plist", inst->apps_dir) != 0 ||
        app_fmt_path(np_script, sizeof(np_script), "%s/Contents/Resources/notproton-setup/bs_setup_notproton.py",
                     inst->self_app) != 0) {
        return BS_APP_ERR_INVALID;
    }
    out->steam_app_found        = path_is_dir(st_app);
    out->notproton_app_found    = path_is_dir(np_app) || path_exists(np_exec);
    out->notproton_bridge_ready = path_exists(np_bridge);
    out->notproton_steam_hooked = path_exists(st_dylib) &&
                                  file_contains_token(st_plist, "DYLD_INSERT_LIBRARIES") &&
                                  file_contains_token(st_plist, "notproton.dylib");
    out->notproton_setup_ready  = path_exists(np_script);
    if (app_fmt_path(out->notproton_setup_script, sizeof(out->notproton_setup_script), "%s", np_script) != 0) {
        return BS_APP_ERR_INVALID;
    }
    if (!read_first_line(np_ver, out->notproton_version, sizeof(out->notproton_version))) {
        (void)read_plist_string(np_plist, "CFBundleShortVersionString",
                                out->notproton_version, sizeof(out->notproton_version));
    }
    return BS_APP_OK;
}

static int probe_bundle_and_notproton(const bs_app_installer_t *inst,
                                      const bs_app_paths_t *paths,
                                      bs_app_status_t *out) {
    char rt_root[768], p_wine[768], p_data_wine[768];
    if (app_fmt_path(p_wine, sizeof(p_wine), "%s/Contents/Resources/BlacksmithWINE.app/Contents/SharedSupport/CrossOver/lib/wine",
                     inst->self_app) != 0 ||
        app_fmt_path(p_data_wine, sizeof(p_data_wine), "%s/BlacksmithWINE.app/Contents/SharedSupport/CrossOver/lib/wine",
                     paths->cfg.dirs[BS_CONFIG_DIR_WINE]) != 0) {
        return BS_APP_ERR_INVALID;
    }
    out->bundled_runtime_ready =
        (bs_app_layers_resolve_runtime_dir(paths->app_data_dir, inst->self_app,
                                           rt_root, sizeof(rt_root)) == BS_APP_OK) ? 1 : 0;
    out->bundled_wine_ready = path_is_dir(p_wine);
    out->wine_runner_ready  = path_is_dir(p_data_wine) || out->bundled_wine_ready;
    return probe_notproton_state(inst, paths, out);
}

static int probe_patron_cb(const bs_patron_manifest_t *pm, const char *entry_path, void *user_ctx) {
    (void)entry_path;
    bs_app_status_t *st = (bs_app_status_t *)user_ctx;
    if (!pm || !st) return 0;
    st->installed_patrons_count++;
    if (strcmp(pm->stem, "overlay") == 0) st->overlay_patron_installed = 1;
    for (uint32_t i = 0u; i < pm->provides_count; i++) {
        if (strcmp(pm->provides[i], "feature.overlay") == 0) {
            st->overlay_patron_installed = 1;
            break;
        }
    }
    return 0;
}

static void probe_installed_patrons(const char *patrons_dir, bs_app_status_t *out) {
    out->patrons_dir_ready = path_is_dir(patrons_dir);
    out->installed_patrons_count = 0u;
    out->overlay_patron_installed = 0;
    if (!out->patrons_dir_ready) return;
    (void)bs_shopkeep_patron_scan_dir(patrons_dir, probe_patron_cb, out);
}

int bs_app_installer_probe(const bs_app_installer_t *inst, bs_app_status_t *out) {
    if (!inst || !out) return BS_APP_ERR_INVALID;
    bs_mem_zero(NULL, out, sizeof(*out));
    bs_app_paths_t paths;
    if (build_paths(inst, &paths) != BS_APP_OK) return BS_APP_ERR_INVALID;
    if (app_fmt_path(out->target_app_path, sizeof(out->target_app_path), "%s", paths.target_app) != 0 ||
        app_fmt_path(out->compat_tool_dir, sizeof(out->compat_tool_dir), "%s", paths.compat_dir) != 0 ||
        app_fmt_path(out->patrons_dir_path, sizeof(out->patrons_dir_path), "%s", paths.patrons_dir) != 0 ||
        app_fmt_path(out->app_data_dir, sizeof(out->app_data_dir), "%s", paths.app_data_dir) != 0) {
        return BS_APP_ERR_INVALID;
    }

    out->app_in_applications = path_is_dir(paths.target_app);
    out->running_from_applications = paths_same_bundle(inst->self_app, paths.target_app);
    if (probe_bundle_and_notproton(inst, &paths, out) != BS_APP_OK) return BS_APP_ERR_INVALID;
    probe_installed_patrons(paths.patrons_dir, out);

    out->steam_dir_found = path_is_dir(paths.steam_dir);
    out->steam_config_found = path_exists(paths.vdf_path);
    out->steam_running = inst->is_steam_running_fn ? (inst->is_steam_running_fn(inst->cb_ctx) != 0) : 0;

    char p[768], p_vdf[768], p_man[768], app_root_file[768], app_root_val[768], want_rt[768];
    if (app_fmt_path(p, sizeof(p), "%s/run", paths.compat_dir) != 0 ||
        app_fmt_path(p_vdf, sizeof(p_vdf), "%s/compatibilitytool.vdf", paths.compat_dir) != 0 ||
        app_fmt_path(p_man, sizeof(p_man), "%s/toolmanifest.vdf", paths.compat_dir) != 0 ||
        app_fmt_path(app_root_file, sizeof(app_root_file), "%s/app-root", paths.compat_dir) != 0) {
        return BS_APP_ERR_INVALID;
    }
    if (bs_app_layers_resolve_runtime_dir(paths.app_data_dir, paths.target_app,
                                          want_rt, sizeof(want_rt)) != BS_APP_OK) {
        if (app_fmt_path(want_rt, sizeof(want_rt), "%s/Contents/Resources/runtime", paths.target_app) != 0) {
            return BS_APP_ERR_INVALID;
        }
    }
    out->compat_tool_registered = path_exists(p) && path_exists(p_vdf) && path_exists(p_man);
    if (read_first_line(app_root_file, app_root_val, sizeof(app_root_val))) {
        out->compat_points_to_app = paths_same_bundle(app_root_val, want_rt);
    }
    out->runner_registered = out->compat_tool_registered && out->compat_points_to_app &&
                             out->wine_runner_ready;

    int has_def = 0;
    if (out->steam_config_found &&
        bs_app_vdf_read_default_compat(paths.vdf_path, out->steam_default_name,
                                       sizeof(out->steam_default_name), &has_def) == BS_APP_VDF_OK) {
        out->steam_default_is_blacksmith = (has_def && strcmp(out->steam_default_name, inst->tool_id) == 0);
    }
    out->has_default_backup = path_exists(paths.bak_path);
    return BS_APP_OK;
}

static int swap_staged_bundle(const bs_app_installer_t *inst,
                              const char *target_app, const char *stage,
                              char *err_buf, size_t err_cap) {
    int had_existing = path_lexists(target_app);
    char backup_old[768];
    backup_old[0] = '\0';
    if (had_existing) {
        if (app_fmt_path(backup_old, sizeof(backup_old),
                         "%s.old.%u", target_app, (unsigned)bs_os_pid()) != 0) {
            set_err(err_buf, err_cap, "Backup bundle path exceeds maximum length");
            return BS_APP_ERR_INVALID;
        }
        if (path_lexists(backup_old)) {
            const char *rm_stale[] = { "/bin/rm", "-rf", backup_old, NULL };
            if (exec_cmd(inst, rm_stale, err_buf, err_cap) != 0) {
                return BS_APP_ERR_STAGE_FAILED;
            }
        }
        if (bs_os_rename(target_app, backup_old) != 0) {
            set_err(err_buf, err_cap, "Failed to back up existing Blacksmith.app before swap");
            return BS_APP_ERR_STAGE_FAILED;
        }
    }
    if (bs_os_rename(stage, target_app) != 0) {
        if (had_existing) (void)bs_os_rename(backup_old, target_app);
        set_err(err_buf, err_cap, "Failed to move staged Blacksmith.app into place");
        return BS_APP_ERR_STAGE_FAILED;
    }
    if (had_existing) {
        const char *rm_bak[] = { "/bin/rm", "-rf", backup_old, NULL };
        (void)exec_cmd(inst, rm_bak, NULL, 0u);
    }
    return BS_APP_OK;
}

static int stage_app_bundle(const bs_app_installer_t *inst, const char *target_dir,
                            const char *target_app, char *err_buf, size_t err_cap) {
    if (paths_same_bundle(inst->self_app, target_app)) return BS_APP_OK;
    if (bs_os_mkdir_p(target_dir) != 0) {
        set_err(err_buf, err_cap, "Unable to access Applications folder");
        return BS_APP_ERR_STAGE_FAILED;
    }
    char stage[768];
    if (app_fmt_path(stage, sizeof(stage), "%s/.Blacksmith.app.staging.%u",
                     target_dir, (unsigned)bs_os_pid()) != 0) {
        set_err(err_buf, err_cap, "Staging path exceeds maximum length");
        return BS_APP_ERR_INVALID;
    }
    const char *rm_stage[] = { "/bin/rm", "-rf", stage, NULL };
    if (path_lexists(stage) && exec_cmd(inst, rm_stage, err_buf, err_cap) != 0) {
        return BS_APP_ERR_STAGE_FAILED;
    }
    const char *cp_clone[] = { "/bin/cp", "-cR", inst->self_app, stage, NULL };
    if (exec_cmd(inst, cp_clone, NULL, 0u) != 0) {
        (void)exec_cmd(inst, rm_stage, NULL, 0u);
        const char *cp_full[] = { "/bin/cp", "-R", inst->self_app, stage, NULL };
        if (exec_cmd(inst, cp_full, err_buf, err_cap) != 0) {
            (void)exec_cmd(inst, rm_stage, NULL, 0u);
            return BS_APP_ERR_STAGE_FAILED;
        }
    }
    int rc = swap_staged_bundle(inst, target_app, stage, err_buf, err_cap);
    if (rc != BS_APP_OK) {
        (void)exec_cmd(inst, rm_stage, NULL, 0u);
    }
    return rc;
}

static int register_compat_tool(const bs_app_installer_t *inst,
                                const bs_app_paths_t *paths,
                                char *err_buf, size_t err_cap) {
    char rt_dir[768], src_run[768], src_man[768], dst_run[768], dst_man[768];
    char dst_vdf[768], dst_ar[768], dst_keep[768], stale[768];
    if (bs_app_layers_resolve_runtime_dir(paths->app_data_dir, paths->target_app,
                                          rt_dir, sizeof(rt_dir)) != BS_APP_OK) {
        if (app_fmt_path(rt_dir, sizeof(rt_dir), "%s/Contents/Resources/runtime", paths->target_app) != 0) {
            set_err(err_buf, err_cap, "Compatibility tool path exceeds maximum length");
            return BS_APP_ERR_INVALID;
        }
    }
    if (app_fmt_path(src_run, sizeof(src_run), "%s/steam-tool/run", rt_dir) != 0 ||
        app_fmt_path(src_man, sizeof(src_man), "%s/steam-tool/toolmanifest.vdf", rt_dir) != 0 ||
        app_fmt_path(dst_run, sizeof(dst_run), "%s/run", paths->compat_dir) != 0 ||
        app_fmt_path(dst_man, sizeof(dst_man), "%s/toolmanifest.vdf", paths->compat_dir) != 0 ||
        app_fmt_path(dst_vdf, sizeof(dst_vdf), "%s/compatibilitytool.vdf", paths->compat_dir) != 0 ||
        app_fmt_path(dst_ar, sizeof(dst_ar), "%s/app-root", paths->compat_dir) != 0 ||
        app_fmt_path(dst_keep, sizeof(dst_keep), "%s/.keep-blacksmith", paths->compat_dir) != 0) {
        set_err(err_buf, err_cap, "Compatibility tool path exceeds maximum length");
        return BS_APP_ERR_INVALID;
    }
    if (bs_os_mkdir_p(paths->compat_dir) != 0 ||
        bs_os_copy_file(src_run, dst_run) != 0 ||
        bs_os_chmod(dst_run, 0755u) != 0 ||
        bs_os_copy_file(src_man, dst_man) != 0) {
        set_err(err_buf, err_cap, "Failed to copy Blacksmith Steam compatibility tool shim");
        return BS_APP_ERR_RUNNER_FAILED;
    }

    char vdf_body[512], ar_body[800], keep_body[256];
    int vn = snprintf(vdf_body, sizeof(vdf_body),
                      "\"compatibilitytools\"\n{\n  \"compat_tools\"\n  {\n    \"%s\"\n    {\n"
                      "      \"install_path\" \".\"\n      \"display_name\" \"%s\"\n"
                      "      \"from_oslist\" \"windows\"\n      \"to_oslist\" \"macos\"\n"
                      "    }\n  }\n}\n",
                      inst->tool_id, inst->display_name);
    int an = snprintf(ar_body, sizeof(ar_body), "%s\n", rt_dir);
    int kn = snprintf(keep_body, sizeof(keep_body),
                      "Custom %s (Shopkeep direct Metal 4 compatibility tool).\n",
                      inst->display_name);
    if (vn <= 0 || (size_t)vn >= sizeof(vdf_body) ||
        an <= 0 || (size_t)an >= sizeof(ar_body) ||
        kn <= 0 || (size_t)kn >= sizeof(keep_body) ||
        bs_os_write_file_atomic(dst_vdf, vdf_body, (size_t)vn) != 0 ||
        bs_os_write_file_atomic(dst_ar, ar_body, (size_t)an) != 0 ||
        bs_os_write_file_atomic(dst_keep, keep_body, (size_t)kn) != 0) {
        set_err(err_buf, err_cap, "Failed to write Steam compatibility tool metadata");
        return BS_APP_ERR_RUNNER_FAILED;
    }

    if (app_fmt_path(stale, sizeof(stale), "%s/notproton-runner", paths->compat_dir) == 0) {
        (void)bs_os_remove_tree(stale);
    }
    if (app_fmt_path(stale, sizeof(stale), "%s/bs_pe_probe.py", paths->compat_dir) == 0) {
        (void)bs_os_unlink(stale);
    }
    return BS_APP_OK;
}

int bs_app_installer_install(bs_app_installer_t *inst, char *err_buf, size_t err_cap) {
    if (!inst) return BS_APP_ERR_INVALID;
    set_err(err_buf, err_cap, "");
    bs_app_status_t st;
    int rc = bs_app_installer_probe(inst, &st);
    if (rc != BS_APP_OK) return rc;
    if (!st.steam_config_found)     { set_err(err_buf, err_cap, bs_app_err_str(BS_APP_ERR_STEAM_MISSING));     return BS_APP_ERR_STEAM_MISSING; }
    if (!st.notproton_steam_hooked) { set_err(err_buf, err_cap, bs_app_err_str(BS_APP_ERR_NOTPROTON_MISSING)); return BS_APP_ERR_NOTPROTON_MISSING; }
    if (st.steam_running)           { set_err(err_buf, err_cap, bs_app_err_str(BS_APP_ERR_STEAM_RUNNING));     return BS_APP_ERR_STEAM_RUNNING; }
    if (!st.bundled_runtime_ready) {
        set_err(err_buf, err_cap, bs_app_err_str(BS_APP_ERR_RUNTIME_MISSING));
        return BS_APP_ERR_RUNTIME_MISSING;
    }

    bs_app_paths_t paths;
    if (build_paths(inst, &paths) != BS_APP_OK) {
        set_err(err_buf, err_cap, "Installer path exceeds maximum length");
        return BS_APP_ERR_INVALID;
    }
    rc = stage_app_bundle(inst, paths.target_dir, paths.target_app, err_buf, err_cap);
    if (rc != BS_APP_OK) return rc;

    /* Ensure empty-by-default App Data Root folders exist (0 Patrons/Shelves/Casts is valid). */
    if (bs_app_layers_ensure_dirs(paths.app_data_dir) != BS_APP_OK) {
        set_err(err_buf, err_cap, "Unable to create Blacksmith App Data folders");
        return BS_APP_ERR_STAGE_FAILED;
    }

    /* Seed user-editable patrons.conf once (never overwrite existing user load order on upgrade). */
    char dst_conf[768], src_conf[768];
    if (app_fmt_path(dst_conf, sizeof(dst_conf), "%s/patrons.conf", paths.config_dir) == 0 &&
        app_fmt_path(src_conf, sizeof(src_conf), "%s/Contents/Resources/patrons.conf", paths.target_app) == 0 &&
        !path_exists(dst_conf) && path_exists(src_conf)) {
        size_t clen = 0u;
        void *cbuf = bs_os_read_file_alloc(NULL, src_conf, 65536u, &clen);
        if (cbuf && clen > 0u) (void)bs_os_write_file_atomic(dst_conf, cbuf, clen);
        bs_mem_host_free(NULL, cbuf);
    }

    rc = register_compat_tool(inst, &paths, err_buf, err_cap);
    if (rc != BS_APP_OK) return rc;
    if (bs_app_vdf_set_default_compat(paths.vdf_path, paths.bak_path, inst->tool_id) != BS_APP_VDF_OK) {
        set_err(err_buf, err_cap, bs_app_err_str(BS_APP_ERR_VDF_FAILED));
        return BS_APP_ERR_VDF_FAILED;
    }
    return BS_APP_OK;
}

int bs_app_installer_uninstall(bs_app_installer_t *inst, char *err_buf, size_t err_cap) {
    if (!inst) return BS_APP_ERR_INVALID;
    set_err(err_buf, err_cap, "");
    bs_app_status_t st;
    int rc = bs_app_installer_probe(inst, &st);
    if (rc != BS_APP_OK) return rc;
    if (st.steam_running) {
        set_err(err_buf, err_cap, bs_app_err_str(BS_APP_ERR_STEAM_RUNNING));
        return BS_APP_ERR_STEAM_RUNNING;
    }
    bs_app_paths_t paths;
    char runner_dir[768], bridge_dir[768];
    if (build_paths(inst, &paths) != BS_APP_OK ||
        app_fmt_path(runner_dir, sizeof(runner_dir), "%s/runners/crossover-%s",
                     paths.np_support, inst->runner_id) != 0 ||
        app_fmt_path(bridge_dir, sizeof(bridge_dir), "%s/bridge/wine/%s",
                     paths.np_support, inst->runner_id) != 0) {
        set_err(err_buf, err_cap, "Uninstall path exceeds maximum length");
        return BS_APP_ERR_INVALID;
    }
    if (st.steam_config_found && st.has_default_backup) {
        if (bs_app_vdf_restore_default_compat(paths.vdf_path, paths.bak_path) != BS_APP_VDF_OK) {
            set_err(err_buf, err_cap, bs_app_err_str(BS_APP_ERR_VDF_FAILED));
            return BS_APP_ERR_VDF_FAILED;
        }
    } else if (st.steam_config_found && st.steam_default_is_blacksmith) {
        if (bs_app_vdf_clear_default_compat_if_matches(paths.vdf_path, inst->tool_id) != BS_APP_VDF_OK) {
            set_err(err_buf, err_cap, bs_app_err_str(BS_APP_ERR_VDF_FAILED));
            return BS_APP_ERR_VDF_FAILED;
        }
    }
    char vkd3d_guard[768];
    int keep_vkd3d = (app_fmt_path(vkd3d_guard, sizeof(vkd3d_guard), "%s/bin/vkd3d", paths.compat_dir) == 0 &&
                      path_lexists(vkd3d_guard));
    if (keep_vkd3d) {
        static const char *const kFiles[5] = {
            "run", "toolmanifest.vdf", "compatibilitytool.vdf", "app-root", ".keep-blacksmith"
        };
        for (size_t i = 0u; i < 5u; i++) {
            char f[768];
            if (app_fmt_path(f, sizeof(f), "%s/%s", paths.compat_dir, kFiles[i]) == 0) {
                (void)bs_os_unlink(f);
            }
        }
        const char *rm_np[] = { "/bin/rm", "-rf", runner_dir, bridge_dir, NULL };
        (void)exec_cmd(inst, rm_np, NULL, 0u);
        return BS_APP_OK;
    }
    const char *rm_argv[] = { "/bin/rm", "-rf", paths.compat_dir, runner_dir, bridge_dir, NULL };
    if (exec_cmd(inst, rm_argv, err_buf, err_cap) != 0) {
        if (!err_buf || !err_buf[0]) {
            set_err(err_buf, err_cap, "Failed to remove Blacksmith runner files");
        }
        return BS_APP_ERR_RUNNER_FAILED;
    }
    return BS_APP_OK;
}
