/*
 * Blacksmith/app/src/bs_app_vdf.c
 * Layer-0 pure C23 Steam config.vdf CompatToolMapping["0"] codec.
 *
 * 100% bs_mem_ops host memory ownership, zero mutable globals, all functions <= 80L.
 */
#include "bs_app_vdf.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"

#include <stdio.h>
#include <string.h>

#define VDF_MAX_BYTES (32u * 1024u * 1024u)
#define VDF_ABSENT_TAG "__ABSENT__"

typedef struct vdf_tok {
    char   kind; /* 'S' string, '{', '}', '\0' EOF, 'E' format error */
    size_t start;
    size_t end;  /* exclusive */
} vdf_tok_t;

typedef struct vdf_span {
    int    found;
    size_t key_line_start;
    size_t open_brace;
    size_t close_brace;
    size_t line_end;
} vdf_span_t;

static int vdf_valid_tool_name(const char *s) {
    if (!s || !s[0]) return 0;
    for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
        if (*p < 0x20u || *p == 0x7fu || *p == '"' || *p == '\\') return 0;
    }
    return 1;
}

static int vdf_read_file(const char *path, char **out_buf, size_t *out_len) {
    size_t got = 0u;
    char *buf = (char *)bs_os_read_file_alloc(NULL, path, VDF_MAX_BYTES, &got);
    if (!buf) return BS_APP_VDF_ERR_IO;
    *out_buf = buf;
    *out_len = got;
    return BS_APP_VDF_OK;
}

static int vdf_write_atomic(const char *path, const char *data, size_t len) {
    return (bs_os_write_file_atomic(path, data, len) == 0) ? BS_APP_VDF_OK : BS_APP_VDF_ERR_IO;
}

static size_t vdf_line_start(const char *s, size_t pos) {
    while (pos > 0u && s[pos - 1u] != '\n') pos--;
    return pos;
}

static size_t vdf_line_after(const char *s, size_t len, size_t pos) {
    while (pos < len && s[pos] != '\n') pos++;
    if (pos < len && s[pos] == '\n') pos++;
    return pos;
}

static vdf_tok_t vdf_next_tok(const char *s, size_t len, size_t *io_pos) {
    vdf_tok_t t = { '\0', *io_pos, *io_pos };
    size_t i = *io_pos;
    while (i < len) {
        char c = s[i];
        if (c == ' ' || c == '\t' || c == '\r' || c == '\n') { i++; continue; }
        if (c == '/' && i + 1u < len && s[i + 1u] == '/') {
            while (i < len && s[i] != '\n') i++;
            continue;
        }
        break;
    }
    if (i >= len) { *io_pos = i; return t; }
    if (s[i] == '{' || s[i] == '}') {
        t.kind = s[i]; t.start = i; t.end = i + 1u;
        *io_pos = i + 1u;
        return t;
    }
    if (s[i] == '"') {
        t.kind = 'S'; t.start = i + 1u;
        i++;
        while (i < len) {
            if (s[i] == '\\' && i + 1u < len) { i += 2u; continue; }
            if (s[i] == '"') { t.end = i; *io_pos = i + 1u; return t; }
            i++;
        }
        t.kind = 'E'; *io_pos = len;
        return t;
    }
    t.kind = 'S'; t.start = i;
    while (i < len && s[i] != ' ' && s[i] != '\t' && s[i] != '\r' &&
           s[i] != '\n' && s[i] != '{' && s[i] != '}') i++;
    t.end = i; *io_pos = i;
    return t;
}

static int vdf_tok_eq(const char *s, vdf_tok_t t, const char *lit) {
    size_t n = strlen(lit);
    return t.kind == 'S' && (t.end - t.start) == n &&
           bs_mem_cmp(s + t.start, lit, (uint64_t)n) == 0;
}

static int vdf_validate_structure(const char *s, size_t len) {
    size_t pos = 0u;
    int depth = 0;
    while (pos < len) {
        vdf_tok_t t = vdf_next_tok(s, len, &pos);
        if (t.kind == '\0') break;
        if (t.kind == 'E') return BS_APP_VDF_ERR_FORMAT;
        if (t.kind == '{') depth++;
        else if (t.kind == '}') {
            if (depth <= 0) return BS_APP_VDF_ERR_FORMAT;
            depth--;
        }
    }
    return (depth == 0) ? BS_APP_VDF_OK : BS_APP_VDF_ERR_FORMAT;
}

static int vdf_skip_block(const char *s, size_t len, size_t pos, size_t *out_after) {
    int depth = 1;
    while (depth > 0) {
        vdf_tok_t t = vdf_next_tok(s, len, &pos);
        if (t.kind == '\0' || t.kind == 'E') return BS_APP_VDF_ERR_FORMAT;
        if (t.kind == '{') depth++;
        else if (t.kind == '}') depth--;
    }
    *out_after = pos;
    return BS_APP_VDF_OK;
}

static int vdf_find_child_block(const char *s, size_t len,
                                size_t start_pos, size_t end_pos,
                                const char *target_key, int recursive,
                                vdf_span_t *out) {
    bs_mem_zero(NULL, out, sizeof(*out));
    size_t pos = start_pos;
    while (pos < end_pos) {
        vdf_tok_t k = vdf_next_tok(s, end_pos, &pos);
        if (k.kind == 'E') return BS_APP_VDF_ERR_FORMAT;
        if (k.kind == '\0' || k.kind == '}') break;
        if (k.kind != 'S') continue;
        vdf_tok_t v = vdf_next_tok(s, end_pos, &pos);
        if (v.kind == 'E') return BS_APP_VDF_ERR_FORMAT;
        if (v.kind == '{') {
            size_t close_after = 0u;
            int rc = vdf_skip_block(s, end_pos, pos, &close_after);
            if (rc != BS_APP_VDF_OK || close_after == 0u || s[close_after - 1u] != '}') {
                return BS_APP_VDF_ERR_FORMAT;
            }
            size_t close_idx = close_after - 1u;
            if (vdf_tok_eq(s, k, target_key)) {
                size_t kpos = (k.start > 0u && s[k.start - 1u] == '"') ? (k.start - 1u) : k.start;
                out->found = 1;
                out->key_line_start = vdf_line_start(s, kpos);
                out->open_brace = v.start;
                out->close_brace = close_idx;
                out->line_end = vdf_line_after(s, len, close_after);
                return BS_APP_VDF_OK;
            }
            if (recursive) {
                vdf_span_t sub;
                rc = vdf_find_child_block(s, len, pos, close_idx, target_key, 1, &sub);
                if (rc != BS_APP_VDF_OK) return rc;
                if (sub.found) {
                    bs_mem_copy(NULL, out, (uint64_t)sizeof(*out), &sub, (uint64_t)sizeof(sub));
                    return BS_APP_VDF_OK;
                }
            }
            pos = close_after;
        }
    }
    return BS_APP_VDF_OK;
}

static int vdf_read_kv_in_block(const char *s, size_t open_after, size_t close_idx,
                                const char *key, char *out_val, size_t out_cap,
                                int *out_found) {
    *out_found = 0;
    size_t pos = open_after;
    while (pos < close_idx) {
        vdf_tok_t k = vdf_next_tok(s, close_idx, &pos);
        if (k.kind == 'E') return BS_APP_VDF_ERR_FORMAT;
        if (k.kind == '\0' || k.kind == '}') break;
        if (k.kind != 'S') continue;
        vdf_tok_t v = vdf_next_tok(s, close_idx, &pos);
        if (v.kind == 'E') return BS_APP_VDF_ERR_FORMAT;
        if (v.kind == '{') {
            int rc = vdf_skip_block(s, close_idx, pos, &pos);
            if (rc != BS_APP_VDF_OK) return rc;
        } else if (v.kind == 'S' && vdf_tok_eq(s, k, key)) {
            size_t n = v.end - v.start;
            if (n >= out_cap) n = out_cap - 1u;
            if (n > 0u) bs_mem_copy(NULL, out_val, (uint64_t)out_cap, s + v.start, (uint64_t)n);
            out_val[n] = '\0';
            *out_found = 1;
            return BS_APP_VDF_OK;
        }
    }
    return BS_APP_VDF_OK;
}

static size_t vdf_extract_indent(const char *s, size_t line_start, char *out, size_t cap) {
    size_t n = 0u;
    while (n + 1u < cap && (s[line_start + n] == '\t' || s[line_start + n] == ' ')) {
        out[n] = s[line_start + n];
        n++;
    }
    out[n] = '\0';
    return n;
}

static int vdf_splice_and_write(const char *path, const char *orig, size_t orig_len,
                                size_t cut_start, size_t cut_end,
                                const char *ins, size_t ins_len) {
    size_t tail_len = orig_len - cut_end;
    size_t new_len = cut_start + ins_len + tail_len;
    char *out = (char *)bs_mem_host_alloc(NULL, (uint64_t)new_len + 1u, 16u);
    if (!out) return BS_APP_VDF_ERR_NOMEM;
    if (cut_start > 0u) bs_mem_copy(NULL, out, (uint64_t)new_len + 1u, orig, (uint64_t)cut_start);
    if (ins_len > 0u)   bs_mem_copy(NULL, out + cut_start, (uint64_t)(new_len - cut_start + 1u), ins, (uint64_t)ins_len);
    if (tail_len > 0u)  bs_mem_copy(NULL, out + cut_start + ins_len, (uint64_t)(tail_len + 1u), orig + cut_end, (uint64_t)tail_len);
    out[new_len] = '\0';
    int rc = vdf_write_atomic(path, out, new_len);
    bs_mem_host_free(NULL, out);
    return rc;
}

static size_t vdf_format_zero_block(const char *indent, const char *tool_name,
                                    char *out, size_t cap) {
    if (!out || cap == 0u) return 0u;
    int n = snprintf(out, cap,
                     "%s\t\"0\"\n"
                     "%s\t{\n"
                     "%s\t\t\"name\"\t\t\"%s\"\n"
                     "%s\t\t\"config\"\t\t\"\"\n"
                     "%s\t\t\"priority\"\t\t\"75\"\n"
                     "%s\t}\n",
                     indent, indent, indent, tool_name, indent, indent, indent);
    if (n <= 0 || (size_t)n >= cap) {
        out[0] = '\0';
        return 0u;
    }
    return (size_t)n;
}

int bs_app_vdf_read_default_compat(const char *vdf_path,
                                   char *out_name, size_t out_cap,
                                   int *out_present) {
    if (!vdf_path || !out_name || out_cap == 0u || !out_present) return BS_APP_VDF_ERR_INVALID;
    out_name[0] = '\0';
    *out_present = 0;
    char *buf = NULL;
    size_t len = 0u;
    int rc = vdf_read_file(vdf_path, &buf, &len);
    if (rc != BS_APP_VDF_OK) return rc;
    rc = vdf_validate_structure(buf, len);
    if (rc == BS_APP_VDF_OK) {
        vdf_span_t map;
        rc = vdf_find_child_block(buf, len, 0u, len, "CompatToolMapping", 1, &map);
        if (rc == BS_APP_VDF_OK && map.found) {
            vdf_span_t z;
            rc = vdf_find_child_block(buf, len, map.open_brace + 1u, map.close_brace, "0", 0, &z);
            if (rc == BS_APP_VDF_OK && z.found) {
                rc = vdf_read_kv_in_block(buf, z.open_brace + 1u, z.close_brace,
                                          "name", out_name, out_cap, out_present);
            }
        }
    }
    bs_mem_host_free(NULL, buf);
    return rc;
}

static int vdf_save_backup_once(const char *backup_path, int had_zero, const char *prev_name) {
    if (!backup_path || backup_path[0] == '\0' || bs_os_path_exists(backup_path)) {
        return BS_APP_VDF_OK;
    }
    char line[256];
    int n = snprintf(line, sizeof(line), "%s\n", (had_zero && prev_name[0]) ? prev_name : VDF_ABSENT_TAG);
    if (n <= 0 || (size_t)n >= sizeof(line)) return BS_APP_VDF_ERR_INVALID;
    return vdf_write_atomic(backup_path, line, (size_t)n);
}

static int vdf_set_in_existing_map(const char *vdf_path, const char *backup_state_path,
                                   const char *buf, size_t len,
                                   const vdf_span_t *map, const char *tool_name) {
    vdf_span_t z;
    int rc = vdf_find_child_block(buf, len, map->open_brace + 1u, map->close_brace, "0", 0, &z);
    if (rc != BS_APP_VDF_OK) return rc;

    char prev_name[128];
    prev_name[0] = '\0';
    int had_zero = 0;
    if (z.found) {
        rc = vdf_read_kv_in_block(buf, z.open_brace + 1u, z.close_brace,
                                  "name", prev_name, sizeof(prev_name), &had_zero);
        if (rc != BS_APP_VDF_OK) return rc;
    }
    char indent[64], block[512];
    vdf_extract_indent(buf, map->key_line_start, indent, sizeof(indent));
    size_t blen = vdf_format_zero_block(indent, tool_name, block, sizeof(block));
    if (blen == 0u) return BS_APP_VDF_ERR_INVALID;

    rc = vdf_save_backup_once(backup_state_path, had_zero, prev_name);
    if (rc != BS_APP_VDF_OK) return rc;
    size_t cs = z.found ? z.key_line_start : vdf_line_start(buf, map->close_brace);
    size_t ce = z.found ? z.line_end       : cs;
    return vdf_splice_and_write(vdf_path, buf, len, cs, ce, block, blen);
}

static int vdf_insert_new_map(const char *vdf_path, const char *backup_state_path,
                              const char *buf, size_t len, const char *tool_name) {
    vdf_span_t steam;
    int rc = vdf_find_child_block(buf, len, 0u, len, "Steam", 1, &steam);
    if (rc != BS_APP_VDF_OK) return rc;
    if (!steam.found) return BS_APP_VDF_ERR_FORMAT;

    char indent[64], map_ind[72], zblk[512], sec[768];
    vdf_extract_indent(buf, steam.key_line_start, indent, sizeof(indent));
    int mn = snprintf(map_ind, sizeof(map_ind), "%s\t", indent);
    if (mn <= 0 || (size_t)mn >= sizeof(map_ind)) return BS_APP_VDF_ERR_INVALID;
    size_t blen = vdf_format_zero_block(map_ind, tool_name, zblk, sizeof(zblk));
    if (blen == 0u) return BS_APP_VDF_ERR_INVALID;
    int sn = snprintf(sec, sizeof(sec), "%s\"CompatToolMapping\"\n%s{\n%s%s}\n",
                      map_ind, map_ind, zblk, map_ind);
    if (sn <= 0 || (size_t)sn >= sizeof(sec)) return BS_APP_VDF_ERR_INVALID;

    rc = vdf_save_backup_once(backup_state_path, 0, "");
    if (rc != BS_APP_VDF_OK) return rc;
    size_t pos = vdf_line_start(buf, steam.close_brace);
    return vdf_splice_and_write(vdf_path, buf, len, pos, pos, sec, (size_t)sn);
}

int bs_app_vdf_set_default_compat(const char *vdf_path,
                                  const char *backup_state_path,
                                  const char *tool_name) {
    if (!vdf_path || !vdf_valid_tool_name(tool_name)) return BS_APP_VDF_ERR_INVALID;
    char *buf = NULL;
    size_t len = 0u;
    int rc = vdf_read_file(vdf_path, &buf, &len);
    if (rc != BS_APP_VDF_OK) return rc;
    rc = vdf_validate_structure(buf, len);
    if (rc == BS_APP_VDF_OK) {
        vdf_span_t map;
        rc = vdf_find_child_block(buf, len, 0u, len, "CompatToolMapping", 1, &map);
        if (rc == BS_APP_VDF_OK) {
            rc = map.found
                     ? vdf_set_in_existing_map(vdf_path, backup_state_path, buf, len, &map, tool_name)
                     : vdf_insert_new_map(vdf_path, backup_state_path, buf, len, tool_name);
        }
    }
    bs_mem_host_free(NULL, buf);
    return rc;
}

int bs_app_vdf_restore_default_compat(const char *vdf_path,
                                      const char *backup_state_path) {
    if (!vdf_path || !backup_state_path) return BS_APP_VDF_ERR_INVALID;
    if (!bs_os_path_exists(backup_state_path)) return BS_APP_VDF_OK;
    char *saved = NULL;
    size_t slen = 0u;
    int rc = vdf_read_file(backup_state_path, &saved, &slen);
    if (rc != BS_APP_VDF_OK) return rc;
    while (slen > 0u && (saved[slen - 1u] == '\n' || saved[slen - 1u] == '\r')) saved[--slen] = '\0';

    if (strcmp(saved, VDF_ABSENT_TAG) == 0 || slen == 0u) {
        char *buf = NULL;
        size_t len = 0u;
        rc = vdf_read_file(vdf_path, &buf, &len);
        if (rc == BS_APP_VDF_OK) {
            rc = vdf_validate_structure(buf, len);
            if (rc == BS_APP_VDF_OK) {
                vdf_span_t map;
                rc = vdf_find_child_block(buf, len, 0u, len, "CompatToolMapping", 1, &map);
                if (rc == BS_APP_VDF_OK && map.found) {
                    vdf_span_t z;
                    rc = vdf_find_child_block(buf, len, map.open_brace + 1u, map.close_brace, "0", 0, &z);
                    if (rc == BS_APP_VDF_OK && z.found) {
                        rc = vdf_splice_and_write(vdf_path, buf, len, z.key_line_start, z.line_end, "", 0u);
                    }
                }
            }
            bs_mem_host_free(NULL, buf);
        }
    } else {
        rc = bs_app_vdf_set_default_compat(vdf_path, NULL, saved);
    }
    bs_mem_host_free(NULL, saved);
    if (rc == BS_APP_VDF_OK) (void)bs_os_unlink(backup_state_path);
    return rc;
}

int bs_app_vdf_clear_default_compat_if_matches(const char *vdf_path,
                                               const char *tool_name) {
    if (!vdf_path || !vdf_valid_tool_name(tool_name)) return BS_APP_VDF_ERR_INVALID;
    char *buf = NULL;
    size_t len = 0u;
    int rc = vdf_read_file(vdf_path, &buf, &len);
    if (rc != BS_APP_VDF_OK) return rc;
    rc = vdf_validate_structure(buf, len);
    if (rc == BS_APP_VDF_OK) {
        vdf_span_t map;
        rc = vdf_find_child_block(buf, len, 0u, len, "CompatToolMapping", 1, &map);
        if (rc == BS_APP_VDF_OK && map.found) {
            vdf_span_t z;
            rc = vdf_find_child_block(buf, len, map.open_brace + 1u, map.close_brace, "0", 0, &z);
            if (rc == BS_APP_VDF_OK && z.found) {
                char cur_name[128];
                cur_name[0] = '\0';
                int found_name = 0;
                rc = vdf_read_kv_in_block(buf, z.open_brace + 1u, z.close_brace,
                                          "name", cur_name, sizeof(cur_name), &found_name);
                if (rc == BS_APP_VDF_OK && found_name && strcmp(cur_name, tool_name) == 0) {
                    rc = vdf_splice_and_write(vdf_path, buf, len, z.key_line_start, z.line_end, "", 0u);
                }
            }
        }
    }
    bs_mem_host_free(NULL, buf);
    return rc;
}
