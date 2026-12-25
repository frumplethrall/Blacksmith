/*
 * BlacksmithApp/src/bs_app_model_layers.swift
 * MainActor extension on BSAppModel for empty-by-default App Data Root layers:
 *   - Declarative Shelves (`<appDataDir>/Shelves`) import / remove / reveal
 *   - Scene Casts (`<appDataDir>/Casts/` `.bsmith`) scan / import / remove / reveal
 *   - On-demand Upstream Wine 11.23 + MIT FEX-Emu 2611.1 setup, drag-and-drop
 *     `BlacksmithWINE.app` import, and Blacksmith Bridge overlay sync.
 *
 * ZERO raw libc memory calls, ZERO mutable globals, ZERO unchecked `[0]` subscripts.
 */
import AppKit
import BsAppC
import Dispatch
import Foundation

internal enum BSWineSetupOutcome: Equatable { case idle, running, succeeded, failed }

internal struct BSWineSetupProgress: Equatable {
    var fraction: Double = 0.0
    var stageLabel: String = ""
    var outcome: BSWineSetupOutcome = .idle
    var terminalExpanded: Bool = false
    private var fullBuildMode: Bool = false
    private var inConfigure: Bool = false
    private var inCompile: Bool = false
    private var compileLines: Int = 0
    private var subLines: Int = 0

    private static let stageTable: [(marker: String, fraction: Double, label: String)] = [
        ("[0/6] All Wine Homebrew", 0.06, "Build dependencies already ready"),
        ("[0/6] Installing missing Wine dependencies", 0.06, "Installing Homebrew build dependencies…"),
        ("[0/5] Downloading official mstorsjo/llvm-mingw", 0.10, "Downloading LLVM-MinGW toolchain…"),
        ("[0/5] Extracting ", 0.15, "Extracting LLVM-MinGW toolchain…"),
        ("[1/6] Using cached upstream Wine", 0.18, "Using cached Wine 11.23 source"),
        ("[1/6] Downloading upstream Wine", 0.16, "Downloading upstream Wine 11.23…"),
        ("[1b/6] Downloading Blacksmith Vineyard", 0.20, "Downloading Blacksmith Vineyard patches…"),
        ("[2/6] Extracting upstream Wine", 0.23, "Extracting Wine 11.23 & applying patches…"),
        ("[3/6] Configuring and compiling Wine", 0.30, "Configuring Wine 11.23 build…"),
        ("[4/6] Building BlacksmithWINE", 0.86, "Building 32-bit Steamworks bridge…"),
        ("[5/6] Packaging ", 0.92, "Packaging BlacksmithWINE.app + MIT FEX…"),
        ("[6/6] Applying Blacksmith bridge", 0.96, "Syncing Blacksmith bridge & runner Shelf…"),
        ("DONE: ", 1.0, "Complete")
    ]

    var percentText: String { "\(Int((fraction * 100.0).rounded()))%" }

    var etaHint: String {
        switch outcome {
        case .idle: return ""
        case .succeeded: return "Done"
        case .failed: return "Stopped — logs expanded below"
        case .running:
            if !fullBuildMode { return "Working…" }
            if fraction >= 0.92 { return "Finishing up…" }
            let mins = max(1, Int(((1.0 - fraction) * 5.0) + 0.99))
            return "~\(mins) min left (rough estimate)"
        }
    }

    mutating func begin(label: String, fullBuild: Bool) {
        self = BSWineSetupProgress(fraction: 0.03, stageLabel: label, outcome: .running, fullBuildMode: fullBuild)
    }

    mutating func finish(succeeded: Bool, label: String) {
        outcome = succeeded ? .succeeded : .failed
        stageLabel = label
        if succeeded { fraction = 1.0 } else { terminalExpanded = true }
    }

    mutating func reset() { self = BSWineSetupProgress() }

    mutating func ingestLogChunk(_ chunk: String) {
        guard outcome == .running else { return }
        for raw in chunk.split(separator: "\n", omittingEmptySubsequences: true) { ingestLine(String(raw)) }
    }

    private mutating func ingestLine(_ line: String) {
        for entry in Self.stageTable where line.contains(entry.marker) {
            fraction = max(fraction, entry.fraction); stageLabel = entry.label
            inConfigure = entry.marker.hasPrefix("[3/6]")
            if entry.marker.hasPrefix("[4/6]") || entry.marker.hasPrefix("[5/6]") || entry.marker.hasPrefix("[6/6]") { inCompile = false }
            return
        }
        if let r = line.range(of: "patch ["), let end = line[r.upperBound...].firstIndex(of: "]") {
            let parts = line[r.upperBound..<end].split(separator: "/")
            if parts.count == 2, let idx = Double(parts[0]), let total = Double(parts[1]), total > 0 {
                fraction = max(fraction, 0.23 + 0.06 * min(1.0, idx / total))
                stageLabel = "Applying Vineyard patch \(Int(idx))/\(Int(total))…"; return
            }
        }
        if line.contains("+ make -j") {
            inConfigure = false; inCompile = true; fraction = max(fraction, 0.38)
            stageLabel = "Compiling Wine 11.23 (heavy CPU)…"; return
        }
        if inCompile { compileLines += 1; fraction = max(fraction, 0.38 + 0.47 * (Double(compileLines) / Double(compileLines + 900))) }
        else if inConfigure { subLines += 1; fraction = max(fraction, 0.30 + 0.08 * (Double(subLines) / Double(subLines + 220))) }
        else if !fullBuildMode { subLines += 1; fraction = max(fraction, 0.08 + 0.82 * (Double(subLines) / Double(subLines + 45))) }
    }
}

internal struct BSRunnerLaunchState: Equatable {
    var busy: Bool = false
    var runnerId: String = ""
    var exePath: String = ""
    var args: String = ""
    var status: String = ""
    var log: String = ""
}

internal struct BSAutoSetupState: Equatable {
    var running: Bool = false
    var completed: Bool = false
    var waitingOnUser: Bool = false
    var currentStep: Int = 0
    var status: String = ""
    var launchedSteps: Set<Int> = []
    var launchedSubTags: Set<String> = []
}

internal struct BSInstallerState {
    var appInApplications: Bool = false
    var runningFromApplications: Bool = false
    var bundledRuntimeReady: Bool = false
    var bundledWineReady: Bool = false
    var steamAppFound: Bool = false
    var steamConfigFound: Bool = false
    var steamRunning: Bool = false
    var notprotonAppFound: Bool = false
    var notprotonBridgeReady: Bool = false
    var notprotonSteamHooked: Bool = false
    var notprotonSetupReady: Bool = false
    var notprotonVersion: String = ""
    var notprotonSetupScript: String = ""
    var compatToolRegistered: Bool = false
    var compatPointsToApp: Bool = false
    var runnerRegistered: Bool = false
    var steamDefaultIsBlacksmith: Bool = false
    var hasDefaultBackup: Bool = false
    var steamDefaultName: String = ""
    var patronsDirReady: Bool = false
    var installedPatronsCount: UInt32 = 0
    var overlayPatronInstalled: Bool = false
    var patronsDirPath: String = ""
    var wineRunnerReady: Bool = false
    var appDataDir: String = ""
}

internal struct BSNotProtonSetupState: Equatable {
    var busy: Bool = false
    var checkingLatest: Bool = false
    var latestVersion: String = ""
    var status: String = ""
    var log: String = ""
}

internal struct BSCastRow: Identifiable, Equatable {
    var id: String { filename }
    let filename: String
    let stem: String
    let fullPath: String
    let byteSize: UInt64
}

internal struct BSWineStatus: Equatable {
    var wineInstalled: Bool = false
    var bridgeSynced: Bool = false
    var lsteamclientReady: Bool = false
    var fexStagedInApp: Bool = false
    var patchesStagedInApp: Bool = false
    var clangReady: Bool = false
    var llvmMingwReady: Bool = false
    var brewReady: Bool = false
    var bisonReady: Bool = false
    var pkgconfReady: Bool = false
    var wineLibsReady: Bool = false
    var mediaLibsReady: Bool = false
    var wineAppPath: String = ""
    var setupScriptPath: String = ""
    var llvmMingwBin: String = ""
    var brewBin: String = ""
    var missingWineDeps: String = ""
    var wineDepsReady: Bool { bisonReady && pkgconfReady && wineLibsReady }
}

internal struct BSHotkeyRow: Identifiable, Equatable {
    var id: UInt32 { hotkeyId }
    let hotkeyId: UInt32
    let keyName: String
    let label: String
    let display: String
    let keycode: UInt16
    let modifiers: UInt16
    var isUnbound: Bool { keycode == UInt16(BS_WINDOW_KEYCODE_UNBOUND) }
}

internal struct BSPatronHotkeyRow: Identifiable, Equatable {
    var id: String { "\(patronStem).\(actionId)" }
    let patronStem: String
    let actionId: String
    let label: String
    let display: String
    let keycode: UInt16
    let modifiers: UInt16
    let defaultKeycode: UInt16
    let defaultModifiers: UInt16
    var isUnbound: Bool { keycode == UInt16(BS_WINDOW_KEYCODE_UNBOUND) }
}

internal struct BSPatronHotkeyGroup: Identifiable, Equatable {
    var id: String { patronStem }
    let patronStem: String
    let patronTitle: String
    let patronVersion: String
    let enabled: Bool
    var rows: [BSPatronHotkeyRow]
}

extension BSAppModel {

    // MARK: - Single-Source Home Path Display & Redaction

    func displayPath(_ path: String) -> String {
        formatConfigDisplay(path)
    }

    func shellPath(_ path: String) -> String {
        bsShellPath(path, homeDir: homeDir)
    }

    func redactHome(_ text: String) -> String {
        redactConfigText(text)
    }

    func redactHomeForShell(_ text: String) -> String {
        bsRedactHomePathsForShell(text, homeDir: homeDir)
    }

    // MARK: - Gameplay Prerequisites & Installer Probe

    var coreEngineReady: Bool { installerState.bundledRuntimeReady }
    var canInstallWineStep: Bool { coreEngineReady }
    var canInstallSteamStep: Bool { coreEngineReady && wineStatus.bridgeSynced }
    var canInstallNotProtonStep: Bool { canInstallSteamStep && steamReady }
    var canForceCompatStep: Bool { canInstallNotProtonStep && installerState.notprotonSteamHooked }
    var canInstallLayers: Bool { coreEngineReady }

    func requireEngineFirst(_ action: String) -> Bool {
        if coreEngineReady { return true }
        showToast("Install Blacksmith Engine first (Step 1 in 04 Runtimes) before you \(action).", canUndo: false)
        return false
    }

    func requireStepOrder(_ allowed: Bool, message: String) -> Bool {
        if allowed { return true }
        showToast(message, canUndo: false)
        return false
    }

    func startAutoSetup() {
        guard !terminating else { return }
        if autoSetup.running { return }
        refreshInstallerStatus(); reloadWineStatus()
        autoSetup = BSAutoSetupState(running: true, status: "Starting automatic setup in order (Steps 1–7)…")
        autoSetupTimer?.invalidate()
        autoSetupTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.advanceAutoSetupTick() }
        }
        advanceAutoSetupTick()
    }

    func stopAutoSetup(message: String? = "Automatic setup stopped.") {
        autoSetupTimer?.invalidate()
        autoSetupTimer = nil
        autoSetup.running = false
        autoSetup.waitingOnUser = false
        if let msg = message { autoSetup.status = msg; showToast(msg, canUndo: false) }
    }

    private func runAutoStep(_ step: Int, label: String, failMsg: String, launch: () -> Void) {
        autoSetup.currentStep = step; autoSetup.waitingOnUser = false
        if autoSetup.launchedSteps.contains(step) { stopAutoSetup(message: failMsg); return }
        autoSetup.launchedSteps.insert(step); autoSetup.status = label; launch()
    }

    private func waitAutoStep(_ step: Int, tag: String, label: String, prompt: () -> Void) {
        autoSetup.currentStep = step; autoSetup.waitingOnUser = true; autoSetup.status = label
        if !autoSetup.launchedSubTags.contains(tag) { autoSetup.launchedSubTags.insert(tag); prompt() }
    }

    private func advanceAutoSetupTick() {
        guard autoSetup.running, !terminating else { stopAutoSetup(message: nil); return }
        if autoSetup.waitingOnUser { refreshInstallerStatus(); reloadWineStatus() }
        if !activeInstallKey.isEmpty || wineSetupBusy || notprotonSetup.busy || installerBusy || pendingInstallAfterSteamQuit || updatesChecking {
            if wineSetupBusy && !wineSetupProgress.stageLabel.isEmpty {
                autoSetup.status = "Step 2/7: \(wineSetupProgress.stageLabel) (\(wineSetupProgress.percentText))"
            }
            return
        }
        if !coreEngineReady {
            if let core = coreRuntimeUpdateItem {
                runAutoStep(1, label: "Step 1/7: Installing Blacksmith Engine v\(core.remoteVer)…", failMsg: "Auto-Setup paused at Step 1 (Engine).") { installUpdateItem(core) }
            } else if !autoSetup.launchedSubTags.contains("core-check") {
                autoSetup.currentStep = 1; autoSetup.launchedSubTags.insert("core-check")
                autoSetup.status = "Step 1/7: Checking latest Blacksmith Engine release…"; checkUpdatesAsync(silent: true)
            } else { stopAutoSetup(message: "Auto-Setup paused at Step 1: couldn't reach GitHub Releases for Blacksmith Engine.") }
            return
        }
        if !wineStatus.bridgeSynced {
            if !wineStatus.clangReady { waitAutoStep(2, tag: "clt", label: "Step 2/7: Waiting for Xcode Command Line Tools installer…") { installXcodeCommandLineTools() } }
            else if !wineStatus.wineDepsReady && !wineStatus.brewReady { waitAutoStep(2, tag: "brew", label: "Step 2/7: Finish Homebrew in Terminal — continuing automatically.") { installHomebrewInTerminal() } }
            else if wineStatus.wineInstalled && wineStatus.lsteamclientReady { runAutoStep(2, label: "Step 2/7: Syncing Blacksmith bridge into Wine…", failMsg: "Auto-Setup paused at Step 2 (Wine bridge).") { reapplyWineBridge() } }
            else { runAutoStep(2, label: "Step 2/7: Downloading & compiling Wine 11.23 + FEX (~5 min)…", failMsg: "Auto-Setup paused at Step 2 (Wine). Review the terminal log below.") { startUpstreamWineSetup() } }
            return
        }
        if !steamReady {
            if !installerState.steamAppFound { waitAutoStep(3, tag: "steam-dl", label: "Step 3/7: Install Steam.app into /Applications — continuing automatically.") { openSteamDownloadPage() } }
            else { waitAutoStep(3, tag: "steam-open", label: "Step 3/7: Sign into Steam once, then quit Steam — continuing automatically.") { openSteamApp() } }
            return
        }
        if !installerState.notprotonSteamHooked {
            if !installerState.notprotonAppFound {
                autoSetup.launchedSubTags.insert("np-open")
                runAutoStep(4, label: "Step 4/7: Downloading official NotProton…", failMsg: "Auto-Setup paused at Step 4 (NotProton download).") { startNotProtonDownload(openAfter: true) }
            } else { waitAutoStep(4, tag: "np-open", label: "Step 4/7: Click Install in NotProton.app — continuing automatically once Steam unlocks.") { openNotProtonApp() } }
            return
        }
        if !installerState.steamDefaultIsBlacksmith { runAutoStep(5, label: "Step 5/7: Setting Blacksmith as Steam's default compatibility layer…", failMsg: "Auto-Setup paused at Step 5 (Compatibility Layer). Quit Steam and retry.") { requestInstallBlacksmith() }; return }
        if !starterPatronsInstalled { runAutoStep(6, label: "Step 6/7: Installing 6 Recommended Starter Patrons (including DX12)…", failMsg: "Auto-Setup paused at Step 6 (Starter Patrons).") { installRecommendedFirstPatrons() }; return }
        if !starterShelvesInstalled { runAutoStep(7, label: "Step 7/7: Installing Recommended Starter Shelves (.NET & Steamworks)…", failMsg: "Auto-Setup paused at Step 7 (Starter Shelves).") { installRecommendedShelves() }; return }
        autoSetupTimer?.invalidate(); autoSetupTimer = nil
        autoSetup.running = false; autoSetup.completed = true; autoSetup.waitingOnUser = false; autoSetup.currentStep = 7
        autoSetup.status = "All 7 setup steps complete — Blacksmith is ready to play!"
        showToast(autoSetup.status, canUndo: false)
    }

    var steamReady: Bool {
        installerState.steamAppFound && installerState.steamConfigFound
    }

    var gameplayPrereqsMet: Bool {
        coreEngineReady
            && wineStatus.bridgeSynced
            && steamReady
            && installerState.notprotonSteamHooked
            && installerState.steamDefaultIsBlacksmith
            && starterPatronsInstalled
            && starterShelvesInstalled
    }

    func refreshInstallerStatusImpl() {
        guard !terminating, let st = appAllocZeroed(bs_app_status_t.self) else { return }
        defer { bs_mem_host_free(nil, st) }
        guard bs_app_installer_probe(inst, st) == BS_APP_OK.rawValue else { return }

        let base = UnsafeRawPointer(st)
        let defName = MemoryLayout<bs_app_status_t>.offset(of: \.steam_default_name)
            .map { appReadBoundedCString(base, offset: $0, maxLen: 128) } ?? ""
        let patDir = MemoryLayout<bs_app_status_t>.offset(of: \.patrons_dir_path)
            .map { appReadBoundedCString(base, offset: $0, maxLen: 512) } ?? patronsDir
        let adDir = MemoryLayout<bs_app_status_t>.offset(of: \.app_data_dir)
            .map { appReadBoundedCString(base, offset: $0, maxLen: 512) } ?? appDataDir
        let npVer = MemoryLayout<bs_app_status_t>.offset(of: \.notproton_version)
            .map { appReadBoundedCString(base, offset: $0, maxLen: 32) } ?? ""
        let npScr = MemoryLayout<bs_app_status_t>.offset(of: \.notproton_setup_script)
            .map { appReadBoundedCString(base, offset: $0, maxLen: 512) } ?? ""

        installerState = BSInstallerState(
            appInApplications: st.pointee.app_in_applications != 0,
            runningFromApplications: st.pointee.running_from_applications != 0,
            bundledRuntimeReady: st.pointee.bundled_runtime_ready != 0,
            bundledWineReady: st.pointee.bundled_wine_ready != 0,
            steamAppFound: st.pointee.steam_app_found != 0,
            steamConfigFound: st.pointee.steam_config_found != 0,
            steamRunning: st.pointee.steam_running != 0,
            notprotonAppFound: st.pointee.notproton_app_found != 0,
            notprotonBridgeReady: st.pointee.notproton_bridge_ready != 0,
            notprotonSteamHooked: st.pointee.notproton_steam_hooked != 0,
            notprotonSetupReady: st.pointee.notproton_setup_ready != 0,
            notprotonVersion: npVer,
            notprotonSetupScript: npScr,
            compatToolRegistered: st.pointee.compat_tool_registered != 0,
            compatPointsToApp: st.pointee.compat_points_to_app != 0,
            runnerRegistered: st.pointee.runner_registered != 0,
            steamDefaultIsBlacksmith: st.pointee.steam_default_is_blacksmith != 0,
            hasDefaultBackup: st.pointee.has_default_backup != 0,
            steamDefaultName: defName,
            patronsDirReady: st.pointee.patrons_dir_ready != 0,
            installedPatronsCount: st.pointee.installed_patrons_count,
            overlayPatronInstalled: st.pointee.overlay_patron_installed != 0,
            patronsDirPath: patDir,
            wineRunnerReady: st.pointee.wine_runner_ready != 0,
            appDataDir: adDir
        )
    }

    // MARK: - App Data Root Folders

    func openAppDataFolder() {
        appDataDir.withCString { _ = bs_app_layers_ensure_dirs($0) }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: appDataDir)
    }

    func openShelvesFolder() {
        appDataDir.withCString { _ = bs_app_layers_ensure_dirs($0) }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: shelvesDir)
    }

    func openCastsFolder() {
        appDataDir.withCString { _ = bs_app_layers_ensure_dirs($0) }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: castsDir)
    }

    func openRunnersFolder() {
        appDataDir.withCString { _ = bs_app_layers_ensure_dirs($0) }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: runnersDir)
    }

    // MARK: - User Shelves Import / Remove

    func installShelfFromPath(_ path: String) {
        guard requireEngineFirst("install a Shelf") else { return }
        guard let errBuf = appAllocZeroed(CChar.self, count: 256) else { return }
        defer { bs_mem_host_free(nil, errBuf) }
        let rc = appDataDir.withCString { adPtr in
            path.withCString { srcPtr in
                bs_app_layers_install_shelf(adPtr, srcPtr, errBuf, 256)
            }
        }
        if rc == BS_APP_OK.rawValue {
            reloadShelves()
            reloadWineStatus()
            showToast("Installed Shelf into \(displayPath(shelvesDir))", canUndo: false)
        } else {
            let msg = (errBuf[0] != 0) ? String(cString: errBuf) : "Shelf install failed"
            showToast(msg, canUndo: false)
        }
    }

    func promptImportShelfPanel() {
        guard requireEngineFirst("import a Shelf") else { return }
        let panel = NSOpenPanel()
        panel.title = "Import Blacksmith Shelf Folder (or shelf.conf)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                installShelfFromPath(url.path)
            }
        }
    }

    func removeShelf(_ shelf: BSShelfRow) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove Shelf '\(shelf.title)'?"
        alert.informativeText = "This removes \(displayPath("\(shelvesDir)/\(shelf.id)")) from Blacksmith App Data."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        guard let errBuf = appAllocZeroed(CChar.self, count: 256) else { return }
        defer { bs_mem_host_free(nil, errBuf) }
        let rc = appDataDir.withCString { adPtr in
            shelf.id.withCString { idPtr in
                bs_app_layers_remove_shelf(adPtr, idPtr, errBuf, 256)
            }
        }
        if rc == BS_APP_OK.rawValue {
            reloadShelves()
            reloadWineStatus()
            showToast("Removed Shelf \(shelf.id)", canUndo: false)
        } else {
            let msg = (errBuf[0] != 0) ? String(cString: errBuf) : "Remove Shelf failed"
            showToast(msg, canUndo: false)
        }
    }

    func setDefaultRunnerShelf(_ shelf: BSShelfRow) {
        if shelf.isDefault { return }
        guard let errBuf = appAllocZeroed(CChar.self, count: 256) else { return }
        defer { bs_mem_host_free(nil, errBuf) }
        let rc = appDataDir.withCString { adPtr in
            shelf.id.withCString { idPtr in
                bs_app_layers_set_default_runner_shelf(adPtr, idPtr, errBuf, 256)
            }
        }
        if rc == BS_APP_OK.rawValue {
            reloadShelves()
            showToast("Active default runner set to \(shelf.title)", canUndo: false)
        } else {
            let msg = (errBuf[0] != 0) ? String(cString: errBuf) : "Failed to switch default runner"
            showToast(msg, canUndo: false)
        }
    }

    var hasNativeRunnerShelf: Bool {
        shelves.contains { $0.kind == "runner" && $0.abi.contains("darwin_arm64") }
    }

    func ensureNativeRunnerShelf() {
        guard requireEngineFirst("register the Native macOS runner"),
              let errBuf = appAllocZeroed(CChar.self, count: 256) else { return }
        defer { bs_mem_host_free(nil, errBuf) }
        let rc = appDataDir.withCString { bs_app_layers_ensure_native_runner_shelf($0, errBuf, 256) }
        if rc == BS_APP_OK.rawValue {
            reloadShelves()
            if runnerLaunch.runnerId.isEmpty { runnerLaunch.runnerId = "shelf_native_darwin" }
            showToast("Registered Native macOS runner shelf (shelf_native_darwin)", canUndo: false)
        } else {
            showToast((errBuf[0] != 0) ? String(cString: errBuf) : "Failed to register native runner", canUndo: false)
        }
    }

    func promptLaunchExecutablePanel() {
        let panel = NSOpenPanel()
        panel.title = "Choose Executable to Launch"
        panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        runnerLaunch.exePath = url.path
        let isExe = url.lastPathComponent.lowercased().hasSuffix(".exe")
        if let pick = shelves.filter({ $0.kind == "runner" }).first(where: { isExe ? !$0.abi.contains("darwin_arm64") : $0.abi.contains("darwin_arm64") }) {
            runnerLaunch.runnerId = pick.id
        }
    }

    private func splitLaunchArgs(_ raw: String) -> [String] {
        var out: [String] = [], cur = "", inQ = false
        for ch in raw {
            if ch == "\"" { inQ.toggle(); continue }
            if !inQ && (ch == " " || ch == "\t") { if !cur.isEmpty { out.append(cur); cur = "" } }
            else { cur.append(ch) }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    func launchExecutableWithRunner() {
        guard requireEngineFirst("launch an executable"), !runnerLaunch.busy, !terminating else { return }
        let runners = shelves.filter { $0.kind == "runner" }
        guard let shelf = runners.first(where: { $0.id == runnerLaunch.runnerId }) ?? runners.first else {
            runnerLaunch.status = "No Runner Shelf installed — register Native macOS or install Wine above."; return
        }
        let exe = runnerLaunch.exePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !exe.isEmpty else { runnerLaunch.status = "Choose an executable first."; return }
        let isNative = shelf.abi.contains("darwin_arm64"), args = splitLaunchArgs(runnerLaunch.args)
        let ad = appDataDir, sa = selfAppPath, sid = shelf.id, title = shelf.title
        let runsDir = logsDir.isEmpty ? "" : "\(logsDir)/runs"
        let logFile = runsDir.isEmpty ? "" : "\(runsDir)/custom_launch.log"
        runnerLaunch.busy = true; runnerLaunch.status = "Launching with \(title)…"; runnerLaunch.log = ""

        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            if !logFile.isEmpty {
                runsDir.withCString { _ = bs_os_mkdir_p($0) }
                logFile.withCString { _ = bs_os_unlink($0) }
            }
            var bufs: [UnsafeMutablePointer<CChar>] = []
            for a in args {
                let utf = Array(a.utf8)
                if let p = appAllocZeroed(CChar.self, count: utf.count + 1) {
                    if !utf.isEmpty { utf.withUnsafeBytes { _ = bs_mem_copy(nil, p, UInt64(utf.count + 1), $0.baseAddress, UInt64(utf.count)) } }
                    bufs.append(p)
                }
            }
            defer { for p in bufs { bs_mem_host_free(nil, p) } }
            let cPtrs: [UnsafePointer<CChar>?] = bufs.map { UnsafePointer($0) }
            guard let errBuf = appAllocZeroed(CChar.self, count: 256) else { return }
            defer { bs_mem_host_free(nil, errBuf) }
            var exitCode: Int32 = -1
            let rc: Int32 = ad.withCString { adP in sa.withCString { saP in sid.withCString { sidP in
                exe.withCString { exeP in logFile.withCString { logP in
                    cPtrs.withUnsafeBufferPointer { buf in
                        var req = bs_app_launch_req_t()
                        req.app_data_dir = adP; req.self_app_path = saP; req.runner_id = sidP
                        req.executable_path = exeP; req.args = buf.baseAddress; req.arg_count = UInt32(bufs.count)
                        req.log_path = logFile.isEmpty ? nil : logP; req.is_native_darwin = isNative ? 1 : 0
                        return bs_app_layers_launch_executable(&req, &exitCode, errBuf, 256)
                    }
                } }
            } } }
            let errMsg = (errBuf[0] != 0) ? String(cString: errBuf) : ""
            var captured = "", rlen = 0
            if !logFile.isEmpty, let raw = logFile.withCString({ bs_os_read_file_alloc(nil, $0, 65536, &rlen) }) {
                captured = String(decoding: Data(bytes: raw, count: rlen), as: UTF8.self)
                bs_mem_host_free(nil, raw)
            }
            Task { @MainActor in
                guard let self else { return }
                self.runnerLaunch.busy = false; self.runnerLaunch.log = captured
                self.runnerLaunch.status = (rc == BS_APP_OK.rawValue)
                    ? "Exited with code \(exitCode) (\(title))."
                    : (errMsg.isEmpty ? "Launch failed (rc=\(rc))." : errMsg)
            }
        }
    }

    // MARK: - User Casts (`*.bsmith`) Scan / Import / Remove

    func reloadCasts() {
        var found: [BSCastRow] = []
        guard let raw = appAllocZeroed(bs_app_cast_item_t.self, count: 64) else {
            casts = []
            return
        }
        defer { bs_mem_host_free(nil, raw) }

        var cnt: UInt32 = 0
        castsDir.withCString { _ = bs_app_layers_scan_casts($0, raw, 64, &cnt) }

        let fOff = MemoryLayout<bs_app_cast_item_t>.offset(of: \.filename) ?? 0
        let sOff = MemoryLayout<bs_app_cast_item_t>.offset(of: \.stem) ?? 0
        let pOff = MemoryLayout<bs_app_cast_item_t>.offset(of: \.full_path) ?? 0
        let lim = min(Int(cnt), 64)
        for i in 0..<lim {
            let ptr = UnsafeRawPointer(raw.advanced(by: i))
            found.append(BSCastRow(
                filename: appReadBoundedCString(ptr, offset: fOff, maxLen: 64),
                stem: appReadBoundedCString(ptr, offset: sOff, maxLen: 32),
                fullPath: appReadBoundedCString(ptr, offset: pOff, maxLen: 512),
                byteSize: raw[i].byte_size
            ))
        }
        casts = found
    }

    func installCastFromPath(_ path: String) {
        guard requireEngineFirst("install a Cast") else { return }
        guard let errBuf = appAllocZeroed(CChar.self, count: 256) else { return }
        defer { bs_mem_host_free(nil, errBuf) }
        let rc = appDataDir.withCString { adPtr in
            path.withCString { srcPtr in
                bs_app_layers_install_cast(adPtr, srcPtr, errBuf, 256)
            }
        }
        if rc == BS_APP_OK.rawValue {
            reloadCasts()
            showToast("Installed Cast into \(displayPath(castsDir))", canUndo: false)
        } else {
            let msg = (errBuf[0] != 0) ? String(cString: errBuf) : "Cast install failed"
            showToast(msg, canUndo: false)
        }
    }

    func promptImportCastPanel() {
        guard requireEngineFirst("import a Cast") else { return }
        let panel = NSOpenPanel()
        panel.title = "Import Blacksmith Cast (.bsmith)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                installCastFromPath(url.path)
            }
        }
    }

    func removeCast(_ cast: BSCastRow) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove Cast '\(cast.filename)'?"
        alert.informativeText = "This removes \(displayPath(cast.fullPath)) from Blacksmith App Data."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        guard let errBuf = appAllocZeroed(CChar.self, count: 256) else { return }
        defer { bs_mem_host_free(nil, errBuf) }
        let rc = appDataDir.withCString { adPtr in
            cast.filename.withCString { fnPtr in
                bs_app_layers_remove_cast(adPtr, fnPtr, errBuf, 256)
            }
        }
        if rc == BS_APP_OK.rawValue {
            reloadCasts()
            showToast("Removed Cast \(cast.filename)", canUndo: false)
        } else {
            let msg = (errBuf[0] != 0) ? String(cString: errBuf) : "Remove Cast failed"
            showToast(msg, canUndo: false)
        }
    }

    // MARK: - On-Demand Upstream Wine 11.23 + MIT FEX-Emu 2611.1 Setup & Bridge

    func reloadWineStatus() {
        guard !terminating, let raw = appAllocZeroed(bs_app_wine_status_t.self) else { return }
        defer { bs_mem_host_free(nil, raw) }
        let rc = appDataDir.withCString { adPtr in
            selfAppPath.withCString { saPtr in
                bs_app_layers_probe_wine(adPtr, saPtr, raw)
            }
        }
        guard rc == BS_APP_OK.rawValue else { return }
        let base = UnsafeRawPointer(raw)
        let wOff = MemoryLayout<bs_app_wine_status_t>.offset(of: \.wine_app_path) ?? 0
        let sOff = MemoryLayout<bs_app_wine_status_t>.offset(of: \.setup_script_path) ?? 0
        let mOff = MemoryLayout<bs_app_wine_status_t>.offset(of: \.llvm_mingw_bin) ?? 0
        let bOff = MemoryLayout<bs_app_wine_status_t>.offset(of: \.brew_bin) ?? 0
        let dOff = MemoryLayout<bs_app_wine_status_t>.offset(of: \.missing_wine_deps) ?? 0
        wineStatus = BSWineStatus(
            wineInstalled: raw.pointee.wine_installed != 0,
            bridgeSynced: raw.pointee.bridge_synced != 0,
            lsteamclientReady: raw.pointee.lsteamclient_ready != 0,
            fexStagedInApp: raw.pointee.fex_staged_in_app != 0,
            patchesStagedInApp: raw.pointee.patches_staged_in_app != 0,
            clangReady: raw.pointee.clang_ready != 0,
            llvmMingwReady: raw.pointee.llvm_mingw_ready != 0,
            brewReady: raw.pointee.brew_ready != 0,
            bisonReady: raw.pointee.bison_ready != 0,
            pkgconfReady: raw.pointee.pkgconf_ready != 0,
            wineLibsReady: raw.pointee.wine_libs_ready != 0,
            mediaLibsReady: raw.pointee.media_libs_ready != 0,
            wineAppPath: appReadBoundedCString(base, offset: wOff, maxLen: 512),
            setupScriptPath: appReadBoundedCString(base, offset: sOff, maxLen: 512),
            llvmMingwBin: appReadBoundedCString(base, offset: mOff, maxLen: 512),
            brewBin: appReadBoundedCString(base, offset: bOff, maxLen: 256),
            missingWineDeps: appReadBoundedCString(base, offset: dOff, maxLen: 256)
        )
    }

    private func appendWineSetupLog(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        wineSetupProgress.ingestLogChunk(chunk)
        wineSetupLog += redactHome(chunk)
        if wineSetupLog.count > 48000 {
            let trimStart = wineSetupLog.index(wineSetupLog.endIndex, offsetBy: -36000)
            wineSetupLog = "… (earlier output trimmed)\n" + String(wineSetupLog[trimStart...])
        }
    }

    func startUpstreamWineSetup() {
        if wineSetupBusy || terminating { return }
        refreshInstallerStatus()
        guard requireEngineFirst("install Wine 11.23 + FEX") else { return }
        reloadWineStatus()
        guard wineStatus.patchesStagedInApp && wineStatus.fexStagedInApp else {
            let msg = "Blacksmith.app is missing wine-setup script or MIT FEX binaries."
            wineSetupStatus = msg
            showToast(msg, canUndo: false)
            return
        }
        let scriptPath = wineStatus.setupScriptPath
        let runtimeBin = resolvedRuntimeBinPath()
        let adDir = appDataDir
        let mingwBin = wineStatus.llvmMingwBin

        wineSetupBusy = true
        wineSetupProgress.begin(label: "Starting Wine 11.23 + FEX setup…", fullBuild: true)
        wineSetupLog = "Starting upstream Wine 11.23 download, patch & build with bundled MIT FEX-Emu 2611.1…\n"
        wineSetupStatus = "Downloading & building upstream Wine 11.23 from dl.winehq.org…"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        var args = ["-B", scriptPath, "--app-data-dir", adDir, "--runtime-bin", runtimeBin]
        if !mingwBin.isEmpty {
            args.append(contentsOf: ["--llvm-mingw-dir", mingwBin])
        }
        proc.arguments = args

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        wineSetupProcess = proc

        pipe.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let data = fh.availableData
            if data.isEmpty { return }
            if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.terminating else { return }
                    self.appendWineSetupLog(text)
                }
            }
        }

        proc.terminationHandler = { [weak self] finished in
            pipe.fileHandleForReading.readabilityHandler = nil
            let rem = pipe.fileHandleForReading.readDataToEndOfFile()
            let tail = String(data: rem, encoding: .utf8) ?? ""
            let code = finished.terminationStatus
            let reason = finished.terminationReason
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.wineSetupProcess = nil
                self.wineSetupBusy = false
                if self.terminating { return }
                if !tail.isEmpty { self.appendWineSetupLog(tail) }
                self.reloadWineStatus()
                self.reloadShelves()
                self.refreshInstallerStatus()
                if code == 0 && reason == .exit {
                    let okMsg = "Installed upstream Wine 11.23 + MIT FEX 2611.1 & registered shelf_wine1123."
                    self.wineSetupProgress.finish(succeeded: true, label: "Wine 11.23 + FEX installed!")
                    self.wineSetupStatus = okMsg
                    self.showToast(okMsg, canUndo: false)
                } else {
                    let failMsg = "Wine 11.23 setup stopped (exit \(code)). Review log below."
                    self.wineSetupProgress.finish(succeeded: false, label: "Setup stopped (exit \(code))")
                    self.wineSetupStatus = failMsg
                    self.showToast(failMsg, canUndo: false)
                }
            }
        }

        do {
            try proc.run()
            activeModal = .wineInstallNotice
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            wineSetupProcess = nil
            wineSetupBusy = false
            let msg = redactHome("Failed to launch bs_setup_wine.py: \(error.localizedDescription)")
            wineSetupProgress.finish(succeeded: false, label: "Failed to launch Wine setup")
            wineSetupStatus = msg
            appendWineSetupLog("[ERROR] \(msg)\n")
            showToast(msg, canUndo: false)
        }
    }

    func cancelWineSetupIfRunning() {
        if let proc = wineSetupProcess, proc.isRunning {
            proc.terminate()
            wineSetupStatus = "Cancelling Wine 11.23 setup…"
        }
    }

    func installXcodeCommandLineTools() {
        if terminating { return }
        guard requireEngineFirst("install Xcode Command Line Tools") else { return }
        reloadWineStatus()
        if wineStatus.clangReady {
            showToast("Xcode Command Line Tools are already installed", canUndo: false)
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        proc.arguments = ["--install"]
        do {
            try proc.run()
            let msg = "Opened Apple's Xcode Command Line Tools installer — click Rescan once installation finishes."
            wineSetupStatus = msg
            appendWineSetupLog("[Xcode CLT] Launched /usr/bin/xcode-select --install\n")
            showToast(msg, canUndo: false)
        } catch {
            let msg = redactHome("Failed to launch xcode-select --install: \(error.localizedDescription)")
            wineSetupStatus = msg
            appendWineSetupLog("[ERROR] \(msg)\n")
            showToast(msg, canUndo: false)
        }
    }

    private func launchWineScript(args: [String], startLog: String, startStatus: String, okMsg: String, failLabel: String) {
        wineSetupBusy = true
        wineSetupProgress.begin(label: startStatus, fullBuild: false)
        wineSetupLog = startLog
        wineSetupStatus = startStatus
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        wineSetupProcess = proc
        pipe.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let data = fh.availableData
            if data.isEmpty { return }
            if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.terminating else { return }
                    self.appendWineSetupLog(text)
                }
            }
        }
        proc.terminationHandler = { [weak self] finished in
            pipe.fileHandleForReading.readabilityHandler = nil
            let tail = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let ok = (finished.terminationStatus == 0 && finished.terminationReason == .exit)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.wineSetupProcess = nil; self.wineSetupBusy = false
                if self.terminating { return }
                if !tail.isEmpty { self.appendWineSetupLog(tail) }
                self.reloadWineStatus()
                let msg = ok ? okMsg : "\(failLabel) stopped (exit \(finished.terminationStatus)). Review log below."
                self.wineSetupProgress.finish(succeeded: ok, label: ok ? okMsg : "\(failLabel) stopped")
                self.wineSetupStatus = msg; self.showToast(msg, canUndo: false)
            }
        }
        do { try proc.run() } catch {
            pipe.fileHandleForReading.readabilityHandler = nil; wineSetupProcess = nil; wineSetupBusy = false
            let msg = redactHome("Failed to launch \(failLabel): \(error.localizedDescription)")
            wineSetupProgress.finish(succeeded: false, label: "Failed to launch \(failLabel)")
            wineSetupStatus = msg; appendWineSetupLog("[ERROR] \(msg)\n"); showToast(msg, canUndo: false)
        }
    }

    func startWineDepsInstall() {
        if wineSetupBusy || terminating { return }
        guard requireEngineFirst("install Wine dependencies") else { return }
        reloadWineStatus()
        guard wineStatus.patchesStagedInApp else {
            wineSetupStatus = "Blacksmith.app is missing wine-setup/bs_setup_wine.py."
            showToast(wineSetupStatus, canUndo: false); return
        }
        guard wineStatus.brewReady else { installHomebrewInTerminal(); return }
        launchWineScript(
            args: ["-B", wineStatus.setupScriptPath, "--install-deps-only"],
            startLog: "Installing Wine 11.23 Homebrew build & runtime dependencies (bison, pkgconf, freetype, gnutls, sdl2, media codecs)…\n",
            startStatus: "Installing Wine 11.23 dependencies via Homebrew…",
            okMsg: "Installed Wine 11.23 build & runtime dependencies.", failLabel: "Wine dependency install"
        )
    }

    func installHomebrewInTerminal() {
        if terminating { return }
        guard requireEngineFirst("install Homebrew") else { return }
        let cmdPath = "\(cacheDir)/install_homebrew.command"
        let script = "#!/bin/sh\necho '=== Installing Homebrew for Blacksmith Wine Dependencies ==='\n/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\"\necho ''\necho 'Homebrew installation finished. Return to Blacksmith and click Rescan.'\n"
        _ = cacheDir.withCString { bs_os_mkdir_p($0) }
        let rc = script.withCString { sp in cmdPath.withCString { cp in bs_os_write_file_atomic(cp, sp, strlen(sp)) } }
        guard rc == 0 else { showToast("Unable to write Homebrew launcher script", canUndo: false); return }
        _ = cmdPath.withCString { bs_os_chmod($0, 0o755) }
        NSWorkspace.shared.open(URL(fileURLWithPath: cmdPath))
        let msg = "Opened Terminal to install Homebrew — click Rescan once installation finishes."
        wineSetupStatus = msg; appendWineSetupLog("[Homebrew] Opened Terminal installer script.\n"); showToast(msg, canUndo: false)
    }

    func startLlvmMingwInstall() {
        if wineSetupBusy || terminating { return }
        guard requireEngineFirst("install LLVM-MinGW") else { return }
        reloadWineStatus()
        guard wineStatus.patchesStagedInApp else {
            let msg = "Blacksmith.app is missing wine-setup/bs_setup_wine.py."
            wineSetupStatus = msg
            showToast(msg, canUndo: false)
            return
        }
        let scriptPath = wineStatus.setupScriptPath
        let runtimeBin = resolvedRuntimeBinPath()
        let adDir = appDataDir

        wineSetupBusy = true
        wineSetupProgress.begin(label: "Downloading LLVM-MinGW toolchain…", fullBuild: false)
        wineSetupLog = "Downloading official mstorsjo/llvm-mingw (macOS universal) into Blacksmith Cache…\n"
        wineSetupStatus = "Downloading & extracting official mstorsjo/llvm-mingw…"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = ["-B", scriptPath, "--app-data-dir", adDir, "--runtime-bin", runtimeBin, "--install-llvm-mingw-only"]

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        wineSetupProcess = proc

        pipe.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let data = fh.availableData
            if data.isEmpty { return }
            if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.terminating else { return }
                    self.appendWineSetupLog(text)
                }
            }
        }

        proc.terminationHandler = { [weak self] finished in
            pipe.fileHandleForReading.readabilityHandler = nil
            let rem = pipe.fileHandleForReading.readDataToEndOfFile()
            let tail = String(data: rem, encoding: .utf8) ?? ""
            let code = finished.terminationStatus
            let reason = finished.terminationReason
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.wineSetupProcess = nil
                self.wineSetupBusy = false
                if self.terminating { return }
                if !tail.isEmpty { self.appendWineSetupLog(tail) }
                self.reloadWineStatus()
                if code == 0 && reason == .exit {
                    let okMsg = "Installed official mstorsjo/llvm-mingw toolchain."
                    self.wineSetupProgress.finish(succeeded: true, label: "LLVM-MinGW installed!")
                    self.wineSetupStatus = okMsg
                    self.showToast(okMsg, canUndo: false)
                } else {
                    let failMsg = "LLVM-MinGW install stopped (exit \(code)). Review log below."
                    self.wineSetupProgress.finish(succeeded: false, label: "LLVM-MinGW install stopped")
                    self.wineSetupStatus = failMsg
                    self.showToast(failMsg, canUndo: false)
                }
            }
        }

        do {
            try proc.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            wineSetupProcess = nil
            wineSetupBusy = false
            let msg = redactHome("Failed to launch LLVM-MinGW installer: \(error.localizedDescription)")
            wineSetupProgress.finish(succeeded: false, label: "Failed to launch LLVM-MinGW installer")
            wineSetupStatus = msg
            appendWineSetupLog("[ERROR] \(msg)\n")
            showToast(msg, canUndo: false)
        }
    }

    // MARK: - On-Demand Official NotProton Download & Steam Unlock

    private func appendNotProtonLog(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        notprotonSetup.log += redactHome(chunk)
        if notprotonSetup.log.count > 32000 {
            let trimStart = notprotonSetup.log.index(notprotonSetup.log.endIndex, offsetBy: -24000)
            notprotonSetup.log = "… (earlier output trimmed)\n" + String(notprotonSetup.log[trimStart...])
        }
    }

    func openSteamDownloadPage() {
        if let url = URL(string: "https://store.steampowered.com/about/") {
            NSWorkspace.shared.open(url)
            showToast("Opened Steam download page in your browser", canUndo: false)
        }
    }

    func openSteamApp() {
        let steamPath = "\(appsDir)/Steam.app"
        if steamPath.withCString({ bs_os_path_exists($0) != 0 }) {
            NSWorkspace.shared.open(URL(fileURLWithPath: steamPath))
            showToast("Launched Steam.app — sign in once, then quit Steam before configuring Blacksmith", canUndo: false)
        } else {
            openSteamDownloadPage()
        }
    }

    func openNotProtonApp() {
        let npPath = "\(appsDir)/NotProton.app"
        if npPath.withCString({ bs_os_path_exists($0) != 0 }) {
            NSWorkspace.shared.open(URL(fileURLWithPath: npPath))
            notprotonSetup.status = "Opened NotProton.app — click Install inside NotProton to unlock Steam Compatibility Mode, then click Re-check."
            showToast("Opened NotProton.app", canUndo: false)
        } else {
            showToast("NotProton.app not found in \(appsDir) — click Download Latest NotProton first", canUndo: false)
        }
    }

    func checkLatestNotProtonVersion() {
        if notprotonSetup.checkingLatest || notprotonSetup.busy || terminating { return }
        refreshInstallerStatus()
        guard installerState.notprotonSetupReady else {
            notprotonSetup.status = "Blacksmith.app is missing notproton-setup/bs_setup_notproton.py."
            return
        }
        let scriptPath = installerState.notprotonSetupScript
        notprotonSetup.checkingLatest = true
        notprotonSetup.status = "Checking latest official NotProton release…"

        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            proc.arguments = [scriptPath, "--check-latest"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            var outText = ""
            var ok = false
            do {
                try proc.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                outText = String(data: data, encoding: .utf8) ?? ""
                ok = (proc.terminationStatus == 0)
            } catch {
                outText = error.localizedDescription
            }

            var ver = ""
            for line in outText.split(separator: "\n") {
                if line.hasPrefix("VERSION=") {
                    ver = String(line.dropFirst("VERSION=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating else { return }
                self.notprotonSetup.checkingLatest = false
                if ok && !ver.isEmpty {
                    self.notprotonSetup.latestVersion = ver
                    let cur = self.installerState.notprotonVersion
                    if !cur.isEmpty && cur == ver {
                        self.notprotonSetup.status = "NotProton v\(ver) is up to date."
                    } else if !cur.isEmpty {
                        self.notprotonSetup.status = "NotProton v\(ver) available (installed: v\(cur))."
                    } else {
                        self.notprotonSetup.status = "Latest official NotProton release: v\(ver)."
                    }
                } else {
                    self.notprotonSetup.status = "Could not check latest NotProton release."
                }
            }
        }
    }

    func startNotProtonDownload(openAfter: Bool = true) {
        if notprotonSetup.busy || terminating { return }
        refreshInstallerStatus()
        guard requireStepOrder(canInstallNotProtonStep, message: "Complete Step 1 (Engine), Step 2 (Wine), and Step 3 (Steam) before setting up NotProton.") else { return }
        guard installerState.notprotonSetupReady else {
            let msg = "Blacksmith.app is missing notproton-setup/bs_setup_notproton.py."
            notprotonSetup.status = msg
            showToast(msg, canUndo: false)
            return
        }
        let scriptPath = installerState.notprotonSetupScript
        let adDir = appDataDir
        let targetApps = appsDir

        notprotonSetup.busy = true
        notprotonSetup.log = "Downloading latest official NotProton from github.com/NotProtonNot/NotProton…\n"
        notprotonSetup.status = "Fetching latest official NotProton release…"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        var args = [scriptPath, "--app-data-dir", adDir, "--applications-dir", targetApps]
        if openAfter {
            args.append("--open-app")
        }
        proc.arguments = args

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        notprotonSetupProcess = proc

        pipe.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let data = fh.availableData
            if data.isEmpty { return }
            if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.terminating else { return }
                    self.appendNotProtonLog(text)
                }
            }
        }

        proc.terminationHandler = { [weak self] finished in
            pipe.fileHandleForReading.readabilityHandler = nil
            let rem = pipe.fileHandleForReading.readDataToEndOfFile()
            let tail = String(data: rem, encoding: .utf8) ?? ""
            let code = finished.terminationStatus
            let reason = finished.terminationReason
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.notprotonSetupProcess = nil
                self.notprotonSetup.busy = false
                if self.terminating { return }
                if !tail.isEmpty { self.appendNotProtonLog(tail) }
                self.refreshInstallerStatus()
                if code == 0 && reason == .exit {
                    let vStr = self.installerState.notprotonVersion.isEmpty ? "" : " v\(self.installerState.notprotonVersion)"
                    if !self.installerState.notprotonVersion.isEmpty {
                        self.notprotonSetup.latestVersion = self.installerState.notprotonVersion
                    }
                    let okMsg = openAfter
                        ? "Installed NotProton\(vStr) and opened NotProton.app — click Install inside NotProton to unlock Steam Compatibility Mode."
                        : "Installed NotProton\(vStr) into \(self.displayPath("\(targetApps)/NotProton.app"))."
                    self.notprotonSetup.status = self.redactHome(okMsg)
                    self.showToast("Installed NotProton\(vStr)", canUndo: false)
                } else {
                    let failMsg = "NotProton download stopped (exit \(code)). Review log below."
                    self.notprotonSetup.status = failMsg
                    self.showToast(failMsg, canUndo: false)
                }
            }
        }

        do {
            try proc.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            notprotonSetupProcess = nil
            notprotonSetup.busy = false
            let msg = redactHome("Failed to launch bs_setup_notproton.py: \(error.localizedDescription)")
            notprotonSetup.status = msg
            appendNotProtonLog("[ERROR] \(msg)\n")
            showToast(msg, canUndo: false)
        }
    }

    func cancelNotProtonSetupIfRunning() {
        if let proc = notprotonSetupProcess, proc.isRunning {
            proc.terminate()
            notprotonSetup.status = "Cancelling NotProton download…"
        }
    }

    func importWineAppFromPath(_ path: String) {
        if wineSetupBusy || terminating { return }
        guard requireEngineFirst("import BlacksmithWINE.app") else { return }
        let adDir = appDataDir
        let saPath = selfAppPath
        wineSetupBusy = true
        wineSetupStatus = "Importing BlacksmithWINE.app & applying Blacksmith Bridge overlay…"
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var msg = ""
            var ok = false
            if let errBuf = appAllocZeroed(CChar.self, count: 256) {
                defer { bs_mem_host_free(nil, errBuf) }
                let rc = adDir.withCString { adPtr in
                    saPath.withCString { saPtr in
                        path.withCString { srcPtr in
                            bs_app_layers_import_wine_app(adPtr, saPtr, srcPtr, errBuf, 256)
                        }
                    }
                }
                if rc == BS_APP_OK.rawValue {
                    ok = true
                    msg = "Imported BlacksmithWINE.app, synced Blacksmith Bridge + MIT FEX, and registered shelf_wine1123."
                } else {
                    let detail = (errBuf[0] != 0) ? String(cString: errBuf) : "Import failed"
                    msg = "Wine import failed: \(detail)"
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.wineSetupBusy = false
                if self.terminating { return }
                self.wineSetupStatus = self.redactHome(msg)
                self.reloadWineStatus()
                self.reloadShelves()
                self.refreshInstallerStatus()
                self.showToast(msg, canUndo: false)
                if ok { self.appendWineSetupLog("[OK] \(msg)\n") }
            }
        }
    }

    func promptImportWineAppPanel() {
        guard requireEngineFirst("import BlacksmithWINE.app") else { return }
        let panel = NSOpenPanel()
        panel.title = "Import Existing BlacksmithWINE.app Runner"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            importWineAppFromPath(url.path)
        }
    }

    func reapplyWineBridge() {
        if wineSetupBusy || terminating { return }
        guard requireEngineFirst("sync the Wine bridge") else { return }
        let adDir = appDataDir
        let saPath = selfAppPath
        wineSetupBusy = true
        wineSetupStatus = "Syncing Blacksmith runtime bridge, MIT FEX, and shelf_wine1123…"
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var msg = ""
            if let errBuf = appAllocZeroed(CChar.self, count: 256) {
                defer { bs_mem_host_free(nil, errBuf) }
                let rc = adDir.withCString { adPtr in
                    saPath.withCString { saPtr in
                        bs_app_layers_apply_wine_bridge(adPtr, saPtr, errBuf, 256)
                    }
                }
                if rc == BS_APP_OK.rawValue {
                    msg = "Synced Blacksmith Bridge overlay + MIT FEX and updated shelf_wine1123."
                } else {
                    let detail = (errBuf[0] != 0) ? String(cString: errBuf) : "Bridge sync failed"
                    msg = "Bridge sync failed: \(detail)"
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.wineSetupBusy = false
                if self.terminating { return }
                self.wineSetupStatus = self.redactHome(msg)
                self.reloadWineStatus()
                self.reloadShelves()
                self.refreshInstallerStatus()
                self.showToast(msg, canUndo: false)
            }
        }
    }

    // MARK: - Dynamic Nibbler & Profiler HUD Hotkeys (`hotkeys.conf` via blacksmith.bsmith)

    private func buildHotkeyTableFromRows() -> bs_window_hotkey_table_t {
        var tbl = bs_window_hotkey_table_t()
        bs_shopkeep_hotkeys_defaults(&tbl)
        withUnsafeMutableBytes(of: &tbl.bindings) { raw in
            let ptr = raw.bindMemory(to: bs_window_hotkey_bind_t.self)
            for row in hotkeys {
                let idx = Int(row.hotkeyId) - 1
                if idx >= 0 && idx < ptr.count {
                    ptr[idx] = bs_window_hotkey_bind_t(
                        keycode: row.keycode,
                        modifiers: row.modifiers
                    )
                }
            }
        }
        return tbl
    }

    private func applyHotkeyTableToState(_ tbl: bs_window_hotkey_table_t) {
        var rows: [BSHotkeyRow] = []
        let dispBuf = appAllocZeroed(CChar.self, count: 64)
        defer { if let b = dispBuf { bs_mem_host_free(nil, b) } }

        withUnsafeBytes(of: tbl.bindings) { raw in
            let ptr = raw.bindMemory(to: bs_window_hotkey_bind_t.self)
            for idx in 0..<Int(BS_WINDOW_HOTKEY_COUNT) {
                let hid = UInt32(idx + 1)
                var bind = (idx < ptr.count)
                    ? ptr[idx]
                    : bs_window_hotkey_bind_t(keycode: UInt16(BS_WINDOW_KEYCODE_UNBOUND), modifiers: 0)
                var disp = "Unbound"
                if let b = dispBuf {
                    _ = bs_shopkeep_hotkeys_format_display(&bind, b, 64)
                    disp = String(cString: b)
                }
                let kStr = bs_shopkeep_hotkeys_action_key(hid).map { String(cString: $0) } ?? "hotkey_\(hid)"
                let lStr = bs_shopkeep_hotkeys_action_label(hid).map { String(cString: $0) } ?? kStr
                rows.append(BSHotkeyRow(
                    hotkeyId: hid,
                    keyName: kStr,
                    label: lStr,
                    display: disp,
                    keycode: bind.keycode,
                    modifiers: bind.modifiers
                ))
            }
        }
        hotkeys = rows
    }

    internal func formatHotkeyDisplay(_ bind: bs_window_hotkey_bind_t) -> String {
        var b = bind
        guard let buf = appAllocZeroed(CChar.self, count: 64) else { return "Unbound" }
        defer { bs_mem_host_free(nil, buf) }
        _ = bs_shopkeep_hotkeys_format_display(&b, buf, 64)
        return String(cString: buf)
    }

    func reloadPatronHotkeys() {
        var overrides: [String: bs_window_hotkey_bind_t] = [:]
        if let ovrPtr = appAllocZeroed(bs_window_patron_hotkey_table_t.self) {
            defer { bs_mem_host_free(nil, ovrPtr) }
            let rc = hotkeysConfPath.withCString { bs_shopkeep_hotkeys_load_patron_file($0, ovrPtr) }
            if rc == BS_HOTKEYS_OK,
               let eOff = MemoryLayout<bs_window_patron_hotkey_table_t>.offset(of: \.entries) {
                let stOff = MemoryLayout<bs_patron_hotkey_entry_t>.offset(of: \.patron_stem) ?? 0
                let acOff = MemoryLayout<bs_patron_hotkey_entry_t>.offset(of: \.action_id) ?? 0
                let bdOff = MemoryLayout<bs_patron_hotkey_entry_t>.offset(of: \.bind) ?? 0
                let stride = MemoryLayout<bs_patron_hotkey_entry_t>.stride
                let rawBase = UnsafeRawPointer(ovrPtr).advanced(by: eOff)
                let cnt = Int(min(ovrPtr.pointee.count, UInt32(BS_PATRON_HOTKEY_TABLE_MAX)))
                for i in 0..<cnt {
                    let ep = rawBase.advanced(by: i * stride)
                    let st = appReadBoundedCString(ep, offset: stOff, maxLen: Int(BS_PATRON_HOTKEY_STEM_MAX))
                    let ac = appReadBoundedCString(ep, offset: acOff, maxLen: Int(BS_PATRON_HOTKEY_ACTION_MAX))
                    overrides["\(st).\(ac)"] = ep.load(fromByteOffset: bdOff, as: bs_window_hotkey_bind_t.self)
                }
            }
        }
        guard let specPtr = appAllocZeroed(bs_patron_hotkey_spec_t.self) else { patronHotkeyGroups = []; return }
        defer { bs_mem_host_free(nil, specPtr) }
        guard let itemsOff = MemoryLayout<bs_patron_hotkey_spec_t>.offset(of: \.items) else { patronHotkeyGroups = []; return }
        let acOff = MemoryLayout<bs_patron_hotkey_decl_t>.offset(of: \.action_id) ?? 0
        let lbOff = MemoryLayout<bs_patron_hotkey_decl_t>.offset(of: \.label) ?? 0
        let dfOff = MemoryLayout<bs_patron_hotkey_decl_t>.offset(of: \.default_bind) ?? 0
        let stride = MemoryLayout<bs_patron_hotkey_decl_t>.stride
        var groups: [BSPatronHotkeyGroup] = []
        for p in patrons where !p.fullPath.isEmpty {
            let rc = p.fullPath.withCString { bs_shopkeep_patron_inspect_hotkeys($0, specPtr) }
            if rc != BS_PATRON_MANIFEST_OK || specPtr.pointee.count == 0 { continue }
            let cnt = Int(min(specPtr.pointee.count, UInt32(BS_PATRON_HOTKEY_MAX_PER)))
            let rawItems = UnsafeRawPointer(specPtr).advanced(by: itemsOff)
            let stemLow = p.stem.lowercased()
            var rows: [BSPatronHotkeyRow] = []
            for i in 0..<cnt {
                let dp = rawItems.advanced(by: i * stride)
                let act = appReadBoundedCString(dp, offset: acOff, maxLen: Int(BS_PATRON_HOTKEY_ACTION_MAX))
                let lbl = appReadBoundedCString(dp, offset: lbOff, maxLen: Int(BS_PATRON_HOTKEY_LABEL_MAX))
                let defB = dp.load(fromByteOffset: dfOff, as: bs_window_hotkey_bind_t.self)
                let curB = overrides["\(stemLow).\(act)"] ?? defB
                rows.append(BSPatronHotkeyRow(
                    patronStem: stemLow, actionId: act, label: lbl, display: formatHotkeyDisplay(curB),
                    keycode: curB.keycode, modifiers: curB.modifiers,
                    defaultKeycode: defB.keycode, defaultModifiers: defB.modifiers
                ))
            }
            if !rows.isEmpty {
                groups.append(BSPatronHotkeyGroup(
                    patronStem: stemLow, patronTitle: p.displayName, patronVersion: p.version,
                    enabled: p.enabled, rows: rows
                ))
            }
        }
        patronHotkeyGroups = groups
    }

    func reloadHotkeys() {
        var tbl = bs_window_hotkey_table_t()
        bs_shopkeep_hotkeys_defaults(&tbl)
        let rc = hotkeysConfPath.withCString { bs_shopkeep_hotkeys_load_file($0, &tbl) }
        if rc != BS_HOTKEYS_OK && rc != BS_HOTKEYS_ERR_NOENT {
            bs_shopkeep_hotkeys_defaults(&tbl)
        }
        applyHotkeyTableToState(tbl)
        reloadPatronHotkeys()
    }

    func hotkeyDisplay(for hotkeyId: UInt32) -> String {
        if let row = hotkeys.first(where: { $0.hotkeyId == hotkeyId }) {
            return row.display
        }
        return "Unbound"
    }

    func cancelHotkeyRecording() {
        if let mon = hotkeyEventMonitor {
            NSEvent.removeMonitor(mon)
            hotkeyEventMonitor = nil
        }
        recordingHotkeyId = nil
        recordingPatronHotkeyId = nil
    }

    private func installHotkeyMonitor(_ onCapture: @escaping @MainActor (UInt16, UInt16) -> Void) {
        hotkeyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            guard let self else { return ev }
            let kc = ev.keyCode
            let flags = ev.modifierFlags.intersection([.command, .control, .option, .shift])
            if kc == 53 && flags.isEmpty {
                Task { @MainActor in self.cancelHotkeyRecording() }
                return nil
            }
            if kc >= 54 && kc <= 63 { return nil }
            var mods: UInt16 = 0
            if flags.contains(.command) { mods |= UInt16(BS_WINDOW_MOD_CMD.rawValue) }
            if flags.contains(.control) { mods |= UInt16(BS_WINDOW_MOD_CTRL.rawValue) }
            if flags.contains(.option) { mods |= UInt16(BS_WINDOW_MOD_OPT.rawValue) }
            if flags.contains(.shift) { mods |= UInt16(BS_WINDOW_MOD_SHIFT.rawValue) }
            Task { @MainActor in onCapture(kc, mods) }
            return nil
        }
    }

    func startRecordingHotkey(_ hotkeyId: UInt32) {
        cancelHotkeyRecording()
        hotkeyError = ""
        recordingHotkeyId = hotkeyId
        installHotkeyMonitor { [weak self] kc, mods in
            self?.commitHotkeyBinding(hotkeyId: hotkeyId, keycode: kc, modifiers: mods)
        }
    }

    func startRecordingPatronHotkey(patronStem: String, actionId: String) {
        cancelHotkeyRecording()
        hotkeyError = ""
        recordingPatronHotkeyId = "\(patronStem).\(actionId)"
        installHotkeyMonitor { [weak self] kc, mods in
            self?.commitPatronHotkeyBinding(patronStem: patronStem, actionId: actionId, keycode: kc, modifiers: mods)
        }
    }

    private func writeCStringField(_ base: UnsafeMutableRawPointer, offset: Int, maxLen: Int, _ str: String) {
        let bytes = Array(str.utf8.prefix(max(0, maxLen - 1)))
        if !bytes.isEmpty {
            bytes.withUnsafeBytes { raw in
                if let src = raw.baseAddress {
                    _ = bs_mem_copy(nil, base.advanced(by: offset), UInt64(maxLen), src, UInt64(bytes.count))
                }
            }
        }
        base.storeBytes(of: UInt8(0), toByteOffset: offset + bytes.count, as: UInt8.self)
    }

    private func fillPatronHotkeyTable(_ outPtr: UnsafeMutablePointer<bs_window_patron_hotkey_table_t>,
                                       from groups: [BSPatronHotkeyGroup]) {
        bs_shopkeep_hotkeys_patron_table_init(outPtr)
        guard let entriesOff = MemoryLayout<bs_window_patron_hotkey_table_t>.offset(of: \.entries) else { return }
        let stride = MemoryLayout<bs_patron_hotkey_entry_t>.stride
        let stemOff = MemoryLayout<bs_patron_hotkey_entry_t>.offset(of: \.patron_stem) ?? 0
        let actOff = MemoryLayout<bs_patron_hotkey_entry_t>.offset(of: \.action_id) ?? 0
        let bindOff = MemoryLayout<bs_patron_hotkey_entry_t>.offset(of: \.bind) ?? 0
        let baseRaw = UnsafeMutableRawPointer(outPtr).advanced(by: entriesOff)
        var count: UInt32 = 0
        for g in groups {
            for r in g.rows {
                if count >= UInt32(BS_PATRON_HOTKEY_TABLE_MAX) { break }
                let ep = baseRaw.advanced(by: Int(count) * stride)
                writeCStringField(ep, offset: stemOff, maxLen: Int(BS_PATRON_HOTKEY_STEM_MAX), r.patronStem.lowercased())
                writeCStringField(ep, offset: actOff, maxLen: Int(BS_PATRON_HOTKEY_ACTION_MAX), r.actionId.lowercased())
                ep.storeBytes(of: bs_window_hotkey_bind_t(keycode: r.keycode, modifiers: r.modifiers),
                              toByteOffset: bindOff, as: bs_window_hotkey_bind_t.self)
                count += 1
            }
        }
        outPtr.pointee.count = count
    }

    private func saveAllHotkeys(core: bs_window_hotkey_table_t, groups: [BSPatronHotkeyGroup], toast: String) {
        var copy = core
        guard let patPtr = appAllocZeroed(bs_window_patron_hotkey_table_t.self) else { return }
        defer { bs_mem_host_free(nil, patPtr) }
        fillPatronHotkeyTable(patPtr, from: groups)
        let rc = hotkeysConfPath.withCString { bs_shopkeep_hotkeys_save_all_file($0, &copy, patPtr) }
        if rc == BS_HOTKEYS_OK {
            hotkeyError = ""
            applyHotkeyTableToState(copy)
            patronHotkeyGroups = groups
            showToast(toast, canUndo: false)
        } else if rc == BS_HOTKEYS_ERR_CONFLICT {
            hotkeyError = "Conflict: that shortcut is already assigned to another HUD or Patron action."
            showToast("Shortcut conflict — pick a unique key combo", canUndo: false)
        } else {
            hotkeyError = "Failed to save \(displayPath(hotkeysConfPath)) (code \(rc))."
            showToast("Failed to save hotkeys.conf", canUndo: false)
        }
    }

    private func saveHotkeyTable(_ tbl: bs_window_hotkey_table_t, toast: String) {
        saveAllHotkeys(core: tbl, groups: patronHotkeyGroups, toast: toast)
    }

    func commitHotkeyBinding(hotkeyId: UInt32, keycode: UInt16, modifiers: UInt16) {
        cancelHotkeyRecording()
        var tbl = buildHotkeyTableFromRows()
        withUnsafeMutableBytes(of: &tbl.bindings) { raw in
            let ptr = raw.bindMemory(to: bs_window_hotkey_bind_t.self)
            let idx = Int(hotkeyId) - 1
            if idx >= 0 && idx < ptr.count {
                ptr[idx] = bs_window_hotkey_bind_t(keycode: keycode, modifiers: modifiers)
            }
        }
        let label = hotkeys.first(where: { $0.hotkeyId == hotkeyId })?.label ?? "Hotkey"
        saveHotkeyTable(tbl, toast: "Updated \(label) shortcut (applies live mid-game)")
    }

    func unbindHotkey(_ hotkeyId: UInt32) {
        cancelHotkeyRecording()
        var tbl = buildHotkeyTableFromRows()
        withUnsafeMutableBytes(of: &tbl.bindings) { raw in
            let ptr = raw.bindMemory(to: bs_window_hotkey_bind_t.self)
            let idx = Int(hotkeyId) - 1
            if idx >= 0 && idx < ptr.count {
                ptr[idx] = bs_window_hotkey_bind_t(
                    keycode: UInt16(BS_WINDOW_KEYCODE_UNBOUND),
                    modifiers: 0
                )
            }
        }
        let label = hotkeys.first(where: { $0.hotkeyId == hotkeyId })?.label ?? "Hotkey"
        saveHotkeyTable(tbl, toast: "Unbound \(label)")
    }

    private func updatePatronHotkeyBinding(patronStem: String, actionId: String,
                                           keycode: UInt16, modifiers: UInt16, toastPrefix: String) {
        cancelHotkeyRecording()
        var label = actionId
        let bind = bs_window_hotkey_bind_t(keycode: keycode, modifiers: modifiers)
        let disp = formatHotkeyDisplay(bind)
        let updated = patronHotkeyGroups.map { g -> BSPatronHotkeyGroup in
            if g.patronStem != patronStem { return g }
            return BSPatronHotkeyGroup(
                patronStem: g.patronStem, patronTitle: g.patronTitle,
                patronVersion: g.patronVersion, enabled: g.enabled,
                rows: g.rows.map { r in
                    if r.actionId != actionId { return r }
                    label = r.label
                    return BSPatronHotkeyRow(
                        patronStem: r.patronStem, actionId: r.actionId, label: r.label,
                        display: disp, keycode: keycode, modifiers: modifiers,
                        defaultKeycode: r.defaultKeycode, defaultModifiers: r.defaultModifiers
                    )
                }
            )
        }
        saveAllHotkeys(core: buildHotkeyTableFromRows(), groups: updated, toast: "\(toastPrefix) \(label)")
    }

    func commitPatronHotkeyBinding(patronStem: String, actionId: String, keycode: UInt16, modifiers: UInt16) {
        updatePatronHotkeyBinding(patronStem: patronStem, actionId: actionId,
                                  keycode: keycode, modifiers: modifiers, toastPrefix: "Updated")
    }

    func unbindPatronHotkey(patronStem: String, actionId: String) {
        updatePatronHotkeyBinding(patronStem: patronStem, actionId: actionId,
                                  keycode: UInt16(BS_WINDOW_KEYCODE_UNBOUND), modifiers: 0, toastPrefix: "Unbound")
    }

    func resetHotkeysToDefaults() {
        cancelHotkeyRecording()
        var tbl = bs_window_hotkey_table_t()
        bs_shopkeep_hotkeys_defaults(&tbl)
        let resetGroups = patronHotkeyGroups.map { g in
            BSPatronHotkeyGroup(
                patronStem: g.patronStem, patronTitle: g.patronTitle, patronVersion: g.patronVersion,
                enabled: g.enabled,
                rows: g.rows.map { r in
                    let defB = bs_window_hotkey_bind_t(keycode: r.defaultKeycode, modifiers: r.defaultModifiers)
                    return BSPatronHotkeyRow(
                        patronStem: r.patronStem, actionId: r.actionId, label: r.label,
                        display: formatHotkeyDisplay(defB),
                        keycode: defB.keycode, modifiers: defB.modifiers,
                        defaultKeycode: r.defaultKeycode, defaultModifiers: r.defaultModifiers
                    )
                }
            )
        }
        saveAllHotkeys(core: tbl, groups: resetGroups, toast: "Reset HUD & Patron hotkeys to defaults")
    }

    // MARK: - Finder Double-Click (.patron / .nibble)

    func openExternalFile(_ path: String) {
        let lower = path.lowercased()
        if lower.hasSuffix(".patron") {
            importPatronFromPath(path)
            activeTab = .boot
        } else if lower.hasSuffix(".nibble") {
            activeTab = .logs
            logsSubView = .nibbler
            openStandaloneNibbleAsync(path)
        } else if lower.hasSuffix(".bsmith") {
            installCastFromPath(path)
            activeTab = .shelves
        }
    }
}
