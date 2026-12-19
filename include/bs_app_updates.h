/*
 * BlacksmithApp/include/bs_app_updates.h
 * Pure-C23 Masterlist & GitHub Release Update Engine for Blacksmith.app:
 *   - Checks official `masterlist.json` + per-release `blacksmith-source.json`
 *     for Blacksmith App, Core Runtime, Developer SDK, Patrons, Shelves & Casts.
 *   - Computes per-tab yellow `!` alert flags (`BS_APP_TAB_ALERT_*`).
 *   - Downloads, SHA-256 verifies, codesign verifies, and atomically installs
 *     Runtime, SDK, Patrons, Shelves & Casts into App Support (and auto-syncs
 *     the Wine bridge whenever Core Runtime updates).
 *   - Validates custom GitHub repositories against `blacksmith.source.v1`.
 *
 * ZERO AppKit, Metal, Objective-C, static inline, or mutable globals.
 */
#ifndef BS_APP_UPDATES_H
#define BS_APP_UPDATES_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define BS_APP_UPDATES_MAX_ITEMS 48u

#define BS_APP_TAB_ALERT_OVERVIEW  (1u << 0)
#define BS_APP_TAB_ALERT_PATRONS   (1u << 1)
#define BS_APP_TAB_ALERT_RUNTIMES  (1u << 2)
#define BS_APP_TAB_ALERT_SHELVES   (1u << 3)
#define BS_APP_TAB_ALERT_STORES    (1u << 4)
#define BS_APP_TAB_ALERT_DEVELOPER (1u << 5)

typedef enum bs_app_update_kind {
    BS_APP_UPD_APP    = 0,
    BS_APP_UPD_CORE   = 1,
    BS_APP_UPD_SDK    = 2,
    BS_APP_UPD_PATRON = 3,
    BS_APP_UPD_SHELF  = 4,
    BS_APP_UPD_CAST   = 5
} bs_app_update_kind_t;

typedef struct bs_app_update_item {
    bs_app_update_kind_t kind;
    char     id[64];
    char     name[128];
    char     category[64];
    char     repo[128];
    char     description[256];
    char     installed_ver[32];
    char     remote_ver[32];
    char     min_sdk_ver[32];
    char     asset_url[512];
    uint32_t abi_gen;
    uint32_t installed;
    uint32_t update_available;
    uint32_t compatible;
    uint32_t recommended;
} bs_app_update_item_t;

typedef struct bs_app_update_report {
    uint32_t             checked_ok;
    uint32_t             total_updates;
    uint32_t             tab_alerts;
    uint32_t             count;
    bs_app_update_item_t items[BS_APP_UPDATES_MAX_ITEMS];
    char                 checked_at[32];
    char                 error_msg[256];
} bs_app_update_report_t;

int bs_app_updates_check(const char *app_data_dir, const char *self_app_path,
                         const char *app_ver, int offline,
                         bs_app_update_report_t *out);

int bs_app_updates_install(const char *app_data_dir, const char *self_app_path,
                           bs_app_update_kind_t kind, const char *item_id,
                           const char *repo_override, const char *source_file_override,
                           char *out_msg, size_t out_cap);

int bs_app_updates_validate_repo(const char *self_app_path, const char *repo_input,
                                 bs_app_update_item_t *out_item,
                                 char *err_buf, size_t err_cap);

const char *bs_app_update_kind_str(bs_app_update_kind_t kind);

#ifdef __cplusplus
}
#endif

#endif /* BS_APP_UPDATES_H */
