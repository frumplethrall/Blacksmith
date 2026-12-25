/*
 * BlacksmithApp/tests/test_bs_app_modplay.c
 * Real C23 regression tests for the pure-C23 ProTracker MOD tracker player
 * against the bundled Star Control II / UQM resources/shipyard.mod asset.
 */
#include "bs_app_modplay.h"
#include "bs_bellows_mem_ops.h"

#include <math.h>
#include <stdint.h>
#include <stdio.h>

static int check(int cond, const char *msg) {
    if (!cond) { (void)fprintf(stderr, "[FAIL] %s\n", msg); return 1; }
    return 0;
}

int main(int argc, char **argv) {
    const char *app_dir = (argc > 1 && argv[1] && argv[1][0]) ? argv[1] : ".";
    char mod_path[512];
    (void)snprintf(mod_path, sizeof(mod_path), "%s/resources/shipyard.mod", app_dir);
    int fails = 0;

    /* M1: reject NULL / truncated / bogus buffers */
    uint8_t bad[32] = {0};
    fails += check(bs_app_modplay_create(NULL, 0u, 44100u) == NULL, "M1a null data rejected");
    fails += check(bs_app_modplay_create(bad, sizeof(bad), 44100u) == NULL, "M1b short buffer rejected");
    fails += check(bs_app_modplay_create_from_file("/nonexistent/shipyard.mod", 44100u) == NULL, "M1c missing file rejected");

    /* M2: load real shipyard.mod and verify metadata + 25% default volume */
    bs_app_modplay_t *p = bs_app_modplay_create_from_file(mod_path, 44100u);
    fails += check(p != NULL, "M2a shipyard.mod loaded cleanly");
    if (!p) return 1;
    fails += check(bs_app_modplay_get_channels(p) == 4u, "M2b 4-channel ProTracker M.K.");
    fails += check(bs_app_modplay_get_song_length(p) == 21u, "M2c song length == 21");
    fails += check(fabsf(bs_app_modplay_get_volume(p) - 0.25f) < 0.002f, "M2d default volume starts at 25%");

    /* M3: volume clamping */
    bs_app_modplay_set_volume(p, -0.5f);
    fails += check(bs_app_modplay_get_volume(p) == 0.0f, "M3a negative volume clamps to 0");
    bs_app_modplay_set_volume(p, 3.0f);
    fails += check(bs_app_modplay_get_volume(p) == 1.0f, "M3b >1 volume clamps to 1");
    bs_app_modplay_set_volume(p, 0.25f);

    /* M4: render 2 seconds of stereo 44.1 kHz PCM and verify real bounded audio */
    const uint32_t frames = 88200u;
    float *l1 = (float *)bs_mem_host_alloc(NULL, (uint64_t)frames * sizeof(float), 16u);
    float *r1 = (float *)bs_mem_host_alloc(NULL, (uint64_t)frames * sizeof(float), 16u);
    float *l2 = (float *)bs_mem_host_alloc(NULL, (uint64_t)frames * sizeof(float), 16u);
    float *r2 = (float *)bs_mem_host_alloc(NULL, (uint64_t)frames * sizeof(float), 16u);
    if (!l1 || !r1 || !l2 || !r2) return 2;

    bs_app_modplay_render_stereo_f32(p, l1, r1, frames);
    double sum_l = 0.0, sum_r = 0.0;
    float peak_25 = 0.0f;
    int bad_fp = 0;
    for (uint32_t i = 0u; i < frames; i++) {
        if (!isfinite(l1[i]) || !isfinite(r1[i]) || fabsf(l1[i]) > 1.0f || fabsf(r1[i]) > 1.0f) bad_fp = 1;
        sum_l += (double)l1[i] * (double)l1[i];
        sum_r += (double)r1[i] * (double)r1[i];
        if (fabsf(l1[i]) > peak_25) peak_25 = fabsf(l1[i]);
        if (fabsf(r1[i]) > peak_25) peak_25 = fabsf(r1[i]);
    }
    double rms_l = sqrt(sum_l / (double)frames), rms_r = sqrt(sum_r / (double)frames);
    fails += check(!bad_fp, "M4a all rendered samples finite and bounded in [-1, 1]");
    fails += check(rms_l > 0.005 && rms_r > 0.005, "M4b non-silent stereo RMS energy");

    /* M5: deterministic reset + mute silence + 100% linear scaling */
    bs_app_modplay_reset(p);
    bs_app_modplay_render_stereo_f32(p, l2, r2, frames);
    int diff = 0;
    for (uint32_t i = 0u; i < frames; i++) { if (l1[i] != l2[i] || r1[i] != r2[i]) { diff = 1; break; } }
    fails += check(!diff, "M5a reset reproduces bit-identical stereo PCM");

    bs_app_modplay_reset(p);
    bs_app_modplay_set_volume(p, 0.0f);
    bs_app_modplay_render_stereo_f32(p, l2, r2, 4096u);
    float peak_0 = 0.0f;
    for (uint32_t i = 0u; i < 4096u; i++) {
        if (fabsf(l2[i]) > peak_0) peak_0 = fabsf(l2[i]);
        if (fabsf(r2[i]) > peak_0) peak_0 = fabsf(r2[i]);
    }
    fails += check(peak_0 == 0.0f, "M5b volume 0 produces exact silence");

    bs_app_modplay_reset(p);
    bs_app_modplay_set_volume(p, 1.0f);
    bs_app_modplay_render_stereo_f32(p, l2, r2, frames);
    float peak_100 = 0.0f;
    for (uint32_t i = 0u; i < frames; i++) {
        if (fabsf(l2[i]) > peak_100) peak_100 = fabsf(l2[i]);
        if (fabsf(r2[i]) > peak_100) peak_100 = fabsf(r2[i]);
    }
    fails += check(peak_100 > peak_25 * 3.0f, "M5c 100% volume scales linearly above 25%");

    bs_mem_host_free(NULL, l1); bs_mem_host_free(NULL, r1);
    bs_mem_host_free(NULL, l2); bs_mem_host_free(NULL, r2);
    bs_app_modplay_destroy(p);
    if (fails == 0) {
        (void)printf("[PASS] test_bs_app_modplay (shipyard.mod 4ch 21-ord RMS=%.4f/%.4f peak25=%.3f peak100=%.3f)\n",
                     rms_l, rms_r, peak_25, peak_100);
    }
    return fails == 0 ? 0 : 1;
}
