/*
 * BlacksmithApp/include/bs_app_selftest.h
 * Pure-C23 Test Build preflight validator, conversational alert formatter,
 * and isolated showcase report I/O backed strictly by `blacksmith.bsmith`.
 */
#ifndef BS_APP_SELFTEST_H
#define BS_APP_SELFTEST_H

#include "bs_abi_selftest.h"
#include "bs_app_patrons.h"
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct bs_app_selftest_alert {
    uint32_t err_kind;    /* bs_selftest_err_kind_t */
    uint32_t can_autofix; /* 1 if Boot Order autofix can resolve it */
    char     patron_name[96];
    char     dep_name[96];
    char     title[96];
    char     body[384];
} bs_app_selftest_alert_t;

void bs_app_selftest_format_alert(uint32_t err_kind, const char *patron_name,
                                  const char *dep_name, const char *detail,
                                  bs_app_selftest_alert_t *out);
int  bs_app_selftest_preflight(const bs_app_patrons_t *mgr, bs_app_selftest_alert_t *out_alert);
int  bs_app_selftest_run_to_file(const bs_selftest_showcase_cfg_t *cfg, const char *report_path);
int  bs_app_selftest_read_report(const char *report_path, bs_selftest_showcase_report_t *out);

#ifdef __cplusplus
}
#endif
#endif /* BS_APP_SELFTEST_H */
