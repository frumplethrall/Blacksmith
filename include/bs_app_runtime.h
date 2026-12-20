/*
 * BlacksmithApp/include/bs_app_runtime.h
 * Layer-1 pure-C23 live host telemetry probe, real headless Pre-Flight Launch
 * Test runner, and declarative Shelf directory scanner backed strictly by
 * `blacksmith.bsmith`.
 *
 * ZERO AppKit, Metal, Objective-C, or Blacksmith source internals;
 * ZERO static inline; ZERO mutable globals.
 */
#ifndef BS_APP_RUNTIME_H
#define BS_APP_RUNTIME_H

#include "bs_abi_temper.h"

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define BS_APP_PREFLIGHT_MAX_STEPS 64u
#define BS_APP_SHELF_MAX_ITEMS     32u
#define BS_APP_TEMPER_MAX_PRESETS  32u
#define BS_APP_WIN_GPU_MAX_PRESETS 8u

typedef struct bs_app_sys_info {
    char     cpu_brand[128];
    char     macos_version[64];
    uint64_t ram_bytes;
    uint32_t logical_cpus;
    uint32_t p_cores;
    uint32_t super_cores;
    uint32_t gpu_family;       /* Apple GPU family integer (e.g. 10 = Apple10) */
    uint32_t core_cap_flags;   /* BS_CORE_CAP_* bitmask */
    uint32_t hw_features;      /* BS_CORE_HW_FEAT_* bitmask */
    uint32_t max_arg_bufs;
    uint32_t max_arg_texs;
    uint32_t max_arg_smps;
    uint32_t max_tile_bytes;
    uint32_t max_color_atts;
    uint32_t metal4_ready;
    uint32_t metal41_ready;
    uint32_t rt_ready;
    uint32_t mesh_ready;
    uint32_t metalfx_ready;
    uint32_t tensor_ready;
    uint32_t host_probe_ok;
    /* Active Hardware-Family Temper snapshot (resolved via blacksmith.bsmith) */
    char     temper_id[32];
    char     chip_name[64];
    char     model_id[32];
    char     gpu_arch[32];
    char     override_spec[64];
    uint32_t temper_is_overridden;
    uint32_t eff_cores;
    uint64_t max_buffer_bytes;
    uint64_t recommended_working_set;
    uint32_t max_tex_dim_2d;
    uint32_t max_tex_dim_3d;
    uint32_t max_tex_array_layers;
    uint32_t max_color_bpp_per_sample;
    uint64_t temper_hw_features;
    uint64_t temper_sw_emul_features;
    uint64_t temper_fenced_off_features;
    /* Resolved Windows/guest GPU identity (auto hardware-equivalent or explicit override) */
    char     win_gpu_id[32];
    char     win_gpu_name[64];
    uint32_t win_gpu_vendor_id;
    uint32_t win_gpu_device_id;
    uint32_t win_gpu_is_overridden;
    uint64_t win_gpu_vram_bytes;
} bs_app_sys_info_t;

typedef enum bs_app_step_sev {
    BS_APP_STEP_INFO = 0u,
    BS_APP_STEP_OK   = 1u,
    BS_APP_STEP_WARN = 2u,
    BS_APP_STEP_ERR  = 3u
} bs_app_step_sev_t;

typedef struct bs_app_preflight_step {
    uint32_t elapsed_ms;
    uint32_t severity; /* bs_app_step_sev_t */
    char     tag[24];
    char     text[224];
} bs_app_preflight_step_t;

typedef struct bs_app_preflight_report {
    int                     passed;
    uint32_t                step_count;
    uint32_t                loaded_patrons;
    uint32_t                loaded_casts;
    uint32_t                cap_count;
    uint32_t                conflict_count;
    uint32_t                gpu_family;
    bs_app_preflight_step_t steps[BS_APP_PREFLIGHT_MAX_STEPS];
} bs_app_preflight_report_t;

typedef struct bs_app_shelf_item {
    char     id[64];
    char     title[96];
    char     kind[32];    /* "runner", "guest_libs", "runtime", "storefront" */
    char     family[32];  /* e.g. "wine" */
    char     version[32];
    char     abi[96];     /* comma-separated ABI tags */
    char     path[512];   /* full path to shelf directory */
    uint32_t is_default;
    uint32_t is_bundled;
    uint32_t has_sha256;
} bs_app_shelf_item_t;

/* Probes live Apple Silicon CPU/RAM/OS telemetry plus headless Metal 4 Core caps
 * and active Hardware Temper profile straight through `blacksmith.bsmith`. */
int bs_app_probe_system(bs_app_sys_info_t *out);

/* Lists built-in Apple Silicon Temper presets straight from `blacksmith.bsmith`
 * via `bs_forge_temper_resolve_v1` (zero hardcoded chip tables in BlacksmithApp). */
int bs_app_list_temper_presets(bs_temper_preset_info_t *out, uint32_t cap,
                               uint32_t *out_count);

/* Lists built-in Windows GPU Temper presets (RTX 5060 / 5070 / 5080) from `blacksmith.bsmith`. */
int bs_app_list_win_gpu_presets(bs_temper_win_gpu_preset_t *out, uint32_t cap,
                                uint32_t *out_count);

/* Runs a REAL headless Blacksmith pre-flight boot sequence:
 *   1. Static Patron capability-graph validation
 *   2. Headless `bs_host_create` (Bellows + Core Metal 4 + Forge + Anvil)
 *   3. `patrons.conf` authority load + Casts + Patrons dynamic load
 *   4. Live Forge capability enumeration + clean reverse-DAG teardown */
int bs_app_run_preflight(const char *patrons_dir,
                         const char *casts_dir,
                         const char *conf_path,
                         bs_app_preflight_report_t *out);

/* Scans `<shelves_dir>/<entry>/shelf.conf` via Bellows and populates up to `cap` items. */
int bs_app_scan_shelves(const char *shelves_dir, uint32_t is_bundled,
                        bs_app_shelf_item_t *out, uint32_t cap,
                        uint32_t *out_count);

#ifdef __cplusplus
}
#endif

#endif /* BS_APP_RUNTIME_H */
