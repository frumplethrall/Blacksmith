/*
 * BlacksmithApp/src/bs_app_config_model.swift
 * Universal Configuration Manager Swift model bridge & hot-reload controller.
 */
import AppKit
import BsAppC
import Foundation

internal struct BSConfigFolderRow: Identifiable, Equatable {
    var id: UInt32 { kind }
    let kind: UInt32; let key: String; let label: String; let displayValue: String
    let isCustom: Bool; let isPrimary: Bool
}

extension BSAppModel {
    nonisolated internal static func readConfigDir(_ cfg: bs_config_paths_t, _ kind: bs_config_dir_kind_t) -> String {
        var copy = cfg
        return withUnsafePointer(to: &copy) { bs_shopkeep_config_get_dir($0, kind).map { String(cString: $0) } ?? "" }
    }

    internal func applyConfigPaths(_ cfg: bs_config_paths_t) {
        configPaths = cfg
        appDataDir = Self.readConfigDir(cfg, BS_CONFIG_DIR_BLACKSMITH)
        patronsDir = Self.readConfigDir(cfg, BS_CONFIG_DIR_PATRONS)
        forgeDir   = Self.readConfigDir(cfg, BS_CONFIG_DIR_FORGE)
        logsDir    = Self.readConfigDir(cfg, BS_CONFIG_DIR_LOGS)
        runnersDir = Self.readConfigDir(cfg, BS_CONFIG_DIR_WINE)
        configDir  = Self.readConfigDir(cfg, BS_CONFIG_DIR_CONFIG)
        shelvesDir = Self.readConfigDir(cfg, BS_CONFIG_DIR_SHELVES)
        castsDir   = Self.readConfigDir(cfg, BS_CONFIG_DIR_CASTS)
        sdkDir     = Self.readConfigDir(cfg, BS_CONFIG_DIR_SDK)
        cacheDir   = Self.readConfigDir(cfg, BS_CONFIG_DIR_CACHE)
        let cfgGames = "\(configDir)/game_dirs.conf"
        let legGames = "\(appDataDir)/game_dirs.conf"
        extraGamesConf = (bs_os_path_exists(cfgGames) != 0 || bs_os_path_exists(legGames) == 0) ? cfgGames : legGames
        let adHost = "\(forgeDir)/bin/blacksmith.bsmith"
        let selfHost = "\(selfAppPath)/Contents/Resources/runtime/bin/blacksmith.bsmith"
        hostBsmithPath = (bs_os_path_exists(adHost) != 0) ? adHost : selfHost
        devFlagsConfPath = "\(configDir)/dev_flags.conf"
        hotkeysConfPath  = "\(configDir)/hotkeys.conf"
        var c = cfg
        bs_app_config_apply_env(&c)
        refreshConfigRows()
    }

    internal func formatConfigDisplay(_ absPath: String) -> String {
        guard !absPath.isEmpty, let buf = appAllocZeroed(CChar.self, count: 512) else { return absPath }
        defer { bs_mem_host_free(nil, buf) }
        var copy = configPaths
        let rc: Int32 = withUnsafePointer(to: &copy) { cPtr in
            absPath.withCString { bs_shopkeep_config_format_display(cPtr, $0, buf, 512) }
        }
        let s = String(cString: buf)
        return (rc == BS_CONFIG_OK && !s.isEmpty) ? s : bsDisplayPath(absPath, homeDir: homeDir)
    }

    internal func redactConfigText(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        let cap = max(512, text.utf8.count * 2 + 64)
        guard let buf = appAllocZeroed(CChar.self, count: cap) else { return bsRedactHomePaths(text, homeDir: homeDir) }
        defer { bs_mem_host_free(nil, buf) }
        var copy = configPaths
        let rc: Int32 = withUnsafePointer(to: &copy) { cPtr in
            text.withCString { bs_shopkeep_config_redact_text(cPtr, $0, buf, cap) }
        }
        return (rc == BS_CONFIG_OK) ? String(cString: buf) : bsRedactHomePaths(text, homeDir: homeDir)
    }

    internal func refreshConfigRows() {
        var rows: [BSConfigFolderRow] = []
        for idx in 0..<Int(BS_CONFIG_DIR_COUNT.rawValue) {
            let k = bs_config_dir_kind_t(rawValue: UInt32(idx))
            let key = bs_shopkeep_config_dir_key(k).map { String(cString: $0) } ?? ""
            let label = bs_shopkeep_config_dir_label(k).map { String(cString: $0) } ?? key
            rows.append(BSConfigFolderRow(
                kind: UInt32(idx), key: key, label: label,
                displayValue: formatConfigDisplay(Self.readConfigDir(configPaths, k)),
                isCustom: (configPaths.custom_mask & (UInt32(1) << UInt32(idx))) != 0,
                isPrimary: idx < Int(BS_CONFIG_PRIMARY_DIR_COUNT)
            ))
        }
        configFolders = rows
    }

    internal func destroyNativeHandles() { bs_app_patrons_destroy(patronsMgr); bs_app_installer_destroy(inst) }
}
