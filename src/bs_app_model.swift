/*
 * BlacksmithApp/src/bs_app_model.swift
 * MainActor ObservableObject bridging BlacksmithApp's SwiftUI views strictly
 * to the pure-C23 `bs_app_*` modules backed by `blacksmith.bsmith`.
 *
 * ZERO raw libc memory calls, ZERO direct FileManager/POSIX calls, ZERO mutable
 * globals (owned by BSAppDelegate).
 */
import AppKit
import BsAppC
import Combine
import Dispatch
import Foundation
import SwiftUI

internal enum BSAppTab: String, CaseIterable, Identifiable {
    case overview
    case boot
    case catalog
    case runtimes
    case shelves
    case stores
    case logs
    case config
    case developer

    var id: String { rawValue }

    var label: String {
        switch self {
        case .overview: return "01 OVERVIEW"
        case .boot: return "02 BOOT ORDER"
        case .catalog: return "03 PATRONS"
        case .runtimes: return "04 RUNTIMES"
        case .shelves: return "05 SHELVES"
        case .stores: return "06 STORES"
        case .logs: return "07 LOGS & CACHE"
        case .config: return "08 CONFIG"
        case .developer: return "09 DEVELOPER"
        }
    }
}

internal enum BSLogsSubView: String {
    case nibbler
    case cache
}

internal enum BSModalSheet: Equatable {
    case none
    case preflight
    case testBuild
    case about
    case compatSnippet
    case scaffold, patronMasterlist, shelvesMasterlist, wineInstallNotice
}

internal struct BSAppSysInfo {
    var cpuBrand: String = "Probing Apple Silicon…"
    var macosVersion: String = "macOS"
    var ramGB: UInt64 = 0
    var logicalCPUs: UInt32 = 0
    var pCores: UInt32 = 0
    var superCores: UInt32 = 0
    var effCores: UInt32 = 0
    var gpuFamily: UInt32 = 0
    var maxArgBufs: UInt32 = 0
    var maxArgTexs: UInt32 = 0
    var maxArgSmps: UInt32 = 0
    var maxTileKiB: UInt32 = 0
    var maxColorAtts: UInt32 = 0
    var metal4Ready: Bool = false
    var metal41Ready: Bool = false
    var rtReady: Bool = false
    var meshReady: Bool = false
    var metalfxReady: Bool = false
    var tensorReady: Bool = false
    var hostProbeOk: Bool = false
    var temperId: String = ""
    var chipName: String = ""
    var modelId: String = ""
    var gpuArch: String = ""
    var overrideSpec: String = ""
    var temperIsOverridden: Bool = false
    var maxBufferBytes: UInt64 = 0
    var recommendedWorkingSet: UInt64 = 0
    var maxTexDim2D: UInt32 = 0
    var maxTexDim3D: UInt32 = 0
    var maxTexArrayLayers: UInt32 = 0
    var maxColorBppPerSample: UInt32 = 0
    var temperHwFeatures: UInt64 = 0
    var temperSwEmulFeatures: UInt64 = 0
    var temperFencedOffFeatures: UInt64 = 0
    var winGpuId: String = ""; var winGpuName: String = ""
    var winGpuVendorId: UInt32 = 0; var winGpuDeviceId: UInt32 = 0
    var winGpuIsOverridden: Bool = false; var winGpuVramBytes: UInt64 = 0
}

internal struct BSTemperPresetRow: Identifiable, Equatable {
    var id: String { temperId }
    let temperId: String
    let displayName: String
    let appleGpuFamily: UInt32
    let minRamGb: UInt32
}

/* BSInstallerState lives in bs_app_model_layers.swift to keep model files compact. */

internal struct BSPatronRow: Identifiable, Equatable {
    let stem: String
    let filename: String
    let displayName: String
    let enabled: Bool
    let rank: UInt32
    let version: String
    let sdkMinVersion: String
    let fullPath: String
    let sdkAbi: UInt32
    let isBundle: Bool
    let provides: [String]
    let requires: [String]
    let testMeta: BSPatronTestMeta

    var id: String { stem }
}

internal struct BSPatronConflict: Identifiable, Equatable {
    let id: String
    let patronStem: String
    let providerStem: String
    let requiredCap: String
    let kind: UInt32
    let message: String
}

internal struct BSPreflightStep: Identifiable {
    let id: Int
    let elapsedMs: UInt32
    let severity: UInt32
    let tag: String
    let text: String
}

internal struct BSPreflightResult {
    var running: Bool = false
    var passed: Bool = false
    var loadedPatrons: UInt32 = 0
    var loadedCasts: UInt32 = 0
    var capCount: UInt32 = 0
    var conflictCount: UInt32 = 0
    var gpuFamily: UInt32 = 0
    var steps: [BSPreflightStep] = []
}

internal struct BSShelfRow: Identifiable {
    let id: String
    let title: String
    let kind: String
    let family: String
    let version: String
    let abi: String
    let path: String
    let isDefault: Bool
    let isBundled: Bool
    let hasSha256: Bool
}

internal struct BSGameRow: Identifiable {
    let id: String
    let name: String
    let blacksmithDir: String
    let nibblerDir: String
    let nibbleCount: UInt32
    let cacheFileCount: UInt32
    let nibbleBytes: UInt64
    let cacheBytes: UInt64
    let isCustom: Bool
    let customPath: String
}

internal struct BSNibbleRow: Identifiable {
    var id: String { fullPath }
    let filename: String
    let fullPath: String
    let byteSize: UInt64
    let mtimeSec: Int64
    let entryCount: UInt32
    let frameCount: UInt32
    let isArchive: Bool
}

internal struct BSNibbleEntryRow: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let rawBytes: UInt64
    let compBytes: UInt64
    let isText: Bool
}

internal struct BSLogLineRow: Identifiable {
    let id: Int
    let severity: String
    let text: String
}

internal struct BSCacheFileRow: Identifiable {
    var id: String { relPath }
    let relPath: String
    let category: String
    let byteSize: UInt64
    let mtimeSec: Int64
}

internal struct BSSdkInfo {
    var installed: Bool = false
    var bundledAvailable: Bool = false
    var headerCount: UInt32 = 0
    var abiVersion: UInt32 = 1
    var abiGen: UInt32 = BS_ABI_GEN
    var abiSupportWindow: UInt32 = BS_ABI_SUPPORT_WINDOW
    var totalBytes: UInt64 = 0
    var version: String = BS_VER_STRING
    var hostVersion: String = BS_VER_STRING
    var installPath: String = ""
    var hostLibPath: String = ""
    var hostUuid: String = ""
}

internal struct BSSymVerifyResult {
    let passed: Bool
    let dylibOk: Bool
    let depsOk: Bool
    let codesignOk: Bool
    let exportedCount: UInt32
    let leakedPatronCount: UInt32
    let leakedInternalCount: UInt32
    let hostUuid: String
    let summary: String
}

internal struct BSDoorwayRow: Identifiable {
    var id: String { name }
    let name: String
    let owner: String
    let structBytes: UInt32
    let abiVersion: UInt32
}

internal struct BSDevFlags {
    var coreStrict: Bool = false
    var strictCompBarriers: Bool = false
    var metalValidation: Bool = false
    var nibblerCapture: Bool = false
    var temperOverride: String = ""
}

private struct SendableOpaque: @unchecked Sendable {
    let ptr: OpaquePointer
}

private struct BSUndoEntry {
    let label: String
    let stems: [String]
    let enabled: [UInt32]
}

@MainActor
internal final class BSAppModel: ObservableObject {
    internal var inst: OpaquePointer
    internal var patronsMgr: OpaquePointer
    internal let opGroup: DispatchGroup
    let homeDir: String
    let appsDir: String
    let selfAppPath: String
    internal var configPaths = bs_config_paths_t()
    internal var appDataDir: String = ""
    internal var patronsDir: String = ""
    internal var forgeDir: String = ""
    internal var logsDir: String = ""
    internal var shelvesDir: String = ""
    internal var castsDir: String = ""
    internal var runnersDir: String = ""
    internal var configDir: String = ""
    internal var cacheDir: String = ""
    internal var extraGamesConf: String = ""
    internal var sdkDir: String = ""
    let bundledSdkDir: String
    internal var hostBsmithPath: String = ""
    internal var devFlagsConfPath: String = ""
    internal var hotkeysConfPath: String = ""
    @Published var configFolders: [BSConfigFolderRow] = []
    @Published var configStatusMessage: String = ""
    @Published var winGpuPresets: [BSWinGpuPresetRow] = []
    @Published var winGpuSelection: String = ""
    let appVersion: String
    let hostVersion: String
    let hostAbiGen: UInt32
    let hostSupportWindow: UInt32

    @Published var activeTab: BSAppTab
    @Published var techDetails: Bool = false
    @Published var showGuide: Bool = true
    @Published var inspectorOpen: Bool = true
    @Published var activeModal: BSModalSheet = .none {
        didSet {
            if oldValue == activeModal { return }
            if activeModal == .about && !terminating { aboutMod.start() }
            else if oldValue == .about { aboutMod.stop() }
        }
    }

    @Published var sdkInfo = BSSdkInfo()
    @Published var sdkBusy: Bool = false
    @Published var sdkStatusMessage: String = ""
    @Published var symReport: BSSymVerifyResult? = nil
    @Published var symBusy: Bool = false
    @Published var doorways: [BSDoorwayRow] = []
    @Published var temperPresets: [BSTemperPresetRow] = []
    @Published var devFlags = BSDevFlags()
    @Published var scaffoldTemplateText: String = ""

    @Published var sysInfo = BSAppSysInfo()
    @Published var installerState = BSInstallerState()
    @Published var installerBusy: Bool = false
    @Published var installerMessage: String = ""
    @Published var pendingInstallAfterSteamQuit: Bool = false
    @Published var pendingUninstallAfterSteamQuit: Bool = false
    @Published var patrons: [BSPatronRow] = []
    @Published var conflicts: [BSPatronConflict] = []
    @Published var selectedPatronStem: String? = nil
    @Published var patronsConfPath: String = ""

    @Published var preflight = BSPreflightResult()
    @Published var testBuild = BSTestBuildState()
    internal var testBuildProcess: Process? = nil
    @Published var shelves: [BSShelfRow] = []
    @Published var casts: [BSCastRow] = []
    @Published var runnerLaunchBusy: Bool = false
    @Published var runnerLaunchRunnerId: String = ""
    @Published var runnerLaunchExePath: String = ""
    @Published var runnerLaunchArgs: String = ""
    @Published var runnerLaunchStatus: String = ""
    @Published var runnerLaunchLog: String = ""
    @Published var wineStatus = BSWineStatus()
    @Published var wineSetupBusy: Bool = false
    @Published var wineSetupLog: String = ""
    @Published var wineSetupStatus: String = ""
    @Published var wineSetupProgress = BSWineSetupProgress()
    @Published var autoSetup = BSAutoSetupState()
    @Published var notprotonSetup = BSNotProtonSetupState()
    @Published var hotkeys: [BSHotkeyRow] = []
    @Published var patronHotkeyGroups: [BSPatronHotkeyGroup] = []
    @Published var recordingHotkeyId: UInt32? = nil
    @Published var recordingPatronHotkeyId: String? = nil
    @Published var hotkeyError: String = ""

    @Published var games: [BSGameRow] = []
    @Published var selectedGameId: String? = nil
    @Published var logsSubView: BSLogsSubView = .nibbler
    @Published var nibbles: [BSNibbleRow] = []
    @Published var selectedNibblePath: String? = nil
    @Published var nibbleEntries: [BSNibbleEntryRow] = []
    @Published var selectedEntryName: String = "nibble128.log"
    @Published var logLines: [BSLogLineRow] = []
    @Published var logDisplayLimit: Int = 1000
    @Published var logsLoading: Bool = false
    @Published var activeBinaryEntryNote: String = ""
    @Published var logSeverityFilter: String = "ALL"
    @Published var logSearch: String = ""
    @Published var cacheFiles: [BSCacheFileRow] = []
    @Published var selectedCachePaths: Set<String> = []
    @Published var compatSnippetText: String = ""
    @Published var updateItems: [BSUpdateItem] = []
    @Published var updatesChecking: Bool = false
    @Published var updatesCheckedAt: String = ""
    @Published var updatesError: String = ""
    @Published var updateTabAlerts: UInt32 = 0
    @Published var activeInstallKey: String = ""
    @Published var starterPatronsStatus: String = ""
    @Published var starterShelvesStatus: String = ""
    @Published var customRepoInput: String = ""
    @Published var customRepoStatus: String = ""
    @Published var customRepoBusy: Bool = false
    @Published var customRepoPreview: BSUpdateItem? = nil

    @Published var toastText: String = ""
    @Published var toastCanUndo: Bool = false
    @Published var toastVisible: Bool = false
    @Published var undoCount: Int = 0

    internal let aboutMod = BSAboutModPlayer()
    private var undoStack: [BSUndoEntry] = []
    private var toastWorkItem: DispatchWorkItem? = nil
    internal var wineSetupProcess: Process? = nil
    internal var notprotonSetupProcess: Process? = nil
    internal var autoSetupTimer: Timer? = nil
    internal var hotkeyEventMonitor: Any? = nil
    private var diagGen: UInt64 = 0
    private var logReadGen: UInt64 = 0
    internal var terminating: Bool = false

    init(installer: OpaquePointer,
         patronsMgr: OpaquePointer,
         opGroup: DispatchGroup,
         homeDir: String,
         appsDir: String,
         selfAppPath: String,
         appDataDir: String,
         patronsDir: String,
         startOnPatronsTab: Bool) {
        self.inst = installer
        self.patronsMgr = patronsMgr
        self.opGroup = opGroup
        self.homeDir = homeDir
        self.appsDir = appsDir
        self.selfAppPath = selfAppPath
        self.bundledSdkDir = "\(selfAppPath)/Contents/Resources/SDK"
        var resolvedCfg = bs_config_paths_t()
        _ = appDataDir.withCString { bs_app_config_resolve($0, &resolvedCfg) }
        self.appVersion = BS_APP_VER_STRING
        var hvi = bs_version_info_t()
        bs_host_get_version(&hvi)
        let liveVer: String = withUnsafeBytes(of: hvi) { buf -> String in
            guard let base = buf.baseAddress,
                  let tOff = MemoryLayout<bs_version_info_t>.offset(of: \.text) else {
                return BS_VER_STRING
            }
            let s = appReadBoundedCString(base, offset: tOff, maxLen: 32)
            return s.isEmpty ? BS_VER_STRING : s
        }
        self.hostVersion = liveVer
        self.hostAbiGen = hvi.abi_gen > 0 ? hvi.abi_gen : BS_ABI_GEN
        self.hostSupportWindow = hvi.support_window > 0 ? hvi.support_window : BS_ABI_SUPPORT_WINDOW
        self.activeTab = startOnPatronsTab ? .boot : .overview
        applyConfigPaths(resolvedCfg)
        if !patronsDir.isEmpty { self.patronsDir = patronsDir }
        refreshAllSync()
        loadDoorwaysSync()
        loadTemperPresetsSync()
        loadWinGpuPresetsSync()
        loadDevFlagsSync()
        probeSystemAsync()
        probeSdkAsync()
        checkUpdatesAsync(silent: true)
    }

    func setTechDetails(_ enabled: Bool) {
        if techDetails == enabled { return }
        techDetails = enabled
        if enabled {
            probeSdkAsync()
            showToast("Developer mode enabled — 09 DEVELOPER tab available", canUndo: false)
        } else if activeTab == .developer {
            activeTab = .overview
        }
    }

    func stopAboutMusic() {
        aboutMod.stop()
    }

    func markTerminating() {
        terminating = true
        aboutMod.stop()
        toastWorkItem?.cancel()
        cancelHotkeyRecording()
        cancelWineSetupIfRunning()
        cancelNotProtonSetupIfRunning()
    }

    private static func cPathExists(_ path: String) -> Bool {
        path.withCString { bs_os_path_exists($0) != 0 }
    }

    func refreshAllSync() {
        refreshInstallerStatus()
        reloadPatronsFromDisk()
        reloadShelves()
        reloadCasts()
        reloadWineStatus()
        reloadHotkeys()
        reloadGames()
    }

    // MARK: - Live Hardware / Metal 4 System Probe (via blacksmith.bsmith)

    func probeSystemAsync() {
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            guard let raw = appAllocZeroed(bs_app_sys_info_t.self) else { return }
            defer { bs_mem_host_free(nil, raw) }
            _ = bs_app_probe_system(raw)

            let base = UnsafeRawPointer(raw)
            let cpu = MemoryLayout<bs_app_sys_info_t>.offset(of: \.cpu_brand)
                .map { appReadBoundedCString(base, offset: $0, maxLen: 128) } ?? "Apple Silicon"
            let mac = MemoryLayout<bs_app_sys_info_t>.offset(of: \.macos_version)
                .map { appReadBoundedCString(base, offset: $0, maxLen: 64) } ?? "macOS"
            let tId = MemoryLayout<bs_app_sys_info_t>.offset(of: \.temper_id)
                .map { appReadBoundedCString(base, offset: $0, maxLen: 32) } ?? ""
            let cName = MemoryLayout<bs_app_sys_info_t>.offset(of: \.chip_name)
                .map { appReadBoundedCString(base, offset: $0, maxLen: 64) } ?? ""
            let mId = MemoryLayout<bs_app_sys_info_t>.offset(of: \.model_id)
                .map { appReadBoundedCString(base, offset: $0, maxLen: 32) } ?? ""
            let gArch = MemoryLayout<bs_app_sys_info_t>.offset(of: \.gpu_arch)
                .map { appReadBoundedCString(base, offset: $0, maxLen: 32) } ?? ""
            let oSpec = MemoryLayout<bs_app_sys_info_t>.offset(of: \.override_spec)
                .map { appReadBoundedCString(base, offset: $0, maxLen: 64) } ?? ""
            let info = BSAppSysInfo(
                cpuBrand: cpu,
                macosVersion: mac,
                ramGB: raw.pointee.ram_bytes / (1024 * 1024 * 1024),
                logicalCPUs: raw.pointee.logical_cpus,
                pCores: raw.pointee.p_cores,
                superCores: raw.pointee.super_cores,
                effCores: raw.pointee.eff_cores,
                gpuFamily: raw.pointee.gpu_family,
                maxArgBufs: raw.pointee.max_arg_bufs,
                maxArgTexs: raw.pointee.max_arg_texs,
                maxArgSmps: raw.pointee.max_arg_smps,
                maxTileKiB: raw.pointee.max_tile_bytes / 1024,
                maxColorAtts: raw.pointee.max_color_atts,
                metal4Ready: raw.pointee.metal4_ready != 0,
                metal41Ready: raw.pointee.metal41_ready != 0,
                rtReady: raw.pointee.rt_ready != 0,
                meshReady: raw.pointee.mesh_ready != 0,
                metalfxReady: raw.pointee.metalfx_ready != 0,
                tensorReady: raw.pointee.tensor_ready != 0,
                hostProbeOk: raw.pointee.host_probe_ok != 0,
                temperId: tId,
                chipName: cName,
                modelId: mId,
                gpuArch: gArch,
                overrideSpec: oSpec,
                temperIsOverridden: raw.pointee.temper_is_overridden != 0,
                maxBufferBytes: raw.pointee.max_buffer_bytes,
                recommendedWorkingSet: raw.pointee.recommended_working_set,
                maxTexDim2D: raw.pointee.max_tex_dim_2d,
                maxTexDim3D: raw.pointee.max_tex_dim_3d,
                maxTexArrayLayers: raw.pointee.max_tex_array_layers,
                maxColorBppPerSample: raw.pointee.max_color_bpp_per_sample,
                temperHwFeatures: raw.pointee.temper_hw_features,
                temperSwEmulFeatures: raw.pointee.temper_sw_emul_features,
                temperFencedOffFeatures: raw.pointee.temper_fenced_off_features,
                winGpuId: Self.readWinGpuStr(base, offset: MemoryLayout<bs_app_sys_info_t>.offset(of: \.win_gpu_id), cap: 32),
                winGpuName: Self.readWinGpuStr(base, offset: MemoryLayout<bs_app_sys_info_t>.offset(of: \.win_gpu_name), cap: 64),
                winGpuVendorId: raw.pointee.win_gpu_vendor_id,
                winGpuDeviceId: raw.pointee.win_gpu_device_id,
                winGpuIsOverridden: raw.pointee.win_gpu_is_overridden != 0,
                winGpuVramBytes: raw.pointee.win_gpu_vram_bytes
            )
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating else { return }
                self.sysInfo = info
            }
        }
    }

    // MARK: - Installer & Steam Compatibility Tool

    func refreshInstallerStatus() { refreshInstallerStatusImpl() }

    func requestInstallBlacksmith() {
        if installerBusy { return }
        refreshInstallerStatus()
        guard requireStepOrder(canForceCompatStep, message: "Complete Steps 1–4 (Engine, Wine, Steam, and NotProton) before setting Blacksmith as Steam's default.") else { return }
        if installerState.steamRunning {
            let alert = NSAlert()
            alert.messageText = "Steam Is Currently Running"
            alert.informativeText =
                "Steam must be closed before setting Blacksmith as the default compatibility tool so Steam does not overwrite config.vdf on exit."
            alert.addButton(withTitle: "Quit Steam & Continue")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                pendingUninstallAfterSteamQuit = false
                pendingInstallAfterSteamQuit = true
                installerMessage = "Waiting for Steam to quit…"
                for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.valvesoftware.steam") {
                    app.terminate()
                }
            }
            return
        }
        runInstallerOpAsync(isInstall: true)
    }

    func requestUninstallBlacksmith() {
        if installerBusy { return }
        refreshInstallerStatus()
        if installerState.steamRunning {
            let alert = NSAlert()
            alert.messageText = "Steam Is Currently Running"
            alert.informativeText =
                "Steam must be closed before restoring the previous default compatibility tool so Steam does not overwrite config.vdf on exit."
            alert.addButton(withTitle: "Quit Steam & Continue")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                pendingInstallAfterSteamQuit = false
                pendingUninstallAfterSteamQuit = true
                installerMessage = "Waiting for Steam to quit…"
                for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.valvesoftware.steam") {
                    app.terminate()
                }
            }
            return
        }
        runInstallerOpAsync(isInstall: false)
    }

    func onSteamTerminated() {
        guard !installerBusy && !terminating else { return }
        if pendingInstallAfterSteamQuit {
            pendingInstallAfterSteamQuit = false
            runInstallerOpAsync(isInstall: true)
        } else if pendingUninstallAfterSteamQuit {
            pendingUninstallAfterSteamQuit = false
            runInstallerOpAsync(isInstall: false)
        }
    }

    private func runInstallerOpAsync(isInstall: Bool) {
        if installerBusy || terminating { return }
        installerBusy = true
        installerMessage = isInstall
            ? "Installing Blacksmith.app into /Applications and registering Steam runner…"
            : "Restoring previous Steam default and removing Blacksmith runner…"
        let instBox = SendableOpaque(ptr: inst)
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            let msg: String
            if let errBuf = appAllocZeroed(CChar.self, count: 256) {
                defer { bs_mem_host_free(nil, errBuf) }
                let rc: Int32 = isInstall
                    ? bs_app_installer_install(instBox.ptr, errBuf, 256)
                    : bs_app_installer_uninstall(instBox.ptr, errBuf, 256)
                if rc == BS_APP_OK.rawValue {
                    msg = isInstall
                        ? "Installed /Applications/Blacksmith.app and set as Steam's default compatibility tool."
                        : "Restored previous Steam default and removed Blacksmith runner."
                } else {
                    let detail = (errBuf[0] != 0) ? String(cString: errBuf)
                        : (bs_app_err_str(rc).map { String(cString: $0) } ?? "Error")
                    msg = "\(isInstall ? "Install" : "Uninstall") failed: \(detail)"
                }
            } else {
                msg = "\(isInstall ? "Install" : "Uninstall") failed: Out of host memory"
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.installerBusy = false
                if self.terminating { return }
                self.installerMessage = self.redactHome(msg)
                self.refreshAllSync()
                self.showToast(msg, canUndo: false)
            }
        }
    }

    // MARK: - Patrons Boot Order, Conflict DAG & Undo Stack

    func reloadPatronsFromDisk() {
        _ = bs_app_patrons_reload(patronsMgr)
        syncPatronsFromC()
    }

    private func syncPatronsFromC() {
        if let buf = appAllocZeroed(CChar.self, count: 512) {
            defer { bs_mem_host_free(nil, buf) }
            if bs_app_patrons_conf_path(patronsMgr, buf, 512) == BS_APP_OK.rawValue {
                patronsConfPath = String(cString: buf)
            }
        }

        let count = bs_app_patrons_count(patronsMgr)
        var list: [BSPatronRow] = []
        if let raw = appAllocZeroed(bs_app_patron_item_t.self) {
            defer { bs_mem_host_free(nil, raw) }
            let stemOff = MemoryLayout<bs_app_patron_item_t>.offset(of: \.stem) ?? 0
            let fileOff = MemoryLayout<bs_app_patron_item_t>.offset(of: \.filename) ?? 0
            let nameOff = MemoryLayout<bs_app_patron_item_t>.offset(of: \.display_name) ?? 0
            let verOff  = MemoryLayout<bs_app_patron_item_t>.offset(of: \.version) ?? 0
            let minOff  = MemoryLayout<bs_app_patron_item_t>.offset(of: \.sdk_min_version) ?? 0
            let pathOff = MemoryLayout<bs_app_patron_item_t>.offset(of: \.full_path) ?? 0
            let provOff = MemoryLayout<bs_app_patron_item_t>.offset(of: \.provides) ?? 0
            let reqOff  = MemoryLayout<bs_app_patron_item_t>.offset(of: \.requires) ?? 0
            let capLen  = Int(BS_APP_PATRON_CAP_LEN)

            for i in 0..<count {
                guard bs_app_patrons_get(patronsMgr, i, raw) == BS_APP_OK.rawValue else { continue }
                let base = UnsafeRawPointer(raw)
                var provs: [String] = []
                for p in 0..<Int(raw.pointee.provides_count) {
                    let s = appReadBoundedCString(base, offset: provOff + p * capLen, maxLen: capLen)
                    if !s.isEmpty { provs.append(s) }
                }
                var reqs: [String] = []
                for r in 0..<Int(raw.pointee.requires_count) {
                    let s = appReadBoundedCString(base, offset: reqOff + r * capLen, maxLen: capLen)
                    if !s.isEmpty { reqs.append(s) }
                }
                list.append(BSPatronRow(
                    stem: appReadBoundedCString(base, offset: stemOff, maxLen: 32),
                    filename: appReadBoundedCString(base, offset: fileOff, maxLen: 64),
                    displayName: appReadBoundedCString(base, offset: nameOff, maxLen: 96),
                    enabled: raw.pointee.enabled != 0,
                    rank: raw.pointee.rank,
                    version: appReadBoundedCString(base, offset: verOff, maxLen: 32),
                    sdkMinVersion: appReadBoundedCString(base, offset: minOff, maxLen: 32),
                    fullPath: appReadBoundedCString(base, offset: pathOff, maxLen: 512),
                    sdkAbi: raw.pointee.sdk_abi,
                    isBundle: raw.pointee.is_bundle != 0,
                    provides: provs,
                    requires: reqs,
                    testMeta: Self.readPatronTestMeta(raw)
                ))
            }
        }
        patrons = list

        var cList: [BSPatronConflict] = []
        if let rawC = appAllocZeroed(bs_app_patron_conflict_t.self, count: 32) {
            defer { bs_mem_host_free(nil, rawC) }
            var total: UInt32 = 0
            if bs_app_patrons_validate(patronsMgr, rawC, 32, &total) == BS_APP_OK.rawValue {
                let pOff = MemoryLayout<bs_app_patron_conflict_t>.offset(of: \.patron_stem) ?? 0
                let prOff = MemoryLayout<bs_app_patron_conflict_t>.offset(of: \.provider_stem) ?? 0
                let rcOff = MemoryLayout<bs_app_patron_conflict_t>.offset(of: \.required_cap) ?? 0
                let mOff = MemoryLayout<bs_app_patron_conflict_t>.offset(of: \.message) ?? 0
                let lim = min(Int(total), 32)
                for i in 0..<lim {
                    let ptr = UnsafeRawPointer(rawC.advanced(by: i))
                    let pStem = appReadBoundedCString(ptr, offset: pOff, maxLen: 32)
                    let reqCap = appReadBoundedCString(ptr, offset: rcOff, maxLen: 64)
                    cList.append(BSPatronConflict(
                        id: "\(pStem):\(reqCap):\(i)",
                        patronStem: pStem,
                        providerStem: appReadBoundedCString(ptr, offset: prOff, maxLen: 32),
                        requiredCap: reqCap,
                        kind: rawC[i].kind.rawValue,
                        message: appReadBoundedCString(ptr, offset: mOff, maxLen: 256)
                    ))
                }
            }
        }
        conflicts = cList

        if let sel = selectedPatronStem, !patrons.contains(where: { $0.stem == sel }) {
            selectedPatronStem = patrons.first?.stem
        } else if selectedPatronStem == nil {
            selectedPatronStem = patrons.first?.stem
        }
        reloadPatronHotkeys()
    }

    func conflictForPatron(_ stem: String) -> BSPatronConflict? {
        conflicts.first(where: { $0.patronStem == stem })
    }

    var selectedPatron: BSPatronRow? {
        guard let stem = selectedPatronStem else { return nil }
        return patrons.first(where: { $0.stem == stem })
    }

    private func pushUndo(_ label: String) {
        let entry = BSUndoEntry(
            label: label,
            stems: patrons.map(\.stem),
            enabled: patrons.map { $0.enabled ? 1 : 0 }
        )
        undoStack.append(entry)
        if undoStack.count > 30 { undoStack.removeFirst() }
        undoCount = undoStack.count
        showToast(label, canUndo: true)
    }

    func performUndo() {
        guard let snap = undoStack.popLast() else { return }
        undoCount = undoStack.count
        let n = snap.stems.count
        guard let cStrPtrs = appAllocZeroed(UnsafePointer<CChar>?.self, count: max(n, 1)),
              let cEn = appAllocZeroed(UInt32.self, count: max(n, 1)) else { return }
        defer {
            bs_mem_host_free(nil, cStrPtrs)
            bs_mem_host_free(nil, cEn)
        }
        var ownedBufs: [UnsafeMutablePointer<CChar>] = []
        defer { for b in ownedBufs { bs_mem_host_free(nil, b) } }

        for i in 0..<n {
            cEn[i] = snap.enabled[i]
            let utf8 = Array(snap.stems[i].utf8)
            if let copy = appAllocZeroed(CChar.self, count: utf8.count + 1) {
                for j in 0..<utf8.count { copy[j] = CChar(bitPattern: utf8[j]) }
                copy[utf8.count] = 0
                cStrPtrs[i] = UnsafePointer(copy)
                ownedBufs.append(copy)
            }
        }
        _ = bs_app_patrons_restore_order(patronsMgr, cStrPtrs, cEn, UInt32(n))
        syncPatronsFromC()
        refreshInstallerStatus()
        showToast("Undid: \(snap.label)", canUndo: false)
    }

    func togglePatron(_ stem: String) {
        guard let idx = patrons.firstIndex(where: { $0.stem == stem }) else { return }
        let nextEn = !patrons[idx].enabled
        pushUndo("\(nextEn ? "Enable" : "Disable") \(patrons[idx].displayName)")
        _ = bs_app_patrons_set_enabled(patronsMgr, UInt32(idx), nextEn ? 1 : 0)
        _ = bs_app_patrons_save(patronsMgr)
        syncPatronsFromC()
        refreshInstallerStatus()
    }

    func movePatron(fromIdx: Int, toIdx: Int) {
        guard fromIdx >= 0, fromIdx < patrons.count, toIdx >= 0, toIdx < patrons.count,
              fromIdx != toIdx else { return }
        let moving = patrons[fromIdx]
        pushUndo("Reorder \(moving.displayName)")
        _ = bs_app_patrons_move(patronsMgr, UInt32(fromIdx), UInt32(toIdx))
        _ = bs_app_patrons_save(patronsMgr)
        selectedPatronStem = moving.stem
        syncPatronsFromC()
    }

    func autoFixBootOrder() {
        pushUndo("Fix Boot Order Automatically")
        _ = bs_app_patrons_autofix(patronsMgr)
        _ = bs_app_patrons_save(patronsMgr)
        syncPatronsFromC()
        refreshInstallerStatus()
    }

    func importPatronFromPath(_ path: String) {
        guard requireEngineFirst("import a Patron") else { return }
        guard let errBuf = appAllocZeroed(CChar.self, count: 256) else { return }
        defer { bs_mem_host_free(nil, errBuf) }
        let rc = path.withCString { bs_app_patrons_import(patronsMgr, $0, errBuf, 256) }
        if rc == BS_APP_OK.rawValue {
            syncPatronsFromC()
            refreshInstallerStatus()
            showToast("Imported Patron into \(displayPath(patronsDir))", canUndo: false)
        } else {
            let msg = (errBuf[0] != 0) ? String(cString: errBuf) : "Import failed"
            showToast(msg, canUndo: false)
        }
    }

    func promptImportPatronPanel() {
        guard requireEngineFirst("import a Patron") else { return }
        let panel = NSOpenPanel()
        panel.title = "Import Blacksmith Patron(s) (.patron / .bsmith)"
        panel.canChooseFiles = true; panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true; panel.treatsFilePackagesAsDirectories = false
        if panel.runModal() == .OK { for url in panel.urls { importPatronFromPath(url.path) } }
    }

    func removeSelectedPatron() {
        guard let stem = selectedPatronStem,
              let idx = patrons.firstIndex(where: { $0.stem == stem }) else { return }
        let item = patrons[idx]
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove \(item.displayName)?"
        alert.informativeText = "This removes \(item.filename) from \(displayPath(patronsDir))."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        guard let errBuf = appAllocZeroed(CChar.self, count: 256) else { return }
        defer { bs_mem_host_free(nil, errBuf) }
        let rc = bs_app_patrons_remove(patronsMgr, UInt32(idx), errBuf, 256)
        if rc == BS_APP_OK.rawValue {
            syncPatronsFromC()
            refreshInstallerStatus()
            showToast("Removed \(item.displayName)", canUndo: false)
        } else {
            let msg = (errBuf[0] != 0) ? String(cString: errBuf) : "Remove failed"
            showToast(msg, canUndo: false)
        }
    }

    func openPatronsFolder() {
        patronsDir.withCString { _ = bs_os_mkdir_p($0) }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: patronsDir)
    }

    // MARK: - Real Headless Pre-Flight Launch Test (via blacksmith.bsmith)

    func runPreflightTest() {
        activeModal = .preflight
        preflight = BSPreflightResult(running: true)
        let pDir = patronsDir
        let cDir = castsDir
        let cPath = patronsConfPath
        let hDir = homeDir
        var liveFlags = makeCDevFlags(devFlags)
        bs_app_dev_apply_live_env(&liveFlags)
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            guard let rep = appAllocZeroed(bs_app_preflight_report_t.self) else { return }
            defer { bs_mem_host_free(nil, rep) }
            pDir.withCString { pPtr in
                cDir.withCString { cPtr in
                    cPath.withCString { confPtr in
                        _ = bs_app_run_preflight(pPtr, cPtr, confPtr, rep)
                    }
                }
            }
            let stepCount = min(Int(rep.pointee.step_count), Int(BS_APP_PREFLIGHT_MAX_STEPS))
            let stepsBase = UnsafeRawPointer(rep).advanced(
                by: MemoryLayout<bs_app_preflight_report_t>.offset(of: \.steps) ?? 0
            )
            let stride = MemoryLayout<bs_app_preflight_step_t>.stride
            let tagOff = MemoryLayout<bs_app_preflight_step_t>.offset(of: \.tag) ?? 0
            let txtOff = MemoryLayout<bs_app_preflight_step_t>.offset(of: \.text) ?? 0
            var steps: [BSPreflightStep] = []
            for i in 0..<stepCount {
                let sPtr = stepsBase.advanced(by: i * stride)
                let st = sPtr.assumingMemoryBound(to: bs_app_preflight_step_t.self).pointee
                let rawText = appReadBoundedCString(sPtr, offset: txtOff, maxLen: 224)
                steps.append(BSPreflightStep(
                    id: i,
                    elapsedMs: st.elapsed_ms,
                    severity: st.severity,
                    tag: appReadBoundedCString(sPtr, offset: tagOff, maxLen: 24),
                    text: bsRedactHomePaths(rawText, homeDir: hDir)
                ))
            }
            let res = BSPreflightResult(
                running: false,
                passed: rep.pointee.passed != 0,
                loadedPatrons: rep.pointee.loaded_patrons,
                loadedCasts: rep.pointee.loaded_casts,
                capCount: rep.pointee.cap_count,
                conflictCount: rep.pointee.conflict_count,
                gpuFamily: rep.pointee.gpu_family,
                steps: steps
            )
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating else { return }
                self.preflight = res
            }
        }
    }

    // MARK: - Declarative Shelves Scanner (Strictly App Data Root)

    func reloadShelves() {
        var found: [BSShelfRow] = []
        guard let raw = appAllocZeroed(bs_app_shelf_item_t.self, count: Int(BS_APP_SHELF_MAX_ITEMS)) else {
            return
        }
        defer { bs_mem_host_free(nil, raw) }

        let idOff = MemoryLayout<bs_app_shelf_item_t>.offset(of: \.id) ?? 0
        let tOff  = MemoryLayout<bs_app_shelf_item_t>.offset(of: \.title) ?? 0
        let kOff  = MemoryLayout<bs_app_shelf_item_t>.offset(of: \.kind) ?? 0
        let fOff  = MemoryLayout<bs_app_shelf_item_t>.offset(of: \.family) ?? 0
        let vOff  = MemoryLayout<bs_app_shelf_item_t>.offset(of: \.version) ?? 0
        let aOff  = MemoryLayout<bs_app_shelf_item_t>.offset(of: \.abi) ?? 0
        let pOff  = MemoryLayout<bs_app_shelf_item_t>.offset(of: \.path) ?? 0

        var cnt: UInt32 = 0
        shelvesDir.withCString { _ = bs_app_scan_shelves($0, 0, raw, BS_APP_SHELF_MAX_ITEMS, &cnt) }
        for i in 0..<min(Int(cnt), Int(BS_APP_SHELF_MAX_ITEMS)) {
            let ptr = UnsafeRawPointer(raw.advanced(by: i))
            found.append(BSShelfRow(
                id: appReadBoundedCString(ptr, offset: idOff, maxLen: 64),
                title: appReadBoundedCString(ptr, offset: tOff, maxLen: 96),
                kind: appReadBoundedCString(ptr, offset: kOff, maxLen: 32),
                family: appReadBoundedCString(ptr, offset: fOff, maxLen: 32),
                version: appReadBoundedCString(ptr, offset: vOff, maxLen: 32),
                abi: appReadBoundedCString(ptr, offset: aOff, maxLen: 96),
                path: appReadBoundedCString(ptr, offset: pOff, maxLen: 512),
                isDefault: raw[i].is_default != 0,
                isBundled: false,
                hasSha256: raw[i].has_sha256 != 0
            ))
        }
        shelves = found
    }

    // MARK: - Diagnostics: Async Game Discovery, .nibble Archives & Per-Game Cache

    func reloadGames(notifyToast: Bool = false) {
        if terminating { return }
        diagGen &+= 1
        let gen = diagGen
        let prevDir = activeGame?.blacksmithDir
        let prevSelId = selectedGameId
        let hDir = homeDir
        let eConf = extraGamesConf
        logsLoading = true

        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var list: [BSGameRow] = []
            if let raw = appAllocZeroed(bs_app_game_t.self, count: Int(BS_APP_DIAG_MAX_GAMES)) {
                defer { bs_mem_host_free(nil, raw) }
                var cnt: UInt32 = 0
                hDir.withCString { hPtr in
                    eConf.withCString { ePtr in
                        _ = bs_app_diag_discover_games(hPtr, ePtr, raw, BS_APP_DIAG_MAX_GAMES, &cnt)
                    }
                }
                let idOff = MemoryLayout<bs_app_game_t>.offset(of: \.id) ?? 0
                let nOff  = MemoryLayout<bs_app_game_t>.offset(of: \.name) ?? 0
                let bOff  = MemoryLayout<bs_app_game_t>.offset(of: \.blacksmith_dir) ?? 0
                let nbOff = MemoryLayout<bs_app_game_t>.offset(of: \.nibbler_dir) ?? 0
                let cpOff = MemoryLayout<bs_app_game_t>.offset(of: \.custom_path) ?? 0
                for i in 0..<min(Int(cnt), Int(BS_APP_DIAG_MAX_GAMES)) {
                    let ptr = UnsafeRawPointer(raw.advanced(by: i))
                    list.append(BSGameRow(
                        id: appReadBoundedCString(ptr, offset: idOff, maxLen: 64),
                        name: appReadBoundedCString(ptr, offset: nOff, maxLen: 128),
                        blacksmithDir: appReadBoundedCString(ptr, offset: bOff, maxLen: 512),
                        nibblerDir: appReadBoundedCString(ptr, offset: nbOff, maxLen: 512),
                        nibbleCount: raw[i].nibble_count,
                        cacheFileCount: raw[i].cache_file_count,
                        nibbleBytes: raw[i].nibble_total_bytes,
                        cacheBytes: raw[i].cache_total_bytes,
                        isCustom: raw[i].is_custom != 0,
                        customPath: appReadBoundedCString(ptr, offset: cpOff, maxLen: 512)
                    ))
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating, self.diagGen == gen else { return }
                self.games = list
                if let dir = prevDir, let matched = list.first(where: { $0.blacksmithDir == dir }) {
                    self.selectedGameId = matched.id
                } else if let sel = prevSelId, list.contains(where: { $0.id == sel }) {
                    self.selectedGameId = sel
                } else {
                    let best = list.first(where: { $0.nibbleCount > 0 || $0.cacheFileCount > 0 }) ?? list.first
                    self.selectedGameId = best?.id
                }
                self.loadActiveGameDetails(notifyToast: notifyToast)
            }
        }
    }

    func refreshLogsAndCache() {
        reloadGames(notifyToast: true)
    }

    var activeGame: BSGameRow? {
        guard let id = selectedGameId else { return games.first }
        return games.first(where: { $0.id == id }) ?? games.first
    }

    var totalCacheMB: Double {
        let bytes = games.reduce(UInt64(0)) { $0 + $1.cacheBytes }
        return Double(bytes) / (1024.0 * 1024.0)
    }

    func selectGame(_ id: String) {
        selectedGameId = id
        selectedCachePaths.removeAll()
        loadActiveGameDetails()
    }

    func promptAddGameFolder() {
        let panel = NSOpenPanel()
        panel.title = "Add Game Folder (or Blacksmith Data Folder)"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            extraGamesConf.withCString { ePtr in
                url.path.withCString { pPtr in
                    _ = bs_app_diag_add_game_dir(ePtr, pPtr)
                }
            }
            reloadGames()
            showToast("Added folder \(url.lastPathComponent)", canUndo: false)
        }
    }

    func removeCustomGameFolder(_ game: BSGameRow) {
        guard game.isCustom, !game.customPath.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove '\(game.name)' from Blacksmith?"
        alert.informativeText = "This only removes the folder bookmark from game_dirs.conf. Files on disk are untouched."
        alert.addButton(withTitle: "Remove Folder")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        extraGamesConf.withCString { ePtr in
            game.customPath.withCString { pPtr in
                _ = bs_app_diag_remove_game_dir(ePtr, pPtr)
            }
        }
        reloadGames()
        showToast("Removed folder bookmark \(game.name)", canUndo: false)
    }

    private func loadActiveGameDetails(notifyToast: Bool = false) {
        guard let game = activeGame else {
            nibbles = []
            selectedNibblePath = nil
            nibbleEntries = []
            logLines = []
            cacheFiles = []
            logsLoading = false
            if notifyToast {
                showToast("Refreshed games list (0 found)", canUndo: false)
            }
            return
        }
        diagGen &+= 1
        let gen = diagGen
        let bsDir = game.blacksmithDir
        let prevNewestPath = nibbles.first?.fullPath
        let prevSelPath = selectedNibblePath
        let wasViewingNewest = (prevSelPath == nil || prevSelPath == prevNewestPath)
        logsLoading = true

        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var nList: [BSNibbleRow] = []
            if let rawN = appAllocZeroed(bs_app_nibble_info_t.self, count: Int(BS_APP_DIAG_MAX_NIBBLES)) {
                defer { bs_mem_host_free(nil, rawN) }
                var cnt: UInt32 = 0
                bsDir.withCString {
                    _ = bs_app_diag_scan_game_logs($0, rawN, BS_APP_DIAG_MAX_NIBBLES, &cnt)
                }
                let fOff = MemoryLayout<bs_app_nibble_info_t>.offset(of: \.filename) ?? 0
                let pOff = MemoryLayout<bs_app_nibble_info_t>.offset(of: \.full_path) ?? 0
                for i in 0..<min(Int(cnt), Int(BS_APP_DIAG_MAX_NIBBLES)) {
                    let ptr = UnsafeRawPointer(rawN.advanced(by: i))
                    nList.append(BSNibbleRow(
                        filename: appReadBoundedCString(ptr, offset: fOff, maxLen: 128),
                        fullPath: appReadBoundedCString(ptr, offset: pOff, maxLen: 512),
                        byteSize: rawN[i].byte_size,
                        mtimeSec: rawN[i].mtime_sec,
                        entryCount: rawN[i].entry_count,
                        frameCount: rawN[i].frame_count,
                        isArchive: rawN[i].is_archive != 0
                    ))
                }
            }

            var cList: [BSCacheFileRow] = []
            if let rawC = appAllocZeroed(bs_app_cache_file_t.self, count: Int(BS_APP_DIAG_MAX_CACHE)) {
                defer { bs_mem_host_free(nil, rawC) }
                var cnt: UInt32 = 0
                bsDir.withCString {
                    _ = bs_app_diag_scan_cache($0, rawC, BS_APP_DIAG_MAX_CACHE, &cnt)
                }
                let rOff = MemoryLayout<bs_app_cache_file_t>.offset(of: \.rel_path) ?? 0
                let cOff = MemoryLayout<bs_app_cache_file_t>.offset(of: \.category) ?? 0
                for i in 0..<min(Int(cnt), Int(BS_APP_DIAG_MAX_CACHE)) {
                    let ptr = UnsafeRawPointer(rawC.advanced(by: i))
                    cList.append(BSCacheFileRow(
                        relPath: appReadBoundedCString(ptr, offset: rOff, maxLen: 256),
                        category: appReadBoundedCString(ptr, offset: cOff, maxLen: 64),
                        byteSize: rawC[i].byte_size,
                        mtimeSec: rawC[i].mtime_sec
                    ))
                }
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating, self.diagGen == gen else { return }
                self.nibbles = nList
                self.cacheFiles = cList
                self.logsLoading = false
                if notifyToast {
                    self.showToast(
                        "Refreshed \(game.name) — \(nList.count) log/archive(s), \(cList.count) cache file(s)",
                        canUndo: false
                    )
                }
                if wasViewingNewest, let first = nList.first?.fullPath {
                    self.selectedNibblePath = first
                    self.loadNibbleArchiveAsync(first, entryName: nil)
                } else if let sel = prevSelPath, nList.contains(where: { $0.fullPath == sel }) {
                    self.loadNibbleArchiveAsync(sel, entryName: nil)
                } else if let first = nList.first?.fullPath {
                    self.selectedNibblePath = first
                    self.loadNibbleArchiveAsync(first, entryName: nil)
                } else {
                    self.selectedNibblePath = nil
                    self.nibbleEntries = []
                    self.logLines = []
                    self.activeBinaryEntryNote = ""
                }
            }
        }
    }

    func selectNibble(_ path: String) {
        selectedNibblePath = path
        loadNibbleArchiveAsync(path, entryName: nil)
    }

    func selectNibbleEntry(_ entryName: String) {
        guard let path = selectedNibblePath else { return }
        selectedEntryName = entryName
        loadNibbleArchiveAsync(path, entryName: entryName)
    }

    func openStandaloneNibbleAsync(_ path: String) {
        let fname = (path as NSString).lastPathComponent
        if !nibbles.contains(where: { $0.fullPath == path }) {
            let row = BSNibbleRow(
                filename: fname, fullPath: path, byteSize: 0, mtimeSec: 0,
                entryCount: 1, frameCount: 0, isArchive: path.lowercased().hasSuffix(".nibble")
            )
            nibbles.insert(row, at: 0)
        }
        selectedNibblePath = path
        loadNibbleArchiveAsync(path, entryName: nil)
        showToast("Opened \(fname)", canUndo: false)
    }

    private nonisolated static func parseLogLines(_ full: String, homeDir: String) -> [BSLogLineRow] {
        let sanitized = bsRedactHomePaths(full, homeDir: homeDir)
        let rawLines = sanitized.split(separator: "\n", omittingEmptySubsequences: false)
        var parsed: [BSLogLineRow] = []
        parsed.reserveCapacity(min(rawLines.count, 4096))
        for (idx, sub) in rawLines.enumerated() {
            let line = String(sub)
            if line.isEmpty { continue }
            let sev: String
            if line.contains("ERROR") || line.contains("[ERR]") || line.contains("FAULT") {
                sev = "ERR"
            } else if line.contains("WARN") {
                sev = "WARN"
            } else if line.contains("CONTRACT") || line.contains("HEALTH") {
                sev = "CONTRACT"
            } else {
                sev = "INFO"
            }
            parsed.append(BSLogLineRow(id: idx + 1, severity: sev, text: line))
        }
        return parsed
    }

    private func loadNibbleArchiveAsync(_ path: String, entryName: String?) {
        if terminating { return }
        logReadGen &+= 1
        let gen = logReadGen
        let hDir = homeDir
        logsLoading = true
        activeBinaryEntryNote = ""

        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var entries: [BSNibbleEntryRow] = []
            if path.lowercased().hasSuffix(".nibble"),
               let rawE = appAllocZeroed(bs_app_nibble_entry_t.self, count: Int(BS_APP_DIAG_MAX_ENTRIES)) {
                defer { bs_mem_host_free(nil, rawE) }
                var ecnt: UInt32 = 0
                path.withCString { _ = bs_app_diag_list_nibble_entries($0, rawE, BS_APP_DIAG_MAX_ENTRIES, &ecnt) }
                let nOff = MemoryLayout<bs_app_nibble_entry_t>.offset(of: \.name) ?? 0
                for i in 0..<min(Int(ecnt), Int(BS_APP_DIAG_MAX_ENTRIES)) {
                    let ptr = UnsafeRawPointer(rawE.advanced(by: i))
                    entries.append(BSNibbleEntryRow(
                        name: appReadBoundedCString(ptr, offset: nOff, maxLen: 160),
                        rawBytes: rawE[i].raw_bytes,
                        compBytes: rawE[i].comp_bytes,
                        isText: rawE[i].is_text != 0
                    ))
                }
            }

            let chosenEntry: String
            if let explicit = entryName, !explicit.isEmpty {
                chosenEntry = explicit
            } else if entries.contains(where: { $0.name == "nibble128.log" }) {
                chosenEntry = "nibble128.log"
            } else if let firstText = entries.first(where: \.isText) {
                chosenEntry = firstText.name
            } else {
                chosenEntry = entries.first?.name ?? ""
            }

            var parsed: [BSLogLineRow] = []
            var binNote = ""
            if let meta = entries.first(where: { $0.name == chosenEntry }), !meta.isText {
                let kb = max(1, meta.rawBytes / 1024)
                binNote = "Binary archive entry '\(meta.name)' (\(kb) KB uncompressed). Use Reveal in Finder or unzip to inspect image/binary captures."
            } else {
                var textPtr: UnsafeMutablePointer<CChar>? = nil
                var textLen: Int = 0
                let rc: Int32
                if path.lowercased().hasSuffix(".nibble") && !chosenEntry.isEmpty {
                    rc = path.withCString { pPtr in
                        chosenEntry.withCString { ePtr in
                            bs_app_diag_read_nibble_entry(pPtr, ePtr, &textPtr, &textLen)
                        }
                    }
                } else {
                    var ec: UInt32 = 0
                    var fc: UInt32 = 0
                    rc = path.withCString { bs_app_diag_read_nibble_log($0, &textPtr, &textLen, &ec, &fc) }
                }
                if rc == BS_APP_OK.rawValue, let ptr = textPtr {
                    defer { bs_mem_host_free(nil, ptr) }
                    let full = String(cString: ptr)
                    parsed = Self.parseLogLines(full, homeDir: hDir)
                }
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating, self.logReadGen == gen else { return }
                self.nibbleEntries = entries
                self.selectedEntryName = chosenEntry
                self.logLines = parsed
                self.logDisplayLimit = 1000
                self.activeBinaryEntryNote = binNote
                self.logsLoading = false
            }
        }
    }

    var filteredLogLines: [BSLogLineRow] {
        let q = logSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return logLines.filter { ln in
            let sevOk = (logSeverityFilter == "ALL") || (ln.severity == logSeverityFilter)
            let qOk = q.isEmpty || ln.text.lowercased().contains(q)
            return sevOk && qOk
        }
    }

    func pruneOldNibbles() {
        guard let game = activeGame, nibbles.count > 1 else { return }
        let toDrop = nibbles.count - 1
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Prune \(toDrop) Older Archive(s)?"
        alert.informativeText = "This permanently deletes \(toDrop) older .nibble/log file(s) in \(displayPath(game.nibblerDir)), keeping only the newest session."
        alert.addButton(withTitle: "Prune Old")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        var removed: UInt32 = 0
        game.nibblerDir.withCString { _ = bs_app_diag_prune_nibbles($0, 1, &removed) }
        reloadGames()
        showToast("Pruned \(removed) older Nibbler archive(s)", canUndo: false)
    }

    func purgeSelectedCacheFiles() {
        guard let game = activeGame, !selectedCachePaths.isEmpty else { return }
        var purged = 0
        for rel in selectedCachePaths {
            let rc = game.blacksmithDir.withCString { bPtr in
                rel.withCString { rPtr in
                    bs_app_diag_purge_cache_file(bPtr, rPtr)
                }
            }
            if rc == BS_APP_OK.rawValue { purged += 1 }
        }
        selectedCachePaths.removeAll()
        reloadGames()
        showToast("Purged \(purged) cache file(s)", canUndo: false)
    }

    func copyToClipboard(_ text: String, toast: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        showToast(toast, canUndo: false)
    }

    func openCompatSnippetModal() {
        let gameName = activeGame?.name ?? "Standalone Blacksmith"
        let activePats = patrons.filter(\.enabled).enumerated().map { idx, p in
            String(format: "%02d. %@ (%@ v%@)", idx + 1, p.stem, p.displayName, p.version)
        }
        let patJson = activePats.map { "    \"\($0)\"" }.joined(separator: ",\n")
        let nibName = nibbles.first(where: { $0.fullPath == selectedNibblePath })?.filename ?? "none"
        let ovDisp = displayPath(sysInfo.overrideSpec)
        compatSnippetText = redactHome("""
        ### Blacksmith Compatibility Report
        ```json
        {
          "game": "\(gameName)",
          "app_version": "\(appVersion)",
          "core_version": "\(hostVersion)",
          "abi_gen": \(hostAbiGen),
          "hardware": "\(sysInfo.chipName.isEmpty ? sysInfo.cpuBrand : sysInfo.chipName) (Apple\(sysInfo.gpuFamily) · \(sysInfo.ramGB) GB UMA)",
          "temper": "\(sysInfo.temperId.isEmpty ? "unknown" : sysInfo.temperId)\(sysInfo.temperIsOverridden ? " [override: \(ovDisp)]" : " [live]")",
          "macos": "\(sysInfo.macosVersion)",
          "runtime": "blacksmith.bsmith v\(hostVersion) (Metal \(sysInfo.metal41Ready ? "4.1" : (sysInfo.metal4Ready ? "4.0" : "3")) · Forge C23 ABI v1)",
          "nibble_archive": "\(nibName)",
          "patron_boot_order": [
        \(patJson)
          ]
        }
        ```
        """)
        activeModal = .compatSnippet
    }

    // MARK: - Tab 09: Developer & Out-of-Tree Patron SDK

    private func makeCDevFlags(_ f: BSDevFlags) -> bs_app_dev_flags_t {
        var out = bs_app_dev_flags_t()
        out.core_strict = f.coreStrict ? 1 : 0
        out.strict_comp_barriers = f.strictCompBarriers ? 1 : 0
        out.metal_validation = f.metalValidation ? 1 : 0
        out.nibbler_capture = f.nibblerCapture ? 1 : 0
        let utf8 = Array(f.temperOverride.utf8)
        withUnsafeMutableBytes(of: &out.temper_override) { dst in
            let lim = min(utf8.count, max(dst.count - 1, 0))
            for i in 0..<lim { dst[i] = utf8[i] }
            if dst.count > 0 { dst[lim] = 0 }
        }
        return out
    }

    func loadTemperPresetsSync() {
        guard let raw = appAllocZeroed(bs_temper_preset_info_t.self, count: Int(BS_APP_TEMPER_MAX_PRESETS)) else {
            return
        }
        defer { bs_mem_host_free(nil, raw) }
        var cnt: UInt32 = 0
        guard bs_app_list_temper_presets(raw, BS_APP_TEMPER_MAX_PRESETS, &cnt) == BS_APP_OK.rawValue else { return }
        let idOff = MemoryLayout<bs_temper_preset_info_t>.offset(of: \.temper_id) ?? 0
        let nmOff = MemoryLayout<bs_temper_preset_info_t>.offset(of: \.display_name) ?? 0
        var rows: [BSTemperPresetRow] = []
        for i in 0..<min(Int(cnt), Int(BS_APP_TEMPER_MAX_PRESETS)) {
            let ptr = UnsafeRawPointer(raw.advanced(by: i))
            rows.append(BSTemperPresetRow(
                temperId: appReadBoundedCString(ptr, offset: idOff, maxLen: 32),
                displayName: appReadBoundedCString(ptr, offset: nmOff, maxLen: 48),
                appleGpuFamily: raw[i].apple_gpu_family,
                minRamGb: raw[i].min_ram_gb
            ))
        }
        temperPresets = rows
    }

    func loadDoorwaysSync() {
        guard let raw = appAllocZeroed(bs_app_doorway_info_t.self, count: Int(BS_APP_DEV_MAX_DOORWAYS)) else {
            return
        }
        defer { bs_mem_host_free(nil, raw) }
        var cnt: UInt32 = 0
        guard bs_app_dev_list_doorways(raw, BS_APP_DEV_MAX_DOORWAYS, &cnt) == BS_APP_OK.rawValue else { return }
        let nOff = MemoryLayout<bs_app_doorway_info_t>.offset(of: \.name) ?? 0
        let oOff = MemoryLayout<bs_app_doorway_info_t>.offset(of: \.owner) ?? 0
        var rows: [BSDoorwayRow] = []
        for i in 0..<min(Int(cnt), Int(BS_APP_DEV_MAX_DOORWAYS)) {
            let ptr = UnsafeRawPointer(raw.advanced(by: i))
            rows.append(BSDoorwayRow(
                name: appReadBoundedCString(ptr, offset: nOff, maxLen: 48),
                owner: appReadBoundedCString(ptr, offset: oOff, maxLen: 64),
                structBytes: raw[i].struct_bytes,
                abiVersion: raw[i].abi_version
            ))
        }
        doorways = rows
    }

    func loadDevFlagsSync() {
        var raw = bs_app_dev_flags_t()
        let rc = devFlagsConfPath.withCString { bs_app_dev_load_flags($0, &raw) }
        if rc == BS_APP_OK.rawValue {
            let tOff = MemoryLayout<bs_app_dev_flags_t>.offset(of: \.temper_override) ?? 0
            let ov = withUnsafeBytes(of: raw) { buf -> String in
                guard let base = buf.baseAddress else { return "" }
                return appReadBoundedCString(base, offset: tOff, maxLen: 512)
            }
            devFlags = BSDevFlags(
                coreStrict: raw.core_strict != 0,
                strictCompBarriers: raw.strict_comp_barriers != 0,
                metalValidation: raw.metal_validation != 0,
                nibblerCapture: raw.nibbler_capture != 0,
                temperOverride: ov
            )
            bs_app_dev_apply_live_env(&raw)
        }
    }

    func updateDevFlag(coreStrict: Bool? = nil,
                       strictCompBarriers: Bool? = nil,
                       metalValidation: Bool? = nil,
                       nibblerCapture: Bool? = nil,
                       temperOverride: String? = nil) {
        if let v = coreStrict { devFlags.coreStrict = v }
        if let v = strictCompBarriers { devFlags.strictCompBarriers = v }
        if let v = metalValidation { devFlags.metalValidation = v }
        if let v = nibblerCapture { devFlags.nibblerCapture = v }
        if let v = temperOverride { devFlags.temperOverride = v }

        var raw = makeCDevFlags(devFlags)
        bs_app_dev_apply_live_env(&raw)
        let rc = devFlagsConfPath.withCString { bs_app_dev_save_flags($0, &raw) }
        if temperOverride != nil {
            probeSystemAsync()
        }
        if rc == BS_APP_OK.rawValue {
            if let ov = temperOverride {
                let msg = ov.isEmpty
                    ? "Reset Temper to Live Auto-Detect & re-probed hardware"
                    : "Active Temper override set to '\(displayPath(ov))' & re-probed Core"
                showToast(msg, canUndo: false)
            } else {
                showToast("Saved developer overrides to dev_flags.conf", canUndo: false)
            }
        } else {
            showToast("Failed to save dev_flags.conf", canUndo: false)
        }
    }

    func setTemperOverride(_ spec: String) {
        let trimmed = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == devFlags.temperOverride { return }
        updateDevFlag(temperOverride: trimmed)
    }

    func promptSelectTemperFilePanel() {
        let panel = NSOpenPanel()
        panel.title = "Select Custom Hardware Temper Override (.temper)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            setTemperOverride(url.path)
        }
    }

    var formattedDevEnvPrefix: String {
        guard let buf = appAllocZeroed(CChar.self, count: 768) else { return "" }
        defer { bs_mem_host_free(nil, buf) }
        var raw = makeCDevFlags(devFlags)
        guard bs_app_dev_format_env_prefix(&raw, buf, 768) == BS_APP_OK.rawValue else { return "" }
        return String(cString: buf)
    }

    func probeSdkAsync() {
        let sDir = sdkDir
        let bDir = bundledSdkDir
        let hLib = hostBsmithPath
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            guard let raw = appAllocZeroed(bs_app_sdk_info_t.self) else { return }
            defer { bs_mem_host_free(nil, raw) }
            sDir.withCString { sPtr in
                bDir.withCString { bPtr in
                    hLib.withCString { hPtr in
                        _ = bs_app_dev_probe_sdk(sPtr, bPtr, hPtr, raw)
                    }
                }
            }
            let base = UnsafeRawPointer(raw)
            let vOff = MemoryLayout<bs_app_sdk_info_t>.offset(of: \.version) ?? 0
            let hOff = MemoryLayout<bs_app_sdk_info_t>.offset(of: \.host_version) ?? 0
            let iOff = MemoryLayout<bs_app_sdk_info_t>.offset(of: \.install_path) ?? 0
            let lOff = MemoryLayout<bs_app_sdk_info_t>.offset(of: \.host_lib_path) ?? 0
            let uOff = MemoryLayout<bs_app_sdk_info_t>.offset(of: \.host_uuid) ?? 0
            let parsed = BSSdkInfo(
                installed: raw.pointee.installed != 0,
                bundledAvailable: raw.pointee.bundled_available != 0,
                headerCount: raw.pointee.header_count,
                abiVersion: raw.pointee.abi_version > 0 ? raw.pointee.abi_version : 1,
                abiGen: raw.pointee.abi_gen > 0 ? raw.pointee.abi_gen : BS_ABI_GEN,
                abiSupportWindow: raw.pointee.abi_support_window > 0 ? raw.pointee.abi_support_window : BS_ABI_SUPPORT_WINDOW,
                totalBytes: raw.pointee.total_bytes,
                version: appReadBoundedCString(base, offset: vOff, maxLen: 32),
                hostVersion: appReadBoundedCString(base, offset: hOff, maxLen: 32),
                installPath: appReadBoundedCString(base, offset: iOff, maxLen: 512),
                hostLibPath: appReadBoundedCString(base, offset: lOff, maxLen: 512),
                hostUuid: appReadBoundedCString(base, offset: uOff, maxLen: 64)
            )
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating else { return }
                self.sdkInfo = parsed
            }
        }
    }

    func installOrReinstallSdk() {
        if sdkBusy || terminating { return }
        var srcDir = bundledSdkDir
        if !sdkInfo.bundledAvailable {
            let panel = NSOpenPanel()
            panel.title = "Select Compiled Blacksmith SDK Directory (containing share/blacksmith-sdk.mk)"
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let url = panel.url else { return }
            srcDir = url.path
        }

        let dstDir = sdkDir
        let dstDisp = displayPath(dstDir)
        sdkBusy = true
        sdkStatusMessage = "Staging pure-C23 headers, blacksmith.bsmith, blacksmith-sdk.mk & blacksmith-sdk.pc…"
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var msg = ""
            var ok = false
            if let errBuf = appAllocZeroed(CChar.self, count: 256) {
                defer { bs_mem_host_free(nil, errBuf) }
                let rc = srcDir.withCString { sPtr in
                    dstDir.withCString { dPtr in
                        bs_app_dev_install_sdk(sPtr, dPtr, errBuf, 256)
                    }
                }
                if rc == BS_APP_OK.rawValue {
                    ok = true
                    msg = "Installed & verified Blacksmith Patron SDK at \(dstDisp)"
                } else {
                    let detail = (errBuf[0] != 0) ? String(cString: errBuf) : "SDK install failed"
                    msg = "SDK install failed: \(detail)"
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.sdkBusy = false
                if self.terminating { return }
                self.sdkStatusMessage = ok ? "" : self.redactHome(msg)
                self.probeSdkAsync()
                self.showToast(msg, canUndo: false)
            }
        }
    }

    func uninstallSdk() {
        if sdkBusy || terminating { return }
        let dstDisp = displayPath(sdkDir)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Uninstall Blacksmith Patron SDK?"
        alert.informativeText = "This removes \(dstDisp). Installed Patrons and Blacksmith.app are unaffected."
        alert.addButton(withTitle: "Uninstall SDK")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let dstDir = sdkDir
        sdkBusy = true
        sdkStatusMessage = "Removing \(dstDisp)…"
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var msg = ""
            if let errBuf = appAllocZeroed(CChar.self, count: 256) {
                defer { bs_mem_host_free(nil, errBuf) }
                let rc = dstDir.withCString { bs_app_dev_uninstall_sdk($0, errBuf, 256) }
                if rc == BS_APP_OK.rawValue {
                    msg = "Uninstalled Blacksmith Patron SDK from \(dstDisp)"
                } else {
                    let detail = (errBuf[0] != 0) ? String(cString: errBuf) : "Uninstall failed"
                    msg = "SDK uninstall failed: \(detail)"
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.sdkBusy = false
                if self.terminating { return }
                self.sdkStatusMessage = ""
                self.probeSdkAsync()
                self.showToast(msg, canUndo: false)
            }
        }
    }

    func revealSdkInFinder() {
        let path = sdkInfo.installPath.isEmpty ? sdkDir : sdkInfo.installPath
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }

    func verifySealedSymbolsAsync() {
        if symBusy || terminating { return }
        symBusy = true
        let targetLib = sdkInfo.hostLibPath.isEmpty ? hostBsmithPath : sdkInfo.hostLibPath
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            guard let raw = appAllocZeroed(bs_app_sym_report_t.self) else { return }
            defer { bs_mem_host_free(nil, raw) }
            targetLib.withCString { _ = bs_app_dev_verify_symbols($0, raw) }
            let base = UnsafeRawPointer(raw)
            let uOff = MemoryLayout<bs_app_sym_report_t>.offset(of: \.host_uuid) ?? 0
            let sOff = MemoryLayout<bs_app_sym_report_t>.offset(of: \.summary) ?? 0
            let rep = BSSymVerifyResult(
                passed: raw.pointee.passed != 0,
                dylibOk: raw.pointee.dylib_ok != 0,
                depsOk: raw.pointee.deps_ok != 0,
                codesignOk: raw.pointee.codesign_ok != 0,
                exportedCount: raw.pointee.exported_count,
                leakedPatronCount: raw.pointee.leaked_patron_count,
                leakedInternalCount: raw.pointee.leaked_internal_count,
                hostUuid: appReadBoundedCString(base, offset: uOff, maxLen: 64),
                summary: appReadBoundedCString(base, offset: sOff, maxLen: 256)
            )
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.symBusy = false
                if self.terminating { return }
                self.symReport = rep
                self.showToast(rep.summary, canUndo: false)
            }
        }
    }

    func openScaffoldModal() {
        let sdk = displayPath(sdkInfo.installPath.isEmpty ? sdkDir : sdkInfo.installPath)
        scaffoldTemplateText = """
        /*
         * Out-of-Tree Blacksmith Patron Starter (Pure C23 — Zero Blacksmith Source Access)
         * Links strictly against \(sdk)/lib/blacksmith.bsmith and exports only
         * _bs_forge_plugin_get_abi_v1 via \(sdk)/share/p_plugin_entry.{c,exp}.
         */
        #include "bs_bellows_mem_ops.h"
        #include "bs_forge_frame_contract.h"
        #include "bs_forge_runtime_contract.h"
        #include "bs_forge_services_contract.h"
        #include "bs_forge_temper_contract.h"

        #include <stddef.h>
        #include <stdint.h>

        typedef struct p_custom_ctx {
            const bs_forge_frame_service_v1_t  *frame;
            const bs_forge_temper_service_v1_t *temper;
        } p_custom_ctx_t;

        static int p_custom_init(const bs_forge_services_v1_t *svc, void **out_ctx) {
            if (!svc || !out_ctx) return BS_FORGE_ERR_INVALID;
            const bs_forge_frame_service_v1_t  *frame  = bs_forge_lookup_frame_v1(svc);
            const bs_forge_temper_service_v1_t *temper = bs_forge_lookup_temper_v1(svc);
            if (!frame || !temper || !temper->profile) return BS_FORGE_ERR_NOENT;

            p_custom_ctx_t *ctx = (p_custom_ctx_t *)bs_mem_host_calloc(NULL, 1u, sizeof(*ctx));
            if (!ctx) return BS_FORGE_ERR_NOMEM;
            ctx->frame  = frame;
            ctx->temper = temper;
            /* Query live hardware limits & fences straight from forge.temper.v1: */
            (void)temper->vt->clamp_buffer_bytes(temper->temper, 64ull << 20);
            (void)temper->vt->has_feature(temper->temper, BS_TEMPER_FEAT_RAYTRACING_HW);

            if (svc->register_capability) {
                bs_cap_desc_v1_t cap = {
                    .size          = (uint32_t)sizeof(cap),
                    .abi_version   = BS_FORGE_ABI_VERSION,
                    .domain        = BS_CAP_DOMAIN_FEATURE,
                    .cap_name      = "feature.custom",
                    .provider_name = "p_custom",
                    .priority      = BS_CAP_PRIO_DROPIN,
                    .impl_version  = BS_CAP_VERSION(1u, 0u, 0u),
                    .service_ptr   = ctx,
                };
                (void)svc->register_capability(svc->host_ctx, svc->self_service_id, &cap);
            }
            *out_ctx = ctx;
            return BS_FORGE_OK;
        }

        static void p_custom_shutdown(void *ctx) {
            bs_mem_host_free(NULL, ctx);
        }

        const bs_forge_services_contract_v1_t *p_custom_get_contract_v1(void) {
            static const bs_forge_services_contract_v1_t kAbi = {
                .size           = (uint32_t)sizeof(kAbi),
                .abi_version    = BS_FORGE_ABI_VERSION,
                .service_id     = 0u, /* dynamic ID assigned by Forge */
                .name           = "p_custom",
                .event_priority = BS_FORGE_PRIO_NORMAL,
                .init           = p_custom_init,
                .shutdown       = p_custom_shutdown,
            };
            return &kAbi;
        }

        /* Makefile snippet (include \(sdk)/share/blacksmith-sdk.mk):
         *   clang $(BS_PATRON_CFLAGS) -DBS_PATRON_ENTRY_FN=p_custom_get_contract_v1 \\
         *     $(BS_SDK_ENTRY_C) my_patron.c $(BS_SDK_HOST_LIB) $(BS_PATRON_LDFLAGS) -o custom.bundle
         *   $(BS_SDK_PACK) --name custom --title "Custom Patron" --version 0.1.0.0 \\
         *     --min-sdk $(BS_SDK_VERSION) --provides feature.custom --bin custom.bundle --out custom.patron
         */
        """
        activeModal = .scaffold
    }

    func saveScaffoldTemplatePanel() {
        let panel = NSSavePanel()
        panel.title = "Save Out-of-Tree Patron C23 Starter"
        panel.nameFieldStringValue = "p_custom_core.c"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let bytes = Array(scaffoldTemplateText.utf8)
        let rc: Int32 = url.path.withCString { pPtr in
            bytes.withUnsafeBytes { raw in
                bs_os_write_file_atomic(pPtr, raw.baseAddress, raw.count)
            }
        }
        if rc == 0 {
            showToast("Saved \(url.lastPathComponent)", canUndo: false)
        } else {
            showToast("Failed to save starter template", canUndo: false)
        }
    }

    func showToast(_ message: String, canUndo: Bool) {
        toastWorkItem?.cancel()
        toastText = redactHome(message)
        toastCanUndo = canUndo && !undoStack.isEmpty
        toastVisible = true
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.toastVisible = false
            }
        }
        toastWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.2, execute: item)
    }
}
