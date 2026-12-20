/* BlacksmithApp/src/bs_app_selftest_io.c — Showcase runner & atomic report I/O. */
#include "bs_app_selftest.h"
#include "bs_app_installer.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"
#include "bs_shopkeep_host.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void io_san(char *dst, size_t cap, const char *src) {
    size_t j = 0u;
    for (size_t i = 0u; src && src[i] && j + 1u < cap; i++) dst[j++] = (src[i] == '|' || src[i] == '\n' || src[i] == '\r') ? ' ' : src[i];
    if (cap) dst[j] = '\0';
}

static size_t io_app(char *b, size_t cap, size_t p, const char *s) {
    size_t n = strlen(s); if (p + n >= cap) n = (p < cap) ? (cap - 1u - p) : 0u;
    if (n) (void)bs_mem_copy(NULL, b + p, cap - p, s, n);
    b[p + n] = '\0'; return p + n;
}

int bs_app_selftest_run_to_file(const bs_selftest_showcase_cfg_t *cfg, const char *path) {
    bs_selftest_showcase_report_t rep;
    (void)bs_mem_zero(NULL, &rep, sizeof(rep));
    int rc = bs_host_run_gfx_showcase(cfg, &rep);
    if (!path || !path[0]) return (rc == 0 && rep.passed) ? BS_APP_OK : BS_APP_ERR_STAGE_FAILED;
    char *buf = (char *)bs_mem_host_calloc(NULL, 1u, 16384u);
    if (!buf) return BS_APP_ERR_NOMEM;
    char ln[640], g[64], sum[192], cp[64], lb[64], dp[64], dt[160];
    io_san(g, sizeof(g), rep.win_gpu_name); io_san(sum, sizeof(sum), rep.summary);
    (void)snprintf(ln, sizeof(ln), "passed=%u\nerr_kind=%u\nstage_count=%u\noverlay_hud=%u\nprofiler_hud=%u\nwin_gpu=%s\nsummary=%s\n",
                   rep.passed, rep.err_kind, rep.stage_count, rep.overlay_hud_active, rep.profiler_hud_active, g, sum);
    size_t pos = io_app(buf, 16384u, 0u, ln);
    for (uint32_t i = 0u; i < rep.stage_count && i < BS_SELFTEST_MAX_STAGES; i++) {
        const bs_selftest_gfx_stage_result_t *s = &rep.stages[i];
        io_san(cp, sizeof(cp), s->cap_name); io_san(lb, sizeof(lb), s->patron_label);
        io_san(dp, sizeof(dp), s->dep_name); io_san(dt, sizeof(dt), s->detail);
        (void)snprintf(ln, sizeof(ln), "stage=%u|%u|%u|%d|%u|%u|%u|%u|%u|%u|%u|%s|%s|%s|%s\n",
                       i, s->passed, s->err_kind, s->rc, s->frames_rendered, s->sampled_texels, s->non_black_texels,
                       s->nan_texels, s->inf_texels, s->nibbler_faults, (uint32_t)(s->avg_fps * 10.0f + 0.5f), cp, lb, dp, dt);
        pos = io_app(buf, 16384u, pos, ln);
    }
    int wrc = bs_os_write_file_atomic(path, buf, pos);
    bs_mem_host_free(NULL, buf);
    return (wrc == 0 && rc == 0 && rep.passed) ? BS_APP_OK : BS_APP_ERR_STAGE_FAILED;
}

static void io_parse_stage(char *v, bs_selftest_showcase_report_t *out) {
    char *f[15]; uint32_t nf = 0u;
    for (char *p = v; nf < 15u; ) {
        f[nf++] = p; char *bar = strchr(p, '|');
        if (!bar) break; *bar = '\0'; p = bar + 1;
    }
    uint32_t idx = (nf >= 15u) ? (uint32_t)strtoul(f[0], NULL, 10) : BS_SELFTEST_MAX_STAGES;
    if (idx >= BS_SELFTEST_MAX_STAGES) return;
    bs_selftest_gfx_stage_result_t *s = &out->stages[idx];
    s->passed = (uint32_t)strtoul(f[1], NULL, 10); s->err_kind = (uint32_t)strtoul(f[2], NULL, 10);
    s->rc = (int32_t)strtol(f[3], NULL, 10); s->frames_rendered = (uint32_t)strtoul(f[4], NULL, 10);
    s->sampled_texels = (uint32_t)strtoul(f[5], NULL, 10); s->non_black_texels = (uint32_t)strtoul(f[6], NULL, 10);
    s->nan_texels = (uint32_t)strtoul(f[7], NULL, 10); s->inf_texels = (uint32_t)strtoul(f[8], NULL, 10);
    s->nibbler_faults = (uint32_t)strtoul(f[9], NULL, 10); s->avg_fps = (float)strtoul(f[10], NULL, 10) / 10.0f;
    io_san(s->cap_name, sizeof(s->cap_name), f[11]); io_san(s->patron_label, sizeof(s->patron_label), f[12]);
    io_san(s->dep_name, sizeof(s->dep_name), f[13]); io_san(s->detail, sizeof(s->detail), f[14]);
}

int bs_app_selftest_read_report(const char *path, bs_selftest_showcase_report_t *out) {
    if (!path || !path[0] || !out) return BS_APP_ERR_INVALID;
    (void)bs_mem_zero(NULL, out, sizeof(*out));
    size_t len = 0u; char *buf = (char *)bs_os_read_file_alloc(NULL, path, 65536u, &len);
    if (!buf) return BS_APP_ERR_STAGE_FAILED;
    for (char *p = buf; *p; ) {
        char *nl = strchr(p, '\n'); if (nl) *nl = '\0';
        char *eq = strchr(p, '=');
        if (eq) {
            *eq = '\0'; char *v = eq + 1;
            if (strcmp(p, "passed") == 0) out->passed = (uint32_t)strtoul(v, NULL, 10);
            else if (strcmp(p, "err_kind") == 0) out->err_kind = (uint32_t)strtoul(v, NULL, 10);
            else if (strcmp(p, "stage_count") == 0) out->stage_count = (uint32_t)strtoul(v, NULL, 10);
            else if (strcmp(p, "overlay_hud") == 0) out->overlay_hud_active = (uint32_t)strtoul(v, NULL, 10);
            else if (strcmp(p, "profiler_hud") == 0) out->profiler_hud_active = (uint32_t)strtoul(v, NULL, 10);
            else if (strcmp(p, "win_gpu") == 0) io_san(out->win_gpu_name, sizeof(out->win_gpu_name), v);
            else if (strcmp(p, "summary") == 0) io_san(out->summary, sizeof(out->summary), v);
            else if (strcmp(p, "stage") == 0) io_parse_stage(v, out);
        }
        p = nl ? (nl + 1) : (p + strlen(p));
    }
    bs_mem_host_free(NULL, buf);
    return BS_APP_OK;
}
