/*
 * Blacksmith/app/include/bs_app_vdf.h
 * Layer-0 pure C23 Steam config.vdf CompatToolMapping default-tool codec.
 *
 * ZERO AppKit, Metal, Forge, or Wine coupling; ZERO static inline functions;
 * ZERO mutable globals; 100% bs_mem_ops host memory ownership.
 */
#ifndef BS_APP_VDF_H
#define BS_APP_VDF_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum bs_app_vdf_rc {
    BS_APP_VDF_OK          = 0,
    BS_APP_VDF_ERR_INVALID = -1,
    BS_APP_VDF_ERR_IO      = -2,
    BS_APP_VDF_ERR_FORMAT  = -3,
    BS_APP_VDF_ERR_NOMEM   = -4
} bs_app_vdf_rc_t;

/* Reads CompatToolMapping["0"]["name"] from Steam config.vdf.
 * Sets *out_present = 1 if key "0" exists (copying its name to out_name), or 0 if absent. */
int bs_app_vdf_read_default_compat(const char *vdf_path,
                                   char *out_name, size_t out_cap,
                                   int *out_present);

/* Atomically sets CompatToolMapping["0"] to tool_name (priority "75"),
 * preserving all per-game mappings and recording the original "0" value (or __ABSENT__)
 * into backup_state_path on first hijack so restore is exact and idempotent. */
int bs_app_vdf_set_default_compat(const char *vdf_path,
                                  const char *backup_state_path,
                                  const char *tool_name);

/* Restores CompatToolMapping["0"] from backup_state_path (removing "0" if originally absent)
 * and removes backup_state_path on success. */
int bs_app_vdf_restore_default_compat(const char *vdf_path,
                                      const char *backup_state_path);

/* Removes CompatToolMapping["0"] atomically if its "name" matches tool_name
 * (used on uninstall when no prior backup file exists). */
int bs_app_vdf_clear_default_compat_if_matches(const char *vdf_path,
                                               const char *tool_name);

#ifdef __cplusplus
}
#endif

#endif /* BS_APP_VDF_H */
