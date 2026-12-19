/*
 * Blacksmith/app/include/bs_app_installer.h
 * Layer-1 opaque deep module owning NotProton detection, /Applications/Blacksmith.app
 * staging, App-backed Steam compat tool registration, and Steam default rollback.
 *
 * ZERO AppKit, Metal, or Forge coupling; ZERO static inline functions;
 * ZERO mutable globals; explicit DI via bs_app_installer_deps_t.
 */
#ifndef BS_APP_INSTALLER_H
#define BS_APP_INSTALLER_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct bs_app_installer bs_app_installer_t;

typedef enum bs_app_err {
    BS_APP_OK                    = 0,
    BS_APP_ERR_INVALID           = -1,
    BS_APP_ERR_NOMEM             = -2,
    BS_APP_ERR_NOTPROTON_MISSING = -3,
    BS_APP_ERR_STEAM_MISSING     = -4,
    BS_APP_ERR_STEAM_RUNNING     = -5,
    BS_APP_ERR_RUNTIME_MISSING   = -6,
    BS_APP_ERR_STAGE_FAILED      = -7,
    BS_APP_ERR_RUNNER_FAILED     = -8,
    BS_APP_ERR_VDF_FAILED        = -9
} bs_app_err_t;

typedef int (*bs_app_is_steam_running_fn)(void *cb_ctx);
typedef int (*bs_app_run_cmd_fn)(void *cb_ctx, const char *const *argv,
                                 char *err_buf, size_t err_cap);

typedef struct bs_app_installer_deps {
    const char                 *home_dir;            /* Required (e.g. $HOME or sandbox dir) */
    const char                 *applications_dir;    /* Required (e.g. /Applications or sandbox) */
    const char                 *self_app_path;       /* Path to running Blacksmith.app bundle */
    const char                 *tool_id;             /* NULL -> "notproton-blacksmith-c4" */
    const char                 *runner_id;           /* NULL -> "11.23-blacksmith-fex" */
    const char                 *display_name;        /* NULL -> "Blacksmith C4" */
    void                       *cb_ctx;
    bs_app_is_steam_running_fn  is_steam_running_fn; /* Optional; NULL -> assumes not running */
    bs_app_run_cmd_fn           run_cmd_fn;          /* Optional; NULL -> posix_spawn default */
    const char                 *app_data_dir;        /* Optional App Data Root override */
} bs_app_installer_deps_t;

typedef struct bs_app_status {
    int  app_in_applications;       /* 1 if /Applications/Blacksmith.app exists */
    int  running_from_applications; /* 1 if self_app_path == target Applications app */
    int  bundled_runtime_ready;     /* 1 if self_app_path has runtime/bin + steam-tool */
    int  bundled_wine_ready;        /* 1 if self_app_path has Resources/BlacksmithWINE.app */
    int  notproton_app_found;       /* 1 if NotProton.app or app-executable is present */
    int  notproton_bridge_ready;    /* 1 if NotProton lsteamclient bridge + run shim exist */
    int  steam_dir_found;           /* 1 if Steam Application Support dir exists */
    int  steam_config_found;        /* 1 if Steam config/config.vdf exists */
    int  steam_running;             /* 1 if Steam process is currently running */
    int  compat_tool_registered;    /* 1 if compatibilitytools.d/<tool_id>/run exists */
    int  compat_points_to_app;      /* 1 if compat tool app-root points to target app */
    int  runner_registered;         /* 1 if notproton/runners/crossover-<runner_id> exists */
    int  steam_default_is_blacksmith; /* 1 if CompatToolMapping["0"] == tool_id */
    int  has_default_backup;        /* 1 if prior Steam default backup is saved */
    char     steam_default_name[128];
    char     target_app_path[512];
    char     compat_tool_dir[512];
    int      patrons_dir_ready;       /* 1 if <app_data_dir>/Patrons exists */
    uint32_t installed_patrons_count; /* Count of valid .patron/.dylib bundles (0 is valid) */
    int      overlay_patron_installed;/* 1 if any installed Patron provides "feature.overlay" (Recommended) */
    char     patrons_dir_path[512];   /* <app_data_dir>/Patrons */
    int      wine_runner_ready;       /* 1 if <app_data_dir>/Runners/BlacksmithWINE.app (or bundled Wine) exists */
    char     app_data_dir[512];       /* Canonical empty-by-default App Data Root */
    int      steam_app_found;         /* 1 if <apps_dir>/Steam.app exists */
    int      notproton_steam_hooked;  /* 1 if Steam.app has notproton.dylib + Info.plist DYLD_INSERT_LIBRARIES */
    int      notproton_setup_ready;   /* 1 if Contents/Resources/notproton-setup/bs_setup_notproton.py exists */
    char     notproton_version[32];   /* Deployed dylib.version or NotProton.app CFBundleShortVersionString */
    char     notproton_setup_script[512]; /* <self_app>/Contents/Resources/notproton-setup/bs_setup_notproton.py */
} bs_app_status_t;

bs_app_installer_t *bs_app_installer_create(const bs_app_installer_deps_t *deps);
void                bs_app_installer_destroy(bs_app_installer_t *inst);

int bs_app_installer_probe(const bs_app_installer_t *inst, bs_app_status_t *out_status);
int bs_app_installer_install(bs_app_installer_t *inst, char *err_buf, size_t err_cap);
int bs_app_installer_uninstall(bs_app_installer_t *inst, char *err_buf, size_t err_cap);
const char *bs_app_err_str(int err);

#ifdef __cplusplus
}
#endif

#endif /* BS_APP_INSTALLER_H */
