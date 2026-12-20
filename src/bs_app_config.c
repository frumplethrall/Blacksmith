/*
 * BlacksmithApp/src/bs_app_config.c
 * Pure-C23 Universal Configuration Manager bridge for BlacksmithApp.
 * 100% Bellows memory/OS + `bs_shopkeep_config_*` (`blacksmith.bsmith`).
 */
#include "bs_app_config.h"
#include "bs_app_installer.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"
#include "bs_forge_temper_contract.h"
#include "bs_shopkeep_config.h"

#include <stdio.h>
#include <string.h>

static const char *const kAppCfgEnv[BS_CONFIG_DIR_COUNT][2] = {
    { "BLACKSMITH_DIR", "BLACKSMITH_APP_DATA_DIR" }, { "BLACKSMITH_PATRONS_DIR", NULL },
    { "BLACKSMITH_FORGE_DIR", "BLACKSMITH_RUNTIME_DIR" }, { "BLACKSMITH_LOGS_DIR", NULL },
    { "BLACKSMITH_WINE_DIR", NULL }, { "BLACKSMITH_CONFIG_DIR", NULL },
    { "BLACKSMITH_SHELVES_DIR", NULL }, { "BLACKSMITH_CASTS_DIR", NULL },
    { "BLACKSMITH_SDK_DIR", NULL }, { "BLACKSMITH_CACHE_DIR", NULL },
};

static int cfg_strip_same(const char *a, const char *b) {
    if (!a || !b) return 0;
    size_t al = strlen(a), bl = strlen(b);
    while (al > 1u && a[al - 1u] == '/') al--;
    while (bl > 1u && b[bl - 1u] == '/') bl--;
    return (al == bl && al > 0u && bs_mem_cmp(a, b, al) == 0);
}

int bs_app_config_resolve(const char *app_data_override, bs_config_paths_t *out) {
    if (!out) return BS_APP_ERR_INVALID;
    bs_config_paths_t live;
    if (bs_shopkeep_config_resolve(NULL, &live) == BS_CONFIG_OK &&
        (!app_data_override || !app_data_override[0] ||
         cfg_strip_same(app_data_override, live.dirs[BS_CONFIG_DIR_BLACKSMITH]))) {
        (void)bs_mem_copy(NULL, out, sizeof(*out), &live, sizeof(live));
        return BS_APP_OK;
    }
    if (!app_data_override || !app_data_override[0]) return BS_APP_ERR_INVALID;
    bs_config_paths_t ov;
    (void)bs_mem_zero(NULL, &ov, sizeof(ov));
    int n = snprintf(ov.config_file, sizeof(ov.config_file), "%s/Config/blacksmith.conf", app_data_override);
    size_t len = strlen(app_data_override);
    if (n <= 0 || (size_t)n >= sizeof(ov.config_file) || len >= BS_CONFIG_PATH_MAX) return BS_APP_ERR_INVALID;
    (void)bs_mem_copy(NULL, ov.dirs[BS_CONFIG_DIR_BLACKSMITH], BS_CONFIG_PATH_MAX, app_data_override, len);
    return (bs_shopkeep_config_resolve(&ov, out) == BS_CONFIG_OK) ? BS_APP_OK : BS_APP_ERR_INVALID;
}

void bs_app_config_apply_env(const bs_config_paths_t *cfg) {
    if (!cfg) return;
    for (uint32_t i = 0u; i < BS_CONFIG_DIR_COUNT; i++) {
        int custom = (cfg->custom_mask & BS_CONFIG_CUSTOM_BIT(i)) != 0u && cfg->dirs[i][0] != '\0';
        if (custom) (void)bs_os_setenv(kAppCfgEnv[i][0], cfg->dirs[i], 1);
        else (void)bs_os_unsetenv(kAppCfgEnv[i][0]);
        if (kAppCfgEnv[i][1]) (void)bs_os_unsetenv(kAppCfgEnv[i][1]);
    }
    if (cfg->win_gpu_temper[0] != '\0') (void)bs_os_setenv("BLACKSMITH_WIN_GPU_TEMPER", cfg->win_gpu_temper, 1);
    else (void)bs_os_unsetenv("BLACKSMITH_WIN_GPU_TEMPER");
}

int bs_app_config_sync_steam_root(const bs_config_paths_t *cfg, const char *home_dir, const char *tool_id_or_null) {
    if (!cfg) return BS_APP_ERR_INVALID;
    const char *home = (home_dir && home_dir[0]) ? home_dir : bs_os_getenv("HOME");
    const char *tid  = (tool_id_or_null && tool_id_or_null[0]) ? tool_id_or_null : "notproton-blacksmith-c4";
    const char *fdir = cfg->dirs[BS_CONFIG_DIR_FORGE];
    if (!home || !home[0] || !fdir[0]) return BS_APP_OK;
    char cdir[768], run_p[768], ar_p[768], r_bin[768], ar_body[600];
    if (snprintf(cdir, sizeof(cdir), "%s/Library/Application Support/Steam/compatibilitytools.d/%s", home, tid) >= (int)sizeof(cdir) ||
        snprintf(run_p, sizeof(run_p), "%s/run", cdir) >= (int)sizeof(run_p) ||
        snprintf(ar_p, sizeof(ar_p), "%s/app-root", cdir) >= (int)sizeof(ar_p) ||
        snprintf(r_bin, sizeof(r_bin), "%s/bin/bs_shopkeep_runner", fdir) >= (int)sizeof(r_bin)) return BS_APP_ERR_INVALID;
    if (!bs_os_path_exists(run_p) || !bs_os_path_exists(r_bin)) return BS_APP_OK;
    int an = snprintf(ar_body, sizeof(ar_body), "%s\n", fdir);
    return (an > 0 && (size_t)an < sizeof(ar_body) && bs_os_write_file_atomic(ar_p, ar_body, (size_t)an) == 0)
               ? BS_APP_OK : BS_APP_ERR_RUNNER_FAILED;
}

static void cfg_set_err(char *buf, size_t cap, const char *msg) {
    if (buf && cap > 0u) (void)snprintf(buf, cap, "%s", msg ? msg : "");
}

static int cfg_default_root(const char *home_or_null, char *out, size_t cap) {
    const char *h = (home_or_null && home_or_null[0]) ? home_or_null : bs_os_getenv("HOME");
    if (!h || !h[0]) return BS_APP_ERR_INVALID;
    size_t hl = strlen(h);
    while (hl > 1u && h[hl - 1u] == '/') hl--;
    int n = snprintf(out, cap, "%.*s/Library/Application Support/Blacksmith", (int)hl, h);
    return (n > 0 && (size_t)n < cap) ? BS_APP_OK : BS_APP_ERR_INVALID;
}

static int cfg_commit_and_sync(const char *conf_arg, const char *conf, const bs_config_paths_t *cur,
                               const char *home_or_null, bs_config_paths_t *out, char *err, size_t ecap) {
    if (bs_shopkeep_config_save_file(conf_arg, cur) != BS_CONFIG_OK) {
        cfg_set_err(err, ecap, "Failed to save blacksmith.conf");
        return BS_APP_ERR_STAGE_FAILED;
    }
    if (bs_shopkeep_config_load_file(conf, out) != BS_CONFIG_OK) {
        cfg_set_err(err, ecap, "Failed to reload blacksmith.conf");
        return BS_APP_ERR_STAGE_FAILED;
    }
    if (bs_shopkeep_config_ensure_dirs(out) != BS_CONFIG_OK) {
        cfg_set_err(err, ecap, "Saved config, but unable to create one or more folders");
        return BS_APP_ERR_STAGE_FAILED;
    }
    if (!conf_arg || !conf_arg[0]) bs_app_config_apply_env(out);
    (void)bs_app_config_sync_steam_root(out, home_or_null, NULL);
    return BS_APP_OK;
}

int bs_app_config_set_dir(const char *conf_path_or_null, bs_config_dir_kind_t kind, const char *new_path_or_null,
                          const char *home_dir_or_null, bs_config_paths_t *out, char *err_buf, size_t err_cap) {
    cfg_set_err(err_buf, err_cap, "");
    if (!out || (uint32_t)kind >= BS_CONFIG_DIR_COUNT) { cfg_set_err(err_buf, err_cap, "Invalid folder slot"); return BS_APP_ERR_INVALID; }
    char conf[BS_CONFIG_PATH_MAX];
    if (conf_path_or_null && conf_path_or_null[0]) (void)snprintf(conf, sizeof(conf), "%s", conf_path_or_null);
    else if (bs_shopkeep_config_default_file(conf, sizeof(conf)) != BS_CONFIG_OK) return BS_APP_ERR_INVALID;
    bs_config_paths_t cur;
    (void)bs_shopkeep_config_load_file(conf, &cur);
    for (uint32_t i = 1u; i < BS_CONFIG_DIR_COUNT; i++) {
        if ((cur.custom_mask & BS_CONFIG_CUSTOM_BIT(i)) == 0u) cur.dirs[i][0] = '\0';
    }
    if (new_path_or_null && new_path_or_null[0]) {
        if (new_path_or_null[0] != '/' && new_path_or_null[0] != '~') {
            cfg_set_err(err_buf, err_cap, "Folder path must be absolute");
            return BS_APP_ERR_INVALID;
        }
        int n = snprintf(cur.dirs[kind], BS_CONFIG_PATH_MAX, "%s", new_path_or_null);
        if (n <= 0 || (size_t)n >= BS_CONFIG_PATH_MAX) { cfg_set_err(err_buf, err_cap, "Folder path too long"); return BS_APP_ERR_INVALID; }
    } else if (kind == BS_CONFIG_DIR_BLACKSMITH) {
        if (cfg_default_root(home_dir_or_null, cur.dirs[0], BS_CONFIG_PATH_MAX) != BS_APP_OK) return BS_APP_ERR_INVALID;
    } else {
        cur.dirs[kind][0] = '\0';
    }
    return cfg_commit_and_sync(conf_path_or_null, conf, &cur, home_dir_or_null, out, err_buf, err_cap);
}

int bs_app_config_set_win_gpu_temper(const char *conf_path_or_null, const char *preset_id_or_null,
                                     const char *home_dir_or_null, bs_config_paths_t *out,
                                     char *err_buf, size_t err_cap) {
    cfg_set_err(err_buf, err_cap, "");
    if (!out) { cfg_set_err(err_buf, err_cap, "Invalid config output"); return BS_APP_ERR_INVALID; }
    char conf[BS_CONFIG_PATH_MAX];
    if (conf_path_or_null && conf_path_or_null[0]) (void)snprintf(conf, sizeof(conf), "%s", conf_path_or_null);
    else if (bs_shopkeep_config_default_file(conf, sizeof(conf)) != BS_CONFIG_OK) return BS_APP_ERR_INVALID;
    bs_config_paths_t cur;
    (void)bs_shopkeep_config_load_file(conf, &cur);
    for (uint32_t i = 1u; i < BS_CONFIG_DIR_COUNT; i++) {
        if ((cur.custom_mask & BS_CONFIG_CUSTOM_BIT(i)) == 0u) cur.dirs[i][0] = '\0';
    }
    if (!preset_id_or_null || !preset_id_or_null[0] || strcmp(preset_id_or_null, "auto") == 0) {
        cur.win_gpu_temper[0] = '\0';
    } else {
        bs_forge_temper_contract_v1_t vt;
        (void)bs_mem_zero(NULL, &vt, sizeof(vt));
        bs_temper_win_gpu_preset_t list[8];
        uint32_t n = (bs_forge_temper_resolve_v1(&vt) == 0 && vt.list_win_gpu_presets)
                         ? vt.list_win_gpu_presets(list, 8u) : 0u;
        int found = 0;
        for (uint32_t i = 0u; i < n; i++) {
            if (strcmp(list[i].win_gpu_id, preset_id_or_null) == 0) { found = 1; break; }
        }
        if (!found) { cfg_set_err(err_buf, err_cap, "Unknown Windows GPU Temper preset"); return BS_APP_ERR_INVALID; }
        (void)snprintf(cur.win_gpu_temper, sizeof(cur.win_gpu_temper), "%s", preset_id_or_null);
    }
    return cfg_commit_and_sync(conf_path_or_null, conf, &cur, home_dir_or_null, out, err_buf, err_cap);
}

int bs_app_config_reset_all(const char *conf_path_or_null, const char *home_dir_or_null,
                            bs_config_paths_t *out, char *err_buf, size_t err_cap) {
    cfg_set_err(err_buf, err_cap, "");
    if (!out) return BS_APP_ERR_INVALID;
    char conf[BS_CONFIG_PATH_MAX];
    if (conf_path_or_null && conf_path_or_null[0]) (void)snprintf(conf, sizeof(conf), "%s", conf_path_or_null);
    else if (bs_shopkeep_config_default_file(conf, sizeof(conf)) != BS_CONFIG_OK) return BS_APP_ERR_INVALID;
    bs_config_paths_t cur;
    (void)bs_mem_zero(NULL, &cur, sizeof(cur));
    if (cfg_default_root(home_dir_or_null, cur.dirs[0], BS_CONFIG_PATH_MAX) != BS_APP_OK) return BS_APP_ERR_INVALID;
    return cfg_commit_and_sync(conf_path_or_null, conf, &cur, home_dir_or_null, out, err_buf, err_cap);
}
