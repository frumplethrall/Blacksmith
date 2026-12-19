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

#ifdef __cplusplus
}
#endif

#endif /* BS_APP_CONFIG_H */
