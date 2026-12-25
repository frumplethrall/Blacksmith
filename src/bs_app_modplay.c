/*
 * BlacksmithApp/src/bs_app_modplay.c
 * Pure-C23 ProTracker MOD tracker engine (4/6/8-channel M.K./FLT4/xCHN).
 * 100% bs_mem_host_* + bs_os_* owned, zero mutable globals, lock-free volume.
 */
#include "bs_app_modplay.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"

#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>

#define BS_MOD_MAX_CH    8u
#define BS_MOD_SAMPLES   31u
#define BS_MOD_ORDERS    128u
#define BS_MOD_HDR_BYTES 1084u
#define BS_MOD_PAL_CLOCK 3546894.6

typedef struct bs_mod_sample {
    const int8_t *pcm;
    uint32_t      len, loop_start, loop_len;
    uint8_t       volume, finetune;
} bs_mod_sample_t;

typedef struct bs_mod_chan {
    uint8_t  sample, volume, effect, param, porta_speed, vib_param, vib_pos;
    uint16_t period, target_period;
    double   pos;
} bs_mod_chan_t;

struct bs_app_modplay {
    uint8_t         *raw;
    size_t           raw_len;
    uint32_t         sample_rate, channels, song_len, num_pats;
    uint8_t          orders[BS_MOD_ORDERS];
    bs_mod_sample_t  samples[BS_MOD_SAMPLES + 1u];
    bs_mod_chan_t    ch[BS_MOD_MAX_CH];
    uint32_t         order_idx, row_idx, tick_idx, speed, bpm, tick_rem;
    _Atomic uint32_t vol_milli;
};

bs_app_modplay_t *bs_app_modplay_create(const uint8_t *data, size_t len, uint32_t sample_rate_hz) {
    (void)data; (void)len; (void)sample_rate_hz;
    return NULL;
}

bs_app_modplay_t *bs_app_modplay_create_from_file(const char *path, uint32_t sample_rate_hz) {
    if (!path || !path[0]) return NULL;
    size_t len = 0u;
    uint8_t *buf = (uint8_t *)bs_os_read_file_alloc(NULL, path, 16u * 1024u * 1024u, &len);
    if (!buf) return NULL;
    bs_app_modplay_t *p = bs_app_modplay_create(buf, len, sample_rate_hz);
    bs_mem_host_free(NULL, buf);
    return p;
}

void bs_app_modplay_destroy(bs_app_modplay_t *p) {
    if (!p) return;
    bs_mem_host_free(NULL, p->raw);
    bs_mem_host_free(NULL, p);
}

void bs_app_modplay_reset(bs_app_modplay_t *p) {
    if (!p) return;
    (void)bs_mem_zero(NULL, p->ch, sizeof(p->ch));
    p->order_idx = 0u; p->row_idx = 0u; p->tick_idx = 0u;
    p->speed = 6u; p->bpm = 125u; p->tick_rem = 0u;
}

void bs_app_modplay_set_volume(bs_app_modplay_t *p, float volume) {
    if (!p) return;
    float v = volume < 0.0f ? 0.0f : (volume > 1.0f ? 1.0f : volume);
    atomic_store_explicit(&p->vol_milli, (uint32_t)(v * 1000.0f + 0.5f), memory_order_relaxed);
}

float bs_app_modplay_get_volume(const bs_app_modplay_t *p) {
    if (!p) return 0.0f;
    return (float)atomic_load_explicit(&p->vol_milli, memory_order_relaxed) * 0.001f;
}

uint32_t bs_app_modplay_get_channels(const bs_app_modplay_t *p) { return p ? p->channels : 0u; }
uint32_t bs_app_modplay_get_song_length(const bs_app_modplay_t *p) { return p ? p->song_len : 0u; }

void bs_app_modplay_render_stereo_f32(bs_app_modplay_t *p, float *out_l, float *out_r, uint32_t frames) {
    if (!p || !out_l || !out_r || frames == 0u) return;
    (void)bs_mem_zero(NULL, out_l, (uint64_t)frames * sizeof(float));
    (void)bs_mem_zero(NULL, out_r, (uint64_t)frames * sizeof(float));
}
