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

static int st_check_cap_req(const bs_app_patrons_t *m, uint32_t pi, const bs_app_patron_item_t *p,
                            const char *req, bs_app_selftest_alert_t *al) {
    uint32_t n = bs_app_patrons_count(m), after = UINT32_MAX, dis = UINT32_MAX;
    bs_app_patron_item_t prov;
    for (uint32_t j = 0u; j < n; j++) {
        if (j == pi || bs_app_patrons_get(m, j, &prov) != BS_APP_OK) continue;
        int match = 0;
        for (uint32_t k = 0u; k < prov.provides_count; k++) if (strcmp(prov.provides[k], req) == 0) match = 1;
        if (!match) continue;
        if (prov.enabled && j < pi) return 0;
        if (prov.enabled && after == UINT32_MAX) after = j;
        if (!prov.enabled && dis == UINT32_MAX) dis = j;
    }
    if (after != UINT32_MAX && bs_app_patrons_get(m, after, &prov) == BS_APP_OK) {
        bs_app_selftest_format_alert(BS_SELFTEST_ERR_ORDER, p->display_name, prov.display_name, NULL, al);
    } else if (dis != UINT32_MAX && bs_app_patrons_get(m, dis, &prov) == BS_APP_OK) {
        bs_app_selftest_format_alert(BS_SELFTEST_ERR_MISSING_DEP, p->display_name, prov.display_name, "It's turned off right now — turn it on in Boot Order and try again.", al);
        al->can_autofix = 1u;
    } else {
        bs_app_selftest_format_alert(BS_SELFTEST_ERR_MISSING_DEP, p->display_name, req, "No installed Patron provides it right now.", al);
    }
    return 1;
}

int bs_app_selftest_preflight(const bs_app_patrons_t *m, bs_app_selftest_alert_t *al) {
    if (!m || !al) return BS_APP_ERR_INVALID;
    (void)bs_mem_zero(NULL, al, sizeof(*al));
    bs_app_patron_conflict_t confs[4];
    uint32_t cnt = 0u;
    if (bs_app_patrons_validate(m, confs, 4u, &cnt) == BS_APP_OK && cnt > 0u) {
        bs_app_patron_item_t p, pr;
        const char *pn = (bs_app_patrons_get(m, confs[0].patron_idx, &p) == BS_APP_OK) ? p.display_name : confs[0].patron_stem;
        const char *dn = (confs[0].provider_idx != UINT32_MAX && bs_app_patrons_get(m, confs[0].provider_idx, &pr) == BS_APP_OK) ? pr.display_name : confs[0].required_cap;
        if (confs[0].kind == BS_APP_CONFLICT_ORDER) bs_app_selftest_format_alert(BS_SELFTEST_ERR_ORDER, pn, dn, NULL, al);
        else if (confs[0].kind == BS_APP_CONFLICT_DISABLED) {
            bs_app_selftest_format_alert(BS_SELFTEST_ERR_MISSING_DEP, pn, dn, "It's turned off right now — turn it on in Boot Order and try again.", al);
            al->can_autofix = 1u;
        } else if (confs[0].kind == BS_APP_CONFLICT_MISSING) bs_app_selftest_format_alert(BS_SELFTEST_ERR_MISSING_DEP, pn, dn, "No installed Patron provides it right now.", al);
        else bs_app_selftest_format_alert(BS_SELFTEST_ERR_RENDER, pn, NULL, confs[0].message, al);
        return 1;
    }
    uint32_t n = bs_app_patrons_count(m);
    for (uint32_t i = 0u; i < n; i++) {
        bs_app_patron_item_t p;
        if (bs_app_patrons_get(m, i, &p) != BS_APP_OK || !p.enabled || !p.has_test) continue;
        for (uint32_t r = 0u; r < p.test_requires_count; r++)
            if (st_check_cap_req(m, i, &p, p.test_requires[r], al)) return 1;
    }
    return 0;
}
