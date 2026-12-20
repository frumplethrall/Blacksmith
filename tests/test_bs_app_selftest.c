/* BlacksmithApp/tests/test_bs_app_selftest.c — Test Build preflight, alerts & report I/O. */
#include "bs_app_selftest.h"
#include "bs_bellows_os.h"
#include <stdio.h>
#include <string.h>

static int g_fails = 0;
#define CHECK(c, ...) do { if (c) { printf("[PASS] " __VA_ARGS__); printf("\n"); } \
    else { fprintf(stderr, "[FAIL] " __VA_ARGS__); fprintf(stderr, "\n"); g_fails++; } } while (0)

static void write_patron(const char *root, const char *stem, const char *title,
                         const char *prov, const char *req, const char *treq) {
    char p[320], buf[512];
    snprintf(p, sizeof(p), "%s/%s.patron/Contents/MacOS", root, stem); (void)bs_os_mkdir_p(p);
    snprintf(p, sizeof(p), "%s/%s.patron/Contents/MacOS/%s", root, stem, stem); (void)bs_os_write_file_atomic(p, "B\n", 2u);
    snprintf(p, sizeof(p), "%s/%s.patron/Contents/Resources", root, stem); (void)bs_os_mkdir_p(p);
    snprintf(p, sizeof(p), "%s/%s.patron/Contents/Resources/manifest.conf", root, stem);
    int n = snprintf(buf, sizeof(buf), "stem=%s\ntitle=%s\nversion=0.1.0.0\nsdk_abi=1\nexec=%s\nprovides=%s\n%s%s\n",
                     stem, title, stem, prov, req ? "requires=" : "", req ? req : "");
    (void)bs_os_write_file_atomic(p, buf, (size_t)n);
    if (treq) {
        snprintf(p, sizeof(p), "%s/%s.patron/Contents/Resources/%s.test", root, stem, stem);
        n = snprintf(buf, sizeof(buf), "schema=1\nname=%s\nkind=graphics\ncapability=selftest.gfx.%s\nrequires=%s\n", title, stem, treq);
        (void)bs_os_write_file_atomic(p, buf, (size_t)n);
    }
}

int main(void) {
    bs_app_selftest_alert_t al;
    bs_app_selftest_format_alert(BS_SELFTEST_ERR_RENDER, "Vulkan Patron", NULL, "flat solid frame", &al);
    CHECK(strstr(al.body, "Hey, Vulkan Patron errored out for this reason: flat solid frame") && strstr(al.body, "potentially a bug in the renderer"), "S1 render alert");
    char dir[256], cf[256];
    snprintf(dir, sizeof(dir), "/tmp/bs_st_app_%d", bs_os_pid());
    snprintf(cf, sizeof(cf), "/tmp/bs_st_app_%d.conf", bs_os_pid());
    (void)bs_os_remove_tree(dir);
    write_patron(dir, "dxvk", "DXVK Patron", "driver.d3d11", "driver.vk", NULL);
    write_patron(dir, "vk", "Vulkan Patron", "driver.vk", NULL, "feature.overlay");
    (void)bs_os_write_file_atomic(cf, "dxvk\nvk\n", 8u);
    bs_app_patrons_t *m = bs_app_patrons_create(dir, cf);
    CHECK(bs_app_selftest_preflight(m, &al) == 1 && al.err_kind == BS_SELFTEST_ERR_ORDER && al.can_autofix == 1u && strstr(al.body, "relies on Vulkan Patron"), "S2 order alert");
    (void)bs_app_patrons_autofix(m);
    CHECK(bs_app_selftest_preflight(m, &al) == 1 && al.err_kind == BS_SELFTEST_ERR_MISSING_DEP && strstr(al.body, "feature.overlay"), "S3 .test req alert");
    bs_app_patrons_destroy(m); (void)bs_os_remove_tree(dir); (void)bs_os_unlink(cf);
    char rp[256]; snprintf(rp, sizeof(rp), "/tmp/bs_st_rep_%d.txt", bs_os_pid());
    bs_selftest_showcase_cfg_t cfg = { (uint32_t)sizeof(cfg), 256u, 256u, 0u, 2u, 100u, 0u, NULL, NULL, NULL };
    bs_selftest_showcase_report_t rep;
    CHECK(bs_app_selftest_run_to_file(&cfg, rp) == 0 && bs_app_selftest_read_report(rp, &rep) == 0 &&
          rep.passed == 1u && rep.stage_count == 1u && rep.stages[0].passed == 1u &&
          rep.stages[0].non_black_texels > 0u, "S4 headless showcase & report round-trip");
    (void)bs_os_unlink(rp);
    return g_fails ? 1 : 0;
}
