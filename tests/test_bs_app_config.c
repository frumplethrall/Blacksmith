/* BlacksmithApp/tests/test_bs_app_config.c — Universal Config bridge tests. */
#include "bs_app_config.h"
#include "bs_app_installer.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"
#include "bs_shopkeep_config.h"

#include <stdio.h>
#include <string.h>

static int g_fail = 0;
#define CHECK(c, m) do { if (!(c)) { fprintf(stderr, "[FAIL] %s:%d: %s\n", __FILE__, __LINE__, (m)); g_fail++; } } while (0)

int main(void) {
    char tmp[256], home[256], conf[512], cust_root[512], cust_pat[512], cust_forge[512];
    char compat[512], run_f[512], ar_f[512], bin_d[512], r_bin[512], err[256], disp[256];
    snprintf(tmp, sizeof(tmp), "/tmp/bs_app_cfg_t_%u", bs_os_pid());
    snprintf(home, sizeof(home), "%s/home", tmp);
    snprintf(conf, sizeof(conf), "%s/Library/Application Support/Blacksmith/Config/blacksmith.conf", home);
    snprintf(cust_root, sizeof(cust_root), "%s/MovedRoot", tmp);
    snprintf(cust_pat, sizeof(cust_pat), "%s/CustomPatrons", tmp);
    snprintf(cust_forge, sizeof(cust_forge), "%s/CustomForge", tmp);
    (void)bs_os_remove_tree(tmp);
    (void)bs_os_mkdir_p(home);
    (void)bs_os_setenv("HOME", home, 1);

    /* 1. Set custom Blacksmith root + Patrons, verify non-custom Logs follows root */
    bs_config_paths_t cfg;
    CHECK(bs_app_config_set_dir(conf, BS_CONFIG_DIR_BLACKSMITH, cust_root, home, &cfg, err, sizeof(err)) == BS_APP_OK, "set root");
    CHECK(strcmp(cfg.dirs[BS_CONFIG_DIR_BLACKSMITH], cust_root) == 0, "root updated");
    CHECK(bs_os_path_exists(cfg.dirs[BS_CONFIG_DIR_LOGS]) == 1, "ensure_dirs created Logs under moved root");
    CHECK(bs_app_config_set_dir(conf, BS_CONFIG_DIR_PATRONS, cust_pat, home, &cfg, err, sizeof(err)) == BS_APP_OK, "set patrons");
    CHECK(strcmp(cfg.dirs[BS_CONFIG_DIR_PATRONS], cust_pat) == 0 &&
          (cfg.custom_mask & BS_CONFIG_CUSTOM_BIT(BS_CONFIG_DIR_PATRONS)) != 0u, "custom patrons persisted");

    /* 2. Reject relative path cleanly */
    CHECK(bs_app_config_set_dir(conf, BS_CONFIG_DIR_LOGS, "relative/path", home, &cfg, err, sizeof(err)) == BS_APP_ERR_INVALID,
          "reject relative path");

    /* 3. Steam app-root hot-sync when Forge folder changes and compat tool + runner exist */
    snprintf(compat, sizeof(compat), "%s/Library/Application Support/Steam/compatibilitytools.d/notproton-blacksmith-c4", home);
    snprintf(run_f, sizeof(run_f), "%s/run", compat);
    snprintf(ar_f, sizeof(ar_f), "%s/app-root", compat);
    snprintf(bin_d, sizeof(bin_d), "%s/bin", cust_forge);
    snprintf(r_bin, sizeof(r_bin), "%s/bs_shopkeep_runner", bin_d);
    (void)bs_os_mkdir_p(compat);
    (void)bs_os_mkdir_p(bin_d);
    (void)bs_os_write_file_atomic(run_f, "#!/bin/sh\n", 10u);
    (void)bs_os_write_file_atomic(r_bin, "bin", 3u);
    CHECK(bs_app_config_set_dir(conf, BS_CONFIG_DIR_FORGE, cust_forge, home, &cfg, err, sizeof(err)) == BS_APP_OK, "set forge");
    size_t ar_len = 0u;
    char *ar_txt = (char *)bs_os_read_file_alloc(NULL, ar_f, 1024u, &ar_len);
    CHECK(ar_txt && strstr(ar_txt, cust_forge) != NULL, "steam app-root hot-synced to custom Forge folder");
    bs_mem_host_free(NULL, ar_txt);

    /* 4. Isolated sandbox resolve does not leak host env or custom conf */
    bs_app_config_apply_env(&cfg);
    CHECK(bs_os_getenv("BLACKSMITH_PATRONS_DIR") != NULL &&
          strcmp(bs_os_getenv("BLACKSMITH_PATRONS_DIR"), cust_pat) == 0, "apply_env exported custom patrons");
    CHECK(bs_os_getenv("BLACKSMITH_LOGS_DIR") == NULL, "apply_env unset non-custom logs");
    char sbox[256], exp_sbox_p[300];
    snprintf(sbox, sizeof(sbox), "%s/Sandbox", tmp);
    snprintf(exp_sbox_p, sizeof(exp_sbox_p), "%s/Patrons", sbox);
    bs_config_paths_t scfg;
    CHECK(bs_app_config_resolve(sbox, &scfg) == BS_APP_OK &&
          strcmp(scfg.dirs[BS_CONFIG_DIR_PATRONS], exp_sbox_p) == 0, "sandbox resolve isolated");

    /* 5. Display formatting hides full user/root paths */
    CHECK(bs_shopkeep_config_format_display(&cfg, cust_pat, disp, sizeof(disp)) == BS_CONFIG_OK &&
          strcmp(disp, "\xe2\x80\xa6/CustomPatrons") == 0 && strstr(disp, tmp) == NULL, "display hides full path");

    /* 5b. Windows GPU Temper save/reload/env/reject/reset */
    CHECK(bs_app_config_set_win_gpu_temper(conf, "rtx_5080", home, &cfg, err, sizeof(err)) == BS_APP_OK &&
          strcmp(cfg.win_gpu_temper, "rtx_5080") == 0, "set win_gpu_temper rtx_5080");
    bs_app_config_apply_env(&cfg);
    CHECK(bs_os_getenv("BLACKSMITH_WIN_GPU_TEMPER") != NULL &&
          strcmp(bs_os_getenv("BLACKSMITH_WIN_GPU_TEMPER"), "rtx_5080") == 0, "apply_env exported win_gpu");
    CHECK(bs_app_config_set_win_gpu_temper(conf, "bogus_gpu", home, &cfg, err, sizeof(err)) == BS_APP_ERR_INVALID,
          "reject unknown win_gpu preset");
    CHECK(bs_app_config_set_win_gpu_temper(conf, NULL, home, &cfg, err, sizeof(err)) == BS_APP_OK &&
          cfg.win_gpu_temper[0] == '\0', "reset win_gpu_temper to auto");

    /* 6. Single-dir reset and reset_all restore defaults cleanly */
    CHECK(bs_app_config_set_dir(conf, BS_CONFIG_DIR_PATRONS, NULL, home, &cfg, err, sizeof(err)) == BS_APP_OK &&
          (cfg.custom_mask & BS_CONFIG_CUSTOM_BIT(BS_CONFIG_DIR_PATRONS)) == 0u, "reset single dir");
    CHECK(bs_app_config_reset_all(conf, home, &cfg, err, sizeof(err)) == BS_APP_OK &&
          cfg.custom_mask == 0u, "reset all clears custom_mask");
    bs_app_config_apply_env(&cfg);

    (void)bs_os_remove_tree(tmp);
    if (g_fail == 0) printf("[PASS] test_bs_app_config (all app Universal Config checks green)\n");
    return g_fail ? 1 : 0;
}
