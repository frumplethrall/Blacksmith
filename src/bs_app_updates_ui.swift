/*
 * BlacksmithApp/src/bs_app_updates_ui.swift
 * Masterlist & GitHub Release Update Model Extension + Enterprise SwiftUI Views:
 *   - Non-blocking first-launch & manual Refresh checks via pure-C23 `bs_app_updates_check`
 *   - Per-tab yellow `!` alert badges (`BSYellowAlertBadge`)
 *   - 1-click Install / Update for Core Runtime (App Support), Dev SDK, Patrons,
 *     Shelves, Casts, and App release DMG link
 *   - Custom GitHub repository validator checking `blacksmith-source.json`
 *
 * ZERO mutable globals, ZERO raw libc memory, ZERO unchecked Swift `[0]` subscripts.
 */
import AppKit
import BsAppC
import SwiftUI

internal struct BSStarterPatronSpec: Identifiable, Sendable {
    let id: String
    let label: String
}

internal struct BSUpdateItem: Identifiable, Hashable {
    let kindRaw: UInt32
    let id: String
    let name: String
    let category: String
    let repo: String
    let description: String
    let installedVer: String
    let remoteVer: String
    let minSdkVer: String
    let assetUrl: String
    let abiGen: UInt32
    let installed: Bool
    let updateAvailable: Bool
    let compatible: Bool
    let recommended: Bool

    var uniqueKey: String { "\(kindRaw):\(id)" }
    var kind: bs_app_update_kind_t { bs_app_update_kind_t(rawValue: kindRaw) }
}

internal extension BSAppModel {

    var totalUpdatesAvailable: Int {
        updateItems.filter(\.updateAvailable).count
    }

    var coreRuntimeUpdateItem: BSUpdateItem? {
        updateItems.first(where: { $0.kind == BS_APP_UPD_CORE })
    }

    var appUpdateItem: BSUpdateItem? {
        updateItems.first(where: { $0.kind == BS_APP_UPD_APP })
    }

    var sdkUpdateItem: BSUpdateItem? {
        updateItems.first(where: { $0.kind == BS_APP_UPD_SDK })
    }

    var masterlistPatrons: [BSUpdateItem] {
        updateItems.filter { $0.kind == BS_APP_UPD_PATRON }
    }

    var patronMasterlistUpdateCount: Int {
        masterlistPatrons.filter(\.updateAvailable).count
    }

    var hasPatronMasterlistUpdateAlert: Bool {
        patronMasterlistUpdateCount > 0 || (updateTabAlerts & UInt32(BS_APP_TAB_ALERT_PATRONS)) != 0
    }

    func openPatronMasterlistModal() {
        activeModal = .patronMasterlist
        if masterlistPatrons.isEmpty && !updatesChecking {
            checkUpdatesAsync(silent: true)
        }
    }

    func openShelvesMasterlistModal() {
        activeModal = .shelvesMasterlist
        if masterlistShelvesAndCasts.isEmpty && !updatesChecking {
            checkUpdatesAsync(silent: true)
        }
    }

    func openNextSetupStep() {
        if !coreEngineReady
            || !wineStatus.bridgeSynced
            || !steamReady
            || !installerState.notprotonSteamHooked
            || !installerState.steamDefaultIsBlacksmith
        {
            activeTab = .runtimes
        } else if !starterPatronsInstalled {
            activeTab = .catalog
        } else if !starterShelvesInstalled {
            activeTab = .shelves
        } else {
            activeTab = .runtimes
        }
    }

    var masterlistShelves: [BSUpdateItem] {
        updateItems.filter { $0.kind == BS_APP_UPD_SHELF }
    }

    var masterlistCasts: [BSUpdateItem] {
        updateItems.filter { $0.kind == BS_APP_UPD_CAST }
    }

    var masterlistShelvesAndCasts: [BSUpdateItem] {
        masterlistShelves + masterlistCasts
    }

    var shelvesMasterlistUpdateCount: Int {
        masterlistShelvesAndCasts.filter(\.updateAvailable).count
    }

    var hasShelvesMasterlistUpdateAlert: Bool {
        shelvesMasterlistUpdateCount > 0 || (updateTabAlerts & UInt32(BS_APP_TAB_ALERT_SHELVES)) != 0
    }

    var shelvesMasterlistPendingItems: [BSUpdateItem] {
        masterlistShelvesAndCasts.filter { $0.compatible && (!$0.installed || $0.updateAvailable) }
    }

    func updateInfoForPatron(_ stem: String) -> BSUpdateItem? {
        updateItems.first(where: { $0.kind == BS_APP_UPD_PATRON && $0.id == stem })
    }

    func tabHasAlert(_ tab: BSAppTab) -> Bool {
        switch tab {
        case .overview:
            return (updateTabAlerts & UInt32(BS_APP_TAB_ALERT_OVERVIEW)) != 0 || !gameplayPrereqsMet
        case .boot:
            return !conflicts.isEmpty
        case .catalog:
            return (updateTabAlerts & UInt32(BS_APP_TAB_ALERT_PATRONS)) != 0
                || !starterPatronsInstalled
        case .runtimes:
            return (updateTabAlerts & UInt32(BS_APP_TAB_ALERT_RUNTIMES)) != 0
                || !coreEngineReady
                || !wineStatus.bridgeSynced
                || !steamReady
                || !installerState.notprotonSteamHooked
                || !installerState.steamDefaultIsBlacksmith
        case .shelves:
            return hasShelvesMasterlistUpdateAlert || !starterShelvesInstalled
        case .stores:
            return (updateTabAlerts & UInt32(BS_APP_TAB_ALERT_STORES)) != 0
                || !steamReady
                || !installerState.notprotonSteamHooked
                || !installerState.steamDefaultIsBlacksmith
        case .logs:
            return false
        case .config:
            return false
        case .developer:
            return (updateTabAlerts & UInt32(BS_APP_TAB_ALERT_DEVELOPER)) != 0
        }
    }

    func resolvedRuntimeBinPath() -> String {
        if let buf = appAllocZeroed(CChar.self, count: 768) {
            defer { bs_mem_host_free(nil, buf) }
            let rc = appDataDir.withCString { adPtr in
                selfAppPath.withCString { appPtr in
                    bs_app_layers_resolve_runtime_dir(adPtr, appPtr, buf, 768)
                }
            }
            if rc == BS_APP_OK.rawValue {
                let root = String(cString: buf)
                if !root.isEmpty { return "\(root)/bin" }
            }
        }
        return "\(selfAppPath)/Contents/Resources/runtime/bin"
    }

    nonisolated private static func decodeUpdateItem(_ raw: UnsafeRawPointer) -> BSUpdateItem {
        let p = raw.assumingMemoryBound(to: bs_app_update_item_t.self).pointee
        let idOff   = MemoryLayout<bs_app_update_item_t>.offset(of: \.id) ?? 0
        let nameOff = MemoryLayout<bs_app_update_item_t>.offset(of: \.name) ?? 0
        let catOff  = MemoryLayout<bs_app_update_item_t>.offset(of: \.category) ?? 0
        let repoOff = MemoryLayout<bs_app_update_item_t>.offset(of: \.repo) ?? 0
        let descOff = MemoryLayout<bs_app_update_item_t>.offset(of: \.description) ?? 0
        let instOff = MemoryLayout<bs_app_update_item_t>.offset(of: \.installed_ver) ?? 0
        let remOff  = MemoryLayout<bs_app_update_item_t>.offset(of: \.remote_ver) ?? 0
        let sdkOff  = MemoryLayout<bs_app_update_item_t>.offset(of: \.min_sdk_ver) ?? 0
        let urlOff  = MemoryLayout<bs_app_update_item_t>.offset(of: \.asset_url) ?? 0
        return BSUpdateItem(
            kindRaw: p.kind.rawValue,
            id: appReadBoundedCString(raw, offset: idOff, maxLen: 64),
            name: appReadBoundedCString(raw, offset: nameOff, maxLen: 128),
            category: appReadBoundedCString(raw, offset: catOff, maxLen: 64),
            repo: appReadBoundedCString(raw, offset: repoOff, maxLen: 128),
            description: appReadBoundedCString(raw, offset: descOff, maxLen: 256),
            installedVer: appReadBoundedCString(raw, offset: instOff, maxLen: 32),
            remoteVer: appReadBoundedCString(raw, offset: remOff, maxLen: 32),
            minSdkVer: appReadBoundedCString(raw, offset: sdkOff, maxLen: 32),
            assetUrl: appReadBoundedCString(raw, offset: urlOff, maxLen: 512),
            abiGen: p.abi_gen,
            installed: p.installed != 0,
            updateAvailable: p.update_available != 0,
            compatible: p.compatible != 0,
            recommended: p.recommended != 0
        )
    }

    func checkUpdatesAsync(silent: Bool = false) {
        if updatesChecking { return }
        updatesChecking = true
        if !silent { updatesError = "" }
        let ad = appDataDir
        let sa = selfAppPath
        let av = appVersion
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var parsed: [BSUpdateItem] = []
            var alerts: UInt32 = 0
            var checkedAt = ""
            var errMsg = ""
            var ok = false

            if let rep = appAllocZeroed(bs_app_update_report_t.self) {
                defer { bs_mem_host_free(nil, rep) }
                let rc = ad.withCString { adPtr in
                    sa.withCString { saPtr in
                        av.withCString { avPtr in
                            bs_app_updates_check(adPtr, saPtr, avPtr, 0, rep)
                        }
                    }
                }
                let rawRep = UnsafeRawPointer(rep)
                let tsOff  = MemoryLayout<bs_app_update_report_t>.offset(of: \.checked_at) ?? 0
                let errOff = MemoryLayout<bs_app_update_report_t>.offset(of: \.error_msg) ?? 0
                let itOff  = MemoryLayout<bs_app_update_report_t>.offset(of: \.items) ?? 0
                checkedAt = appReadBoundedCString(rawRep, offset: tsOff, maxLen: 32)
                errMsg    = appReadBoundedCString(rawRep, offset: errOff, maxLen: 256)
                alerts    = rep.pointee.tab_alerts
                ok        = (rc == 0 && rep.pointee.checked_ok != 0)
                let cnt   = Int(min(rep.pointee.count, UInt32(BS_APP_UPDATES_MAX_ITEMS)))
                let stride = MemoryLayout<bs_app_update_item_t>.stride
                for i in 0..<cnt {
                    parsed.append(Self.decodeUpdateItem(rawRep.advanced(by: itOff + i * stride)))
                }
            } else {
                errMsg = "Out of memory allocating update report"
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating else { return }
                self.updatesChecking = false
                if !parsed.isEmpty {
                    self.updateItems = parsed
                }
                self.updateTabAlerts = alerts
                if !checkedAt.isEmpty { self.updatesCheckedAt = checkedAt }
                self.updatesError = self.redactHome(errMsg)
                if !silent {
                    let n = self.totalUpdatesAvailable
                    if ok {
                        self.showToast(
                            n > 0 ? "Found \(n) available update(s) from GitHub Releases" : "All installed Blacksmith components are up to date",
                            canUndo: false
                        )
                    } else if !errMsg.isEmpty {
                        self.showToast(errMsg, canUndo: false)
                    }
                }
            }
        }
    }

    func installUpdateItem(_ item: BSUpdateItem, repoOverride: String? = nil) {
        if item.kind == BS_APP_UPD_APP {
            let urlStr = item.assetUrl.isEmpty
                ? "https://github.com/\(item.repo)/releases/latest"
                : item.assetUrl
            if let url = URL(string: urlStr) { NSWorkspace.shared.open(url) }
            return
        }
        if !activeInstallKey.isEmpty { return }
        if item.kind == BS_APP_UPD_PATRON || item.kind == BS_APP_UPD_SHELF || item.kind == BS_APP_UPD_CAST {
            guard requireEngineFirst("install \(item.name)") else { return }
        }
        activeInstallKey = item.uniqueKey
        let ad = appDataDir
        let sa = selfAppPath
        let kind = item.kind
        let itemId = item.id
        let repoArg = repoOverride ?? ""
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var ok = false
            var msg = ""
            if let buf = appAllocZeroed(CChar.self, count: 512) {
                defer { bs_mem_host_free(nil, buf) }
                let rc: Int32 = ad.withCString { adPtr in
                    sa.withCString { saPtr in
                        itemId.withCString { idPtr in
                            if repoArg.isEmpty {
                                return bs_app_updates_install(adPtr, saPtr, kind, idPtr, nil, nil, buf, 512)
                            }
                            return repoArg.withCString { rPtr in
                                bs_app_updates_install(adPtr, saPtr, kind, idPtr, rPtr, nil, buf, 512)
                            }
                        }
                    }
                }
                ok = (rc == 0)
                msg = String(cString: buf)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating else { return }
                self.activeInstallKey = ""
                if ok {
                    self.refreshAllSync()
                    if kind == BS_APP_UPD_SDK {
                        self.probeSdkAsync()
                    }
                    self.showToast(msg.isEmpty ? "Installed \(item.name)" : msg, canUndo: false)
                    self.checkUpdatesAsync(silent: true)
                } else {
                    self.showToast(msg.isEmpty ? "Install failed for \(item.name)" : msg, canUndo: false)
                }
            }
        }
    }

    var starterPatronSpecs: [BSStarterPatronSpec] {
        [
            BSStarterPatronSpec(id: "vk", label: "Vulkan"),
            BSStarterPatronSpec(id: "dxvk", label: "DXVK"),
            BSStarterPatronSpec(id: "vkd3d", label: "DX12 (VKD3D)"),
            BSStarterPatronSpec(id: "display", label: "Display"),
            BSStarterPatronSpec(id: "gdi", label: "GDI"),
            BSStarterPatronSpec(id: "overlay", label: "Overlay"),
        ]
    }

    func isStarterPatronInstalled(_ id: String) -> Bool {
        let target = id.lowercased()
        return patrons.contains { $0.stem.lowercased() == target }
    }

    var starterPatronsMissing: [BSStarterPatronSpec] {
        starterPatronSpecs.filter { !isStarterPatronInstalled($0.id) }
    }

    var starterPatronsInstalledCount: Int {
        starterPatronSpecs.count - starterPatronsMissing.count
    }

    var starterPatronsInstalled: Bool {
        starterPatronsMissing.isEmpty
    }

    func installRecommendedFirstPatrons() {
        if !activeInstallKey.isEmpty { return }
        guard requireEngineFirst("install Starter Patrons") else { return }
        let missing = starterPatronsMissing
        if missing.isEmpty {
            let msg = "All \(starterPatronSpecs.count) recommended first Patrons are already installed."
            starterPatronsStatus = msg
            showToast(msg, canUndo: false)
            return
        }
        activeInstallKey = "starter-patrons"
        starterPatronsStatus = "Installing \(missing.count) recommended first Patron(s)…"
        let ad = appDataDir
        let sa = selfAppPath
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var installed: [String] = []
            var failed: [String] = []
            for (idx, spec) in missing.enumerated() {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.terminating else { return }
                    self.starterPatronsStatus = "Installing \(spec.label) (\(idx + 1)/\(missing.count))…"
                }
                var ok = false
                var msg = ""
                if let buf = appAllocZeroed(CChar.self, count: 512) {
                    defer { bs_mem_host_free(nil, buf) }
                    let rc: Int32 = ad.withCString { adPtr in
                        sa.withCString { saPtr in
                            spec.id.withCString { idPtr in
                                bs_app_updates_install(adPtr, saPtr, BS_APP_UPD_PATRON, idPtr, nil, nil, buf, 512)
                            }
                        }
                    }
                    ok = (rc == 0)
                    msg = String(cString: buf)
                }
                if ok {
                    installed.append(spec.label)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, !self.terminating else { return }
                        self.refreshAllSync()
                    }
                } else {
                    failed.append(msg.isEmpty ? spec.label : "\(spec.label) (\(msg))")
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating else { return }
                self.activeInstallKey = ""
                self.refreshAllSync()
                if !self.conflicts.isEmpty { self.autoFixBootOrder() }
                let summary: String
                if failed.isEmpty {
                    summary = "Installed \(installed.count) recommended first Patron(s): \(installed.joined(separator: ", "))"
                } else if installed.isEmpty {
                    summary = "Starter Patrons install failed: \(failed.joined(separator: "; "))"
                } else {
                    summary = "Installed \(installed.joined(separator: ", ")); failed: \(failed.joined(separator: "; "))"
                }
                let safe = self.redactHome(summary)
                self.starterPatronsStatus = safe
                self.showToast(safe, canUndo: false)
                self.checkUpdatesAsync(silent: true)
            }
        }
    }

    func installAllShelvesAndCasts() {
        if !activeInstallKey.isEmpty { return }
        guard requireEngineFirst("install Shelves & Casts") else { return }
        let pending = shelvesMasterlistPendingItems
        if pending.isEmpty {
            showToast("All official Shelves & Casts are already up to date.", canUndo: false)
            return
        }
        activeInstallKey = "all-shelves-casts"
        showToast("Installing \(pending.count) official Shelf/Cast package(s)…", canUndo: false)
        let ad = appDataDir
        let sa = selfAppPath
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var installed: [String] = []
            var failed: [String] = []
            for item in pending {
                var ok = false
                var msg = ""
                if let buf = appAllocZeroed(CChar.self, count: 512) {
                    defer { bs_mem_host_free(nil, buf) }
                    let rc: Int32 = ad.withCString { adPtr in
                        sa.withCString { saPtr in
                            item.id.withCString { idPtr in
                                bs_app_updates_install(adPtr, saPtr, item.kind, idPtr, nil, nil, buf, 512)
                            }
                        }
                    }
                    ok = (rc == 0)
                    msg = String(cString: buf)
                }
                if ok {
                    installed.append(item.name)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, !self.terminating else { return }
                        self.refreshAllSync()
                    }
                } else {
                    failed.append(msg.isEmpty ? item.name : "\(item.name) (\(msg))")
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating else { return }
                self.activeInstallKey = ""
                self.refreshAllSync()
                if !self.conflicts.isEmpty { self.autoFixBootOrder() }
                let summary: String
                if failed.isEmpty {
                    summary = "Installed \(installed.count) Shelf/Cast package(s): \(installed.joined(separator: ", "))"
                } else if installed.isEmpty {
                    summary = "Shelves & Casts install failed: \(failed.joined(separator: "; "))"
                } else {
                    summary = "Installed \(installed.joined(separator: ", ")); failed: \(failed.joined(separator: "; "))"
                }
                self.showToast(self.redactHome(summary), canUndo: false)
                self.checkUpdatesAsync(silent: true)
            }
        }
    }

    var starterShelfSpecs: [BSStarterPatronSpec] {
        [
            BSStarterPatronSpec(id: "shelf_mono", label: "Wine-Mono (.NET)"),
            BSStarterPatronSpec(id: "shelf_steam", label: "Steamworks Bridge"),
        ]
    }

    func isStarterShelfInstalled(_ id: String) -> Bool {
        let target = id.lowercased()
        return shelves.contains { $0.id.lowercased() == target }
    }

    var starterShelvesMissing: [BSStarterPatronSpec] {
        starterShelfSpecs.filter { !isStarterShelfInstalled($0.id) }
    }

    var starterShelvesInstalledCount: Int {
        starterShelfSpecs.count - starterShelvesMissing.count
    }

    var starterShelvesInstalled: Bool {
        starterShelvesMissing.isEmpty
    }

    func installRecommendedShelves() {
        if !activeInstallKey.isEmpty { return }
        guard requireEngineFirst("install Starter Shelves") else { return }
        let missing = starterShelvesMissing
        if missing.isEmpty {
            let msg = "All \(starterShelfSpecs.count) recommended starter Shelves are already installed."
            starterShelvesStatus = msg
            showToast(msg, canUndo: false)
            return
        }
        activeInstallKey = "starter-shelves"
        starterShelvesStatus = "Installing \(missing.count) recommended Shelf package(s)…"
        let ad = appDataDir
        let sa = selfAppPath
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var installed: [String] = []
            var failed: [String] = []
            for (idx, spec) in missing.enumerated() {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.terminating else { return }
                    self.starterShelvesStatus = "Installing \(spec.label) (\(idx + 1)/\(missing.count))…"
                }
                var ok = false
                var msg = ""
                if let buf = appAllocZeroed(CChar.self, count: 512) {
                    defer { bs_mem_host_free(nil, buf) }
                    let rc: Int32 = ad.withCString { adPtr in
                        sa.withCString { saPtr in
                            spec.id.withCString { idPtr in
                                bs_app_updates_install(adPtr, saPtr, BS_APP_UPD_SHELF, idPtr, nil, nil, buf, 512)
                            }
                        }
                    }
                    ok = (rc == 0)
                    msg = String(cString: buf)
                }
                if ok {
                    installed.append(spec.label)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, !self.terminating else { return }
                        self.refreshAllSync()
                    }
                } else {
                    failed.append(msg.isEmpty ? spec.label : "\(spec.label) (\(msg))")
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating else { return }
                self.activeInstallKey = ""
                self.refreshAllSync()
                if !self.conflicts.isEmpty { self.autoFixBootOrder() }
                let summary = failed.isEmpty
                    ? "Installed \(installed.count) recommended Shelf package(s): \(installed.joined(separator: ", "))"
                    : (installed.isEmpty ? "Starter Shelves install failed: \(failed.joined(separator: "; "))" : "Installed \(installed.joined(separator: ", ")); failed: \(failed.joined(separator: "; "))")
                let safe = self.redactHome(summary)
                self.starterShelvesStatus = safe
                self.showToast(safe, canUndo: false)
                self.checkUpdatesAsync(silent: true)
            }
        }
    }

    func validateCustomRepo() {
        let trimmed = customRepoInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !customRepoBusy else { return }
        customRepoBusy = true
        customRepoStatus = "Checking blacksmith-source.json on GitHub…"
        customRepoPreview = nil
        let sa = selfAppPath
        DispatchQueue.global(qos: .userInitiated).async(group: opGroup) { [weak self] in
            var found: BSUpdateItem? = nil
            var errMsg = ""
            if let raw = appAllocZeroed(bs_app_update_item_t.self),
               let ebuf = appAllocZeroed(CChar.self, count: 512) {
                defer {
                    bs_mem_host_free(nil, raw)
                    bs_mem_host_free(nil, ebuf)
                }
                let rc = sa.withCString { saPtr in
                    trimmed.withCString { rPtr in
                        bs_app_updates_validate_repo(saPtr, rPtr, raw, ebuf, 512)
                    }
                }
                if rc == 0 {
                    found = Self.decodeUpdateItem(UnsafeRawPointer(raw))
                } else {
                    errMsg = String(cString: ebuf)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.terminating else { return }
                self.customRepoBusy = false
                if let item = found {
                    self.customRepoPreview = item
                    self.customRepoStatus = "Verified Blacksmith source: \(item.name) v\(item.remoteVer)"
                } else {
                    self.customRepoStatus = errMsg.isEmpty ? "Not a valid Blacksmith source repository" : self.redactHome(errMsg)
                }
            }
        }
    }
}

// MARK: - Reusable Yellow Alert Badge & Update Sections

internal struct BSYellowAlertBadge: View {
    var body: some View {
        Text("!")
            .font(.system(size: 10.5, weight: .black, design: .rounded))
            .foregroundStyle(Color.black)
            .frame(width: 15, height: 15)
            .background(BSTheme.statusWarn)
            .clipShape(Circle())
            .help("Update available or setup action required")
    }
}

internal struct BSMasterlistButton: View {
    let title: String
    let hasAlert: Bool
    let helpText: String
    var kind: BSButtonKind = .secondary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                if hasAlert { BSYellowAlertBadge() }
            }
        }
        .buttonStyle(BSButtonStyle(kind: kind))
        .overlay(
            RoundedRectangle(cornerRadius: BSTheme.radiusMd)
                .stroke({ if hasAlert, case .secondary = kind { return BSTheme.statusWarn }; return Color.clear }(), lineWidth: 1)
        )
        .help(helpText)
    }
}

internal struct BSAppUpdateBanner: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        let appUpd = model.appUpdateItem
        let coreUpd = model.coreRuntimeUpdateItem
        let showApp = (appUpd?.updateAvailable == true)
        let showCore = (coreUpd != nil && (coreUpd?.updateAvailable == true || coreUpd?.installed == false))

        if showApp || showCore {
            VStack(alignment: .leading, spacing: 10) {
                if showApp, let app = appUpd {
                    HStack(spacing: 12) {
                        BSYellowAlertBadge()
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Blacksmith App Update Available (v\(app.installedVer) → v\(app.remoteVer))")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(BSTheme.textPrimary)
                            Text(model.techDetails
                                 ? "Download the latest thin macOS arm64 DMG from GitHub Releases."
                                 : "A newer version of the Blacksmith desktop app is ready to download.")
                                .font(.system(size: 12))
                                .foregroundStyle(BSTheme.textSecondary)
                        }
                        Spacer()
                        Button("Download v\(app.remoteVer) →") {
                            model.installUpdateItem(app)
                        }
                        .buttonStyle(BSButtonStyle(kind: .primary))
                    }
                }
                if showCore, let core = coreUpd {
                    let busy = (model.activeInstallKey == core.uniqueKey)
                    HStack(spacing: 12) {
                        BSYellowAlertBadge()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.techDetails
                                 ? (core.installed
                                    ? "Blacksmith Forge Core Runtime Update Available (v\(core.installedVer) → v\(core.remoteVer))"
                                    : "Blacksmith Forge Core Runtime Not Yet Installed in App Support")
                                 : (core.installed
                                    ? "Blacksmith Engine Update Ready (v\(core.installedVer) → v\(core.remoteVer))"
                                    : "Install the Blacksmith Engine to Get Started"))
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(BSTheme.textPrimary)
                            Text(model.techDetails
                                 ? "Installs directly into \(model.displayPath(model.forgeDir)) and automatically syncs your Wine bridge."
                                 : "Downloads the Metal 4 game engine and keeps your Windows runner synced automatically.")
                                .font(.system(size: 12))
                                .foregroundStyle(BSTheme.textSecondary)
                        }
                        Spacer()
                        Button(busy ? "Installing…" : (core.installed ? "Update Core v\(core.remoteVer)" : "Install Core v\(core.remoteVer)")) {
                            model.installUpdateItem(core)
                        }
                        .buttonStyle(BSButtonStyle(kind: .primary))
                        .disabled(!model.activeInstallKey.isEmpty)
                    }
                }
            }
            .padding(14)
            .background(BSTheme.bgPanel)
            .overlay(alignment: .leading) {
                Rectangle().fill(BSTheme.statusWarn).frame(width: 3)
            }
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.statusWarn.opacity(0.6), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }
    }
}

internal struct BSCoreRuntimeUpdateCard: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        let core = model.coreRuntimeUpdateItem
        let busy = (core != nil && model.activeInstallKey == core?.uniqueKey)
        let installed = (core?.installed == true) || model.installerState.bundledRuntimeReady
        let updAvail = (core?.updateAvailable == true)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(installed ? "STEP 1 · ENGINE READY" : "STEP 1 · INSTALL THIS FIRST")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(installed ? BSTheme.statusOk : BSTheme.statusWarn)
                    HStack(spacing: 8) {
                        if updAvail || !installed { BSYellowAlertBadge() }
                        Text(model.techDetails ? "Blacksmith Forge Core Runtime (Metal 4 + Wine Ingress)" : "Blacksmith Engine (Metal 4 Core)")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(BSTheme.textPrimary)
                        if let c = core, !c.installedVer.isEmpty {
                            BSMonoPill(text: "v\(c.installedVer)")
                        }
                        BSStatusBadge(
                            text: updAvail ? "UPDATE v\(core?.remoteVer ?? "")" : (installed ? "INSTALLED" : "REQUIRED FIRST"),
                            tone: updAvail ? .warn : (installed ? .ok : .warn)
                        )
                    }
                    Text(model.techDetails
                         ? "Install first inside \(model.displayPath(model.forgeDir)) from frumplethrall/Blacksmith.forge. Required before Wine, Steam/NotProton, Patrons, or Shelves."
                         : "Install this first — the core Metal 4 engine must be in place before Wine, Steam, NotProton, Patrons, or Shelves so nothing gets overwritten.")
                        .font(.system(size: 12))
                        .foregroundStyle(BSTheme.textSecondary)
                }
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    Button(model.updatesChecking ? "Checking…" : "↻ Check Updates") {
                        model.checkUpdatesAsync(silent: false)
                    }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                    .disabled(model.updatesChecking)

                    if let c = core {
                        Button(busy ? "Installing…" : (updAvail ? "Update to v\(c.remoteVer)" : (c.installed ? "Reinstall v\(c.remoteVer)" : "Install Runtime v\(c.remoteVer)"))) {
                            model.installUpdateItem(c)
                        }
                        .buttonStyle(BSButtonStyle(kind: (updAvail || !c.installed) ? .primary : .secondary))
                        .disabled(!model.activeInstallKey.isEmpty)
                    }
                }
            }
            if !model.updatesCheckedAt.isEmpty {
                Text("Last checked: \(model.updatesCheckedAt)\(model.updatesError.isEmpty ? "" : " · \(model.updatesError)")")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(BSTheme.textMuted)
            }
        }
        .padding(14)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .leading) {
            Rectangle().fill((updAvail || !installed) ? BSTheme.statusWarn : BSTheme.statusOk).frame(width: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
    }
}

internal struct BSGuidedAutoSetupCard: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        if !model.gameplayPrereqsMet || model.autoSetup.running || !model.autoSetup.status.isEmpty {
            let st = model.autoSetup
            let doneCount = [
                model.coreEngineReady, model.wineStatus.bridgeSynced, model.steamReady,
                model.installerState.notprotonSteamHooked, model.installerState.steamDefaultIsBlacksmith,
                model.starterPatronsInstalled, model.starterShelvesInstalled
            ].filter { $0 }.count
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(st.running ? "AUTOMATIC SETUP RUNNING" : (model.gameplayPrereqsMet ? "FIRST-TIME SETUP COMPLETE" : "GUIDED FIRST-TIME SETUP"))
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(model.gameplayPrereqsMet ? BSTheme.statusOk : BSTheme.sky)
                            BSStatusBadge(text: "\(doneCount)/7 READY", tone: model.gameplayPrereqsMet ? .ok : (st.running ? .sky : .warn))
                        }
                        Text("Engine → Wine → Steam → NotProton → Compatibility Layer")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(BSTheme.textPrimary)
                    }
                    Spacer(minLength: 8)
                    if st.running {
                        Button("Stop Auto-Setup") { model.stopAutoSetup() }
                            .buttonStyle(BSButtonStyle(kind: .danger))
                    } else if !model.gameplayPrereqsMet {
                        Button("Do the Setup For Me") { model.startAutoSetup() }
                            .buttonStyle(BSButtonStyle(kind: .primary))
                    } else {
                        Button("Dismiss") { model.autoSetup.status = "" }
                            .buttonStyle(BSButtonStyle(kind: .secondary))
                    }
                }
                Text("Runs every step in order automatically — Engine first, then Wine 11.23 + FEX, Steam, NotProton, Steam Compatibility Layer, Starter Patrons (with DX12), and Starter Shelves — pausing only if macOS or NotProton needs a quick click.")
                    .font(.system(size: 12))
                    .foregroundStyle(BSTheme.textSecondary)
                HStack(spacing: 6) {
                    BSStatusBadge(text: model.coreEngineReady ? "✓ 1. ENGINE" : "1. ENGINE", tone: model.coreEngineReady ? .ok : (st.currentStep == 1 && st.running ? .sky : .warn))
                    BSStatusBadge(text: model.wineStatus.bridgeSynced ? "✓ 2. WINE" : "2. WINE", tone: model.wineStatus.bridgeSynced ? .ok : (st.currentStep == 2 && st.running ? .sky : .muted))
                    BSStatusBadge(text: model.steamReady ? "✓ 3. STEAM" : "3. STEAM", tone: model.steamReady ? .ok : (st.currentStep == 3 && st.running ? .sky : .muted))
                    BSStatusBadge(text: model.installerState.notprotonSteamHooked ? "✓ 4. NOTPROTON" : "4. NOTPROTON", tone: model.installerState.notprotonSteamHooked ? .ok : (st.currentStep == 4 && st.running ? .sky : .muted))
                    BSStatusBadge(text: model.installerState.steamDefaultIsBlacksmith ? "✓ 5. COMPAT LAYER" : "5. COMPAT LAYER", tone: model.installerState.steamDefaultIsBlacksmith ? .ok : (st.currentStep == 5 && st.running ? .sky : .muted))
                }
                HStack(spacing: 6) {
                    BSStatusBadge(text: "\(model.starterPatronsInstalled ? "✓" : "6.") PATRONS (\(model.starterPatronsInstalledCount)/\(model.starterPatronSpecs.count))", tone: model.starterPatronsInstalled ? .ok : (st.currentStep == 6 && st.running ? .sky : .muted))
                    BSStatusBadge(text: "\(model.starterShelvesInstalled ? "✓" : "7.") SHELVES (\(model.starterShelvesInstalledCount)/\(model.starterShelfSpecs.count))", tone: model.starterShelvesInstalled ? .ok : (st.currentStep == 7 && st.running ? .sky : .muted))
                }
                if !st.status.isEmpty {
                    Text(model.redactHome(st.status))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(st.waitingOnUser ? BSTheme.statusWarn : (model.gameplayPrereqsMet ? BSTheme.statusOk : BSTheme.ice))
                }
            }
            .padding(14)
            .background(BSTheme.bgRowSelected)
            .overlay(alignment: .leading) { Rectangle().fill(model.gameplayPrereqsMet ? BSTheme.statusOk : BSTheme.sky).frame(width: 4) }
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.sky.opacity(0.65), lineWidth: 1.2))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }
    }
}

internal struct BSEngineRequiredBanner: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        if !model.coreEngineReady {
            HStack(spacing: 12) {
                BSYellowAlertBadge()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Step 1 Required: Install Blacksmith Engine First")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(BSTheme.textPrimary)
                    Text("Layers are locked until the core Engine is installed in 04 Runtimes so nothing gets overwritten out of order.")
                        .font(.system(size: 12))
                        .foregroundStyle(BSTheme.textSecondary)
                }
                Spacer(minLength: 8)
                Button("Go to Step 1: Engine →") {
                    model.activeModal = .none
                    model.activeTab = .runtimes
                }
                .buttonStyle(BSButtonStyle(kind: .primary))
            }
            .padding(12)
            .background(BSTheme.bgPanel)
            .overlay(alignment: .leading) { Rectangle().fill(BSTheme.statusWarn).frame(width: 3) }
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.statusWarn.opacity(0.65), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }
    }
}

internal struct BSMasterlistPatronsSection: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            BSEngineRequiredBanner(model: model)
            if model.masterlistPatrons.isEmpty {
                Text(model.updatesChecking ? "Fetching Blacksmith Masterlist from GitHub…" : "Click 'Check Updates' to browse official Patrons from GitHub Releases.")
                    .font(.system(size: 12))
                    .foregroundStyle(BSTheme.textSecondary)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(model.masterlistPatrons, id: \.uniqueKey) { item in
                        let busy = (model.activeInstallKey == item.uniqueKey)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                if item.updateAvailable { BSYellowAlertBadge() }
                                Text(item.name)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(BSTheme.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                BSMonoPill(text: "v\(item.remoteVer)")
                            }
                            Text(item.description)
                                .font(.system(size: 11.5))
                                .foregroundStyle(BSTheme.textSecondary)
                                .lineLimit(2)
                            HStack(spacing: 6) {
                                BSMonoPill(text: item.category, fg: BSTheme.textMuted)
                                if item.recommended {
                                    BSStatusBadge(text: "RECOMMENDED", tone: .sky)
                                }
                                if item.installed && !item.updateAvailable {
                                    BSStatusBadge(text: "UP TO DATE", tone: .ok)
                                } else if item.updateAvailable {
                                    BSStatusBadge(text: "v\(item.installedVer) → v\(item.remoteVer)", tone: .warn)
                                }
                                Spacer()
                                Button(busy ? "Installing…" : (item.updateAvailable ? "Update" : (item.installed ? "Reinstall" : "Install"))) {
                                    model.installUpdateItem(item)
                                }
                                .buttonStyle(BSButtonStyle(kind: (item.updateAvailable || !item.installed) ? .primary : .secondary))
                                .disabled(!model.canInstallLayers || !model.activeInstallKey.isEmpty || !item.compatible)
                            }
                        }
                        .padding(12)
                        .background(BSTheme.bgCanvas)
                        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(item.updateAvailable ? BSTheme.statusWarn : BSTheme.borderDefault, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                    }
                }
            }

            // Custom GitHub Repository Validator
            VStack(alignment: .leading, spacing: 8) {
                Text("INSTALL FROM CUSTOM GITHUB REPOSITORY (VERIFIED BY blacksmith-source.json)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(BSTheme.textMuted)
                HStack(spacing: 8) {
                    TextField("owner/repo or https://github.com/owner/repo", text: $model.customRepoInput)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(BSTheme.bgCanvas)
                        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                    Button(model.customRepoBusy ? "Validating…" : "Validate Repo") {
                        model.validateCustomRepo()
                    }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                    .disabled(model.customRepoBusy || model.customRepoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if !model.customRepoStatus.isEmpty {
                    Text(model.customRepoStatus)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(model.customRepoPreview != nil ? BSTheme.statusOk : BSTheme.statusWarn)
                }
                if let prev = model.customRepoPreview {
                    let busy = (model.activeInstallKey == prev.uniqueKey)
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(prev.name) · v\(prev.remoteVer) (\(prev.repo))")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(BSTheme.textPrimary)
                            Text(prev.description)
                                .font(.system(size: 11.5))
                                .foregroundStyle(BSTheme.textSecondary)
                        }
                        Spacer()
                        Button(busy ? "Installing…" : "Install Verified Source") {
                            model.installUpdateItem(prev, repoOverride: prev.repo)
                        }
                        .buttonStyle(BSButtonStyle(kind: .primary))
                        .disabled(!model.canInstallLayers || !model.activeInstallKey.isEmpty || !prev.compatible)
                    }
                    .padding(10)
                    .background(BSTheme.bgCanvas)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.statusOk.opacity(0.6), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusSm))
                }
            }
            .padding(.top, 6)
        }
    }
}

internal struct BSMasterlistShelvesAndCastsSection: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        let catalog = model.masterlistShelvesAndCasts
        VStack(alignment: .leading, spacing: 12) {
            BSEngineRequiredBanner(model: model)
            if catalog.isEmpty {
                Text(model.updatesChecking ? "Checking official Shelves & Casts…" : "Click 'Check Updates' to fetch official Shelves & Casts from GitHub Releases.")
                    .font(.system(size: 12))
                    .foregroundStyle(BSTheme.textSecondary)
            } else {
                ForEach(catalog, id: \.uniqueKey) { item in
                    let busy = (model.activeInstallKey == item.uniqueKey)
                    HStack(spacing: 12) {
                        if item.updateAvailable { BSYellowAlertBadge() }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(item.name)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(BSTheme.textPrimary)
                                BSMonoPill(text: item.kind == BS_APP_UPD_CAST ? "CAST" : item.category.uppercased(), fg: BSTheme.sky)
                                BSMonoPill(text: "v\(item.remoteVer)")
                                if item.installed && !item.updateAvailable {
                                    BSStatusBadge(text: "UP TO DATE", tone: .ok)
                                } else if item.updateAvailable {
                                    BSStatusBadge(text: "v\(item.installedVer) → v\(item.remoteVer)", tone: .warn)
                                }
                            }
                            Text(item.description)
                                .font(.system(size: 12))
                                .foregroundStyle(BSTheme.textSecondary)
                        }
                        Spacer()
                        Button(busy ? "Installing…" : (item.updateAvailable ? "Update" : (item.installed ? "Reinstall" : "Install"))) {
                            model.installUpdateItem(item)
                        }
                        .buttonStyle(BSButtonStyle(kind: (item.updateAvailable || !item.installed) ? .primary : .secondary))
                        .disabled(!model.canInstallLayers || !model.activeInstallKey.isEmpty || !item.compatible)
                    }
                    .padding(12)
                    .background(BSTheme.bgCanvas)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(item.updateAvailable ? BSTheme.statusWarn : BSTheme.borderDefault, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                }
            }
        }
    }
}

internal struct BSRecommendedFirstPatronsCard: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        let total = model.starterPatronSpecs.count
        let done = model.starterPatronsInstalledCount
        let busy = (model.activeInstallKey == "starter-patrons")
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("RECOMMENDED FIRST PATRONS")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(BSTheme.sky)
                    Text("Core Graphics, Windowing & Overlay Starter Pack")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(BSTheme.textPrimary)
                }
                Spacer()
                BSStatusBadge(
                    text: model.starterPatronsInstalled ? "READY (\(done)/\(total))" : "\(done)/\(total) INSTALLED",
                    tone: model.starterPatronsInstalled ? .ok : .warn
                )
            }
            Text(model.techDetails
                 ? "Install Vulkan, DXVK, VKD3D (DX12), Display, GDI, and Overlay in one click from GitHub Releases so games have graphics translation, native window presentation, and the in-game HUD ready out of the box."
                 : "Installs the six essential plugins—Vulkan, DXVK, DirectX 12, Display, GDI, and Overlay—in one click so DirectX 9–12 and Vulkan games get fast graphics, proper Mac windows, and the in-game HUD right away.")
                .font(.system(size: 12))
                .foregroundStyle(BSTheme.textSecondary)
            HStack(spacing: 6) {
                ForEach(model.starterPatronSpecs) { spec in
                    let installed = model.isStarterPatronInstalled(spec.id)
                    BSStatusBadge(
                        text: installed ? "✓ \(spec.label.uppercased())" : "○ \(spec.label.uppercased())",
                        tone: installed ? .ok : .warn
                    )
                }
            }
            if !model.starterPatronsStatus.isEmpty {
                Text(model.redactHome(model.starterPatronsStatus))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(BSTheme.ice)
            }
            HStack(spacing: 8) {
                Button(busy ? "Installing Recommended Patrons…" : "Install Recommended First Patrons") {
                    model.installRecommendedFirstPatrons()
                }
                .buttonStyle(BSButtonStyle(kind: model.starterPatronsInstalled ? .secondary : .primary))
                .disabled(!model.canInstallLayers || !model.activeInstallKey.isEmpty || model.starterPatronsInstalled)
            }
        }
        .padding(14)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .leading) {
            Rectangle().fill(model.starterPatronsInstalled ? BSTheme.statusOk : BSTheme.sky).frame(width: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
    }
}

internal struct BSRecommendedFirstShelvesCard: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        let total = model.starterShelfSpecs.count
        let done = model.starterShelvesInstalledCount
        let busy = (model.activeInstallKey == "starter-shelves")
        let needsStarter = !model.starterShelvesInstalled
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                if needsStarter { BSYellowAlertBadge() }
                VStack(alignment: .leading, spacing: 3) {
                    Text("RECOMMENDED FIRST SHELVES")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(needsStarter ? BSTheme.statusWarn : BSTheme.sky)
                    Text("Runtime & Storefront Starter Shelves")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(BSTheme.textPrimary)
                }
                Spacer()
                BSStatusBadge(
                    text: model.starterShelvesInstalled ? "READY (\(done)/\(total))" : "\(done)/\(total) INSTALLED",
                    tone: model.starterShelvesInstalled ? .ok : .warn
                )
            }
            Text(model.techDetails
                 ? "Install shelf_mono (Wine-Mono 11.3.0) and shelf_steam (Steamworks Bridge) from frumplethrall/Blacksmith.shelves into \(model.displayPath(model.shelvesDir))."
                 : "Add Wine-Mono (.NET) and the Steamworks Bridge in one click so Windows launchers, C# games, and Steam features work smoothly right out of the box.")
                .font(.system(size: 12))
                .foregroundStyle(BSTheme.textSecondary)
            HStack(spacing: 6) {
                ForEach(model.starterShelfSpecs) { spec in
                    let installed = model.isStarterShelfInstalled(spec.id)
                    BSStatusBadge(
                        text: installed ? "✓ \(spec.label.uppercased())" : "○ \(spec.label.uppercased())",
                        tone: installed ? .ok : .warn
                    )
                }
            }
            if !model.starterShelvesStatus.isEmpty {
                Text(model.redactHome(model.starterShelvesStatus))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(BSTheme.ice)
            }
            HStack(spacing: 8) {
                Button(busy ? "Installing Recommended Shelves…" : "Install Recommended Shelves") {
                    model.installRecommendedShelves()
                }
                .buttonStyle(BSButtonStyle(kind: model.starterShelvesInstalled ? .secondary : .primary))
                .disabled(!model.canInstallLayers || !model.activeInstallKey.isEmpty || model.starterShelvesInstalled)
                Button("Browse Masterlist…") { model.openShelvesMasterlistModal() }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
            }
        }
        .padding(14)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .leading) {
            Rectangle().fill(model.starterShelvesInstalled ? BSTheme.statusOk : BSTheme.statusWarn).frame(width: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(needsStarter ? BSTheme.statusWarn.opacity(0.6) : BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
    }
}
