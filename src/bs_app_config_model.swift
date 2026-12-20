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
    internal static func readConfigDir(_ cfg: bs_config_paths_t, _ kind: bs_config_dir_kind_t) -> String {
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
    }
}
