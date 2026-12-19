/*
 * BlacksmithApp/include/bs_app_diagnostics.h
 * Layer-1 pure-C23 Game Discovery, `.nibble` Archive Inspector, and Per-Game
 * Cache Manager backed strictly by `blacksmith.bsmith` (`bs_nibbler_archive_read_*`
 * and Bellows OS/memory APIs).
 *
 * ZERO AppKit, Metal, Objective-C, or raw libc memory calls; ZERO static inline;
 * ZERO mutable globals.
 */
#ifndef BS_APP_DIAGNOSTICS_H
#define BS_APP_DIAGNOSTICS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define BS_APP_DIAG_MAX_GAMES   256u
#define BS_APP_DIAG_MAX_NIBBLES 64u
#define BS_APP_DIAG_MAX_CACHE   128u
#define BS_APP_DIAG_MAX_ENTRIES 128u

typedef struct bs_app_game {
    char     id[64];
    char     name[128];
    char     blacksmith_dir[512]; /* <GameFolder>/Blacksmith or ~/Library/Logs/Blacksmith */
    char     nibbler_dir[512];    /* <blacksmith_dir>/Nibbler (or Captures/Logs fallback) */
    uint32_t nibble_count;
    uint32_t cache_file_count;
    uint64_t nibble_total_bytes;
    uint64_t cache_total_bytes;
    uint32_t is_custom;           /* 1 if added via extra_dirs_conf (removable) */
    char     custom_path[512];    /* Original path stored in extra_dirs_conf */
} bs_app_game_t;

typedef struct bs_app_nibble_entry {
    char     name[160];
    uint64_t raw_bytes;
    uint64_t comp_bytes;
    uint32_t is_text;
} bs_app_nibble_entry_t;

typedef struct bs_app_nibble_info {
    char     filename[128];
    char     full_path[512];
    uint64_t byte_size;
    int64_t  mtime_sec;
    uint32_t entry_count;
    uint32_t frame_count; /* Number of distinct frames/live_* capture folders */
    uint32_t is_archive;  /* 1 = .nibble PKZIP archive, 0 = legacy .log */
} bs_app_nibble_info_t;

typedef struct bs_app_cache_file {
    char     rel_path[256]; /* Relative to game's blacksmith_dir (e.g. cache/pso.metallib) */
    char     category[64];
    uint64_t byte_size;
    int64_t  mtime_sec;
} bs_app_cache_file_t;

/* Discovers games with Blacksmith data folders from Steam `libraryfolders.vdf`,
 * user-added folders in `extra_dirs_conf`, and `~/Library/Logs/Blacksmith`. */
int bs_app_diag_discover_games(const char *home_dir,
                               const char *extra_dirs_conf,
                               bs_app_game_t *out, uint32_t cap,
                               uint32_t *out_count);

/* Appends a custom game or Blacksmith data folder to `extra_dirs_conf` atomically (exact match dedup). */
int bs_app_diag_add_game_dir(const char *extra_dirs_conf, const char *dir_path);

/* Removes an exact custom game folder entry from `extra_dirs_conf` atomically. */
int bs_app_diag_remove_game_dir(const char *extra_dirs_conf, const char *dir_path);

/* Scans `.nibble`/`.log`/`.txt` files inside a single `nibbler_dir`, sorted newest-first. */
int bs_app_diag_scan_nibbles(const char *nibbler_dir,
                             bs_app_nibble_info_t *out, uint32_t cap,
                             uint32_t *out_count);

/* Scans `.nibble`/`.log`/`.txt` files across Nibbler/, Captures/, Logs/, and root of `blacksmith_dir`. */
int bs_app_diag_scan_game_logs(const char *blacksmith_dir,
                               bs_app_nibble_info_t *out, uint32_t cap,
                               uint32_t *out_count);

/* Lists entries inside a `.nibble` PKZIP archive (manifest.json, nibble128.log, frames/live_NNN). */
int bs_app_diag_list_nibble_entries(const char *path,
                                    bs_app_nibble_entry_t *out, uint32_t cap,
                                    uint32_t *out_count);

/* Extracts a specific named entry from a `.nibble` archive into a NUL-terminated buffer owned by Bellows.
 * Caller MUST free `*out_text` with `bs_mem_host_free(NULL, *out_text)`. */
int bs_app_diag_read_nibble_entry(const char *path, const char *entry_name,
                                  char **out_text, size_t *out_len);

/* Extracts `nibble128.log` (or reads flat `.log`) into a NUL-terminated buffer owned by Bellows.
 * Caller MUST free `*out_text` with `bs_mem_host_free(NULL, *out_text)`. */
int bs_app_diag_read_nibble_log(const char *path,
                                char **out_text, size_t *out_len,
                                uint32_t *out_entries, uint32_t *out_frames);

/* Deletes older `.nibble`/`.log` sessions in `nibbler_dir`, keeping the newest `keep_newest`. */
int bs_app_diag_prune_nibbles(const char *nibbler_dir, uint32_t keep_newest,
                              uint32_t *out_removed);

/* Scans cache files under `<blacksmith_dir>/cache` and `<blacksmith_dir>/shader_cache`. */
int bs_app_diag_scan_cache(const char *blacksmith_dir,
                           bs_app_cache_file_t *out, uint32_t cap,
                           uint32_t *out_count);

/* Safely unlinks a single relative cache file strictly inside `blacksmith_dir`
 * (rejects `..`, leading `/`, or symlinks). */
int bs_app_diag_purge_cache_file(const char *blacksmith_dir, const char *rel_path);

#ifdef __cplusplus
}
#endif

#endif /* BS_APP_DIAGNOSTICS_H */
