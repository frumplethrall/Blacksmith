/*
 * BlacksmithApp/src/bs_app_updates.c
 * Pure-C23 Masterlist & Release Update Engine backed strictly by Bellows
 * (`bs_os_run_capture`, `bs_os_path_exists`, `bs_mem_host_*`) and the bundled
 * `bs_masterlist.py` worker.
 *
 * ZERO raw libc memory calls, ZERO mutable globals, ZERO AppKit/Metal.
 */
#include "bs_app_updates.h"
#include "bs_app_layers.h"
#include "bs_abi_version.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void upd_copy_str(char *dst, size_t cap, const char *src) {
    if (!dst || cap == 0u) return;
    if (!src) {
        dst[0] = '\0';
        return;
    }
    size_t len = strlen(src);
    if (len >= cap) len = cap - 1u;
    if (len > 0u) (void)bs_mem_copy(nullptr, dst, cap, src, len);
    dst[len] = '\0';
}

static int upd_resolve_assets(const char *self_app_path,
                              char *script_out, size_t script_cap,
                              char *ml_out, size_t ml_cap) {
    if (!script_out || script_cap == 0u || !ml_out || ml_cap == 0u) return -1;
    script_out[0] = '\0';
    ml_out[0]     = '\0';

    if (self_app_path && self_app_path[0] != '\0') {
        (void)snprintf(script_out, script_cap,
                       "%s/Contents/Resources/updates/bs_masterlist.py", self_app_path);
        (void)snprintf(ml_out, ml_cap,
                       "%s/Contents/Resources/updates/masterlist.json", self_app_path);
        if (bs_os_path_exists(script_out) && bs_os_path_exists(ml_out)) return 0;

        /* Also allow passing a BlacksmithApp repo root directly in unit tests */
        (void)snprintf(script_out, script_cap, "%s/resources/bs_masterlist.py", self_app_path);
        (void)snprintf(ml_out, ml_cap, "%s/masterlist.json", self_app_path);
        if (bs_os_path_exists(script_out) && bs_os_path_exists(ml_out)) return 0;
    }

    (void)snprintf(script_out, script_cap, "resources/bs_masterlist.py");
    (void)snprintf(ml_out, ml_cap, "masterlist.json");
    if (bs_os_path_exists(script_out) && bs_os_path_exists(ml_out)) return 0;
    return -1;
}

static int upd_parse_kind(const char *s, bs_app_update_kind_t *out) {
    if (!s || !out) return -1;
    if (strcmp(s, "app") == 0)    { *out = BS_APP_UPD_APP;    return 0; }
    if (strcmp(s, "core") == 0)   { *out = BS_APP_UPD_CORE;   return 0; }
    if (strcmp(s, "sdk") == 0)    { *out = BS_APP_UPD_SDK;    return 0; }
    if (strcmp(s, "patron") == 0) { *out = BS_APP_UPD_PATRON; return 0; }
    if (strcmp(s, "shelf") == 0)  { *out = BS_APP_UPD_SHELF;  return 0; }
    if (strcmp(s, "cast") == 0)   { *out = BS_APP_UPD_CAST;   return 0; }
    return -1;
}

const char *bs_app_update_kind_str(bs_app_update_kind_t kind) {
    static const char *const kNames[] = {
        [BS_APP_UPD_APP]    = "app",
        [BS_APP_UPD_CORE]   = "core",
        [BS_APP_UPD_SDK]    = "sdk",
        [BS_APP_UPD_PATRON] = "patron",
        [BS_APP_UPD_SHELF]  = "shelf",
        [BS_APP_UPD_CAST]   = "cast",
    };
    if ((uint32_t)kind >= (uint32_t)(sizeof(kNames) / sizeof(kNames[0]))) return "unknown";
    return kNames[(uint32_t)kind];
}

static uint32_t upd_split_tsv(char *line, char **cols, uint32_t max_cols) {
    uint32_t n = 0u;
    char *p = line;
    while (p && n < max_cols) {
        cols[n++] = p;
        char *tab = strchr(p, '\t');
        if (!tab) break;
        *tab = '\0';
        p = tab + 1;
    }
    return n;
}

static int upd_parse_item_line(char *line, bs_app_update_item_t *out) {
    char *cols[20] = {nullptr};
    uint32_t n = upd_split_tsv(line, cols, 20u);
    if (n < 16u || strcmp(cols[0], "ITEM") != 0) return -1;

    (void)bs_mem_zero(nullptr, out, sizeof(*out));
    if (upd_parse_kind(cols[1], &out->kind) != 0) return -1;
    upd_copy_str(out->id, sizeof(out->id), cols[2]);
    upd_copy_str(out->name, sizeof(out->name), cols[3]);
    upd_copy_str(out->category, sizeof(out->category), cols[4]);
    upd_copy_str(out->repo, sizeof(out->repo), cols[5]);
    upd_copy_str(out->installed_ver, sizeof(out->installed_ver), cols[6]);
    upd_copy_str(out->remote_ver, sizeof(out->remote_ver), cols[7]);
    upd_copy_str(out->min_sdk_ver, sizeof(out->min_sdk_ver), cols[8]);
    out->abi_gen          = (uint32_t)strtoul(cols[9], nullptr, 10);
    out->installed        = (uint32_t)strtoul(cols[10], nullptr, 10);
    out->update_available = (uint32_t)strtoul(cols[11], nullptr, 10);
    out->compatible       = (uint32_t)strtoul(cols[12], nullptr, 10);
    out->recommended      = (uint32_t)strtoul(cols[13], nullptr, 10);
    upd_copy_str(out->asset_url, sizeof(out->asset_url), cols[14]);
    upd_copy_str(out->description, sizeof(out->description), cols[15]);
    return 0;
}

static void upd_extract_tagged_msg(const char *buf, const char *prefix,
                                   char *out, size_t cap) {
    if (!out || cap == 0u) return;
    out[0] = '\0';
    if (!buf || !prefix) return;
    size_t plen = strlen(prefix);
    const char *p = buf;
    while (*p != '\0') {
        const char *nl = strchr(p, '\n');
        size_t len = nl ? (size_t)(nl - p) : strlen(p);
        while (len > 0u && (p[len - 1u] == '\r' || p[len - 1u] == '\n')) len--;
        if (len > plen && bs_mem_cmp(p, prefix, plen) == 0) {
            size_t mlen = len - plen;
            if (mlen >= cap) mlen = cap - 1u;
            if (mlen > 0u) (void)bs_mem_copy(nullptr, out, cap, p + plen, mlen);
            out[mlen] = '\0';
            return;
        }
        if (!nl) break;
        p = nl + 1;
    }
    upd_copy_str(out, cap, buf);
}

int bs_app_updates_check(const char *app_data_dir, const char *self_app_path,
                         const char *app_ver, int offline,
                         bs_app_update_report_t *out) {
    if (!app_data_dir || !out) return -1;
    (void)bs_mem_zero(nullptr, out, sizeof(*out));

    char script_path[512];
    char ml_path[512];
    if (upd_resolve_assets(self_app_path, script_path, sizeof(script_path),
                           ml_path, sizeof(ml_path)) != 0) {
        upd_copy_str(out->error_msg, sizeof(out->error_msg),
                     "Updater script or masterlist.json not found in Blacksmith.app");
        return -1;
    }

    char abi_buf[16];
    (void)snprintf(abi_buf, sizeof(abi_buf), "%u", (unsigned)BS_ABI_GEN);
    const char *ver_arg = (app_ver && app_ver[0] != '\0') ? app_ver : "0.0.0.0";

    const char *argv[14];
    uint32_t argc = 0u;
    argv[argc++] = "/usr/bin/python3";
    argv[argc++] = script_path;
    argv[argc++] = "check";
    argv[argc++] = "--app-data";
    argv[argc++] = app_data_dir;
    argv[argc++] = "--bundled-masterlist";
    argv[argc++] = ml_path;
    argv[argc++] = "--app-ver";
    argv[argc++] = ver_arg;
    argv[argc++] = "--host-abi-gen";
    argv[argc++] = abi_buf;
    if (offline) argv[argc++] = "--offline";
    argv[argc] = nullptr;

    const size_t cap = 65536u;
    char *buf = (char *)bs_mem_host_calloc(nullptr, 1u, cap);
    if (!buf) {
        upd_copy_str(out->error_msg, sizeof(out->error_msg), "Out of host memory");
        return -1;
    }

    size_t got_len = 0u;
    int rc = bs_os_run_capture(argv, 25000u, buf, cap, &got_len);
    if (rc != 0 || got_len == 0u) {
        upd_copy_str(out->error_msg, sizeof(out->error_msg),
                     got_len > 0u ? buf : "Update check failed or timed out");
        bs_mem_host_free(nullptr, buf);
        return -1;
    }

    char *cursor = buf;
    while (cursor && *cursor != '\0') {
        char *nl = strchr(cursor, '\n');
        if (nl) *nl = '\0';
        size_t l = strlen(cursor);
        while (l > 0u && cursor[l - 1u] == '\r') cursor[--l] = '\0';

        if (strncmp(cursor, "SUMMARY\t", 8u) == 0) {
            char *cols[8] = {nullptr};
            uint32_t nc = upd_split_tsv(cursor, cols, 8u);
            if (nc >= 5u) {
                out->checked_ok    = (uint32_t)strtoul(cols[1], nullptr, 10);
                out->total_updates = (uint32_t)strtoul(cols[2], nullptr, 10);
                out->tab_alerts    = (uint32_t)strtoul(cols[3], nullptr, 10);
                upd_copy_str(out->checked_at, sizeof(out->checked_at), cols[4]);
                if (nc >= 6u) upd_copy_str(out->error_msg, sizeof(out->error_msg), cols[5]);
            }
        } else if (strncmp(cursor, "ITEM\t", 5u) == 0 && out->count < BS_APP_UPDATES_MAX_ITEMS) {
            if (upd_parse_item_line(cursor, &out->items[out->count]) == 0) {
                out->count++;
            }
        }

        if (!nl) break;
        cursor = nl + 1;
    }

    bs_mem_host_free(nullptr, buf);
    return 0;
}

int bs_app_updates_install(const char *app_data_dir, const char *self_app_path,
                           bs_app_update_kind_t kind, const char *item_id,
                           const char *repo_override, const char *source_file_override,
                           char *out_msg, size_t out_cap) {
    if (out_msg && out_cap > 0u) out_msg[0] = '\0';
    if (!app_data_dir || !item_id || item_id[0] == '\0' || kind == BS_APP_UPD_APP) {
        upd_copy_str(out_msg, out_cap, "Invalid update install target");
        return -1;
    }

    char script_path[512];
    char ml_path[512];
    if (upd_resolve_assets(self_app_path, script_path, sizeof(script_path),
                           ml_path, sizeof(ml_path)) != 0) {
        upd_copy_str(out_msg, out_cap, "Updater script not found in Blacksmith.app");
        return -1;
    }

    char abi_buf[16];
    (void)snprintf(abi_buf, sizeof(abi_buf), "%u", (unsigned)BS_ABI_GEN);

    const char *argv[20];
    uint32_t argc = 0u;
    argv[argc++] = "/usr/bin/python3";
    argv[argc++] = script_path;
    argv[argc++] = "install";
    argv[argc++] = "--app-data";
    argv[argc++] = app_data_dir;
    argv[argc++] = "--bundled-masterlist";
    argv[argc++] = ml_path;
    argv[argc++] = "--kind";
    argv[argc++] = bs_app_update_kind_str(kind);
    argv[argc++] = "--id";
    argv[argc++] = item_id;
    argv[argc++] = "--host-abi-gen";
    argv[argc++] = abi_buf;
    if (repo_override && repo_override[0] != '\0') {
        argv[argc++] = "--repo";
        argv[argc++] = repo_override;
    }
    if (source_file_override && source_file_override[0] != '\0') {
        argv[argc++] = "--source-file";
        argv[argc++] = source_file_override;
    }
    argv[argc] = nullptr;

    const size_t cap = 16384u;
    char *buf = (char *)bs_mem_host_calloc(nullptr, 1u, cap);
    if (!buf) {
        upd_copy_str(out_msg, out_cap, "Out of host memory");
        return -1;
    }

    size_t got_len = 0u;
    int rc = bs_os_run_capture(argv, 180000u, buf, cap, &got_len);
    if (rc != 0) {
        upd_extract_tagged_msg(buf, "ERR\t", out_msg, out_cap);
        if (out_msg && out_cap > 0u && out_msg[0] == '\0') {
            upd_copy_str(out_msg, out_cap, "Download or installation failed");
        }
        bs_mem_host_free(nullptr, buf);
        return -1;
    }

    upd_extract_tagged_msg(buf, "OK\t", out_msg, out_cap);
    bs_mem_host_free(nullptr, buf);

    /* Automatically re-sync Wine bridge whenever Core Runtime updates */
    if (kind == BS_APP_UPD_CORE) {
        bs_app_wine_status_t wst;
        (void)bs_mem_zero(nullptr, &wst, sizeof(wst));
        if (bs_app_layers_probe_wine(app_data_dir, self_app_path, &wst) == 0 &&
            wst.wine_installed) {
            char berr[256] = {0};
            if (bs_app_layers_apply_wine_bridge(app_data_dir, self_app_path,
                                                berr, sizeof(berr)) != 0) {
                upd_copy_str(out_msg, out_cap, berr);
                return -1;
            }
        }
    }
    return 0;
}

int bs_app_updates_validate_repo(const char *self_app_path, const char *repo_input,
                                 bs_app_update_item_t *out_item,
                                 char *err_buf, size_t err_cap) {
    if (err_buf && err_cap > 0u) err_buf[0] = '\0';
    if (!repo_input || repo_input[0] == '\0' || !out_item) {
        upd_copy_str(err_buf, err_cap, "Repository URL is required");
        return -1;
    }
    (void)bs_mem_zero(nullptr, out_item, sizeof(*out_item));

    char script_path[512];
    char ml_path[512];
    if (upd_resolve_assets(self_app_path, script_path, sizeof(script_path),
                           ml_path, sizeof(ml_path)) != 0) {
        upd_copy_str(err_buf, err_cap, "Updater script not found in Blacksmith.app");
        return -1;
    }

    char abi_buf[16];
    (void)snprintf(abi_buf, sizeof(abi_buf), "%u", (unsigned)BS_ABI_GEN);
    const char *argv[] = {
        "/usr/bin/python3", script_path, "validate-repo",
        "--repo", repo_input,
        "--host-abi-gen", abi_buf,
        nullptr
    };

    const size_t cap = 8192u;
    char *buf = (char *)bs_mem_host_calloc(nullptr, 1u, cap);
    if (!buf) {
        upd_copy_str(err_buf, err_cap, "Out of host memory");
        return -1;
    }

    size_t got_len = 0u;
    int rc = bs_os_run_capture(argv, 15000u, buf, cap, &got_len);
    if (rc != 0) {
        upd_extract_tagged_msg(buf, "ERR\t", err_buf, err_cap);
        if (err_buf && err_cap > 0u && err_buf[0] == '\0') {
            upd_copy_str(err_buf, err_cap, "Repository validation failed");
        }
        bs_mem_host_free(nullptr, buf);
        return -1;
    }

    int parsed = -1;
    char *cursor = buf;
    while (cursor && *cursor != '\0') {
        char *nl = strchr(cursor, '\n');
        if (nl) *nl = '\0';
        size_t l = strlen(cursor);
        while (l > 0u && cursor[l - 1u] == '\r') cursor[--l] = '\0';
        if (strncmp(cursor, "ITEM\t", 5u) == 0 && upd_parse_item_line(cursor, out_item) == 0) {
            parsed = 0;
            break;
        }
        if (!nl) break;
        cursor = nl + 1;
    }

    bs_mem_host_free(nullptr, buf);
    if (parsed != 0) {
        upd_copy_str(err_buf, err_cap, "Repository did not return a valid Blacksmith item");
        return -1;
    }
    return 0;
}
