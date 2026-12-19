/*
 * BlacksmithApp/tests/test_bs_app_updates.c
 * Offline deterministic unit & contract tests for bs_app_updates.{h,c} and
 * resources/bs_masterlist.py (check, alert bitmasks, SHA-256 tamper block,
 * atomic shelf install into sandboxed App Support).
 */
#include "bs_app_updates.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"

#include <stdio.h>
#include <string.h>

static void check(int *ok_cnt, int cond, const char *msg) {
    if (!cond) {
        (void)fprintf(stderr, "[FAIL] test_bs_app_updates: %s\n", msg);
        bs_os_exit(1);
    }
    (*ok_cnt)++;
}

int main(int argc, char **argv) {
    int ok_cnt = 0;
    const char *repo_root = (argc > 1 && argv[1][0] != '\0') ? argv[1] : ".";
    char tmp_dir[512];
    (void)snprintf(tmp_dir, sizeof(tmp_dir), "/tmp/bs_test_upd_%u", (unsigned)bs_os_pid());
    (void)bs_os_remove_tree(tmp_dir);
    check(&ok_cnt, bs_os_mkdir_p(tmp_dir) == 0, "mkdir sandbox tmp_dir");

    /* T1: Offline check on empty App Data Root reports missing Core Runtime alert */
    bs_app_update_report_t *rep =
        (bs_app_update_report_t *)bs_mem_host_calloc(nullptr, 1u, sizeof(*rep));
    check(&ok_cnt, rep != nullptr, "alloc report");
    check(&ok_cnt, bs_app_updates_check(tmp_dir, repo_root, "0.1.7.0", 1, rep) == 0,
          "offline bs_app_updates_check succeeds");
    check(&ok_cnt, rep->checked_ok == 1u, "checked_ok == 1");
    check(&ok_cnt, rep->count >= 15u, "masterlist reports >= 15 items");
    check(&ok_cnt, (rep->tab_alerts & BS_APP_TAB_ALERT_OVERVIEW) != 0u,
          "missing Core Runtime lights OVERVIEW alert");
    check(&ok_cnt, (rep->tab_alerts & BS_APP_TAB_ALERT_RUNTIMES) != 0u,
          "missing Core Runtime lights RUNTIMES alert");

    /* Verify an outdated installed Shelf lights SHELVES alert */
    char shelf_dir[512];
    (void)snprintf(shelf_dir, sizeof(shelf_dir), "%s/Shelves/shelf_mono", tmp_dir);
    check(&ok_cnt, bs_os_mkdir_p(shelf_dir) == 0, "mkdir shelf_mono");
    char shelf_conf[512];
    (void)snprintf(shelf_conf, sizeof(shelf_conf), "%s/shelf.conf", shelf_dir);
    const char *old_conf = "id = shelf_mono\nversion = 10.0.0\nkind = runtime\n";
    check(&ok_cnt, bs_os_write_file_atomic(shelf_conf, old_conf, strlen(old_conf)) == 0,
          "write outdated shelf_mono/shelf.conf");

    check(&ok_cnt, bs_app_updates_check(tmp_dir, repo_root, "0.1.7.0", 1, rep) == 0,
          "offline re-check with outdated shelf");
    check(&ok_cnt, (rep->tab_alerts & BS_APP_TAB_ALERT_SHELVES) != 0u,
          "outdated shelf_mono lights SHELVES alert");
    check(&ok_cnt, rep->total_updates >= 1u, "total_updates >= 1 for outdated shelf_mono");

    /* T2: Local fixture atomic install & SHA-256 tamper rejection */
    char stage_shelf[512], stage_conf[512], zip_path[512], src_good[512], src_bad[512];
    (void)snprintf(stage_shelf, sizeof(stage_shelf), "%s/stage/shelf_mono", tmp_dir);
    check(&ok_cnt, bs_os_mkdir_p(stage_shelf) == 0, "mkdir stage shelf_mono");
    (void)snprintf(stage_conf, sizeof(stage_conf), "%s/shelf.conf", stage_shelf);
    const char *new_conf = "id = shelf_mono\nversion = 11.3.0\nkind = runtime\n";
    check(&ok_cnt, bs_os_write_file_atomic(stage_conf, new_conf, strlen(new_conf)) == 0,
          "write new shelf_mono/shelf.conf");

    (void)snprintf(zip_path, sizeof(zip_path), "%s/shelf_mono.zip", tmp_dir);
    const char *ditto_argv[] = {
        "/usr/bin/ditto", "-c", "-k", "--keepParent", stage_shelf, zip_path, nullptr
    };
    check(&ok_cnt, bs_os_run_quiet(ditto_argv) == 0, "ditto pack fixture shelf_mono.zip");

    char sha_out[256] = {0};
    size_t sha_len = 0u;
    const char *sha_argv[] = { "/usr/bin/shasum", "-a", "256", zip_path, nullptr };
    check(&ok_cnt, bs_os_run_capture(sha_argv, 5000u, sha_out, sizeof(sha_out), &sha_len) == 0 && sha_len >= 64u,
          "compute fixture sha256");
    sha_out[64] = '\0';

    bs_os_stat_t st;
    (void)bs_mem_zero(nullptr, &st, sizeof(st));
    check(&ok_cnt, bs_os_stat(zip_path, &st) == 0 && st.byte_size > 0u, "stat fixture zip");

    (void)snprintf(src_bad, sizeof(src_bad), "%s/bad_source.json", tmp_dir);
    char bad_json[1024];
    (void)snprintf(bad_json, sizeof(bad_json),
                   "{\"schema\":\"blacksmith.source.v1\",\"kind\":\"shelf_catalog\",\"id\":\"s\","
                   "\"name\":\"S\",\"owner\":\"frumplethrall\",\"repo\":\"frumplethrall/Blacksmith.shelves\","
                   "\"version\":\"1.0.0.0\",\"items\":[{\"id\":\"shelf_mono\",\"shelf_kind\":\"runtime\","
                   "\"version\":\"11.3.0\",\"assets\":[{\"role\":\"shelf\",\"filename\":\"shelf_mono.zip\","
                   "\"url\":\"file://%s\",\"sha256\":\"0000000000000000000000000000000000000000000000000000000000000000\","
                   "\"bytes\":%llu}]}]}\n",
                   zip_path, (unsigned long long)st.byte_size);
    check(&ok_cnt, bs_os_write_file_atomic(src_bad, bad_json, strlen(bad_json)) == 0, "write bad_source.json");

    char msg[256] = {0};
    check(&ok_cnt, bs_app_updates_install(tmp_dir, repo_root, BS_APP_UPD_SHELF, "shelf_mono",
                                          nullptr, src_bad, msg, sizeof(msg)) != 0,
          "tampered SHA-256 fixture rejected");
    check(&ok_cnt, strstr(msg, "SHA-256") != nullptr, "error message mentions SHA-256 mismatch");

    (void)snprintf(src_good, sizeof(src_good), "%s/good_source.json", tmp_dir);
    char good_json[1024];
    (void)snprintf(good_json, sizeof(good_json),
                   "{\"schema\":\"blacksmith.source.v1\",\"kind\":\"shelf_catalog\",\"id\":\"s\","
                   "\"name\":\"S\",\"owner\":\"frumplethrall\",\"repo\":\"frumplethrall/Blacksmith.shelves\","
                   "\"version\":\"1.0.0.0\",\"items\":[{\"id\":\"shelf_mono\",\"shelf_kind\":\"runtime\","
                   "\"version\":\"11.3.0\",\"assets\":[{\"role\":\"shelf\",\"filename\":\"shelf_mono.zip\","
                   "\"url\":\"file://%s\",\"sha256\":\"%s\",\"bytes\":%llu}]}]}\n",
                   zip_path, sha_out, (unsigned long long)st.byte_size);
    check(&ok_cnt, bs_os_write_file_atomic(src_good, good_json, strlen(good_json)) == 0, "write good_source.json");

    check(&ok_cnt, bs_app_updates_install(tmp_dir, repo_root, BS_APP_UPD_SHELF, "shelf_mono",
                                          nullptr, src_good, msg, sizeof(msg)) == 0,
          "verified SHA-256 fixture installs cleanly");

    /* Re-check clears the SHELVES alert! */
    check(&ok_cnt, bs_app_updates_check(tmp_dir, repo_root, "0.1.7.0", 1, rep) == 0,
          "re-check after shelf update");
    check(&ok_cnt, (rep->tab_alerts & BS_APP_TAB_ALERT_SHELVES) == 0u,
          "SHELVES alert cleared after installing 11.3.0");

    bs_mem_host_free(nullptr, rep);
    (void)bs_os_remove_tree(tmp_dir);
    (void)bs_os_stdout_printf("[PASS] test_bs_app_updates: %d/24 checks clean\n", ok_cnt);
    return 0;
}
