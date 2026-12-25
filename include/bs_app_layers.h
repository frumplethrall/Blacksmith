/*
 * BlacksmithApp/include/bs_app_layers.h
 * Sealed Pure-C23 App Data Root Layer Installer (Shelves, Casts, Wine + FEX Bridge).
 *
 * Manages user-installed dynamic layers under the canonical App Data Root
 * (`~/Library/Application Support/Blacksmith/{Patrons,Shelves,Casts,Runners,Config}`)
 * so Blacksmith.app stays 100% sealed, empty-by-default, and notarization-safe.
 *
 * ZERO AppKit, Metal, or Forge coupling; ZERO static inline; ZERO mutable globals.
 */
#ifndef BS_APP_LAYERS_H
#define BS_APP_LAYERS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct bs_app_cast_item {
    char     filename[64];
    char     stem[32];
    char     full_path[512];
    uint64_t byte_size;
} bs_app_cast_item_t;

typedef struct bs_app_wine_status {
    int  wine_installed;        /* 1 if <app_data>/Runners/BlacksmithWINE.app executable wine exists */
    int  bridge_synced;         /* 1 if Blacksmith bridge .so/.bsmith/drv & shelf_wine1123 exist */
    int  lsteamclient_ready;    /* 1 if guest_window aarch64-unix/lsteamclient.so exists in runner */
    int  fex_staged_in_app;     /* 1 if MIT FEX 2611.1 binaries are bundled in Blacksmith.app */
    int  patches_staged_in_app; /* 1 if wine-series.txt + bs_setup_wine.py exist in Blacksmith.app */
    int  clang_ready;           /* 1 if Xcode CLT clang is installed */
    int  llvm_mingw_ready;      /* 1 if arm64ec-w64-mingw32-gcc + i686-w64-mingw32-gcc exist */
    int  brew_ready;            /* 1 if Homebrew (brew) is installed */
    int  bison_ready;           /* 1 if GNU bison >= 3.0 is installed */
    int  pkgconf_ready;         /* 1 if pkg-config / pkgconf is installed */
    int  wine_libs_ready;       /* 1 if freetype, gnutls, and sdl2 dylibs exist */
    int  media_libs_ready;      /* 1 if gstreamer, ffmpeg, and libusb dylibs exist */
    char wine_app_path[512];    /* <app_data>/Runners/BlacksmithWINE.app */
    char setup_script_path[512];/* <self_app>/Contents/Resources/wine-setup/bs_setup_wine.py */
    char llvm_mingw_bin[512];   /* Discovered llvm-mingw bin dir (if found) */
    char brew_bin[256];         /* Discovered Homebrew brew binary path (if found) */
    char missing_wine_deps[256];/* Comma-separated list of missing required Wine deps */
} bs_app_wine_status_t;

int bs_app_layers_ensure_dirs(const char *app_data_dir);

/* Resolves the active Blacksmith Forge Runtime root: prefers `<app_data>/Runtime`
 * (installed/updated from GitHub Releases) and falls back to `<self_app>/Contents/Resources/runtime`
 * if present. Returns BS_APP_OK (0) when a complete runtime (bin/blacksmith.bsmith +
 * bin/bs_forge_ingress.so + bin/bs_shopkeep_runner + steam-tool/run) is found. */
int bs_app_layers_resolve_runtime_dir(const char *app_data_dir, const char *self_app_path,
                                      char *out_dir, size_t out_cap);

int bs_app_layers_scan_casts(const char *casts_dir,
                             bs_app_cast_item_t *out, uint32_t cap,
                             uint32_t *out_count);
int bs_app_layers_install_cast(const char *app_data_dir, const char *src_bsmith_path,
                               char *err_buf, size_t err_cap);
int bs_app_layers_remove_cast(const char *app_data_dir, const char *filename,
                              char *err_buf, size_t err_cap);

int bs_app_layers_install_shelf(const char *app_data_dir, const char *src_shelf_path,
                                char *err_buf, size_t err_cap);
int bs_app_layers_remove_shelf(const char *app_data_dir, const char *shelf_id,
                               char *err_buf, size_t err_cap);
int bs_app_layers_set_default_runner_shelf(const char *app_data_dir, const char *shelf_id,
                                           char *err_buf, size_t err_cap);

typedef struct bs_app_launch_req {
    const char        *app_data_dir;
    const char        *self_app_path;
    const char        *runner_id;
    const char        *executable_path;
    const char *const *args;
    uint32_t           arg_count;
    const char        *working_dir;
    const char        *log_path;
    int                is_native_darwin;
} bs_app_launch_req_t;

int bs_app_layers_ensure_native_runner_shelf(const char *app_data_dir,
                                             char *err_buf, size_t err_cap);
int bs_app_layers_launch_executable(const bs_app_launch_req_t *req,
                                    int *out_exit_code,
                                    char *err_buf, size_t err_cap);

int bs_app_layers_probe_wine(const char *app_data_dir, const char *self_app_path,
                             bs_app_wine_status_t *out);
int bs_app_layers_apply_wine_bridge(const char *app_data_dir, const char *self_app_path,
                                    char *err_buf, size_t err_cap);
int bs_app_layers_import_wine_app(const char *app_data_dir, const char *self_app_path,
                                  const char *src_wine_app,
                                  char *err_buf, size_t err_cap);

#ifdef __cplusplus
}
#endif

#endif /* BS_APP_LAYERS_H */
