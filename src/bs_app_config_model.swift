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

internal struct BSWinGpuPresetRow: Identifiable, Equatable {
    var id: String { winGpuId }
    let winGpuId: String; let displayName: String; let vendorId: UInt32; let deviceId: UInt32; let vramGb: UInt32
}

extension BSAppModel {
    nonisolated internal static func readWinGpuStr(_ base: UnsafeRawPointer, offset: Int?, cap: Int) -> String {
        offset.map { appReadBoundedCString(base, offset: $0, maxLen: cap) } ?? ""
    }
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
        winGpuSelection = withUnsafeBytes(of: c.win_gpu_temper) { buf in
            buf.baseAddress.map { appReadBoundedCString($0, offset: 0, maxLen: Int(BS_CONFIG_TEMPER_MAX)) } ?? ""
        }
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

    internal func hotReloadConfig(_ newCfg: bs_config_paths_t, status: String) {
        applyConfigPaths(newCfg)
        let pConf = "\(configDir)/patrons.conf"
        let newPat: OpaquePointer? = patronsDir.withCString { d in pConf.withCString { c in bs_app_patrons_create(d, c) } }
        var newInst: OpaquePointer? = nil
        if let deps = appAllocZeroed(bs_app_installer_deps_t.self) {
            defer { bs_mem_host_free(nil, deps) }
            newInst = homeDir.withCString { h in appsDir.withCString { a in selfAppPath.withCString { s in appDataDir.withCString { ad in
                deps.pointee.home_dir = h; deps.pointee.applications_dir = a
                deps.pointee.self_app_path = s; deps.pointee.app_data_dir = ad
                deps.pointee.is_steam_running_fn = appIsSteamRunning
                return bs_app_installer_create(deps)
            } } } }
        }
        if let np = newPat { let old = patronsMgr; patronsMgr = np; bs_app_patrons_destroy(old) }
        if let ni = newInst { let old = inst; inst = ni; bs_app_installer_destroy(old) }
        refreshAllSync(); loadDevFlagsSync(); probeSystemAsync(); probeSdkAsync(); checkUpdatesAsync(silent: true)
        configStatusMessage = status
        showToast(status, canUndo: false)
    }

    func setConfigFolder(kind: UInt32, newPath: String?) {
        guard !(installerBusy || wineSetupBusy || notprotonSetup.busy) else {
            showToast("Wait for active install or setup to finish before changing folders.", canUndo: false); return
        }
        var nextCfg = bs_config_paths_t()
        guard let errBuf = appAllocZeroed(CChar.self, count: 256) else { return }
        defer { bs_mem_host_free(nil, errBuf) }
        let k = bs_config_dir_kind_t(rawValue: kind)
        let rc: Int32 = homeDir.withCString { h in
            if let np = newPath, !np.isEmpty { return np.withCString { bs_app_config_set_dir(nil, k, $0, h, &nextCfg, errBuf, 256) } }
            return bs_app_config_set_dir(nil, k, nil, h, &nextCfg, errBuf, 256)
        }
        guard rc == BS_APP_OK.rawValue else {
            let msg = (errBuf.pointee != 0) ? String(cString: errBuf) : "Unable to update folder location"
            configStatusMessage = msg; showToast(msg, canUndo: false); return
        }
        let label = bs_shopkeep_config_dir_label(k).map { String(cString: $0) } ?? "Folder"
        hotReloadConfig(nextCfg, status: (newPath == nil) ? "Reset \(label) to default (live)" : "Switched \(label) live")
    }

    func resetAllConfigFolders() {
        guard !(installerBusy || wineSetupBusy || notprotonSetup.busy) else {
            showToast("Wait for active install or setup to finish before resetting folders.", canUndo: false); return
        }
        var nextCfg = bs_config_paths_t()
        guard let errBuf = appAllocZeroed(CChar.self, count: 256) else { return }
        defer { bs_mem_host_free(nil, errBuf) }
        let rc = homeDir.withCString { bs_app_config_reset_all(nil, $0, &nextCfg, errBuf, 256) }
        guard rc == BS_APP_OK.rawValue else { showToast("Failed to reset folders", canUndo: false); return }
        hotReloadConfig(nextCfg, status: "Reset all Blacksmith folders to defaults (live)")
    }

    func revealConfigFolder(kind: UInt32) {
        let dir = Self.readConfigDir(configPaths, bs_config_dir_kind_t(rawValue: kind))
        guard !dir.isEmpty else { return }
        _ = dir.withCString { bs_os_mkdir_p($0) }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: dir)
    }

    func promptChooseConfigFolder(kind: UInt32) {
        let panel = NSOpenPanel()
        let label = bs_shopkeep_config_dir_label(bs_config_dir_kind_t(rawValue: kind)).map { String(cString: $0) } ?? "Folder"
        panel.title = "Choose \(label)"
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { setConfigFolder(kind: kind, newPath: url.path) }
    }

    internal func loadWinGpuPresetsSync() {
        let cap = Int(BS_APP_WIN_GPU_MAX_PRESETS)
        guard let buf = appAllocZeroed(bs_temper_win_gpu_preset_t.self, count: cap) else { return }
        defer { bs_mem_host_free(nil, buf) }
        var cnt: UInt32 = 0
        guard bs_app_list_win_gpu_presets(buf, UInt32(cap), &cnt) == BS_APP_OK.rawValue else { return }
        var rows: [BSWinGpuPresetRow] = []
        let idOff = MemoryLayout<bs_temper_win_gpu_preset_t>.offset(of: \.win_gpu_id)
        let nmOff = MemoryLayout<bs_temper_win_gpu_preset_t>.offset(of: \.display_name)
        for i in 0..<min(Int(cnt), cap) {
            let p = buf.advanced(by: i)
            let b = UnsafeRawPointer(p)
            rows.append(BSWinGpuPresetRow(
                winGpuId: Self.readWinGpuStr(b, offset: idOff, cap: 32),
                displayName: Self.readWinGpuStr(b, offset: nmOff, cap: 64),
                vendorId: p.pointee.vendor_id, deviceId: p.pointee.device_id, vramGb: p.pointee.vram_gb
            ))
        }
        winGpuPresets = rows
    }

    func setWinGpuTemper(_ presetId: String) {
        var nextCfg = bs_config_paths_t()
        guard let errBuf = appAllocZeroed(CChar.self, count: 256) else { return }
        defer { bs_mem_host_free(nil, errBuf) }
        let rc: Int32 = homeDir.withCString { h in
            if presetId.isEmpty { return bs_app_config_set_win_gpu_temper(nil, nil, h, &nextCfg, errBuf, 256) }
            return presetId.withCString { bs_app_config_set_win_gpu_temper(nil, $0, h, &nextCfg, errBuf, 256) }
        }
        guard rc == BS_APP_OK.rawValue else {
            let msg = (errBuf.pointee != 0) ? String(cString: errBuf) : "Unable to update Windows GPU Temper"
            configStatusMessage = msg; showToast(msg, canUndo: false); return
        }
        applyConfigPaths(nextCfg)
        probeSystemAsync()
        let label = presetId.isEmpty ? "Auto (Hardware Equivalent)" : (winGpuPresets.first(where: { $0.winGpuId == presetId })?.displayName ?? presetId)
        let status = "Windows GPU Temper set to \(label) (saved live)"
        configStatusMessage = status; showToast(status, canUndo: false)
    }
}
