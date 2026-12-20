/*
 * BlacksmithApp/tests/test_bs_app_patrons.c
 * Real-boundary verification for bs_app_patrons: static manifest discovery
 * (zero dlopen), patrons.conf merge, drag-drop reorder, cap-pin preservation,
 * capability-graph validation (ORDER/DISABLED/MISSING), topological autofix,
 * undo order restore, and local .patron import/remove.
 */
#include "bs_app_installer.h"
#include "bs_app_patrons.h"
#include "bs_bellows_mem_ops.h"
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

static int find_stem(const bs_app_patrons_t *m, const char *stem, bs_app_patron_item_t *out) {
    uint32_t n = bs_app_patrons_count(m);
    for (uint32_t i = 0u; i < n; i++) {
        bs_app_patron_item_t it;
        if (bs_app_patrons_get(m, i, &it) == BS_APP_OK && strcmp(it.stem, stem) == 0) {
            if (out) (void)bs_mem_copy(NULL, out, sizeof(*out), &it, sizeof(it));
            return (int)i;
        }
    }
    return -1;
}

static int write_synth_patron_ex(const char *root, const char *stem, const char *title,
                                 const char *ver, uint32_t sdk_abi, const char *min_sdk,
                                 const char *provides, const char *requires) {
    char d_macos[512], d_res[512], f_exec[512], f_conf[512];
    snprintf(d_macos, sizeof(d_macos), "%s/%s.patron/Contents/MacOS", root, stem);
    snprintf(d_res, sizeof(d_res), "%s/%s.patron/Contents/Resources", root, stem);
    snprintf(f_exec, sizeof(f_exec), "%s/%s", d_macos, stem);
    snprintf(f_conf, sizeof(f_conf), "%s/manifest.conf", d_res);
    if (bs_os_mkdir_p(d_macos) != 0 || bs_os_mkdir_p(d_res) != 0) return -1;
    static const char kStubExec[] = "SYNTH_PATRON_BIN\n";
    if (bs_os_write_file_atomic(f_exec, kStubExec, sizeof(kStubExec) - 1u) != 0) return -1;
    char conf[640];
    int n = snprintf(conf, sizeof(conf),
                     "stem=%s\ntitle=%s\nversion=%s\nsdk_abi=%u\nexec=%s\nprovides=%s\n%s%s%s%s%s%s",
                     stem, title, (ver && ver[0]) ? ver : "0.1.0.0", sdk_abi, stem, provides,
                     (requires && requires[0]) ? "requires=" : "",
                     (requires && requires[0]) ? requires : "",
                     (requires && requires[0]) ? "\n" : "",
                     (min_sdk && min_sdk[0]) ? "min_sdk_version=" : "",
                     (min_sdk && min_sdk[0]) ? min_sdk : "",
                     (min_sdk && min_sdk[0]) ? "\n" : "");
    if (n <= 0 || (size_t)n >= sizeof(conf)) return -1;
    return bs_os_write_file_atomic(f_conf, conf, (size_t)n);
}

static int write_synth_patron(const char *root, const char *stem, const char *title,
                              const char *provides, const char *requires) {
    return write_synth_patron_ex(root, stem, title, "0.2.0.0", 1u, NULL, provides, requires);
}

int main(int argc, char **argv) {
    int use_synth = (argc < 2 || !argv[1] || !argv[1][0]) ? 1 : 0;
    char synth_dir[256], import_src_dir[256];
    snprintf(synth_dir, sizeof(synth_dir), "/tmp/bs_test_app_patrons_%d", bs_os_pid());
    snprintf(import_src_dir, sizeof(import_src_dir), "/tmp/bs_test_app_import_%d", bs_os_pid());
    const char *patrons_dir = use_synth ? synth_dir : argv[1];
    if (use_synth) {
        (void)bs_os_remove_tree(synth_dir);
        (void)bs_os_remove_tree(import_src_dir);
        if (write_synth_patron(synth_dir, "vk", "Blacksmith Vulkan 1.4 Patron", "driver.vk", NULL) != 0 ||
            write_synth_patron(synth_dir, "dxvk", "DXVK (D3D9 / D3D10 / D3D11 over Vulkan)",
                               "driver.d3d9,driver.d3d10,driver.d3d11", "driver.vk") != 0 ||
            write_synth_patron(synth_dir, "overlay", "Blacksmith Overlay Patron",
                               "feature.overlay", NULL) != 0 ||
            write_synth_patron(synth_dir, "spotify", "Spotify Overlay Mini-Player Patron",
                               "feature.music_overlay", "feature.overlay") != 0 ||
            write_synth_patron(import_src_dir, "fsr", "AMD FSR Upscaler Patron",
                               "polish.fsr", NULL) != 0) {
            fprintf(stderr, "[FAIL] setup synthetic .patron fixture dir %s\n", synth_dir);
            (void)bs_os_remove_tree(synth_dir);
            (void)bs_os_remove_tree(import_src_dir);
            return 1;
        }
    }

    char conf_path[256];
    snprintf(conf_path, sizeof(conf_path), "/tmp/bs_test_app_patrons_%d.conf", bs_os_pid());
    const char *seed =
        "# Initial test order\n"
        "vk\n"
        "dxvk\n"
        "-spotify\n"
        "overlay\n"
        "cap:driver.d3d10 = dxvk\n";
    (void)bs_os_write_file_atomic(conf_path, seed, strlen(seed));

    bs_app_patrons_t *m = bs_app_patrons_create(patrons_dir, conf_path);
    uint32_t min_expected = use_synth ? 4u : 9u;
    CHECK(m != NULL && bs_app_patrons_count(m) >= min_expected,
          "P1 discovered >=%u .patron bundles from %s (count=%u, zero dlopen)",
          min_expected, patrons_dir, m ? bs_app_patrons_count(m) : 0u);
    if (!m) {
        (void)bs_os_unlink(conf_path);
        if (use_synth) {
            (void)bs_os_remove_tree(synth_dir);
            (void)bs_os_remove_tree(import_src_dir);
        }
        return 1;
    }

    bs_app_patron_item_t vk_it, dxvk_it, sp_it;
    int vk_i   = find_stem(m, "vk", &vk_it);
    int dxvk_i = find_stem(m, "dxvk", &dxvk_it);
    int sp_i   = find_stem(m, "spotify", &sp_it);
    CHECK(vk_i == 0 && strcmp(vk_it.display_name, "Blacksmith Vulkan 1.4 Patron") == 0 &&
          vk_it.enabled == 1u && strcmp(vk_it.filename, "vk.patron") == 0 &&
          strcmp(vk_it.version, "0.2.0.0") == 0 && vk_it.provides_count == 1u,
          "P2 static manifest read vk title='%s' ver='%s' provides=%u rank=%d",
          vk_it.display_name, vk_it.version, vk_it.provides_count, vk_i);
    CHECK(dxvk_i == 1 && dxvk_it.requires_count == 1u && strcmp(dxvk_it.requires[0], "driver.vk") == 0,
          "P3 static manifest read dxvk requires='%s' rank=%d", dxvk_it.requires[0], dxvk_i);
    CHECK(sp_i == 2 && sp_it.enabled == 0u,
          "P4 preserved -spotify disabled flag");

    /* Drag dxvk above vk -> triggers BS_APP_CONFLICT_ORDER. */
    int mrc = bs_app_patrons_move(m, 1u, 0u);
    int src = bs_app_patrons_save(m);
    bs_app_patron_conflict_t confs[8];
    uint32_t c_cnt = 0u;
    int vrc = bs_app_patrons_validate(m, confs, 8u, &c_cnt);
    CHECK(mrc == BS_APP_OK && src == BS_APP_OK && vrc == BS_APP_OK &&
          c_cnt == 1u && confs[0].kind == BS_APP_CONFLICT_ORDER &&
          strcmp(confs[0].patron_stem, "dxvk") == 0 && strcmp(confs[0].provider_stem, "vk") == 0,
          "P5 drag dxvk above vk triggered BS_APP_CONFLICT_ORDER (count=%u msg='%s')",
          c_cnt, c_cnt ? confs[0].message : "");

    /* Disable vk -> triggers BS_APP_CONFLICT_DISABLED. */
    int vk_now = find_stem(m, "vk", NULL);
    (void)bs_app_patrons_set_enabled(m, (uint32_t)vk_now, 0u);
    (void)bs_app_patrons_validate(m, confs, 8u, &c_cnt);
    CHECK(c_cnt == 1u && confs[0].kind == BS_APP_CONFLICT_DISABLED,
          "P6 disabled provider triggered BS_APP_CONFLICT_DISABLED");

    /* Autofix must re-enable vk, place vk before dxvk, and clear all conflicts. */
    int arc = bs_app_patrons_autofix(m);
    (void)bs_app_patrons_save(m);
    (void)bs_app_patrons_validate(m, confs, 8u, &c_cnt);
    int vk_fixed   = find_stem(m, "vk", &vk_it);
    int dxvk_fixed = find_stem(m, "dxvk", &dxvk_it);
    CHECK(arc == BS_APP_OK && c_cnt == 0u && vk_it.enabled == 1u && vk_fixed < dxvk_fixed,
          "P7 autofix re-enabled vk (%d) before dxvk (%d) with 0 conflicts", vk_fixed, dxvk_fixed);

    /* Reload and confirm persisted order + preserved cap: pin. */
    bs_app_patrons_destroy(m);
    bs_app_patrons_t *m2 = bs_app_patrons_create(patrons_dir, conf_path);
    size_t clen = 0u;
    char *raw = (char *)bs_os_read_file_alloc(NULL, conf_path, 16384u, &clen);
    int pin_kept = (raw && strstr(raw, "cap:driver.d3d10 = dxvk") != NULL) ? 1 : 0;
    bs_mem_host_free(NULL, raw);
    CHECK(m2 != NULL && pin_kept == 1, "P8 reload preserved cap:driver.d3d10 pin");

    /* Undo restore_order + local .patron import & remove. */
    const char *undo_stems[4]   = { "dxvk", "vk", "spotify", "overlay" };
    const uint32_t undo_en[4]   = { 1u, 1u, 1u, 1u };
    int rrc = bs_app_patrons_restore_order(m2, undo_stems, undo_en, 4u);
    CHECK(rrc == BS_APP_OK && find_stem(m2, "dxvk", NULL) == 0 && find_stem(m2, "vk", NULL) == 1,
          "P9 restore_order restored exact undo snapshot");

    if (use_synth) {
        char src_fsr[320], err[128];
        snprintf(src_fsr, sizeof(src_fsr), "%s/fsr.patron", import_src_dir);
        int irc = bs_app_patrons_import(m2, src_fsr, err, sizeof(err));
        int fsr_idx = find_stem(m2, "fsr", NULL);
        CHECK(irc == BS_APP_OK && fsr_idx >= 0,
              "P10 imported local fsr.patron cleanly (idx=%d)", fsr_idx);
        int rmrc = (fsr_idx >= 0) ? bs_app_patrons_remove(m2, (uint32_t)fsr_idx, err, sizeof(err)) : -1;
        CHECK(rmrc == BS_APP_OK && find_stem(m2, "fsr", NULL) < 0,
              "P11 removed fsr.patron from Patrons/ and patrons.conf cleanly");

        /* P12: min_sdk_version + sdk_abi validation (compat, legacy empty, ABI split, feature floor). */
        char abi_dir[256], abi_conf[256];
        snprintf(abi_dir, sizeof(abi_dir), "/tmp/bs_test_app_abi_%d", bs_os_pid());
        snprintf(abi_conf, sizeof(abi_conf), "/tmp/bs_test_app_abi_%d.conf", bs_os_pid());
        (void)bs_os_remove_tree(abi_dir);
        (void)bs_os_unlink(abi_conf);
        (void)write_synth_patron_ex(abi_dir, "compat", "Compat Patron", "0.2.0.0", 1u, "0.4.0.0",
                                    "feature.compat", NULL);
        (void)write_synth_patron_ex(abi_dir, "legacy", "Legacy Patron", "0.1.0.0", 1u, NULL,
                                    "feature.legacy", NULL);
        (void)write_synth_patron_ex(abi_dir, "split", "Split ABI Patron", "0.3.0.0", 1u, "0.5.0.0",
                                    "feature.split", NULL);
        (void)write_synth_patron_ex(abi_dir, "newer", "Newer Feature Patron", "0.2.1.0", 1u, "0.4.9.0",
                                    "feature.newer", NULL);
        bs_app_patrons_t *m_abi = bs_app_patrons_create(abi_dir, abi_conf);
        bs_app_patron_conflict_t ac[8];
        uint32_t ac_cnt = 0u;
        int avrc = m_abi ? bs_app_patrons_validate(m_abi, ac, 8u, &ac_cnt) : -1;
        int saw_split = 0, saw_newer = 0, bad_compat = 0;
        for (uint32_t i = 0u; i < ac_cnt; i++) {
            if (ac[i].kind == BS_APP_CONFLICT_ABI_MISMATCH && strcmp(ac[i].patron_stem, "split") == 0) saw_split = 1;
            if (ac[i].kind == BS_APP_CONFLICT_ABI_MISMATCH && strcmp(ac[i].patron_stem, "newer") == 0) saw_newer = 1;
            if (strcmp(ac[i].patron_stem, "compat") == 0 || strcmp(ac[i].patron_stem, "legacy") == 0) bad_compat = 1;
        }
        bs_app_patron_item_t compat_it;
        int compat_idx = m_abi ? find_stem(m_abi, "compat", &compat_it) : -1;
        CHECK(avrc == BS_APP_OK && ac_cnt == 2u && saw_split == 1 && saw_newer == 1 && bad_compat == 0 &&
              compat_idx >= 0 && strcmp(compat_it.sdk_min_version, "0.4.0.0") == 0,
              "P12 ABI compat gate caught split + feature floor while passing compat & legacy (cnt=%u)", ac_cnt);

        /* P13: static <stem>.test profile discovery (zero dlopen). */
        char tf_path[320];
        snprintf(tf_path, sizeof(tf_path), "%s/compat.patron/Contents/Resources/compat.test", abi_dir);
        static const char kTestProfile[] =
            "schema = 1\nname = Compat Triangle\nkind = graphics\ncapability = selftest.gfx.compat\n"
            "requires = driver.vk, feature.overlay\nstage_ms = 2400\nshow_huds = 1\n"
            "description = Renders a rotating triangle.\n";
        (void)bs_os_write_file_atomic(tf_path, kTestProfile, sizeof(kTestProfile) - 1u);
        (void)bs_app_patrons_reload(m_abi);
        bs_app_patron_item_t t_yes, t_no;
        (void)find_stem(m_abi, "compat", &t_yes);
        (void)find_stem(m_abi, "legacy", &t_no);
        CHECK(t_yes.has_test == 1u && strcmp(t_yes.test_kind, "graphics") == 0 &&
              strcmp(t_yes.test_cap, "selftest.gfx.compat") == 0 && t_yes.test_stage_ms == 2400u &&
              t_yes.test_show_huds == 1u && t_yes.test_requires_count == 2u &&
              strcmp(t_yes.test_requires[0], "driver.vk") == 0 && t_no.has_test == 0u,
              "P13 static .test discovery parsed kind='%s' cap='%s' reqs=%u (no-test=%u)",
              t_yes.test_kind, t_yes.test_cap, t_yes.test_requires_count, t_no.has_test);
        bs_app_patrons_destroy(m_abi);
        (void)bs_os_remove_tree(abi_dir);
        (void)bs_os_unlink(abi_conf);
    }

    bs_app_patrons_destroy(m2);
    (void)bs_os_unlink(conf_path);
    if (use_synth) {
        (void)bs_os_remove_tree(synth_dir);
        (void)bs_os_remove_tree(import_src_dir);
    }
    printf("BS_APP_PATRONS: fails=%d\n", g_fails);
    return (g_fails == 0) ? 0 : 1;
}
