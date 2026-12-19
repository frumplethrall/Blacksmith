/*
 * BlacksmithApp/tests/test_bs_app_diagnostics.c
 * Real-boundary verification for bs_app_diagnostics against `blacksmith.bsmith`:
 *   - Steam `libraryfolders.vdf` + custom folder game discovery
 *   - Real PKZIP `.nibble` creation, scan, `nibble128.log` extraction, frame count, and prune
 *   - Per-game cache scan & traversal-safe single-file purge
 */
#include "bs_app_diagnostics.h"
#include "bs_app_installer.h"
#include "bs_bellows_mem_ops.h"
#include "bs_bellows_os.h"
#include "bs_nibbler.h"

#include <stdio.h>
#include <string.h>

static int g_fails = 0;

#define CHECK(cond, ...)                                                       \
    do {                                                                       \
        if (cond) {                                                            \
            printf("[PASS] ");                                                 \
            printf(__VA_ARGS__);                                               \
            printf("\n");                                                      \
        } else {                                                               \
            fprintf(stderr, "[FAIL] ");                                        \
            fprintf(stderr, __VA_ARGS__);                                      \
            fprintf(stderr, "\n");                                             \
            g_fails++;                                                         \
        }                                                                      \
    } while (0)

static int create_test_nibble(const char *path, const char *log_body, int with_frame) {
    bs_nibbler_archive_t *ar = bs_nibbler_archive_open(NULL, path);
    if (!ar) return -1;
    const char *mf = "{\"schema\":1,\"engine\":\"blacksmith\"}";
    if (bs_nibbler_archive_add_bytes(ar, "manifest.json", mf, strlen(mf)) != 0 ||
        bs_nibbler_archive_add_bytes(ar, "nibble128.log", log_body, strlen(log_body)) != 0) {
        bs_nibbler_archive_close(ar);
        return -1;
    }
    if (with_frame) {
        const char *meta = "frame=1\n";
        (void)bs_nibbler_archive_add_bytes(ar, "frames/live_001/meta.txt", meta, strlen(meta));
    }
    int rc = bs_nibbler_archive_commit(ar);
    bs_nibbler_archive_close(ar);
    return rc;
}

int main(void) {
    char root[256];
    snprintf(root, sizeof(root), "/tmp/bs_test_app_diag_%d", bs_os_pid());
    (void)bs_os_remove_tree(root);

    char game_bs[320], nib_dir[360], cache_dir[360], steam_apps[320], vdf[360], extra_conf[320];
    snprintf(steam_apps, sizeof(steam_apps), "%s/Library/Application Support/Steam/steamapps", root);
    snprintf(vdf, sizeof(vdf), "%s/libraryfolders.vdf", steam_apps);
    snprintf(game_bs, sizeof(game_bs), "%s/common/TestGame/Blacksmith", steam_apps);
    snprintf(nib_dir, sizeof(nib_dir), "%s/Nibbler", game_bs);
    snprintf(cache_dir, sizeof(cache_dir), "%s/Cache", game_bs);
    snprintf(extra_conf, sizeof(extra_conf), "%s/game_dirs.conf", root);

    (void)bs_os_mkdir_p(nib_dir);
    (void)bs_os_mkdir_p(cache_dir);

    char vdf_body[512];
    snprintf(vdf_body, sizeof(vdf_body),
             "\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"%s/Library/Application Support/Steam\"\n\t}\n}\n",
             root);
    (void)bs_os_write_file_atomic(vdf, vdf_body, strlen(vdf_body));

    char nib1[400], nib2[400], c1[400], c2[400];
    snprintf(nib1, sizeof(nib1), "%s/Nibbler_2026-12-17_01.nibble", nib_dir);
    snprintf(nib2, sizeof(nib2), "%s/Nibbler_2026-12-17_02.nibble", nib_dir);
    snprintf(c1, sizeof(c1), "%s/smelter_air.bsbin", cache_dir);
    snprintf(c2, sizeof(c2), "%s/pso_archive.metallib", cache_dir);

    int cr1 = create_test_nibble(nib1, "[INFO] old session\n", 0);
    int cr2 = create_test_nibble(nib2, "[INFO] [core.command] fresh frame OK\n[WARN] [smelter] test warn\n", 1);
    (void)bs_os_write_file_atomic(c1, "AIR_BIN_DATA", 12u);
    (void)bs_os_write_file_atomic(c2, "MTLB_DATA", 9u);
    CHECK(cr1 == 0 && cr2 == 0, "D1 created 2 real PKZIP .nibble fixtures via blacksmith.bsmith");

    bs_app_game_t games[8];
    uint32_t gcnt = 0u;
    int drc = bs_app_diag_discover_games(root, extra_conf, games, 8u, &gcnt);
    CHECK(drc == BS_APP_OK && gcnt == 1u && strcmp(games[0].name, "TestGame") == 0 &&
          games[0].nibble_count == 2u && games[0].cache_file_count == 2u,
          "D2 discovered Steam game '%s' (nibbles=%u cache=%u)",
          gcnt ? games[0].name : "", gcnt ? games[0].nibble_count : 0u,
          gcnt ? games[0].cache_file_count : 0u);

    bs_app_nibble_info_t nibs[8];
    uint32_t ncnt = 0u;
    int nrc = bs_app_diag_scan_nibbles(nib_dir, nibs, 8u, &ncnt);
    CHECK(nrc == BS_APP_OK && ncnt == 2u &&
          strcmp(nibs[0].filename, "Nibbler_2026-12-17_02.nibble") == 0 &&
          nibs[0].frame_count == 1u && nibs[0].is_archive == 1u,
          "D3 scanned .nibble archives newest-first (top='%s' entries=%u frames=%u)",
          ncnt ? nibs[0].filename : "", ncnt ? nibs[0].entry_count : 0u,
          ncnt ? nibs[0].frame_count : 0u);

    char *text = NULL;
    size_t tlen = 0u;
    uint32_t ec = 0u, fc = 0u;
    int rrc = bs_app_diag_read_nibble_log(nib2, &text, &tlen, &ec, &fc);
    CHECK(rrc == BS_APP_OK && text != NULL && strstr(text, "fresh frame OK") != NULL &&
          ec == 3u && fc == 1u,
          "D4 extracted nibble128.log from .nibble archive (len=%zu entries=%u frames=%u)",
          tlen, ec, fc);
    bs_mem_host_free(NULL, text);

    uint32_t pruned = 0u;
    int prc = bs_app_diag_prune_nibbles(nib_dir, 1u, &pruned);
    CHECK(prc == BS_APP_OK && pruned == 1u && !bs_os_path_exists(nib1) && bs_os_path_exists(nib2),
          "D5 pruned old .nibble session (removed=%u, kept newest)", pruned);

    bs_app_cache_file_t cfs[8];
    uint32_t ccnt = 0u;
    int crc = bs_app_diag_scan_cache(game_bs, cfs, 8u, &ccnt);
    int bad_trav = bs_app_diag_purge_cache_file(game_bs, "../escape.txt");
    int good_del = bs_app_diag_purge_cache_file(game_bs, "Cache/smelter_air.bsbin");
    CHECK(crc == BS_APP_OK && ccnt == 2u && bad_trav != BS_APP_OK &&
          good_del == BS_APP_OK && !bs_os_path_exists(c1) && bs_os_path_exists(c2),
          "D6 cache scan (%u) + path-traversal rejection + single-file purge exact", ccnt);

    /* D7: Captures/ + .txt scan via bs_app_diag_scan_game_logs */
    char cap_dir[360], cap_txt[400];
    snprintf(cap_dir, sizeof(cap_dir), "%s/Captures", game_bs);
    snprintf(cap_txt, sizeof(cap_txt), "%s/gpu_profile_live.txt", cap_dir);
    (void)bs_os_mkdir_p(cap_dir);
    (void)bs_os_write_file_atomic(cap_txt, "PASS 0: 0.42ms\n", 15u);
    uint32_t gl_cnt = 0u;
    int gl_rc = bs_app_diag_scan_game_logs(game_bs, nibs, 8u, &gl_cnt);
    int saw_txt = 0, saw_nib = 0;
    for (uint32_t i = 0u; i < gl_cnt; i++) {
        if (strcmp(nibs[i].filename, "gpu_profile_live.txt") == 0) saw_txt = 1;
        if (strcmp(nibs[i].filename, "Nibbler_2026-12-17_02.nibble") == 0) saw_nib = 1;
    }
    CHECK(gl_rc == BS_APP_OK && gl_cnt == 2u && saw_txt == 1 && saw_nib == 1,
          "D7 scan_game_logs discovered both Nibbler/*.nibble and Captures/*.txt (cnt=%u)", gl_cnt);

    /* D8: list_nibble_entries + read_nibble_entry for frames/live_001/meta.txt */
    bs_app_nibble_entry_t ents[16];
    uint32_t ecnt = 0u;
    int lrc = bs_app_diag_list_nibble_entries(nib2, ents, 16u, &ecnt);
    char *fmeta = NULL;
    size_t flen = 0u;
    int erc = bs_app_diag_read_nibble_entry(nib2, "frames/live_001/meta.txt", &fmeta, &flen);
    CHECK(lrc == BS_APP_OK && ecnt == 3u && erc == BS_APP_OK &&
          fmeta != NULL && strcmp(fmeta, "frame=1\n") == 0,
          "D8 list_nibble_entries (%u) + read_nibble_entry(frames/live_001/meta.txt) exact", ecnt);
    bs_mem_host_free(NULL, fmeta);

    /* D9: exact-line add_game_dir (no strstr prefix bug) + remove_game_dir */
    char dir_a[320], dir_b[320];
    snprintf(dir_a, sizeof(dir_a), "%s/DoomEternal", root);
    snprintf(dir_b, sizeof(dir_b), "%s/Doom", root);
    (void)bs_os_mkdir_p(dir_a);
    (void)bs_os_mkdir_p(dir_b);
    int a1 = bs_app_diag_add_game_dir(extra_conf, dir_a);
    int a2 = bs_app_diag_add_game_dir(extra_conf, dir_b);
    uint32_t gcnt2 = 0u;
    (void)bs_app_diag_discover_games(root, extra_conf, games, 8u, &gcnt2);
    int saw_a = 0, saw_b = 0;
    for (uint32_t i = 0u; i < gcnt2; i++) {
        if (strcmp(games[i].name, "DoomEternal") == 0 && games[i].is_custom == 1u) saw_a = 1;
        if (strcmp(games[i].name, "Doom") == 0 && games[i].is_custom == 1u) saw_b = 1;
    }
    int rm_b = bs_app_diag_remove_game_dir(extra_conf, dir_b);
    uint32_t gcnt3 = 0u;
    (void)bs_app_diag_discover_games(root, extra_conf, games, 8u, &gcnt3);
    int still_a = 0, still_b = 0;
    for (uint32_t i = 0u; i < gcnt3; i++) {
        if (strcmp(games[i].name, "DoomEternal") == 0) still_a = 1;
        if (strcmp(games[i].name, "Doom") == 0) still_b = 1;
    }
    CHECK(a1 == BS_APP_OK && a2 == BS_APP_OK && saw_a == 1 && saw_b == 1 &&
          rm_b == BS_APP_OK && still_a == 1 && still_b == 0,
          "D9 exact-line add_game_dir (Doom not masked by DoomEternal) + remove_game_dir exact");

    /* D10: Universal Config persistent Logs/runs/ discovery */
    char ulogs[400], urun[440];
    snprintf(ulogs, sizeof(ulogs), "%s/Library/Application Support/Blacksmith/Logs/runs", root);
    snprintf(urun, sizeof(urun), "%s/1091500_blacksmith-run.log", ulogs);
    (void)bs_os_mkdir_p(ulogs);
    (void)bs_os_write_file_atomic(urun, "launch ok\n", 10u);
    uint32_t gcnt4 = 0u;
    (void)bs_app_diag_discover_games(root, extra_conf, games, 8u, &gcnt4);
    int saw_ulogs = 0;
    for (uint32_t i = 0u; i < gcnt4; i++) {
        if (strcmp(games[i].name, "Blacksmith Logs") == 0 && games[i].nibble_count >= 1u) saw_ulogs = 1;
    }
    CHECK(saw_ulogs == 1, "D10 discovered persistent Universal Config Logs/runs/*_blacksmith-run.log");

    (void)bs_os_remove_tree(root);
    printf("BS_APP_DIAGNOSTICS: fails=%d\n", g_fails);
    return (g_fails == 0) ? 0 : 1;
}
