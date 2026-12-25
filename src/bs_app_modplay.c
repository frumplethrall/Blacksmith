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
    int32_t          jump_order, break_row;
    _Atomic uint32_t vol_milli;
};

static const double k_mod_ft_mul[16] = {
    1.0, 0.9928056, 0.9856630, 0.9785721, 0.9715319, 0.9645425, 0.9576033, 0.9507140,
    1.0594631, 1.0518409, 1.0442738, 1.0367611, 1.0293022, 1.0218971, 1.0145453, 1.0072464
};
static const uint8_t k_mod_sine[32] = {
    0, 24, 49, 74, 97, 120, 141, 161, 180, 197, 212, 224, 235, 244, 250, 253,
    255, 253, 250, 244, 235, 224, 212, 197, 180, 161, 141, 120, 97, 74, 49, 24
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
    p->jump_order = -1; p->break_row = -1;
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

static void mod_vol_slide(bs_mod_chan_t *c, uint8_t prm) {
    int32_t v = (int32_t)c->volume + (int32_t)(prm >> 4u) - (int32_t)(prm & 0x0Fu);
    c->volume = (uint8_t)(v < 0 ? 0 : (v > 64 ? 64 : v));
}

static void mod_step_row(bs_app_modplay_t *p) {
    uint32_t pat = p->orders[p->order_idx % p->song_len];
    if (pat >= p->num_pats) pat = 0u;
    const uint8_t *row = p->raw + BS_MOD_HDR_BYTES + ((size_t)pat * 64u + p->row_idx) * (size_t)p->channels * 4u;
    for (uint32_t i = 0u; i < p->channels; i++) {
        bs_mod_chan_t *c = &p->ch[i];
        const uint8_t *cell = row + i * 4u;
        uint8_t smp = (uint8_t)((cell[0] & 0xF0u) | (cell[2] >> 4u));
        uint16_t per = (uint16_t)(((uint16_t)(cell[0] & 0x0Fu) << 8u) | cell[1]);
        uint8_t eff = cell[2] & 0x0Fu, prm = cell[3];
        c->effect = eff; c->param = prm;
        if (smp >= 1u && smp <= BS_MOD_SAMPLES) { c->sample = smp; c->volume = p->samples[smp].volume; }
        if (per > 0u) {
            if (eff == 3u || eff == 5u) { c->target_period = per; }
            else { c->period = per; c->pos = (eff == 9u) ? (double)((uint32_t)prm << 8u) : 0.0; c->vib_pos = 0u; }
        }
        if (eff == 3u && prm) c->porta_speed = prm;
        else if (eff == 4u) { if (prm >> 4u) c->vib_param = (uint8_t)((c->vib_param & 0x0Fu) | (prm & 0xF0u)); if (prm & 0x0Fu) c->vib_param = (uint8_t)((c->vib_param & 0xF0u) | (prm & 0x0Fu)); }
        else if (eff == 0xBu) p->jump_order = (int32_t)prm;
        else if (eff == 0xCu) c->volume = prm > 64u ? 64u : prm;
        else if (eff == 0xDu) p->break_row = (int32_t)((prm >> 4u) * 10u + (prm & 0x0Fu));
        else if (eff == 0xEu) {
            uint8_t sub = prm >> 4u, val = prm & 0x0Fu;
            if (sub == 1u && c->period > val) c->period = (uint16_t)(c->period - val);
            else if (sub == 2u && c->period > 0u) c->period = (uint16_t)(c->period + val);
            else if (sub == 0xAu) c->volume = (uint8_t)(c->volume + val > 64u ? 64u : c->volume + val);
            else if (sub == 0xBu) c->volume = (uint8_t)(c->volume > val ? c->volume - val : 0u);
        } else if (eff == 0xFu && prm > 0u) { if (prm < 32u) p->speed = prm; else p->bpm = prm; }
    }
}

static void mod_step_tick(bs_app_modplay_t *p) {
    if (p->tick_idx == 0u) {
        mod_step_row(p);
    } else {
        for (uint32_t i = 0u; i < p->channels; i++) {
            bs_mod_chan_t *c = &p->ch[i];
            if (c->effect == 1u && c->period > c->param) c->period = (uint16_t)(c->period - c->param);
            else if (c->effect == 2u && c->period > 0u) c->period = (uint16_t)(c->period + c->param);
            else if (c->effect == 3u || c->effect == 5u) {
                if (c->target_period > 0u && c->period > 0u) {
                    if (c->period < c->target_period) c->period = (uint16_t)(c->period + c->porta_speed > c->target_period ? c->target_period : c->period + c->porta_speed);
                    else if (c->period > c->target_period) c->period = (uint16_t)(c->period > c->porta_speed && c->period - c->porta_speed > c->target_period ? c->period - c->porta_speed : c->target_period);
                }
                if (c->effect == 5u) mod_vol_slide(c, c->param);
            } else if (c->effect == 4u || c->effect == 6u) {
                c->vib_pos = (uint8_t)((c->vib_pos + (c->vib_param >> 4u)) & 63u);
                if (c->effect == 6u) mod_vol_slide(c, c->param);
            } else if (c->effect == 0xAu) { mod_vol_slide(c, c->param); }
            else if (c->effect == 0xEu && (c->param >> 4u) == 0xCu && p->tick_idx == (c->param & 0x0Fu)) { c->volume = 0u; }
        }
    }
    p->tick_idx++;
    if (p->tick_idx >= (p->speed > 0u ? p->speed : 6u)) {
        p->tick_idx = 0u;
        if (p->jump_order >= 0 || p->break_row >= 0) {
            p->order_idx = (p->jump_order >= 0) ? ((uint32_t)p->jump_order % p->song_len) : ((p->order_idx + 1u) % p->song_len);
            p->row_idx = (p->break_row >= 0 && p->break_row < 64) ? (uint32_t)p->break_row : 0u;
            p->jump_order = -1; p->break_row = -1;
        } else if (++p->row_idx >= 64u) { p->row_idx = 0u; p->order_idx = (p->order_idx + 1u) % p->song_len; }
    }
}

void bs_app_modplay_render_stereo_f32(bs_app_modplay_t *p, float *out_l, float *out_r, uint32_t frames) {
    if (!p || !out_l || !out_r || frames == 0u) return;
    float master = (float)atomic_load_explicit(&p->vol_milli, memory_order_relaxed) * 0.001f;
    float gain = master / (p->channels <= 4u ? 2.0f : 3.0f);
    for (uint32_t f = 0u; f < frames; f++) {
        if (p->tick_rem == 0u) { mod_step_tick(p); p->tick_rem = (p->sample_rate * 5u) / (2u * (p->bpm >= 32u ? p->bpm : 125u)); }
        if (p->tick_rem > 0u) p->tick_rem--;
        float ml = 0.0f, mr = 0.0f;
        for (uint32_t i = 0u; i < p->channels; i++) {
            bs_mod_chan_t *c = &p->ch[i];
            if (c->period == 0u || c->sample == 0u || c->sample > BS_MOD_SAMPLES) continue;
            const bs_mod_sample_t *s = &p->samples[c->sample];
            if (!s->pcm || s->len == 0u) continue;
            uint32_t idx = (uint32_t)c->pos;
            if (idx >= s->len) { c->period = 0u; continue; }
            uint32_t nxt = idx + 1u;
            if (s->loop_len > 0u && nxt >= s->loop_start + s->loop_len) nxt = s->loop_start;
            float frac = (float)(c->pos - (double)idx);
            float s0 = (float)s->pcm[idx] * (1.0f / 128.0f), s1 = (nxt < s->len) ? (float)s->pcm[nxt] * (1.0f / 128.0f) : 0.0f;
            float val = (s0 + (s1 - s0) * frac) * ((float)c->volume * (1.0f / 64.0f));
            bool left_ch = ((i & 3u) == 0u || (i & 3u) == 3u);
            ml += val * (left_ch ? 0.72f : 0.28f); mr += val * (left_ch ? 0.28f : 0.72f);
            double per = (double)c->period * k_mod_ft_mul[s->finetune & 0x0Fu];
            if (c->effect == 4u || c->effect == 6u) {
                double d = ((double)k_mod_sine[c->vib_pos & 31u] * (double)(c->vib_param & 0x0Fu)) / 128.0;
                per += (c->vib_pos < 32u) ? d : -d;
            }
            if (per < 14.0) per = 14.0;
            c->pos += (BS_MOD_PAL_CLOCK / per) / (double)p->sample_rate;
            if (s->loop_len > 0u) { while (c->pos >= (double)(s->loop_start + s->loop_len)) c->pos -= (double)s->loop_len; }
            else if (c->pos >= (double)s->len) { c->period = 0u; }
        }
        ml *= gain; mr *= gain;
        out_l[f] = ml < -1.0f ? -1.0f : (ml > 1.0f ? 1.0f : ml);
        out_r[f] = mr < -1.0f ? -1.0f : (mr > 1.0f ? 1.0f : mr);
    }
}
