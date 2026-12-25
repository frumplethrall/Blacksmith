/*
 * BlacksmithApp/include/bs_app_modplay.h
 * Sealed opaque pure-C23 ProTracker MOD tracker player contract.
 * 100% bs_mem_host_* owned, zero mutable globals, lock-free real-time PCM render.
 */
#ifndef BS_APP_MODPLAY_H
#define BS_APP_MODPLAY_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct bs_app_modplay bs_app_modplay_t;

bs_app_modplay_t *bs_app_modplay_create(const uint8_t *data, size_t len, uint32_t sample_rate_hz);
bs_app_modplay_t *bs_app_modplay_create_from_file(const char *path, uint32_t sample_rate_hz);
void              bs_app_modplay_destroy(bs_app_modplay_t *player);

void              bs_app_modplay_reset(bs_app_modplay_t *player);
void              bs_app_modplay_set_volume(bs_app_modplay_t *player, float volume);
float             bs_app_modplay_get_volume(const bs_app_modplay_t *player);
uint32_t          bs_app_modplay_get_channels(const bs_app_modplay_t *player);
uint32_t          bs_app_modplay_get_song_length(const bs_app_modplay_t *player);
void              bs_app_modplay_render_stereo_f32(bs_app_modplay_t *player,
                                                   float *out_left,
                                                   float *out_right,
                                                   uint32_t frame_count);

#ifdef __cplusplus
}
#endif

#endif /* BS_APP_MODPLAY_H */
