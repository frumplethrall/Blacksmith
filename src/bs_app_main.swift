/*
 * BlacksmithApp/src/bs_app_main.swift
 * Layer-2 native macOS AppKit window + NSMenu bar + SwiftUI Enterprise shell
 * and headless CLI driver for Blacksmith.app.
 *
 * Tell, Don't Ask: all Steam VDF edits, staging, static `.patron` inspection,
 * capability-graph validation, headless `bs_host` pre-flight probes, `.nibble`
 * archive extraction, and cache purges live strictly in pure-C23 modules linked
 * dynamically against `@rpath/blacksmith.bsmith`.
 *
 * ZERO mutable globals, ZERO raw libc memory primitives, ZERO direct POSIX/FileManager.
 */
import AppKit
import BsAppC
import Combine
import Dispatch
import Foundation
import SwiftUI

private enum AppConst {
    static var steamBundleId: String { "com.valvesoftware.steam" }
}

private enum CliMode {
    case gui
    case status
    case install
    case uninstall
    case patronsList
    case warnMissingCap
    case testBuildWindow
}

private struct CliOpts {
    var mode: CliMode = .gui
    var homeDir: String? = nil
    var appsDir: String? = nil
    var selfApp: String? = nil
    var appDataDir: String? = nil
    var patronsDir: String? = nil
    var castsDir: String? = nil
    var patronsConf: String? = nil
    var reportPath: String? = nil
    var stageMs: UInt32 = 0
    var headless: Bool = false
    var noHuds: Bool = false
    var warnGame: String? = nil
    var warnApi: String? = nil
    var warnMissing: String? = nil
    var warnDisabled: String? = nil
    var openPatronsTab: Bool = false
    var assumeSteamClosed: Bool = false
}

private func cStr(_ ptr: UnsafePointer<CChar>?) -> String {
    guard let ptr else { return "" }
    return String(cString: ptr)
}

private func writeStderr(_ msg: String) {
    msg.withCString { _ = bs_os_file_puts(nil, $0) }
    bs_os_file_flush(nil)
}

private func envString(_ key: String) -> String? {
    key.withCString { cs in
        guard let val = bs_os_getenv(cs), val[0] != 0 else { return nil }
        return String(cString: val)
    }
}

internal func appIsSteamRunning(_ cbCtx: UnsafeMutableRawPointer?) -> Int32 {
    _ = cbCtx
    return autoreleasepool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: AppConst.steamBundleId)
        return apps.isEmpty ? 0 : 1
    }
}

private func appSteamClosedStub(_ cbCtx: UnsafeMutableRawPointer?) -> Int32 {
    _ = cbCtx
    return 0
}

private func parseCliOpts(_ args: [String]) -> CliOpts {
    var out = CliOpts()
    var i = 1
    while i < args.count {
        let arg = args[i]
        switch arg {
        case "--status": out.mode = .status
        case "--install": out.mode = .install
        case "--uninstall": out.mode = .uninstall
        case "--patrons": out.openPatronsTab = true
        case "--patrons-list": out.mode = .patronsList
        case "--warn-missing-cap": out.mode = .warnMissingCap
        case "--test-build-window": out.mode = .testBuildWindow
        case "--headless": out.headless = true
        case "--no-huds": out.noHuds = true
        case "--casts-dir":
            if i + 1 < args.count { i += 1; out.castsDir = args[i] }
        case "--report":
            if i + 1 < args.count { i += 1; out.reportPath = args[i] }
        case "--stage-ms":
            if i + 1 < args.count { i += 1; out.stageMs = UInt32(args[i]) ?? 0 }
        case "--game":
            if i + 1 < args.count { i += 1; out.warnGame = args[i] }
        case "--api":
            if i + 1 < args.count { i += 1; out.warnApi = args[i] }
        case "--missing":
            if i + 1 < args.count { i += 1; out.warnMissing = args[i] }
        case "--disabled":
            if i + 1 < args.count { i += 1; out.warnDisabled = args[i] }
        case "--patrons-dir":
            if i + 1 < args.count { i += 1; out.patronsDir = args[i] }
        case "--patrons-conf":
            if i + 1 < args.count { i += 1; out.patronsConf = args[i] }
        case "--home":
            if i + 1 < args.count { i += 1; out.homeDir = args[i] }
        case "--apps":
            if i + 1 < args.count { i += 1; out.appsDir = args[i] }
        case "--app":
            if i + 1 < args.count { i += 1; out.selfApp = args[i] }
        case "--app-data-dir":
            if i + 1 < args.count { i += 1; out.appDataDir = args[i] }
        case "--assume-steam-closed":
            out.assumeSteamClosed = true
        default:
            break
        }
        i += 1
    }
    return out
}

private func readSteamDefaultName(_ st: UnsafePointer<bs_app_status_t>) -> String {
    guard let off = MemoryLayout<bs_app_status_t>.offset(of: \.steam_default_name) else { return "" }
    return appReadBoundedCString(UnsafeRawPointer(st), offset: off, maxLen: 128)
}

private func readPatronsDirPath(_ st: UnsafePointer<bs_app_status_t>) -> String {
    guard let off = MemoryLayout<bs_app_status_t>.offset(of: \.patrons_dir_path) else { return "" }
    return appReadBoundedCString(UnsafeRawPointer(st), offset: off, maxLen: 512)
}

private func readAppDataDirPath(_ st: UnsafePointer<bs_app_status_t>) -> String {
    guard let off = MemoryLayout<bs_app_status_t>.offset(of: \.app_data_dir) else { return "" }
    return appReadBoundedCString(UnsafeRawPointer(st), offset: off, maxLen: 512)
}

private func resolveInitialConfig(_ opts: CliOpts, home: String) -> bs_config_paths_t {
    var cfg = bs_config_paths_t()
    let ovr: String? = opts.appDataDir ?? opts.homeDir.map { "\($0)/Library/Application Support/Blacksmith" }
    if let o = ovr, !o.isEmpty { _ = o.withCString { bs_app_config_resolve($0, &cfg) } }
    else { _ = bs_app_config_resolve(nil, &cfg) }
    if BSAppModel.readConfigDir(cfg, BS_CONFIG_DIR_BLACKSMITH).isEmpty && !home.isEmpty {
        let fb = "\(home)/Library/Application Support/Blacksmith"
        _ = fb.withCString { bs_app_config_resolve($0, &cfg) }
    }
    return cfg
}

private func runPatronsListCli(_ mgr: OpaquePointer) -> Int32 {
    var confPath = ""
    if let buf = appAllocZeroed(CChar.self, count: 512) {
        defer { bs_mem_host_free(nil, buf) }
        if bs_app_patrons_conf_path(mgr, buf, 512) == BS_APP_OK.rawValue {
            confPath = String(cString: buf)
        }
    }
    let count = bs_app_patrons_count(mgr)
    print("patrons_conf=\(confPath)")
    print("patrons_count=\(count)")
    if let raw = appAllocZeroed(bs_app_patron_item_t.self) {
        defer { bs_mem_host_free(nil, raw) }
        let stemOff = MemoryLayout<bs_app_patron_item_t>.offset(of: \.stem) ?? 0
        let fileOff = MemoryLayout<bs_app_patron_item_t>.offset(of: \.filename) ?? 0
        let nameOff = MemoryLayout<bs_app_patron_item_t>.offset(of: \.display_name) ?? 0
        let verOff  = MemoryLayout<bs_app_patron_item_t>.offset(of: \.version) ?? 0
        for idx in 0..<count {
            guard bs_app_patrons_get(mgr, idx, raw) == BS_APP_OK.rawValue else { continue }
            let base = UnsafeRawPointer(raw)
            let stem = appReadBoundedCString(base, offset: stemOff, maxLen: 32)
            let file = appReadBoundedCString(base, offset: fileOff, maxLen: 64)
            let name = appReadBoundedCString(base, offset: nameOff, maxLen: 96)
            let ver  = appReadBoundedCString(base, offset: verOff, maxLen: 32)
            let state = (raw.pointee.enabled != 0) ? "ON " : "OFF"
            print("#\(raw.pointee.rank + 1)\t[\(state)]\t\(stem)\tv\(ver)\t\(name)\t(\(file))")
        }
    }
    return 0
}

private func launchPatronsTabDetached(selfApp: String, patronsDir: String) {
    guard let argv = appAllocZeroed(UnsafePointer<CChar>?.self, count: 9) else { return }
    defer { bs_mem_host_free(nil, argv) }
    "/usr/bin/open".withCString { p0 in
        "-n".withCString { p1 in
            "-a".withCString { p2 in
                selfApp.withCString { p3 in
                    "--args".withCString { p4 in
                        "--patrons".withCString { p5 in
                            "--patrons-dir".withCString { p6 in
                                patronsDir.withCString { p7 in
                                    argv[0] = p0; argv[1] = p1; argv[2] = p2; argv[3] = p3
                                    argv[4] = p4; argv[5] = p5; argv[6] = p6; argv[7] = p7
                                    argv[8] = nil
                                    _ = bs_os_run_quiet(argv)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private func runWarnMissingCapAlert(_ opts: CliOpts, selfApp: String, patronsDir: String, homeDir: String) -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.activate()

    let game = (opts.warnGame.flatMap { $0.isEmpty ? nil : $0 }) ?? "This game"
    let api = (opts.warnApi.flatMap { $0.isEmpty ? nil : $0 }) ?? "a required graphics API"
    let missing = opts.warnMissing ?? ""
    let disabled = opts.warnDisabled ?? ""

    var body = "\(game) requires \(api) support, which is not currently active in Blacksmith."
    if !missing.isEmpty {
        body += "\n\nMissing capability(ies) (no matching Patron installed):\n• \(missing)"
    }
    if !disabled.isEmpty {
        body += "\n\nDisabled in patrons.conf (re-enable in Patron Load Order):\n• \(disabled)"
    }
    body += "\n\nPatrons folder:\n\(bsDisplayPath(patronsDir, homeDir: homeDir))"

    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Missing Blacksmith Patron for \(api)"
    alert.informativeText = body
    alert.addButton(withTitle: "Open Patrons")
    alert.addButton(withTitle: "Try Anyway")
    alert.addButton(withTitle: "Cancel")

    let resp = alert.runModal()
    if resp == .alertFirstButtonReturn {
        launchPatronsTabDetached(selfApp: selfApp, patronsDir: patronsDir)
        return 10
    }
    if resp == .alertSecondButtonReturn { return 11 }
    return 12
}

private func runTestBuildWindowCli(_ opts: CliOpts, initCfg: bs_config_paths_t, patronsDir: String, patronsConf: String) -> Int32 {
    var cfgCopy = initCfg
    bs_app_config_apply_env(&cfgCopy)
    let cfgDir = BSAppModel.readConfigDir(initCfg, BS_CONFIG_DIR_CONFIG)
    var devFlags = bs_app_dev_flags_t()
    if "\(cfgDir)/dev_flags.conf".withCString({ bs_app_dev_load_flags($0, &devFlags) }) == BS_APP_OK.rawValue {
        bs_app_dev_apply_live_env(&devFlags)
    }
    let castsDir = (opts.castsDir.flatMap { $0.isEmpty ? nil : $0 }) ?? BSAppModel.readConfigDir(initCfg, BS_CONFIG_DIR_CASTS)
    let repPath = opts.reportPath ?? ""
    let rc: Int32 = patronsDir.withCString { pPtr in
        castsDir.withCString { cPtr in
            patronsConf.withCString { cfPtr in
                repPath.withCString { rPtr in
                    var sc = bs_selftest_showcase_cfg_t()
                    sc.size = UInt32(MemoryLayout<bs_selftest_showcase_cfg_t>.size)
                    sc.width = opts.headless ? 256 : 1280
                    sc.height = opts.headless ? 256 : 720
                    sc.windowed = opts.headless ? 0 : 1
                    sc.frames_per_stage = 3
                    sc.stage_ms = opts.stageMs > 0 ? opts.stageMs : 2600
                    sc.show_huds = opts.noHuds ? 0 : 1
                    sc.patrons_dir = patronsDir.isEmpty ? nil : pPtr
                    sc.casts_dir = castsDir.isEmpty ? nil : cPtr
                    sc.patrons_conf_path = patronsConf.isEmpty ? nil : cfPtr
                    return bs_app_selftest_run_to_file(&sc, repPath.isEmpty ? nil : rPtr)
                }
            }
        }
    }
    return (rc == BS_APP_OK.rawValue) ? 0 : 1
}

private func runCli(_ opts: CliOpts, _ inst: OpaquePointer) -> Int32 {
    if opts.mode == .status {
        guard let st = appAllocZeroed(bs_app_status_t.self) else { return 1 }
        defer { bs_mem_host_free(nil, st) }
        guard bs_app_installer_probe(inst, st) == BS_APP_OK.rawValue else { return 1 }
        let defName = readSteamDefaultName(st)
        let patDir = readPatronsDirPath(st)
        let appData = readAppDataDirPath(st)
        var hvi = bs_version_info_t()
        bs_host_get_version(&hvi)
        let coreVer: String = withUnsafeBytes(of: hvi) { buf -> String in
            guard let base = buf.baseAddress,
                  let tOff = MemoryLayout<bs_version_info_t>.offset(of: \.text) else {
                return BS_VER_STRING
            }
            let s = appReadBoundedCString(base, offset: tOff, maxLen: 32)
            return s.isEmpty ? BS_VER_STRING : s
        }
        let npVer: String = MemoryLayout<bs_app_status_t>.offset(of: \.notproton_version)
            .map { appReadBoundedCString(UnsafeRawPointer(st), offset: $0, maxLen: 32) } ?? ""
        print(
            "app_version=\(BS_APP_VER_STRING)\n" +
            "core_version=\(coreVer)\n" +
            "app_in_applications=\(st.pointee.app_in_applications)\n" +
            "running_from_applications=\(st.pointee.running_from_applications)\n" +
            "bundled_runtime=\(st.pointee.bundled_runtime_ready)\n" +
            "bundled_wine=\(st.pointee.bundled_wine_ready)\n" +
            "wine_runner_ready=\(st.pointee.wine_runner_ready)\n" +
            "steam_app=\(st.pointee.steam_app_found)\n" +
            "notproton_app=\(st.pointee.notproton_app_found)\n" +
            "notproton_steam_hooked=\(st.pointee.notproton_steam_hooked)\n" +
            "notproton_bridge=\(st.pointee.notproton_bridge_ready)\n" +
            "notproton_version=\(npVer)\n" +
            "steam_config=\(st.pointee.steam_config_found)\n" +
            "steam_running=\(st.pointee.steam_running)\n" +
            "compat_registered=\(st.pointee.compat_tool_registered)\n" +
            "compat_points_to_app=\(st.pointee.compat_points_to_app)\n" +
            "runner_registered=\(st.pointee.runner_registered)\n" +
            "steam_default_is_blacksmith=\(st.pointee.steam_default_is_blacksmith)\n" +
            "steam_default=\(defName)\n" +
            "patrons_dir_ready=\(st.pointee.patrons_dir_ready)\n" +
            "installed_patrons_count=\(st.pointee.installed_patrons_count)\n" +
            "overlay_patron_installed=\(st.pointee.overlay_patron_installed)\n" +
            "patrons_dir=\(patDir)\n" +
            "app_data_dir=\(appData)"
        )
        return 0
    }
    guard let errBuf = appAllocZeroed(CChar.self, count: 256) else { return 1 }
    defer { bs_mem_host_free(nil, errBuf) }
    let rc: Int32 = (opts.mode == .install)
        ? bs_app_installer_install(inst, errBuf, 256)
        : bs_app_installer_uninstall(inst, errBuf, 256)
    if rc != BS_APP_OK.rawValue {
        writeStderr("Blacksmith: \(cStr(bs_app_err_str(rc))) (\(cStr(errBuf)))\n")
        return 1
    }
    let verb = (opts.mode == .install) ? "install" : "uninstall"
    print("Blacksmith: \(verb) complete.")
    return 0
}

@MainActor
private final class BSAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model: BSAppModel
    private let opGroup: DispatchGroup
    private var win: NSWindow?
    private var observingWorkspace = false
    private var devSepMenuItem: NSMenuItem?
    private var devTabMenuItem: NSMenuItem?
    private var techCancellable: AnyCancellable?

    init(model: BSAppModel, opGroup: DispatchGroup) {
        self.model = model
        self.opGroup = opGroup
        super.init()
    }

    deinit {
        if observingWorkspace {
            NSWorkspace.shared.notificationCenter.removeObserver(self)
        }
    }

    func waitForPendingOperations() {
        opGroup.wait()
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // Blacksmith App Menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Blacksmith")
        appMenu.addItem(makeItem("About Blacksmith", action: #selector(onMenuAbout(_:)), key: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem("Toggle Developer", action: #selector(onMenuToggleTech(_:)), key: "t"))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit Blacksmith", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // File Menu
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(makeItem("Run Live Test Build…", action: #selector(onMenuTestBuild(_:)), key: "r"))
        fileMenu.addItem(makeItem("Run Headless Pre-Flight Check…", action: #selector(onMenuLaunchTest(_:)), key: ""))
        fileMenu.addItem(makeItem("Import .patron Bundle…", action: #selector(onMenuImportPatron(_:)), key: "i"))
        fileMenu.addItem(makeItem("Add Game Folder…", action: #selector(onMenuAddGame(_:)), key: "o"))
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // Edit Menu
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(makeItem("Undo", action: #selector(onMenuUndo(_:)), key: "z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // View Menu
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(makeItem("Show Developer", action: #selector(onMenuToggleTech(_:)), key: ""))
        viewMenu.addItem(makeItem("Toggle Patron Inspector", action: #selector(onMenuToggleInspector(_:)), key: ""))
        viewMenu.addItem(makeItem("Show Architecture Overview", action: #selector(onMenuShowGuide(_:)), key: ""))
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // Patrons Menu
        let patItem = NSMenuItem()
        let patMenu = NSMenu(title: "Patrons")
        patMenu.addItem(makeItem("Organize Boot Order", action: #selector(onMenuTabBoot(_:)), key: "2"))
        patMenu.addItem(makeItem("Fix Order Automatically", action: #selector(onMenuAutoFix(_:)), key: ""))
        patMenu.addItem(.separator())
        patMenu.addItem(makeItem("Patrons & Local Import…", action: #selector(onMenuTabCatalog(_:)), key: "3"))
        patItem.submenu = patMenu
        mainMenu.addItem(patItem)

        // Tools Menu
        let toolsItem = NSMenuItem()
        let toolsMenu = NSMenu(title: "Tools")
        toolsMenu.addItem(makeItem("Overview", action: #selector(onMenuTabOverview(_:)), key: "1"))
        toolsMenu.addItem(makeItem("Runtimes & Hooks", action: #selector(onMenuTabRuntimes(_:)), key: "4"))
        toolsMenu.addItem(makeItem("Manage Shelves", action: #selector(onMenuTabShelves(_:)), key: "5"))
        toolsMenu.addItem(makeItem("Game Store Connectors", action: #selector(onMenuTabStores(_:)), key: "6"))
        toolsMenu.addItem(makeItem("Nibbler Archives & Cache", action: #selector(onMenuTabLogs(_:)), key: "7"))
        toolsMenu.addItem(makeItem("Configuration", action: #selector(onMenuTabConfig(_:)), key: "8"))
        let devSep = NSMenuItem.separator()
        devSep.isHidden = !model.techDetails
        toolsMenu.addItem(devSep)
        let devItem = makeItem("Developer & SDK", action: #selector(onMenuTabDeveloper(_:)), key: "9")
        devItem.isHidden = !model.techDetails
        toolsMenu.addItem(devItem)
        devSepMenuItem = devSep
        devTabMenuItem = devItem
        toolsItem.submenu = toolsMenu
        mainMenu.addItem(toolsItem)

        // Help Menu
        let helpItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        helpMenu.addItem(makeItem("Show Architecture Overview", action: #selector(onMenuShowGuide(_:)), key: ""))
        helpMenu.addItem(makeItem("About Blacksmith", action: #selector(onMenuAbout(_:)), key: ""))
        helpItem.submenu = helpMenu
        mainMenu.addItem(helpItem)

        NSApplication.shared.mainMenu = mainMenu
    }

    private func makeItem(_ title: String, action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func buildWindow() {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 1160)
        let targetW = min(CGFloat(1240), max(CGFloat(940), visible.width - 40))
        let targetH = min(CGFloat(1110), max(CGFloat(620), visible.height - 48))
        let frame = NSRect(x: 0, y: 0, width: targetW, height: targetH)
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let window = NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.title = "Blacksmith \(BS_APP_VER_STRING) — Apple Silicon Metal 4 Runtime"
        window.minSize = NSSize(width: 940, height: 620)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = BSTheme.nsBgCanvas
        let hostingView = NSHostingView(rootView: BSWorkspaceRootView(model: model))
        hostingView.sizingOptions = []
        window.contentView = hostingView
        let originX = round(visible.midX - window.frame.width * 0.5)
        let originY = round(visible.midY - window.frame.height * 0.5)
        window.setFrameOrigin(NSPoint(x: originX, y: originY))
        win = window
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func onMenuAbout(_ sender: Any?) { _ = sender; model.activeModal = .about }
    @objc private func onMenuTestBuild(_ sender: Any?) { _ = sender; model.runTestBuild(windowed: true) }
    @objc private func onMenuLaunchTest(_ sender: Any?) { _ = sender; model.runPreflightTest() }
    @objc private func onMenuImportPatron(_ sender: Any?) { _ = sender; model.promptImportPatronPanel() }
    @objc private func onMenuAddGame(_ sender: Any?) { _ = sender; model.activeTab = .logs; model.promptAddGameFolder() }
    @objc private func onMenuUndo(_ sender: Any?) {
        _ = sender
        if let tv = win?.firstResponder as? NSTextView,
           let um = tv.undoManager, um.canUndo {
            um.undo()
            return
        }
        model.performUndo()
    }
    @objc private func onMenuToggleTech(_ sender: Any?) { _ = sender; model.setTechDetails(!model.techDetails) }
    @objc private func onMenuToggleInspector(_ sender: Any?) {
        _ = sender
        if model.activeTab != .boot {
            model.activeTab = .boot
            model.inspectorOpen = true
        } else {
            model.inspectorOpen.toggle()
        }
    }
    @objc private func onMenuShowGuide(_ sender: Any?) { _ = sender; model.showGuide = true; model.activeTab = .overview }
    @objc private func onMenuAutoFix(_ sender: Any?) { _ = sender; model.autoFixBootOrder() }
    @objc private func onMenuTabOverview(_ sender: Any?) { _ = sender; model.activeTab = .overview }
    @objc private func onMenuTabBoot(_ sender: Any?) { _ = sender; model.activeTab = .boot }
    @objc private func onMenuTabCatalog(_ sender: Any?) { _ = sender; model.activeTab = .catalog }
    @objc private func onMenuTabRuntimes(_ sender: Any?) { _ = sender; model.activeTab = .runtimes }
    @objc private func onMenuTabShelves(_ sender: Any?) { _ = sender; model.activeTab = .shelves }
    @objc private func onMenuTabStores(_ sender: Any?) { _ = sender; model.activeTab = .stores }
    @objc private func onMenuTabLogs(_ sender: Any?) { _ = sender; model.activeTab = .logs }
    @objc private func onMenuTabConfig(_ sender: Any?) { _ = sender; model.activeTab = .config }
    @objc private func onMenuTabDeveloper(_ sender: Any?) {
        _ = sender
        if !model.techDetails { model.setTechDetails(true) }
        model.activeTab = .developer
    }

    @objc private func onWorkspaceAppTerminated(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.bundleIdentifier == AppConst.steamBundleId {
            model.onSteamTerminated()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(onWorkspaceAppTerminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )
        observingWorkspace = true
        buildMainMenu()
        techCancellable = model.$techDetails.sink { [weak self] unlocked in
            self?.devSepMenuItem?.isHidden = !unlocked
            self?.devTabMenuItem?.isHidden = !unlocked
        }
        buildWindow()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        _ = application
        if let window = win {
            window.makeKeyAndOrderFront(nil)
        }
        NSApplication.shared.activate()
        for url in urls {
            model.openExternalFile(url.path)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        _ = notification
        if win != nil {
            model.refreshInstallerStatus()
            model.reloadPatronsFromDisk()
            model.reloadShelves()
            model.reloadCasts()
            model.reloadWineStatus()
            if model.activeTab == .logs {
                model.reloadGames()
            }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        _ = sender
        return !(model.installerBusy || model.wineSetupBusy || model.notprotonSetup.busy)
    }

    func windowWillClose(_ notification: Notification) {
        if let closed = notification.object as? NSWindow, closed === win {
            closed.delegate = nil
            win = nil
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        _ = sender
        return (model.installerBusy || model.wineSetupBusy || model.notprotonSetup.busy) ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        _ = notification
        model.stopAutoSetup(message: nil)
        model.cancelTestBuildIfRunning()
        model.markTerminating()
        techCancellable?.cancel()
        techCancellable = nil
        if observingWorkspace {
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            observingWorkspace = false
        }
        if let window = win {
            window.delegate = nil
            window.orderOut(nil)
            win = nil
        }
        waitForPendingOperations()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        _ = sender
        return true
    }
}

@main
struct BlacksmithAppMain {
    @MainActor
    static func main() {
        let exitCode: Int32 = autoreleasepool {
            let opts = parseCliOpts(CommandLine.arguments)
            let selfApp = opts.selfApp ?? Bundle.main.bundlePath
            let home = opts.homeDir ?? envString("HOME") ?? ""
            let apps = opts.appsDir ?? "/Applications"

            guard let deps = appAllocZeroed(bs_app_installer_deps_t.self) else {
                writeStderr("Blacksmith: failed to initialize installer context\n")
                return 1
            }
            defer { bs_mem_host_free(nil, deps) }

            let initCfg = resolveInitialConfig(opts, home: home)
            let appDataDir = BSAppModel.readConfigDir(initCfg, BS_CONFIG_DIR_BLACKSMITH)
            if opts.mode == .gui {
                appDataDir.withCString { _ = bs_app_layers_ensure_dirs($0) }
            }
            let patronsDir = (opts.patronsDir.flatMap { $0.isEmpty ? nil : $0 })
                ?? BSAppModel.readConfigDir(initCfg, BS_CONFIG_DIR_PATRONS)
            let cfgDir = BSAppModel.readConfigDir(initCfg, BS_CONFIG_DIR_CONFIG)
            let patronsConf = (opts.patronsConf.flatMap { $0.isEmpty ? nil : $0 })
                ?? (opts.homeDir == nil ? envString("BLACKSMITH_PATRONS_CONF") : nil)
                ?? "\(cfgDir)/patrons.conf"
            if opts.mode == .warnMissingCap {
                return runWarnMissingCapAlert(opts, selfApp: selfApp, patronsDir: patronsDir, homeDir: home)
            }
            if opts.mode == .testBuildWindow {
                return runTestBuildWindowCli(opts, initCfg: initCfg, patronsDir: patronsDir, patronsConf: patronsConf)
            }

            let patronsOpt: OpaquePointer? = patronsDir.withCString { dirPtr in
                patronsConf.withCString { confPtr in
                    bs_app_patrons_create(dirPtr, confPtr)
                }
            }
            guard let patronsMgr = patronsOpt else {
                writeStderr("Blacksmith: failed to initialize Patron load-order manager\n")
                return 1
            }

            if opts.mode == .patronsList {
                defer { bs_app_patrons_destroy(patronsMgr) }
                return runPatronsListCli(patronsMgr)
            }

            let instOpt: OpaquePointer? = home.withCString { homePtr in
                apps.withCString { appsPtr in
                    selfApp.withCString { selfPtr in
                        appDataDir.withCString { adPtr in
                            deps.pointee.home_dir = homePtr
                            deps.pointee.applications_dir = appsPtr
                            deps.pointee.self_app_path = selfPtr
                            deps.pointee.app_data_dir = adPtr
                            if opts.assumeSteamClosed {
                                deps.pointee.is_steam_running_fn = appSteamClosedStub
                            } else {
                                deps.pointee.is_steam_running_fn = appIsSteamRunning
                            }
                            return bs_app_installer_create(deps)
                        }
                    }
                }
            }
            guard let inst = instOpt else {
                bs_app_patrons_destroy(patronsMgr)
                writeStderr("Blacksmith: failed to initialize installer context\n")
                return 1
            }

            if opts.mode != .gui {
                defer { bs_app_installer_destroy(inst); bs_app_patrons_destroy(patronsMgr) }
                return runCli(opts, inst)
            }

            let opGroup = DispatchGroup()
            let model = BSAppModel(
                installer: inst,
                patronsMgr: patronsMgr,
                opGroup: opGroup,
                homeDir: home,
                appsDir: apps,
                selfAppPath: selfApp,
                appDataDir: appDataDir,
                patronsDir: patronsDir,
                startOnPatronsTab: opts.openPatronsTab
            )
            defer { model.destroyNativeHandles() }
            let app = NSApplication.shared
            app.setActivationPolicy(.regular)
            let del = BSAppDelegate(model: model, opGroup: opGroup)
            app.delegate = del
            app.activate()
            withExtendedLifetime(del) {
                app.run()
                del.waitForPendingOperations()
            }
            return 0
        }
        if exitCode != 0 {
            bs_os_exit(exitCode)
        }
    }
}
