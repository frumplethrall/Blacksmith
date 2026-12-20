/*
 * BlacksmithApp/include/bs_app_patrons.h
 * Layer-1 pure-C23 opaque Patron Load-Order & Capability-Graph Manager backing
 * Blacksmith.app's SwiftUI UI and CLI.
 *
 * Inspects `.patron` bundles and `.bsmith`/`.dylib` plugins via static
 * read-only `Contents/Resources/manifest.conf` (via `bs_shopkeep_patron_manifest`
 * exported by `blacksmith.bsmith` — zero dlopen, zero code execution), merges
 * with `patrons.conf`, validates capability `requires` against enabled `provides`
 * and load order, auto-fixes boot order, imports/removes local `.patron` bundles,
 * and writes `patrons.conf` atomically via Bellows.
 *
 * ZERO AppKit, Metal, Forge, or Darwin Mach-O headers; ZERO static inline;
 * ZERO mutable globals.
 */
#ifndef BS_APP_PATRONS_H
#define BS_APP_PATRONS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define BS_APP_PATRON_MAX_CAPS 16u
#define BS_APP_PATRON_CAP_LEN  64u

typedef struct bs_app_patrons bs_app_patrons_t;

typedef struct bs_app_patron_item {
    char     stem[32];         /* Canonical key in patrons.conf (e.g. "vk", "dxvk") */
    char     filename[64];     /* Bundle or dylib entry name (e.g. "vk.patron") */
    char     display_name[96]; /* Human title from manifest.conf or __TEXT,__bs_patron */
    uint32_t enabled;          /* 1 = enabled, 0 = disabled (-stem) */
    uint32_t rank;             /* 0-based position in active load order */
    char     version[32];      /* 4-part M.A.F.P version string (e.g. "0.2.0.0") */
    char     sdk_min_version[32]; /* Optional minimum Blacksmith SDK version (e.g. "0.4.0.0") */
    char     full_path[512];   /* Full path to .patron bundle or .bsmith/.dylib */
    uint32_t sdk_abi;          /* Target Blacksmith SDK ABI version */
    uint32_t is_bundle;        /* 1 = .patron MH_BUNDLE package, 0 = flat library */
    uint32_t provides_count;
    uint32_t requires_count;
    char     provides[BS_APP_PATRON_MAX_CAPS][BS_APP_PATRON_CAP_LEN];
    char     requires[BS_APP_PATRON_MAX_CAPS][BS_APP_PATRON_CAP_LEN];
    /* Optional static `<stem>.test` self-test profile (zero dlopen). */
    uint32_t has_test;
    uint32_t test_stage_ms;
    uint32_t test_show_huds;
    uint32_t test_requires_count;
    char     test_kind[24];
    char     test_name[64];
    char     test_cap[64];
    char     test_desc[160];
    char     test_requires[BS_APP_PATRON_MAX_CAPS][BS_APP_PATRON_CAP_LEN];
} bs_app_patron_item_t;

typedef enum bs_app_conflict_kind {
    BS_APP_CONFLICT_MISSING      = 1, /* No installed Patron provides required_cap */
    BS_APP_CONFLICT_DISABLED     = 2, /* Matching provider exists but is disabled */
    BS_APP_CONFLICT_ORDER        = 3, /* Enabled provider loads AFTER the requiring Patron */
    BS_APP_CONFLICT_ABI_MISMATCH = 4  /* Patron sdk_abi or min_sdk_version incompatible with host */
} bs_app_conflict_kind_t;

typedef struct bs_app_patron_conflict {
    uint32_t               patron_idx;
    uint32_t               provider_idx; /* UINT32_MAX if MISSING */
    bs_app_conflict_kind_t kind;
    char                   patron_stem[32];
    char                   provider_stem[32];
    char                   required_cap[BS_APP_PATRON_CAP_LEN];
    char                   message[256];
} bs_app_patron_conflict_t;

bs_app_patrons_t *bs_app_patrons_create(const char *patrons_dir, const char *conf_path);
void              bs_app_patrons_destroy(bs_app_patrons_t *mgr);

int      bs_app_patrons_reload(bs_app_patrons_t *mgr);
uint32_t bs_app_patrons_count(const bs_app_patrons_t *mgr);
int      bs_app_patrons_get(const bs_app_patrons_t *mgr, uint32_t idx, bs_app_patron_item_t *out);
int      bs_app_patrons_move(bs_app_patrons_t *mgr, uint32_t from_idx, uint32_t to_idx);
int      bs_app_patrons_set_enabled(bs_app_patrons_t *mgr, uint32_t idx, uint32_t enabled);
int      bs_app_patrons_save(const bs_app_patrons_t *mgr);
int      bs_app_patrons_conf_path(const bs_app_patrons_t *mgr, char *out, size_t cap);

/* Validates every enabled Patron's `requires[]` capabilities against earlier enabled
 * Patrons' `provides[]`. Writes up to `cap` conflicts and sets `*out_count`. */
int bs_app_patrons_validate(const bs_app_patrons_t *mgr,
                            bs_app_patron_conflict_t *out, uint32_t cap,
                            uint32_t *out_count);

/* Re-enables disabled providers required by enabled Patrons and stably reorders
 * providers before their dependents (placing overlay Patrons last when unrequired). */
int bs_app_patrons_autofix(bs_app_patrons_t *mgr);

/* Statically inspects `src_path` (zero dlopen), copies it into `patrons_dir`,
 * and reloads the manager. */
int bs_app_patrons_import(bs_app_patrons_t *mgr, const char *src_path,
                          char *err_buf, size_t err_cap);

/* Removes the Patron at `idx` from `patrons_dir`, updates the list, and saves patrons.conf. */
int bs_app_patrons_remove(bs_app_patrons_t *mgr, uint32_t idx,
                          char *err_buf, size_t err_cap);

/* Restores an exact ordered snapshot of `(stem, enabled)` pairs (used by Undo). */
int bs_app_patrons_restore_order(bs_app_patrons_t *mgr,
                                 const char *const *stems,
                                 const uint32_t *enabled,
                                 uint32_t count);

#ifdef __cplusplus
}
#endif

#endif /* BS_APP_PATRONS_H */
