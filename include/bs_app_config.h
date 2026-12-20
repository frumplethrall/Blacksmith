/*
 * BlacksmithApp/include/bs_app_config.h
 * Sealed Pure-C23 Universal Configuration Manager bridge for BlacksmithApp.
 * Delegates parsing, persistence, path resolution, and redaction to
 * `bs_shopkeep_config_*` exported by `blacksmith.bsmith`.
 *
 * ZERO AppKit, Metal, Objective-C, static inline, or mutable globals.
 */
#ifndef BS_APP_CONFIG_H
#define BS_APP_CONFIG_H

#include "bs_abi_config.h"

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

int  bs_app_config_resolve(const char *app_data_override, bs_config_paths_t *out);
void bs_app_config_apply_env(const bs_config_paths_t *cfg);
int  bs_app_config_sync_steam_root(const bs_config_paths_t *cfg, const char *home_dir, const char *tool_id_or_null);
int  bs_app_config_set_dir(const char *conf_path_or_null, bs_config_dir_kind_t kind, const char *new_path_or_null,
                           const char *home_dir_or_null, bs_config_paths_t *out, char *err_buf, size_t err_cap);
int  bs_app_config_set_win_gpu_temper(const char *conf_path_or_null, const char *preset_id_or_null,
                                      const char *home_dir_or_null, bs_config_paths_t *out,
                                      char *err_buf, size_t err_cap);
int  bs_app_config_reset_all(const char *conf_path_or_null, const char *home_dir_or_null,
                             bs_config_paths_t *out, char *err_buf, size_t err_cap);

#ifdef __cplusplus
}
#endif

#endif /* BS_APP_CONFIG_H */
