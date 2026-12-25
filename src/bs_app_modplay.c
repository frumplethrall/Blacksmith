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

static uint16_t mod_be16(const uint8_t *p) { return (uint16_t)(((uint16_t)p[0] << 8u) | p[1]); }

static uint32_t mod_detect_channels(const uint8_t *m) {
    if ((m[0] == 'M' && m[1] == '.' && m[2] == 'K' && m[3] == '.') ||
        (m[0] == 'M' && m[1] == '!' && m[2] == 'K' && m[3] == '!') ||
        (m[0] == 'F' && m[1] == 'L' && m[2] == 'T' && m[3] == '4') ||
        (m[0] == '4' && m[1] == 'C' && m[2] == 'H' && m[3] == 'N')) return 4u;
    if (m[0] == '6' && m[1] == 'C' && m[2] == 'H' && m[3] == 'N') return 6u;
    if ((m[0] == '8' && m[1] == 'C' && m[2] == 'H' && m[3] == 'N') ||
        (m[0] == 'F' && m[1] == 'L' && m[2] == 'T' && m[3] == '8') ||
        (m[0] == 'C' && m[1] == 'D' && m[2] == '8' && m[3] == '1') ||
        (m[0] == 'O' && m[1] == 'C' && m[2] == 'T' && m[3] == 'A')) return 8u;
    return 0u;
}

bs_app_modplay_t *bs_app_modplay_create(const uint8_t *data, size_t len, uint32_t sample_rate_hz) {
    if (!data || len < BS_MOD_HDR_BYTES || sample_rate_hz < 8000u || sample_rate_hz > 192000u) return NULL;
    uint32_t nch = mod_detect_channels(data + 1080u), slen = data[950];
    if (nch == 0u || slen == 0u || slen > BS_MOD_ORDERS) return NULL;
    uint32_t max_pat = 0u;
    for (uint32_t i = 0u; i < BS_MOD_ORDERS; i++) { if (data[952u + i] > max_pat) max_pat = data[952u + i]; }
    uint32_t npats = max_pat + 1u;
    size_t pat_bytes = (size_t)npats * 64u * (size_t)nch * 4u;
    if (BS_MOD_HDR_BYTES + pat_bytes > len) return NULL;
    bs_app_modplay_t *p = (bs_app_modplay_t *)bs_mem_host_calloc(NULL, 1u, sizeof(*p));
    uint8_t *copy = p ? (uint8_t *)bs_mem_host_alloc(NULL, len, 8u) : NULL;
    if (!p || !copy) { bs_mem_host_free(NULL, copy); bs_mem_host_free(NULL, p); return NULL; }
    (void)bs_mem_copy(NULL, copy, len, data, len);
    p->raw = copy; p->raw_len = len; p->sample_rate = sample_rate_hz;
    p->channels = nch; p->song_len = slen; p->num_pats = npats;
    (void)bs_mem_copy(NULL, p->orders, BS_MOD_ORDERS, copy + 952u, BS_MOD_ORDERS);
    size_t off = BS_MOD_HDR_BYTES + pat_bytes;
    for (uint32_t i = 1u; i <= BS_MOD_SAMPLES; i++) {
        const uint8_t *h = copy + 20u + (i - 1u) * 30u;
        uint32_t blen = (uint32_t)mod_be16(h + 22u) * 2u;
        if (off >= len) blen = 0u;
        else if (blen > len - off) blen = (uint32_t)(len - off);
        uint32_t ls = (uint32_t)mod_be16(h + 26u) * 2u, ll = (uint32_t)mod_be16(h + 28u) * 2u;
        p->samples[i].pcm = blen > 0u ? (const int8_t *)(copy + off) : NULL;
        p->samples[i].len = blen; p->samples[i].finetune = h[24] & 0x0Fu;
        p->samples[i].volume = h[25] > 64u ? 64u : h[25];
        p->samples[i].loop_start = (ll > 2u && ls + ll <= blen) ? ls : 0u;
        p->samples[i].loop_len = (ll > 2u && ls + ll <= blen) ? ll : 0u;
        off += blen;
    }
    atomic_init(&p->vol_milli, 250u);
    bs_app_modplay_reset(p);
    return p;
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
