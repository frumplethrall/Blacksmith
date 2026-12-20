/* BlacksmithApp/src/bs_app_selftest.c — Test Build preflight & natural alerts. */
#include "bs_app_selftest.h"
#include "bs_app_installer.h"
#include "bs_bellows_mem_ops.h"
#include <stdio.h>
#include <string.h>

static void st_cstr(char *dst, size_t cap, const char *src) {
    if (!dst || !cap) return;
    if (!src) { dst[0] = '\0'; return; }
    size_t n = strlen(src);
    if (n >= cap) n = cap - 1u;
    if (n) (void)bs_mem_copy(NULL, dst, cap, src, n);
    dst[n] = '\0';
}

void bs_app_selftest_format_alert(uint32_t err_kind, const char *patron,
                                  const char *dep, const char *detail,
                                  bs_app_selftest_alert_t *out) {
    if (!out) return;
    (void)bs_mem_zero(NULL, out, sizeof(*out));
    const char *p = (patron && patron[0]) ? patron : "This Patron";
    const char *d = (dep && dep[0]) ? dep : "another Patron";
    const char *r = (detail && detail[0]) ? detail : "an unexpected renderer error";
    out->err_kind = err_kind;
    st_cstr(out->patron_name, sizeof(out->patron_name), p);
    st_cstr(out->dep_name, sizeof(out->dep_name), dep ? dep : "");
    if (err_kind == BS_SELFTEST_ERR_MISSING_DEP) {
        (void)snprintf(out->title, sizeof(out->title), "%s needs another Patron", p);
        (void)snprintf(out->body, sizeof(out->body), "Hey, %s broke, because it relies on %s. %s",
                       p, d, (detail && detail[0]) ? detail : "Install or enable it and try again.");
    } else if (err_kind == BS_SELFTEST_ERR_ORDER) {
        out->can_autofix = 1u;
        (void)snprintf(out->title, sizeof(out->title), "%s is in the wrong Boot Order", p);
        (void)snprintf(out->body, sizeof(out->body),
                       "Hey, %s broke, because it relies on %s loading before it. Fix the Boot Order and give it another shot.", p, d);
    } else if (err_kind == BS_SELFTEST_ERR_CRASH) {
        (void)snprintf(out->title, sizeof(out->title), "%s crashed during Test Build", p);
        (void)snprintf(out->body, sizeof(out->body),
                       "Hey, %s crashed out mid-test (%s). It's potentially a bug in that Patron or the renderer.", p, r);
    } else if (err_kind == BS_SELFTEST_ERR_BOOT) {
        (void)snprintf(out->title, sizeof(out->title), "Couldn't start the Test Build window");
        (void)snprintf(out->body, sizeof(out->body),
                       "Hey, Blacksmith couldn't start the Test Build window for this reason: %s. It's potentially a bug in the renderer or Metal setup.", r);
    } else {
        (void)snprintf(out->title, sizeof(out->title), "%s errored out", p);
        (void)snprintf(out->body, sizeof(out->body),
                       "Hey, %s errored out for this reason: %s. It's potentially a bug in the renderer.", p, r);
    }
}
