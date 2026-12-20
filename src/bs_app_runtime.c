/*
 * BlacksmithApp/src/bs_app_runtime.c
 * Layer-1 pure-C23 live system probe, real headless Pre-Flight Launch Test,
 * and declarative Shelf scanner calling strictly `blacksmith.bsmith`.
 */
#include "bs_app_runtime.h"

#include "bs_app_installer.h"
#include "bs_app_patrons.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"
#include "bs_core.h"
#include "bs_forge_temper_contract.h"
#include "bs_shopkeep_host.h"

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static void rt_copy_str(char *dst, size_t cap, const char *src) {
    if (!dst || cap == 0u) return;
    if (!src) { dst[0] = '\0'; return; }
    size_t n = strlen(src);
    if (n >= cap) n = cap - 1u;
    if (n > 0u) (void)bs_mem_copy(NULL, dst, cap, src, n);
    dst[n] = '\0';
}

static void rt_add_step(bs_app_preflight_report_t *rep, uint64_t t0_ns,
                        bs_app_step_sev_t sev, const char *tag, const char *msg) {
    if (!rep || rep->step_count >= BS_APP_PREFLIGHT_MAX_STEPS) return;
    uint64_t now = bs_os_uptime_ns();
    uint32_t ms  = (now >= t0_ns) ? (uint32_t)((now - t0_ns) / 1000000ull) : 0u;
    bs_app_preflight_step_t *st = &rep->steps[rep->step_count++];
    (void)bs_mem_zero(NULL, st, sizeof(*st));
    st->elapsed_ms = ms;
    st->severity   = (uint32_t)sev;
    rt_copy_str(st->tag, sizeof(st->tag), tag);
    rt_copy_str(st->text, sizeof(st->text), msg);
}

static void rt_fill_caps(bs_app_sys_info_t *out, const bs_core_caps_t *caps) {
    out->gpu_family     = caps->gpu_family;
    out->core_cap_flags = caps->flags;
    out->hw_features    = caps->hw_features;
    out->max_arg_bufs   = caps->hw_scope.max_arg_buf_binds;
    out->max_arg_texs   = caps->hw_scope.max_arg_tex_binds;
    out->max_arg_smps   = caps->hw_scope.max_arg_smp_binds;
    out->max_tile_bytes = caps->hw_scope.max_tile_mem_bytes;
    out->max_color_atts = caps->hw_scope.max_color_atts;
    out->metal4_ready   = (caps->flags & BS_CORE_CAP_METAL4) ? 1u : 0u;
    out->metal41_ready  = (caps->flags & BS_CORE_CAP_METAL4_1) ? 1u : 0u;
    out->rt_ready       = (caps->flags & BS_CORE_CAP_RT) ? 1u : 0u;
    out->mesh_ready     = (caps->flags & BS_CORE_CAP_MESH) ? 1u : 0u;
    out->metalfx_ready  = (caps->flags & (BS_CORE_CAP_METALFX_SPATIAL | BS_CORE_CAP_METALFX_TEMPORAL)) ? 1u : 0u;
    out->tensor_ready   = (caps->flags & BS_CORE_CAP_TENSOR) ? 1u : 0u;
}

static void rt_fill_temper(bs_app_sys_info_t *out, const bs_temper_profile_t *tp) {
    if (!out || !tp) return;
    rt_copy_str(out->temper_id, sizeof(out->temper_id), tp->temper_id);
    rt_copy_str(out->chip_name, sizeof(out->chip_name), tp->chip_name);
    if (tp->chip_name[0]) rt_copy_str(out->cpu_brand, sizeof(out->cpu_brand), tp->chip_name);
    if (tp->os_version[0]) rt_copy_str(out->macos_version, sizeof(out->macos_version), tp->os_version);
    rt_copy_str(out->model_id, sizeof(out->model_id), tp->model_id);
    rt_copy_str(out->gpu_arch, sizeof(out->gpu_arch), tp->gpu_arch);
    rt_copy_str(out->override_spec, sizeof(out->override_spec), tp->override_spec);
    out->temper_is_overridden       = tp->is_overridden;
    out->super_cores                = tp->super_cores;
    out->p_cores                    = tp->perf_cores;
    out->eff_cores                  = tp->eff_cores;
    out->logical_cpus               = tp->total_logical_cpus;
    out->ram_bytes                  = tp->phys_mem_bytes;
    out->gpu_family                 = tp->apple_gpu_family;
    out->max_buffer_bytes           = tp->max_buffer_bytes;
    out->recommended_working_set    = tp->recommended_working_set;
    out->max_tex_dim_2d             = tp->max_tex_dim_2d;
    out->max_tex_dim_3d             = tp->max_tex_dim_3d;
    out->max_tex_array_layers       = tp->max_tex_array_layers;
    out->max_color_bpp_per_sample   = tp->max_color_bpp_per_sample;
    out->max_tile_bytes             = tp->max_tile_mem_bytes;
    out->max_color_atts             = tp->max_color_atts;
    out->max_arg_bufs               = tp->max_arg_buf_binds;
    out->max_arg_texs               = tp->max_arg_tex_binds;
    out->max_arg_smps               = tp->max_arg_smp_binds;
    out->temper_hw_features         = tp->hw_features;
    out->temper_sw_emul_features    = tp->sw_emul_features;
    out->temper_fenced_off_features = tp->fenced_off_features;
    rt_copy_str(out->win_gpu_id, sizeof(out->win_gpu_id), tp->win_gpu.win_gpu_id);
    rt_copy_str(out->win_gpu_name, sizeof(out->win_gpu_name), tp->win_gpu.gpu_name);
    out->win_gpu_vendor_id     = tp->win_gpu.vendor_id;
    out->win_gpu_device_id     = tp->win_gpu.device_id;
    out->win_gpu_is_overridden = tp->win_gpu.is_overridden;
    out->win_gpu_vram_bytes    = tp->win_gpu.effective_vram_bytes;
}

int bs_app_list_temper_presets(bs_temper_preset_info_t *out, uint32_t cap,
                               uint32_t *out_count) {
    if (!out_count) return BS_APP_ERR_INVALID;
    *out_count = 0u;
    bs_forge_temper_contract_v1_t vt;
    (void)bs_mem_zero(NULL, &vt, sizeof(vt));
    if (bs_forge_temper_resolve_v1(&vt) != 0 || !vt.list_presets) return BS_APP_ERR_STAGE_FAILED;
    *out_count = vt.list_presets(out, cap);
    return BS_APP_OK;
}

int bs_app_list_win_gpu_presets(bs_temper_win_gpu_preset_t *out, uint32_t cap,
                                uint32_t *out_count) {
    if (!out_count) return BS_APP_ERR_INVALID;
    *out_count = 0u;
    bs_forge_temper_contract_v1_t vt;
    (void)bs_mem_zero(NULL, &vt, sizeof(vt));
    if (bs_forge_temper_resolve_v1(&vt) != 0 || !vt.list_win_gpu_presets) return BS_APP_ERR_STAGE_FAILED;
    *out_count = vt.list_win_gpu_presets(out, cap);
    return BS_APP_OK;
}

int bs_app_probe_system(bs_app_sys_info_t *out) {
    if (!out) return BS_APP_ERR_INVALID;
    (void)bs_mem_zero(NULL, out, sizeof(*out));

    bs_host_create_info_t hci;
    (void)bs_mem_zero(NULL, &hci, sizeof(hci));
    hci.size         = (uint32_t)sizeof(hci);
    hci.abi_version  = BS_HOST_ABI_VERSION;
    hci.window_mode  = BS_HOST_WINDOW_HEADLESS;
    hci.renderer_tag = "APP_PROBE";

    int have_temper = 0;
    bs_host_t *host = bs_host_create(&hci);
    if (host) {
        bs_core_t *core = bs_host_get_core(host);
        bs_core_caps_t caps;
        (void)bs_mem_zero(NULL, &caps, sizeof(caps));
        caps.size = (uint32_t)sizeof(caps);
        if (core) {
            bs_core_get_caps(core, &caps);
            if (caps.gpu_family > 0u) {
                rt_fill_caps(out, &caps);
                out->host_probe_ok = 1u;
            }
        }
        const bs_temper_profile_t *tp = bs_host_get_temper_profile(host);
        if (tp) {
            rt_fill_temper(out, tp);
            have_temper = 1;
        }
        bs_host_shutdown_non_appkit(host);
        bs_host_destroy(host);
    }

    if (!have_temper) {
        out->ram_bytes    = bs_os_phys_mem_bytes();
        out->logical_cpus = bs_os_logical_cpu_count();
        bs_os_cpu_topology(&out->p_cores, &out->super_cores);
    }
    if (!out->cpu_brand[0] &&
        (bs_os_cpu_brand(out->cpu_brand, sizeof(out->cpu_brand)) != 0 || !out->cpu_brand[0])) {
        rt_copy_str(out->cpu_brand, sizeof(out->cpu_brand), "Apple Silicon");
    }
    if (!out->macos_version[0] &&
        (bs_os_product_version(out->macos_version, sizeof(out->macos_version)) != 0 ||
         !out->macos_version[0])) {
        rt_copy_str(out->macos_version, sizeof(out->macos_version), "macOS");
    }
    return BS_APP_OK;
}

int bs_app_run_preflight(const char *patrons_dir,
                         const char *casts_dir,
                         const char *conf_path,
                         bs_app_preflight_report_t *out) {
    if (!out) return BS_APP_ERR_INVALID;
    (void)bs_mem_zero(NULL, out, sizeof(*out));
    uint64_t t0 = bs_os_uptime_ns();

    char cpu[128], osver[64], line[224];
    if (bs_os_cpu_brand(cpu, sizeof(cpu)) != 0) rt_copy_str(cpu, sizeof(cpu), "Apple Silicon");
    if (bs_os_product_version(osver, sizeof(osver)) != 0) rt_copy_str(osver, sizeof(osver), "macOS");
    uint64_t ram_gb = bs_os_phys_mem_bytes() / (1024ull * 1024ull * 1024ull);

    (void)snprintf(line, sizeof(line), "macOS %s · %s · %llu GB Unified Memory",
                   osver, cpu, (unsigned long long)ram_gb);
    rt_add_step(out, t0, BS_APP_STEP_INFO, "Bellows", line);

    /* Step 1: Static Patron dependency validation (zero dlopen). */
    if (patrons_dir && patrons_dir[0] && conf_path && conf_path[0]) {
        bs_app_patrons_t *pm = bs_app_patrons_create(patrons_dir, conf_path);
        if (pm) {
            bs_app_patron_conflict_t confs[8];
            uint32_t c_cnt = 0u;
            (void)bs_app_patrons_validate(pm, confs, 8u, &c_cnt);
            out->conflict_count = c_cnt;
            if (c_cnt > 0u) {
                rt_add_step(out, t0, BS_APP_STEP_ERR, "ABI Halt", confs[0].message);
                bs_app_patrons_destroy(pm);
                out->passed = 0;
                return BS_APP_OK;
            }
            (void)snprintf(line, sizeof(line), "Static manifest graph valid (%u Patron(s) discovered)",
                           bs_app_patrons_count(pm));
            rt_add_step(out, t0, BS_APP_STEP_OK, "Policy", line);
            bs_app_patrons_destroy(pm);
        }
    }

    /* Step 2: Real headless Blacksmith Host + Metal 4 Core boot via blacksmith.bsmith. */
    bs_host_create_info_t hci;
    (void)bs_mem_zero(NULL, &hci, sizeof(hci));
    hci.size         = (uint32_t)sizeof(hci);
    hci.abi_version  = BS_HOST_ABI_VERSION;
    hci.window_mode  = BS_HOST_WINDOW_HEADLESS;
    hci.renderer_tag = "PREFLIGHT";

    bs_host_t *host = bs_host_create(&hci);
    if (!host) {
        rt_add_step(out, t0, BS_APP_STEP_ERR, "Core", "bs_host_create(HEADLESS) failed to boot Metal 4 device.");
        out->passed = 0;
        return BS_APP_OK;
    }

    bs_core_t *core = bs_host_get_core(host);
    bs_core_caps_t caps;
    (void)bs_mem_zero(NULL, &caps, sizeof(caps));
    caps.size = (uint32_t)sizeof(caps);
    if (core) {
        bs_core_get_caps(core, &caps);
        out->gpu_family = caps.gpu_family;
        (void)snprintf(line, sizeof(line),
                       "blacksmith.bsmith armed · Apple%u · Metal %s · %u tex / %u buf arg slots · %u KiB tile SRAM",
                       caps.gpu_family,
                       (caps.flags & BS_CORE_CAP_METAL4_1) ? "4.1" : ((caps.flags & BS_CORE_CAP_METAL4) ? "4.0" : "3"),
                       caps.hw_scope.max_arg_tex_binds, caps.hw_scope.max_arg_buf_binds,
                       caps.hw_scope.max_tile_mem_bytes / 1024u);
        rt_add_step(out, t0, BS_APP_STEP_OK, "Metal 4", line);
    }

    const bs_temper_profile_t *tp = bs_host_get_temper_profile(host);
    if (tp) {
        uint32_t fenced_cnt = (uint32_t)__builtin_popcountll(tp->fenced_off_features);
        (void)snprintf(line, sizeof(line),
                       "%s (%s · Apple%u · %uS+%uP+%uE · %llu GB · maxBuf=%llu MiB · tex2D=%u)%s%s%s",
                       tp->temper_id, tp->chip_name, tp->apple_gpu_family,
                       tp->super_cores, tp->perf_cores, tp->eff_cores,
                       (unsigned long long)(tp->phys_mem_bytes / (1024ull * 1024ull * 1024ull)),
                       (unsigned long long)(tp->max_buffer_bytes >> 20),
                       tp->max_tex_dim_2d,
                       tp->is_overridden ? " [override: " : " [live]",
                       tp->is_overridden ? tp->override_spec : "",
                       tp->is_overridden ? "]" : "");
        rt_add_step(out, t0, tp->is_overridden ? BS_APP_STEP_WARN : BS_APP_STEP_OK, "Temper", line);
        if (fenced_cnt > 0u) {
            (void)snprintf(line, sizeof(line),
                           "Downward Core Temper fence active: %u feature(s) fenced off vs. live hardware",
                           fenced_cnt);
            rt_add_step(out, t0, BS_APP_STEP_INFO, "Fence", line);
        }
    }

    if (conf_path && conf_path[0] && bs_os_path_exists(conf_path)) {
        (void)bs_host_load_authority_file(host, conf_path);
    }

    /* Step 3: Load optional Casts (.bsmith) & Patrons (.patron). */
    if (casts_dir && casts_dir[0] && bs_os_path_exists(casts_dir)) {
        uint32_t c_loaded = 0u;
        (void)bs_host_load_casts_dir(host, casts_dir, &c_loaded);
        out->loaded_casts = c_loaded;
        (void)snprintf(line, sizeof(line), "Loaded %u Cast module(s) from %s", c_loaded, casts_dir);
        rt_add_step(out, t0, BS_APP_STEP_INFO, "Casts", line);
    }
    if (patrons_dir && patrons_dir[0] && bs_os_path_exists(patrons_dir)) {
        uint32_t p_loaded = 0u;
        (void)bs_host_load_patrons_dir(host, patrons_dir, &p_loaded);
        out->loaded_patrons = p_loaded;
        (void)snprintf(line, sizeof(line), "Dynamically loaded %u optional Patron(s) via Forge C23 ABI v1",
                       p_loaded);
        rt_add_step(out, t0, p_loaded > 0u ? BS_APP_STEP_OK : BS_APP_STEP_INFO, "Patrons", line);
    } else {
        rt_add_step(out, t0, BS_APP_STEP_INFO, "Patrons", "0 Patrons staged (standalone Blacksmith core verified)");
    }

    /* Step 4: Enumerate live registered capabilities across all domains. */
    bs_cap_info_v1_t *cap_list =
        (bs_cap_info_v1_t *)bs_mem_host_calloc(NULL, 64u, sizeof(*cap_list));
    if (cap_list) {
        uint32_t ncaps = bs_host_list_capabilities(host, BS_CAP_DOMAIN_ANY, NULL, cap_list, 64u);
        out->cap_count = ncaps;
        for (uint32_t i = 0u; i < ncaps && out->step_count + 1u < BS_APP_PREFLIGHT_MAX_STEPS; i++) {
            (void)snprintf(line, sizeof(line), "Capability '%s' <- %s (prio=%u)",
                           cap_list[i].cap_name, cap_list[i].provider_name,
                           cap_list[i].priority);
            rt_add_step(out, t0, BS_APP_STEP_INFO, "Forge", line);
        }
        bs_mem_host_free(NULL, cap_list);
    }

    bs_host_shutdown_non_appkit(host);
    bs_host_destroy(host);
    rt_add_step(out, t0, BS_APP_STEP_OK, "Complete",
                "Headless Blacksmith boot, capability audit, and reverse-DAG teardown succeeded.");
    out->passed = 1;
    return BS_APP_OK;
}

static int rt_is_space(char c) {
    return (c == ' ' || c == '\t' || c == '\r' || c == '\n') ? 1 : 0;
}

static void rt_trim(const char *s, size_t len, char *out, size_t cap) {
    size_t a = 0u, b = len;
    while (a < b && rt_is_space(s[a])) a++;
    while (b > a && rt_is_space(s[b - 1u])) b--;
    size_t n = b - a;
    if (n >= cap) n = cap - 1u;
    if (n > 0u) (void)bs_mem_copy(NULL, out, cap, s + a, n);
    out[n] = '\0';
}

typedef struct shelf_scan_ctx {
    bs_app_shelf_item_t *out;
    uint32_t             cap;
    uint32_t             count;
    uint32_t             is_bundled;
} shelf_scan_ctx_t;

static void rt_parse_shelf_conf(const char *conf_path, const char *dir_path,
                                const char *dir_name, uint32_t is_bundled,
                                bs_app_shelf_item_t *it) {
    (void)bs_mem_zero(NULL, it, sizeof(*it));
    rt_copy_str(it->id, sizeof(it->id), dir_name);
    rt_copy_str(it->title, sizeof(it->title), dir_name);
    rt_copy_str(it->kind, sizeof(it->kind), "runtime");
    rt_copy_str(it->path, sizeof(it->path), dir_path);
    it->is_bundled = is_bundled ? 1u : 0u;

    size_t len = 0u;
    char *buf = (char *)bs_os_read_file_alloc(NULL, conf_path, 32768u, &len);
    if (!buf) return;

    size_t pos = 0u;
    while (pos < len) {
        size_t start = pos;
        while (pos < len && buf[pos] != '\n') pos++;
        size_t llen = pos - start;
        for (size_t i = 0u; i < llen; i++) {
            if (buf[start + i] == '#') { llen = i; break; }
        }
        const char *eq = NULL;
        for (size_t i = 0u; i < llen; i++) {
            if (buf[start + i] == '=') { eq = buf + start + i; break; }
        }
        if (eq) {
            char key[32], val[128];
            rt_trim(buf + start, (size_t)(eq - (buf + start)), key, sizeof(key));
            rt_trim(eq + 1, llen - (size_t)(eq + 1 - (buf + start)), val, sizeof(val));
            if (strcmp(key, "id") == 0) rt_copy_str(it->id, sizeof(it->id), val);
            else if (strcmp(key, "title") == 0) rt_copy_str(it->title, sizeof(it->title), val);
            else if (strcmp(key, "kind") == 0) rt_copy_str(it->kind, sizeof(it->kind), val);
            else if (strcmp(key, "family") == 0) rt_copy_str(it->family, sizeof(it->family), val);
            else if (strcmp(key, "version") == 0) rt_copy_str(it->version, sizeof(it->version), val);
            else if (strcmp(key, "abi") == 0) rt_copy_str(it->abi, sizeof(it->abi), val);
            else if (strcmp(key, "default") == 0) it->is_default = (val[0] == '1') ? 1u : 0u;
            else if (strcmp(key, "sha256") == 0 && val[0]) it->has_sha256 = 1u;
        }
        if (pos < len && buf[pos] == '\n') pos++;
    }
    bs_mem_host_free(NULL, buf);
}

static int rt_shelf_dir_cb(const char *name, const char *full_path, void *user_ctx) {
    shelf_scan_ctx_t *ctx = (shelf_scan_ctx_t *)user_ctx;
    if (!ctx || !name || name[0] == '.' || ctx->count >= ctx->cap) return 0;
    bs_os_stat_t st;
    if (bs_os_stat(full_path, &st) != 0 || !st.is_dir) return 0;
    char conf[512];
    int n = snprintf(conf, sizeof(conf), "%s/shelf.conf", full_path);
    if (n <= 0 || (size_t)n >= sizeof(conf) || !bs_os_path_exists(conf)) return 0;
    rt_parse_shelf_conf(conf, full_path, name, ctx->is_bundled, &ctx->out[ctx->count]);
    ctx->count++;
    return 0;
}

int bs_app_scan_shelves(const char *shelves_dir, uint32_t is_bundled,
                        bs_app_shelf_item_t *out, uint32_t cap,
                        uint32_t *out_count) {
    if (!out_count) return BS_APP_ERR_INVALID;
    *out_count = 0u;
    if (!shelves_dir || !shelves_dir[0] || !out || cap == 0u) return BS_APP_OK;
    if (!bs_os_path_exists(shelves_dir)) return BS_APP_OK;
    shelf_scan_ctx_t ctx = { out, cap, 0u, is_bundled };
    (void)bs_os_dir_scan_all(shelves_dir, rt_shelf_dir_cb, &ctx);
    *out_count = ctx.count;
    return BS_APP_OK;
}
