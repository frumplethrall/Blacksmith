/*
 * BlacksmithApp/include/bs_app_dev.h
 * Layer-1 pure-C23 Developer & Out-of-Tree Patron SDK management module:
 *   - Live SDK installation probe (version, header count, disk footprint, LC_UUID)
 *   - Atomic SDK install / verify / uninstall with pkg-config prefix rewrite
 *   - Real Mach-O sealed-symbol, dylib linkage, and codesign auditor
 *   - Compile-time Forge C23 Doorway Registry metadata table
 *   - Atomic dev_flags.conf persistence and live Core/Preflight env bridge
 *
 * ZERO AppKit, Metal, Objective-C, or Blacksmith source internals;
 * ZERO static inline; ZERO mutable globals.
 */
#ifndef BS_APP_DEV_H
#define BS_APP_DEV_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define BS_APP_DEV_MAX_DOORWAYS 16u

typedef struct bs_app_sdk_info {
    uint32_t installed;
    uint32_t bundled_available;
    uint32_t header_count;
    uint32_t abi_version;
    uint32_t abi_gen;
    uint32_t abi_support_window;
    uint64_t total_bytes;
    char     version[32];
    char     host_version[32];
    char     install_path[512];
    char     host_lib_path[512];
    char     host_uuid[64];
} bs_app_sdk_info_t;

typedef struct bs_app_sym_report {
    int      passed;
    int      dylib_ok;
    int      deps_ok;
    int      codesign_ok;
    uint32_t exported_count;
    uint32_t leaked_patron_count;
    uint32_t leaked_internal_count;
    char     host_uuid[64];
    char     summary[256];
} bs_app_sym_report_t;

typedef struct bs_app_doorway_info {
    char     name[48];
    char     owner[64];
    uint32_t struct_bytes;
    uint32_t abi_version;
} bs_app_doorway_info_t;

typedef struct bs_app_dev_flags {
    uint32_t core_strict;          /* BS_CORE_STRICT=1 */
    uint32_t strict_comp_barriers; /* BS_CORE_STRICT_COMP_BARRIERS=1 */
    uint32_t metal_validation;     /* MTL_DEBUG_LAYER=1 (next launch / env export) */
    uint32_t nibbler_capture;      /* BLACKSMITH_CAPTURE=1 (next launch / env export) */
    char     temper_override[512]; /* BLACKSMITH_TEMPER=<preset|path> (empty = live auto-detect) */
} bs_app_dev_flags_t;

/* Probes installed & bundled Blacksmith SDK layout, version, header count, byte size,
 * and extracts the real Mach-O LC_UUID of `blacksmith.bsmith`. */
int bs_app_dev_probe_sdk(const char *sdk_dir, const char *bundled_sdk_dir,
                         const char *host_bsmith_path, bs_app_sdk_info_t *out);

/* Atomically stages and installs the Blacksmith SDK from `src_sdk_dir` to `dst_sdk_dir`,
 * rewriting `lib/pkgconfig/blacksmith-sdk.pc` prefix= and verifying `blacksmith.bsmith`.
 * If `src_sdk_dir` canonicalizes to `dst_sdk_dir`, performs an in-place verify only. */
int bs_app_dev_install_sdk(const char *src_sdk_dir, const char *dst_sdk_dir,
                           char *err_buf, size_t err_cap);

/* Removes a validated Blacksmith SDK directory (`share/blacksmith-sdk.mk` must exist). */
int bs_app_dev_uninstall_sdk(const char *dst_sdk_dir, char *err_buf, size_t err_cap);

/* Runs live Mach-O verification on `host_bsmith_path` via otool, nm -gU, and codesign. */
int bs_app_dev_verify_symbols(const char *host_bsmith_path, bs_app_sym_report_t *out);

/* Populates `out` with the compile-time Forge C23 Doorway Registry from the active SDK. */
int bs_app_dev_list_doorways(bs_app_doorway_info_t *out, uint32_t cap, uint32_t *out_count);

/* Loads/saves developer flags cleanly to `conf_path` (atomic write, missing file = all 0). */
int bs_app_dev_load_flags(const char *conf_path, bs_app_dev_flags_t *out);
int bs_app_dev_save_flags(const char *conf_path, const bs_app_dev_flags_t *flags);

/* Applies live Core invariant flags (BS_CORE_STRICT, BS_CORE_STRICT_COMP_BARRIERS) to
 * the current process environment so headless Pre-Flight picks them up immediately. */
void bs_app_dev_apply_live_env(const bs_app_dev_flags_t *flags);

/* Formats active flags as a shell-ready env prefix string (e.g. "BS_CORE_STRICT=1 ..."). */
int bs_app_dev_format_env_prefix(const bs_app_dev_flags_t *flags, char *out, size_t cap);

#ifdef __cplusplus
}
#endif

#endif /* BS_APP_DEV_H */
