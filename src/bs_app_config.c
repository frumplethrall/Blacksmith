/*
 * BlacksmithApp/src/bs_app_config.c
 * Pure-C23 Universal Configuration Manager bridge for BlacksmithApp.
 * 100% Bellows memory/OS + `bs_shopkeep_config_*` (`blacksmith.bsmith`).
 */
#include "bs_app_config.h"
#include "bs_app_installer.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"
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
}
