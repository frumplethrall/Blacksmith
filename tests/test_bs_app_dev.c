/*
 * BlacksmithApp/tests/test_bs_app_dev.c
 * Real end-to-end tests for bs_app_dev (SDK probe, atomic install/uninstall with
 * pkg-config prefix rewrite, real blacksmith.bsmith Mach-O symbol verification,
 * compile-time Forge C23 Doorway Registry, and dev_flags.conf persistence).
 */
#include "bs_app_dev.h"
#include "bs_app_installer.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"
#include "bs_shopkeep_host.h"

#include <stdio.h>
#include <string.h>

#define CHECK(cond, msg) do { \
    if (!(cond)) { \
        fprintf(stderr, "[FAIL] %s:%d: %s\n", __FILE__, __LINE__, (msg)); \
        return 1; \
    } \
} while (0)

int main(int argc, char **argv) {
    if (argc < 2 || !argv[1][0]) {
        fprintf(stderr, "Usage: %s <path-to-blacksmith-sdk>\n", argv[0]);
        return 2;
    }
    const char *src_sdk = argv[1];

    /* 1. Compile-time Forge C23 Doorway Registry */
    bs_app_doorway_info_t dws[BS_APP_DEV_MAX_DOORWAYS];
    uint32_t dw_cnt = 0u;
    CHECK(bs_app_dev_list_doorways(dws, BS_APP_DEV_MAX_DOORWAYS, &dw_cnt) == BS_APP_OK, "list_doorways ok");
    CHECK(dw_cnt == 12u, "expected 12 Forge C23 doorways (incl. forge.temper.v1 + forge.config.v1)");
    int saw_temper_dw = 0, saw_config_dw = 0;
    for (uint32_t i = 0u; i < dw_cnt; i++) {
        CHECK(dws[i].name[0] != '\0', "doorway name non-empty");
        CHECK(dws[i].owner[0] != '\0', "doorway owner non-empty");
        CHECK(dws[i].struct_bytes >= 32u, "doorway struct_bytes positive");
        CHECK(dws[i].abi_version == 1u, "doorway abi_version == 1");
        if (strcmp(dws[i].name, "forge.temper.v1") == 0) saw_temper_dw = 1;
        if (strcmp(dws[i].name, "forge.config.v1") == 0) saw_config_dw = 1;
    }
    CHECK(saw_temper_dw == 1 && saw_config_dw == 1, "forge.temper.v1 and forge.config.v1 present in doorway registry");
    printf("[PASS] T1: Forge C23 Doorway Registry (%u contracts, live compile-time sizeof)\n", dw_cnt);

    /* 2. Real Mach-O verification on blacksmith.bsmith */
    char host_lib[512];
    (void)snprintf(host_lib, sizeof(host_lib), "%s/lib/blacksmith.bsmith", src_sdk);
    bs_app_sym_report_t srep;
    CHECK(bs_app_dev_verify_symbols(host_lib, &srep) == BS_APP_OK, "verify_symbols ok");
    CHECK(srep.passed == 1, srep.summary);
    CHECK(srep.dylib_ok == 1 && srep.deps_ok == 1 && srep.codesign_ok == 1, "mach-o/deps/codesign ok");
    CHECK(srep.exported_count >= 100u, "exported_count >= 100");
    CHECK(srep.leaked_patron_count == 0u, "0 Patron symbol leaks");
    CHECK(srep.leaked_internal_count == 0u, "0 internal/retired symbol leaks");
    CHECK(srep.host_uuid[0] != '\0', "LC_UUID extracted");
    printf("[PASS] T2: Sealed symbols verified (%s · UUID=%s)\n", srep.summary, srep.host_uuid);

    /* 3. Atomic SDK install, probe, pkg-config prefix rewrite & validated uninstall in /tmp */
    char root[256], dst_sdk[320], bogus_dir[320], err[256];
    (void)snprintf(root, sizeof(root), "/tmp/bs_app_dev_test_%u", bs_os_pid());
    (void)snprintf(dst_sdk, sizeof(dst_sdk), "%s/SDK", root);
    (void)snprintf(bogus_dir, sizeof(bogus_dir), "%s/NotAnSDK", root);
    (void)bs_os_remove_tree(root);
    CHECK(bs_os_mkdir_p(bogus_dir) == 0, "mkdir bogus");

    bs_version_info_t hvi;
    (void)bs_mem_zero(NULL, &hvi, sizeof(hvi));
    bs_host_get_version(&hvi);

    bs_app_sdk_info_t info;
    CHECK(bs_app_dev_probe_sdk(dst_sdk, src_sdk, host_lib, &info) == BS_APP_OK, "probe pre-install");
    CHECK(info.installed == 0u && info.bundled_available == 1u, "not installed yet, bundled ready");
    CHECK(info.header_count >= 40u && info.total_bytes > 1000000ull, "header count & size probed");
    CHECK(info.host_uuid[0] != '\0', "uuid probed");
    CHECK(strcmp(info.version, hvi.text) == 0 && strcmp(info.host_version, hvi.text) == 0 &&
          strcmp(info.version, "1.0.0") != 0 && info.abi_gen == hvi.abi_gen &&
          info.abi_support_window == BS_ABI_SUPPORT_WINDOW,
          "live SDK & host version match bs_host_get_version()");

    CHECK(bs_app_dev_install_sdk(src_sdk, dst_sdk, err, sizeof(err)) == BS_APP_OK, err);
    CHECK(bs_app_dev_probe_sdk(dst_sdk, src_sdk, NULL, &info) == BS_APP_OK, "probe post-install");
    CHECK(info.installed == 1u && info.header_count >= 40u, "installed verified");

    /* Verify blacksmith-sdk.pc prefix= rewritten cleanly to dst_sdk (zero /Users/ leak) */
    char pc_path[384];
    (void)snprintf(pc_path, sizeof(pc_path), "%s/lib/pkgconfig/blacksmith-sdk.pc", dst_sdk);
    size_t pc_len = 0u;
    char *pc_txt = (char *)bs_os_read_file_alloc(NULL, pc_path, 16384u, &pc_len);
    CHECK(pc_txt != NULL && pc_len > 0u, "pc readable");
    char want_prefix[384];
    (void)snprintf(want_prefix, sizeof(want_prefix), "prefix=%s", dst_sdk);
    CHECK(strstr(pc_txt, want_prefix) != NULL, "pc prefix rewritten to dst_sdk");
    CHECK(strstr(pc_txt, "/Users/") == NULL, "zero /Users/ leak in installed pc");
    bs_mem_host_free(NULL, pc_txt);

    /* Verify bs-patron-winegen executable bit preserved if shipped in SDK */
    char src_wg[512], dst_wg[512];
    (void)snprintf(src_wg, sizeof(src_wg), "%s/bin/bs-patron-winegen", src_sdk);
    (void)snprintf(dst_wg, sizeof(dst_wg), "%s/bin/bs-patron-winegen", dst_sdk);
    if (bs_os_path_exists(src_wg)) {
        CHECK(bs_os_path_executable(dst_wg) != 0, "installed bin/bs-patron-winegen executable");
    }

    /* Verify uninstall refuses non-SDK directory, then cleanly removes dst_sdk */
    CHECK(bs_app_dev_uninstall_sdk(bogus_dir, err, sizeof(err)) != BS_APP_OK, "refuses non-SDK dir");
    CHECK(bs_os_path_exists(bogus_dir) != 0, "bogus_dir untouched");
    CHECK(bs_app_dev_uninstall_sdk(dst_sdk, err, sizeof(err)) == BS_APP_OK, err);
    CHECK(bs_os_path_exists(dst_sdk) == 0, "dst_sdk cleanly uninstalled");
    printf("[PASS] T3: Atomic SDK install, prefix rewrite, guard & uninstall verified\n");

    /* 4. Developer diagnostics flags persistence & live env bridge */
    char conf_path[320], env_str[256];
    (void)snprintf(conf_path, sizeof(conf_path), "%s/dev_flags.conf", root);
    bs_app_dev_flags_t f_in = { .core_strict = 1u, .strict_comp_barriers = 0u,
                                .metal_validation = 1u, .nibbler_capture = 1u,
                                .temper_override = "apple_m1" };
    bs_app_dev_flags_t f_out;
    CHECK(bs_app_dev_save_flags(conf_path, &f_in) == BS_APP_OK, "save_flags ok");
    CHECK(bs_app_dev_load_flags(conf_path, &f_out) == BS_APP_OK, "load_flags ok");
    CHECK(f_out.core_strict == 1u && f_out.strict_comp_barriers == 0u &&
          f_out.metal_validation == 1u && f_out.nibbler_capture == 1u &&
          strcmp(f_out.temper_override, "apple_m1") == 0, "flags + temper_override roundtrip exact");
    CHECK(bs_app_dev_format_env_prefix(&f_out, env_str, sizeof(env_str)) == BS_APP_OK, "format_env");
    CHECK(strcmp(env_str, "BS_CORE_STRICT=1 MTL_DEBUG_LAYER=1 BLACKSMITH_CAPTURE=1 BLACKSMITH_TEMPER=apple_m1") == 0,
          "env prefix exact");
    bs_app_dev_apply_live_env(&f_out);
    CHECK(bs_os_getenv("BS_CORE_STRICT") != NULL && strcmp(bs_os_getenv("BS_CORE_STRICT"), "1") == 0, "live env set");
    CHECK(bs_os_getenv("BLACKSMITH_TEMPER") != NULL && strcmp(bs_os_getenv("BLACKSMITH_TEMPER"), "apple_m1") == 0,
          "live BLACKSMITH_TEMPER set");
    bs_app_dev_flags_t f_off;
    (void)bs_mem_zero(NULL, &f_off, sizeof(f_off));
    bs_app_dev_apply_live_env(&f_off);
    CHECK(bs_os_getenv("BS_CORE_STRICT") == NULL, "live env unset");
    CHECK(bs_os_getenv("BLACKSMITH_TEMPER") == NULL, "live BLACKSMITH_TEMPER unset");

    /* Verify long custom .temper path (>64 chars) round-trips without truncation */
    char long_temper[220];
    (void)snprintf(long_temper, sizeof(long_temper),
                   "~/Library/Application Support/Blacksmith/CustomTempers/apple_silicon_verification_long_directory_path_segment_one/segment_two/my_custom_profile.temper");
    bs_app_dev_flags_t f_long = { .core_strict = 0u, .strict_comp_barriers = 0u,
                                  .metal_validation = 0u, .nibbler_capture = 0u };
    (void)snprintf(f_long.temper_override, sizeof(f_long.temper_override), "%s", long_temper);
    bs_app_dev_flags_t f_long_out;
    char long_env[768];
    CHECK(bs_app_dev_save_flags(conf_path, &f_long) == BS_APP_OK, "save long temper path");
    CHECK(bs_app_dev_load_flags(conf_path, &f_long_out) == BS_APP_OK, "load long temper path");
    CHECK(strcmp(f_long_out.temper_override, long_temper) == 0, "long temper path preserved without 64-byte truncation");
    CHECK(bs_app_dev_format_env_prefix(&f_long_out, long_env, sizeof(long_env)) == BS_APP_OK &&
          strstr(long_env, long_temper) != NULL, "long temper env prefix intact");

    (void)bs_os_remove_tree(root);
    printf("[PASS] T4: dev_flags.conf round-trip & live env bridge verified\n");
    return 0;
}
