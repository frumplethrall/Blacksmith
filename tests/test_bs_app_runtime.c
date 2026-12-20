/*
 * BlacksmithApp/tests/test_bs_app_runtime.c
 * Real-boundary verification for bs_app_runtime against live `blacksmith.bsmith`:
 *   - Live Apple Silicon CPU/RAM/macOS + headless Metal 4 Core caps probe
 *   - Real headless Pre-Flight Launch Test (0-Patron standalone + capability listing)
 *   - Real Shelf scanner on bundled/synthetic `shelf.conf`
 */
#include "bs_app_installer.h"
#include "bs_app_runtime.h"
#include "bs_bellows_os.h"

#include <stdio.h>
#include <string.h>

static int g_fails = 0;

#define CHECK(cond, ...)                                                       \
    do {                                                                       \
        if (cond) {                                                            \
            printf("[PASS] ");                                                 \
            printf(__VA_ARGS__);                                               \
            printf("\n");                                                      \
        } else {                                                               \
            fprintf(stderr, "[FAIL] ");                                        \
            fprintf(stderr, __VA_ARGS__);                                      \
            fprintf(stderr, "\n");                                             \
            g_fails++;                                                         \
        }                                                                      \
    } while (0)

int main(int argc, char **argv) {
    bs_app_sys_info_t sys;
    (void)bs_os_unsetenv("BLACKSMITH_TEMPER");
    int prc = bs_app_probe_system(&sys);
    CHECK(prc == BS_APP_OK && sys.cpu_brand[0] != '\0' && sys.ram_bytes > 0ull &&
          sys.host_probe_ok == 1u && sys.gpu_family >= 7u && sys.max_arg_texs >= 31u &&
          sys.temper_id[0] != '\0' && sys.chip_name[0] != '\0' &&
          sys.max_buffer_bytes >= (256ull << 20) && sys.max_tex_dim_2d >= 16384u &&
          sys.temper_is_overridden == 0u,
          "R1 live probe + Temper: %s (%s) | macOS %s | %llu GB | Apple%u | maxBuf=%llu MiB | tex2D=%u",
          sys.temper_id, sys.chip_name, sys.macos_version,
          (unsigned long long)(sys.ram_bytes / (1024ull * 1024ull * 1024ull)),
          sys.gpu_family, (unsigned long long)(sys.max_buffer_bytes >> 20), sys.max_tex_dim_2d);

    bs_temper_preset_info_t presets[BS_APP_TEMPER_MAX_PRESETS];
    uint32_t pcnt = 0u;
    int lrc = bs_app_list_temper_presets(presets, BS_APP_TEMPER_MAX_PRESETS, &pcnt);
    CHECK(lrc == BS_APP_OK && pcnt >= 17u && presets[0].temper_id[0] != '\0',
          "R1b listed %u Apple Silicon Temper presets via blacksmith.bsmith (first='%s')",
          pcnt, pcnt ? presets[0].temper_id : "");

    /* Live Temper dev override: apple_m1 downward-clamps Apple10 host to Apple7 / 16384 tex2D */
    (void)bs_os_setenv("BLACKSMITH_TEMPER", "apple_m1", 1);
    bs_app_sys_info_t sys_m1;
    int m1rc = bs_app_probe_system(&sys_m1);
    CHECK(m1rc == BS_APP_OK && sys_m1.temper_is_overridden == 1u &&
          strcmp(sys_m1.temper_id, "apple_m1") == 0 &&
          strcmp(sys_m1.cpu_brand, "Apple M1") == 0 && sys_m1.gpu_family == 7u &&
          sys_m1.max_tex_dim_2d == 16384u && sys_m1.max_color_bpp_per_sample == 64u &&
          sys_m1.tensor_ready == 0u && sys_m1.temper_fenced_off_features != 0ull,
          "R1c BLACKSMITH_TEMPER=apple_m1 clamped probe (Apple%u tex2D=%u bpp=%u fenced=0x%llx)",
          sys_m1.gpu_family, sys_m1.max_tex_dim_2d, sys_m1.max_color_bpp_per_sample,
          (unsigned long long)sys_m1.temper_fenced_off_features);
    (void)bs_os_unsetenv("BLACKSMITH_TEMPER");
    (void)bs_os_unsetenv("BLACKSMITH_WIN_GPU_TEMPER");

    bs_temper_win_gpu_preset_t wlist[BS_APP_WIN_GPU_MAX_PRESETS];
    uint32_t wcnt = 0u;
    int wlrc = bs_app_list_win_gpu_presets(wlist, BS_APP_WIN_GPU_MAX_PRESETS, &wcnt);
    CHECK(wlrc == BS_APP_OK && wcnt == 3u && wlist[0].vendor_id == 0x10DEu &&
          sys.win_gpu_vendor_id == 0x10DEu && sys.win_gpu_device_id != 0u &&
          sys.win_gpu_name[0] != '\0' && sys.win_gpu_vram_bytes > 0ull,
          "R1d listed %u Windows GPU presets; auto resolved '%s' (0x%x:0x%x)",
          wcnt, sys.win_gpu_name, sys.win_gpu_vendor_id, sys.win_gpu_device_id);

    (void)bs_os_setenv("BLACKSMITH_WIN_GPU_TEMPER", "rtx_5080", 1);
    bs_app_sys_info_t sys_5080;
    CHECK(bs_app_probe_system(&sys_5080) == BS_APP_OK && sys_5080.win_gpu_is_overridden == 1u &&
          strcmp(sys_5080.win_gpu_id, "rtx_5080") == 0 && sys_5080.win_gpu_device_id == 0x2C02u,
          "R1e BLACKSMITH_WIN_GPU_TEMPER=rtx_5080 override resolved '%s' (0x%x)",
          sys_5080.win_gpu_name, sys_5080.win_gpu_device_id);
    (void)bs_os_unsetenv("BLACKSMITH_WIN_GPU_TEMPER");

    bs_app_preflight_report_t rep;
    int frc = bs_app_run_preflight(NULL, NULL, NULL, &rep);
    int saw_temper_step = 0;
    for (uint32_t i = 0u; i < rep.step_count; i++) {
        if (strcmp(rep.steps[i].tag, "Temper") == 0) saw_temper_step = 1;
    }
    CHECK(frc == BS_APP_OK && rep.passed == 1 && rep.step_count >= 5u &&
          rep.gpu_family >= 7u && rep.cap_count >= 2u && saw_temper_step == 1,
          "R2 real headless preflight passed with Temper step (steps=%u caps=%u gpu=Apple%u)",
          rep.step_count, rep.cap_count, rep.gpu_family);

    /* Test Shelf scanning (use runtime Shelves dir if passed, else synthetic fixture). */
    char synth_shelves[256];
    snprintf(synth_shelves, sizeof(synth_shelves), "/tmp/bs_test_app_shelves_%d", bs_os_pid());
    const char *shelves_dir = (argc >= 2 && argv[1] && argv[1][0] && bs_os_path_exists(argv[1]))
                                  ? argv[1]
                                  : synth_shelves;
    int created_synth = 0;
    if (shelves_dir == synth_shelves) {
        char d[320], f[360];
        snprintf(d, sizeof(d), "%s/shelf_wine_test", synth_shelves);
        snprintf(f, sizeof(f), "%s/shelf.conf", d);
        (void)bs_os_mkdir_p(d);
        const char *txt = "id = shelf_wine_test\ntitle = Wine Test Runner\nkind = runner\n"
                          "family = wine\nversion = 11.23\ndefault = 1\nabi = x86,x64\n";
        (void)bs_os_write_file_atomic(f, txt, strlen(txt));
        created_synth = 1;
    }

    bs_app_shelf_item_t shelves[BS_APP_SHELF_MAX_ITEMS];
    uint32_t scnt = 0u;
    int src = bs_app_scan_shelves(shelves_dir, 1u, shelves, BS_APP_SHELF_MAX_ITEMS, &scnt);
    int has_runner = 0;
    for (uint32_t i = 0u; i < scnt; i++) {
        if (strcmp(shelves[i].kind, "runner") == 0) has_runner = 1;
    }
    CHECK(src == BS_APP_OK && scnt >= 1u && shelves[0].title[0] != '\0' && has_runner == 1,
          "R3 scanned %u Shelf(ves) from %s (has_runner=%d first='%s' v%s abi='%s')",
          scnt, shelves_dir, has_runner, scnt ? shelves[0].title : "",
          scnt ? shelves[0].version : "", scnt ? shelves[0].abi : "");

    if (created_synth) (void)bs_os_remove_tree(synth_shelves);
    printf("BS_APP_RUNTIME: fails=%d\n", g_fails);
    return (g_fails == 0) ? 0 : 1;
}
