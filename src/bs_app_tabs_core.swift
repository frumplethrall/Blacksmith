/*
 * BlacksmithApp/src/bs_app_tabs_core.swift
 * Enterprise Workspace Shell (Command Bar, 7-Tab Bar, Undo Toast) plus
 * Tab 01 (Overview & Live Installer) and Tab 02 (Patron Boot Order + Drag-and-Drop
 * + Live Capability Conflict Validation + Collapsible Selected Patron Inspector).
 */
import AppKit
import BsAppC
import SwiftUI
import UniformTypeIdentifiers

internal struct BSWorkspaceRootView: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                BSCommandBar(model: model)
                BSTabStrip(model: model)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        switch model.activeTab {
                        case .overview: BSOverviewTab(model: model)
                        case .boot: BSBootOrderTab(model: model)
                        case .catalog: BSPatronsCatalogTab(model: model)
                        case .runtimes: BSRuntimesTab(model: model)
                        case .shelves: BSShelvesTab(model: model)
                        case .stores: BSStoresTab(model: model)
                        case .logs: BSLogsAndCacheTab(model: model)
                        case .config: BSConfigTab(model: model)
                        case .developer: BSDeveloperTab(model: model)
                        }
                    }
                    .padding(20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(BSTheme.bgCanvas)
            }
            .background(BSTheme.bgCanvas)

            if model.toastVisible {
                HStack(spacing: 12) {
                    Text(model.toastText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(BSTheme.textPrimary)
                        .lineLimit(2)
                    if model.toastCanUndo {
                        Button("Undo (⌘Z)") { model.performUndo() }
                            .buttonStyle(BSButtonStyle(kind: .secondary))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(BSTheme.bgToast)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.sky, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                .shadow(color: .black.opacity(0.65), radius: 14, y: 6)
                .padding(22)
            }

            if model.activeModal != .none {
                BSModalOverlayHost(model: model)
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct BSCommandBar: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                BSAnvilMark(size: 32)
                BSBrandWordmark(height: 15)
                BSMonoPill(text: "v\(model.appVersion)", fg: BSTheme.textMuted)
            }
            .padding(.trailing, 12)
            .overlay(alignment: .trailing) {
                Rectangle().fill(BSTheme.borderDefault).frame(width: 1, height: 24)
            }

            HStack(spacing: 6) {
                BSMonoPill(
                    text: model.sysInfo.temperIsOverridden
                        ? "TEMPER: \(model.sysInfo.temperId)"
                        : (model.sysInfo.temperId.isEmpty ? "GLOBAL PROFILE" : model.sysInfo.temperId.uppercased()),
                    fg: model.sysInfo.temperIsOverridden ? BSTheme.statusWarn : BSTheme.sky
                )
                if model.sysInfo.gpuFamily > 0 {
                    let chip = model.sysInfo.chipName.isEmpty ? model.sysInfo.cpuBrand : model.sysInfo.chipName
                    Text("\(chip) · Apple\(model.sysInfo.gpuFamily) · Metal \(model.sysInfo.metal41Ready ? "4.1" : (model.sysInfo.metal4Ready ? "4.0" : "3"))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(BSTheme.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Toggle(isOn: Binding(
                get: { model.techDetails },
                set: { model.setTechDetails($0) }
            )) {
                Text("Developer")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(BSTheme.textSecondary)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Button {
                model.checkUpdatesAsync(silent: false)
            } label: {
                HStack(spacing: 5) {
                    if model.totalUpdatesAvailable > 0 {
                        BSYellowAlertBadge()
                    }
                    Text(model.updatesChecking ? "Checking…" : (model.totalUpdatesAvailable > 0 ? "Updates (\(model.totalUpdatesAvailable))" : "↻ Check Updates"))
                }
            }
            .buttonStyle(BSButtonStyle(kind: .secondary))
            .disabled(model.updatesChecking)

            Button {
                model.performUndo()
            } label: {
                HStack(spacing: 4) {
                    Text("Undo")
                    if model.undoCount > 0 {
                        Text("(\(model.undoCount))")
                            .monospacedDigit()
                            .foregroundStyle(BSTheme.sky)
                    }
                    Text("⌘Z")
                        .font(.system(size: 11))
                        .foregroundStyle(BSTheme.textMuted)
                }
            }
            .buttonStyle(BSButtonStyle(kind: .secondary))
            .disabled(model.undoCount == 0)

            Button("▶ Test Build") {
                model.runTestBuild(windowed: true)
            }
            .buttonStyle(BSButtonStyle(kind: .primary))
            .disabled(model.testBuild.running)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(BSTheme.bgCommand)
        .overlay(alignment: .bottom) {
            Rectangle().fill(BSTheme.borderDefault).frame(height: 1)
        }
    }
}

private struct BSTabStrip: View {
    @ObservedObject var model: BSAppModel
    @State private var hoveredTab: BSAppTab? = nil

    var body: some View {
        let visibleTabs = BSAppTab.allCases.filter { $0 != .developer || model.techDetails }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(visibleTabs) { tab in
                    let isActive = (model.activeTab == tab)
                    let isHovered = (hoveredTab == tab)
                    let inactiveFg: Color = isHovered
                        ? BSTheme.textPrimary
                        : ((tab == .developer) ? BSTheme.ice : BSTheme.textSecondary)
                    let tabBg: Color = isActive
                        ? BSTheme.bgTabActive
                        : (isHovered ? BSTheme.bgTabHover : BSTheme.bgTabBar)
                    Button {
                        model.activeTab = tab
                    } label: {
                        HStack(spacing: 7) {
                            Text(tab.label)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(isActive ? BSTheme.iceBright : inactiveFg)
                            if tab == .boot {
                                if !model.conflicts.isEmpty {
                                    BSStatusBadge(text: "\(model.conflicts.count)", tone: .err)
                                } else {
                                    let onCount = model.patrons.filter(\.enabled).count
                                    BSStatusBadge(text: "\(onCount)", tone: .sky)
                                }
                            } else if tab == .developer {
                                BSStatusBadge(
                                    text: model.sdkInfo.installed ? "SDK ✓" : "SDK",
                                    tone: model.sdkInfo.installed ? .ok : .sky
                                )
                                if model.tabHasAlert(.developer) {
                                    BSYellowAlertBadge()
                                }
                            } else if model.tabHasAlert(tab) {
                                BSYellowAlertBadge()
                            }
                        }
                        .padding(.horizontal, 15)
                        .frame(minHeight: 40)
                        .background(tabBg)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(isActive ? BSTheme.sky : Color.clear)
                                .frame(height: 2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering {
                            hoveredTab = tab
                        } else if hoveredTab == tab {
                            hoveredTab = nil
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
        }
        .background(BSTheme.bgTabBar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(BSTheme.borderDefault).frame(height: 1)
        }
    }
}

// MARK: - TAB 01: OVERVIEW

internal struct BSOverviewTab: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        let enabledCount = model.patrons.filter(\.enabled).count
        let runnerTitle = model.shelves.first(where: { $0.kind == "runner" })?.title
            ?? (model.wineStatus.wineInstalled ? "Wine 11.23 + MIT FEX" : "Wine Not Installed")

        BSSectionHeader(kicker: model.techDetails ? "System Status" : "At a Glance", title: "Overview") {
            HStack(spacing: 8) {
                if !model.conflicts.isEmpty {
                    Button("Resolve Boot Conflict") { model.activeTab = .boot }
                        .buttonStyle(BSButtonStyle(kind: .danger))
                }
                Button(model.updatesChecking ? "Checking…" : "↻ Refresh Updates") {
                    model.checkUpdatesAsync(silent: false)
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                .disabled(model.updatesChecking)
                Button("▶ Test Build") { model.runTestBuild(windowed: true) }
                    .buttonStyle(BSButtonStyle(kind: .primary))
                    .disabled(model.testBuild.running)
            }
        }

        // Single top-of-Overview alert: First-Time Setup only during initial setup; update notices once ready
        if !model.gameplayPrereqsMet {
            Button {
                model.openNextSetupStep()
            } label: {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("FIRST-TIME SETUP REQUIRED")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(BSTheme.statusWarn)
                        Text("Set up Blacksmith in order: Engine → Wine → Steam → NotProton → Compatibility Layer, plus starter Patrons & Shelves. Click to start.")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(BSTheme.textPrimary)
                        HStack(spacing: 6) {
                            BSStatusBadge(text: model.coreEngineReady ? "✓ 1. ENGINE" : "○ 1. ENGINE FIRST", tone: model.coreEngineReady ? .ok : .warn)
                            BSStatusBadge(text: model.wineStatus.bridgeSynced ? "✓ 2. WINE 11.23" : "○ 2. WINE 11.23", tone: model.wineStatus.bridgeSynced ? .ok : .warn)
                            BSStatusBadge(text: model.steamReady ? "✓ 3. STEAM" : "○ 3. STEAM", tone: model.steamReady ? .ok : .warn)
                            BSStatusBadge(text: model.installerState.notprotonSteamHooked ? "✓ 4. NOTPROTON" : "○ 4. NOTPROTON", tone: model.installerState.notprotonSteamHooked ? .ok : .warn)
                            BSStatusBadge(text: model.installerState.steamDefaultIsBlacksmith ? "✓ 5. COMPAT DEFAULT" : "○ 5. COMPAT DEFAULT", tone: model.installerState.steamDefaultIsBlacksmith ? .ok : .warn)
                        }
                        HStack(spacing: 6) {
                            BSStatusBadge(
                                text: "\(model.starterPatronsInstalled ? "✓" : "○") PATRONS (\(model.starterPatronsInstalledCount)/\(model.starterPatronSpecs.count))",
                                tone: model.starterPatronsInstalled ? .ok : .warn
                            )
                            BSStatusBadge(
                                text: "\(model.starterShelvesInstalled ? "✓" : "○") SHELVES (\(model.starterShelvesInstalledCount)/\(model.starterShelfSpecs.count))",
                                tone: model.starterShelvesInstalled ? .ok : .warn
                            )
                        }
                    }
                    Spacer(minLength: 12)
                    Text("Start Setup →")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color(red: 0x05 / 255.0, green: 0x10 / 255.0, blue: 0x1E / 255.0))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(BSTheme.sky)
                        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BSTheme.bgRowSelected)
                .overlay(alignment: .leading) {
                    Rectangle().fill(BSTheme.statusWarn).frame(width: 4)
                }
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.sky.opacity(0.65), lineWidth: 1.2))
                .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            BSAppUpdateBanner(model: model)
        }

        // 4 Telemetry Cards
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
            BSTelemetryCard(
                label: "Host Engine",
                value: model.sysInfo.metal4Ready
                    ? "Core v\(model.hostVersion) · Metal \(model.sysInfo.metal41Ready ? "4.1" : "4.0")"
                    : "Blacksmith v\(model.hostVersion)",
                sub: model.techDetails
                    ? "blacksmith.bsmith (ABI Gen \(model.hostAbiGen)) · \(model.sysInfo.maxArgTexs) tex / \(model.sysInfo.maxArgBufs) buf"
                    : "Metal 4 graphics engine ready",
                accent: BSTheme.statusOk
            )
            BSTelemetryCard(
                label: model.sysInfo.temperIsOverridden ? "Temper Override" : (model.techDetails ? "Silicon Temper" : "Your Mac"),
                value: model.sysInfo.chipName.isEmpty ? model.sysInfo.cpuBrand : model.sysInfo.chipName,
                sub: model.techDetails
                    ? "\(model.sysInfo.temperId) · Apple\(model.sysInfo.gpuFamily) · \(model.sysInfo.maxTexDim2D)px · \(model.sysInfo.maxTileKiB) KiB SRAM"
                    : "Apple\(model.sysInfo.gpuFamily) · \(model.sysInfo.ramGB) GB unified memory",
                accent: model.sysInfo.temperIsOverridden ? BSTheme.statusWarn : BSTheme.sky
            )
            BSTelemetryCard(
                label: "Active Runtime",
                value: runnerTitle,
                sub: model.techDetails
                    ? (model.installerState.steamDefaultIsBlacksmith ? "Steam Compat Default: Active" : "Steam Compat Default: Not Set")
                    : (model.installerState.steamDefaultIsBlacksmith ? "Ready to launch Steam games" : "Not linked as Steam's default yet"),
                accent: BSTheme.cobaltBright
            )
            BSTelemetryCard(
                label: "Boot Stack & Cache",
                value: "\(enabledCount) Patron\(enabledCount == 1 ? "" : "s") · \(String(format: "%.1f", model.totalCacheMB)) MB",
                sub: model.conflicts.isEmpty
                    ? (model.techDetails ? "All ABI dependencies valid" : "Everything loads in the right order")
                    : (model.techDetails ? "\(model.conflicts.count) dependency conflict(s)" : "\(model.conflicts.count) load-order issue(s) to fix"),
                accent: model.conflicts.isEmpty ? BSTheme.statusOk : BSTheme.statusErr
            )
        }

        // Live Blacksmith Installation & Steam Runner Card
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("INSTALLATION & STEAM COMPATIBILITY TOOL")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(BSTheme.sky)
                    Text(model.installerState.appInApplications
                         ? "Blacksmith Installed (/Applications/Blacksmith.app)"
                         : "Blacksmith Not Yet Installed in /Applications")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(BSTheme.textPrimary)
                }
                Spacer()
                BSStatusBadge(
                    text: model.installerState.steamDefaultIsBlacksmith ? "STEAM DEFAULT ACTIVE" : "STANDBY",
                    tone: model.installerState.steamDefaultIsBlacksmith ? .ok : .warn
                )
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                statusRow("Blacksmith Core",
                          model.techDetails
                              ? (model.installerState.bundledRuntimeReady ? "Ready (blacksmith.bsmith + Shopkeep Runner)" : "SDK-Only Mode (No Runtime Staged)")
                              : (model.installerState.bundledRuntimeReady ? "Installed and ready to launch games" : "Not installed yet — install first in 04 Runtimes"))
                statusRow("Wine 11.23 + FEX",
                          model.wineStatus.bridgeSynced
                              ? (model.techDetails ? "Ready (Upstream Wine 11.23 + MIT FEX)" : "Ready to run Windows games")
                              : (model.wineStatus.wineInstalled ? "Installed (Re-Apply Bridge in 04 Runtimes)" : "Not installed yet — set up in 04 Runtimes"))
                statusRow("Steam Status",
                          !model.installerState.steamAppFound ? "Steam.app Not Found"
                          : (!model.installerState.steamConfigFound ? "Installed (Launch & Sign In Once)"
                             : (model.installerState.steamRunning ? "Running (quit before modifying)" : "Installed & Closed")))
                statusRow("NotProton (Steam Unlock)",
                          model.installerState.notprotonSteamHooked
                          ? "Active on Steam\(model.installerState.notprotonVersion.isEmpty ? "" : " (v\(model.installerState.notprotonVersion))")"
                          : (model.installerState.notprotonAppFound
                             ? "Downloaded — Open NotProton to Hook Steam"
                             : "Not Installed — Pull Latest in 04 Runtimes / 06 Stores"))
                statusRow("App Data Layers",
                          "\(model.patrons.count) Patron(s) · \(model.shelves.count) Shelf(ves) · \(model.casts.count) Cast(s)")
            }

            if !model.installerMessage.isEmpty {
                Text(model.redactHome(model.installerMessage))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(BSTheme.ice)
            }

            HStack(spacing: 8) {
                if !model.canForceCompatStep {
                    Button("Finish Setup in 04 Runtimes →") {
                        model.activeTab = .runtimes
                    }
                    .buttonStyle(BSButtonStyle(kind: .primary))
                } else {
                    Button("Install & Set as Steam Default") {
                        model.requestInstallBlacksmith()
                    }
                    .buttonStyle(BSButtonStyle(kind: .primary))
                    .disabled(model.installerBusy)
                }

                Button("Restore Default / Uninstall") {
                    model.requestUninstallBlacksmith()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                .disabled(model.installerBusy || !(model.installerState.compatToolRegistered || model.installerState.runnerRegistered || model.installerState.steamDefaultIsBlacksmith || model.installerState.hasDefaultBackup))

                Button("Re-check") {
                    model.refreshAllSync()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                .disabled(model.installerBusy)

                Spacer()
                Button("Open App Data") {
                    model.openAppDataFolder()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                Button("Open Patrons Folder") {
                    model.openPatronsFolder()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
            }
        }
        .padding(14)
        .background(BSTheme.bgPanel)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))

        // Dismissible Architecture Overview Strip
        if model.showGuide {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    HStack(spacing: 6) {
                        Text("Architecture Overview")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(BSTheme.textPrimary)
                        Text(model.techDetails ? "— How Blacksmith isolates guest APIs from Apple Silicon" : "— How Blacksmith brings Windows games to your Mac")
                            .font(.system(size: 12.5))
                            .foregroundStyle(BSTheme.textMuted)
                    }
                    Spacer()
                    Button("Dismiss") { model.showGuide = false }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    archStep(model.techDetails ? "01 / CORE SPINE (BELLOWS • FORGE • CORE)" : "01 / THE ENGINE",
                             model.techDetails
                                 ? "Owns Apple Silicon Metal 4 command queues, residency sets, and Smelter AIR compilation inside blacksmith.bsmith."
                                 : "The Metal 4 engine that talks directly to your Mac's GPU, turning game graphics into fast native Apple Silicon frames.")
                    archStep(model.techDetails ? "02 / DECLARATIVE SHELVES" : "02 / SHELVES",
                             model.techDetails
                                 ? "Versioned runner and runtime Shelves staged cleanly per launch with ABI & SHA-256 verification."
                                 : "Self-contained helper toolkits like Wine, .NET, and Steam support that load only when a game needs them.")
                    archStep(model.techDetails ? "03 / PATRON BOOT ORDER" : "03 / PATRONS",
                             model.techDetails
                                 ? "Optional out-of-tree .patron bundles strictly isolated behind the Forge C23 ABI boundary."
                                 : "Drop-in plugins for graphics drivers, overlays, and upscalers that snap onto the engine in the order you pick.")
                }
            }
            .padding(14)
            .background(BSTheme.bgElevated)
            .overlay(alignment: .leading) {
                Rectangle().fill(BSTheme.sky).frame(width: 3)
            }
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }

        // Quick-Action Tiles
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            quickTile("Organize Patron Boot Order",
                      model.techDetails
                          ? "Drag and drop .patron bundles, toggle active modules, and verify capability dependencies."
                          : "Choose which plugins load first, switch them on or off, and auto-fix any order issues.") {
                model.activeTab = .boot
            }
            quickTile("Import & Manage Patrons",
                      model.techDetails
                          ? "Drop local .patron packages into App Data (\(model.displayPath(model.patronsDir))) or install from Masterlist / GitHub repos."
                          : "Add graphics drivers, overlays, and upscalers from the Masterlist or drop in your own .patron plugins.") {
                model.activeTab = .catalog
            }
            quickTile("Manage Shelves & Casts (\(model.shelves.count) Shelves · \(model.casts.count) Casts)",
                      model.techDetails
                          ? "Install or inspect user Shelves (shelf.conf) and scene Casts (.bsmith) in Blacksmith App Data."
                          : "Install helper runtimes like .NET and Steamworks or add optional visual effects passes.") {
                model.activeTab = .shelves
            }
            quickTile("Game Store Connectors (Steam Live)",
                      model.techDetails
                          ? "Configure Steam default compatibility tool (config.vdf / compatibilitytools.d) or review planned storefront Shelves."
                          : "Connect macOS Steam with NotProton so your Windows library launches straight through Blacksmith.") {
                model.activeTab = .stores
            }
        }
        quickTile(model.techDetails ? "Inspect Nibbler .nibble Archives & Per-Game Cache (\(String(format: "%.1f", model.totalCacheMB)) MB)" : "Inspect Game Logs & Shader Cache (\(String(format: "%.1f", model.totalCacheMB)) MB)",
                  model.techDetails
                      ? "Read compressed .nibble logs directly through blacksmith.bsmith, purge cache files, and export compatibility snippets."
                      : "Read crash and performance logs for each game, clear old caches, or copy a clean compatibility report.") {
            model.activeTab = .logs
        }
    }

    private func statusRow(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(k)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(BSTheme.textMuted)
                .frame(width: 126, alignment: .leading)
            Text(v)
                .font(.system(size: 12))
                .foregroundStyle(BSTheme.textSecondary)
            Spacer(minLength: 0)
        }
    }

    private func archStep(_ num: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(num)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(BSTheme.sky)
            Text(body)
                .font(.system(size: 12))
                .foregroundStyle(BSTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(BSTheme.bgPanel)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderSubtle, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
    }

    private func quickTile(_ title: String, _ sub: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(BSTheme.textPrimary)
                    Spacer()
                    Text("→")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(BSTheme.sky)
                }
                Text(sub)
                    .font(.system(size: 12))
                    .foregroundStyle(BSTheme.textSecondary)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(BSTheme.bgPanel)
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - TAB 02: PATRON BOOT ORDER

internal struct BSBootOrderTab: View {
    @ObservedObject var model: BSAppModel
    @State private var draggedStem: String? = nil
    @State private var dropTargetStem: String? = nil

    var body: some View {
        BSSectionHeader(kicker: model.techDetails ? "Execution Sequence & ABI Isolation" : "Plugin Load Order", title: "Patron Boot Order") {
            HStack(spacing: 8) {
                Button("Reload") { model.reloadPatronsFromDisk() }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                Button("Fix Order Automatically") { model.autoFixBootOrder() }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                    .disabled(model.patrons.isEmpty)
                Button("▶ Test Build") { model.runTestBuild(windowed: true) }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                    .disabled(model.testBuild.running)
                Button("+ Import .patron…") { model.promptImportPatronPanel() }
                    .buttonStyle(BSButtonStyle(kind: .primary))
                    .disabled(!model.canInstallLayers)
            }
        }

        if let firstConflict = model.conflicts.first {
            let hasOrderableConflict = model.conflicts.contains(where: {
                $0.kind != BS_APP_CONFLICT_ABI_MISMATCH.rawValue && $0.kind != BS_APP_CONFLICT_MISSING.rawValue
            })
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("ABI Dependency Conflict (\(model.conflicts.count))")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(BSTheme.statusErrText)
                    Text(firstConflict.message)
                        .font(.system(size: 12))
                        .foregroundStyle(Color(red: 0xFE / 255.0, green: 0xCA / 255.0, blue: 0xCA / 255.0))
                }
                Spacer()
                if hasOrderableConflict {
                    Button("Fix Order Automatically") { model.autoFixBootOrder() }
                        .buttonStyle(BSButtonStyle(kind: .danger))
                }
            }
            .padding(12)
            .background(BSTheme.statusErrBg)
            .overlay(alignment: .leading) { Rectangle().fill(BSTheme.statusErr).frame(width: 4) }
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.statusErrBorder, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }

        VStack(spacing: 6) {
            // Locked Tier 0 Host Row
            HStack(spacing: 12) {
                Text("00")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(BSTheme.sky)
                    .frame(width: 28, height: 22)
                    .background(BSTheme.bgSlotIdx)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderSubtle, lineWidth: 1))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Blacksmith Core Engine (Metal 4 Spine)")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(BSTheme.textPrimary)
                        BSMonoPill(text: "v\(model.hostVersion)")
                        BSStatusBadge(text: "LOCKED · TIER 0", tone: .ok)
                        if model.techDetails {
                            BSMonoPill(text: "blacksmith.bsmith · ABI Gen \(model.hostAbiGen) · \(max(model.doorways.count, 11)) Doorways")
                        }
                    }
                    Text(model.techDetails
                         ? "Sealed Apple Silicon host runtime (Bellows, Core Lanes 1–6, Smelter AIR, Anvil, Tongs). Always boots first."
                         : "The core Metal 4 engine that powers everything else. It always starts first and stays locked at the top.")
                        .font(.system(size: 12))
                        .foregroundStyle(BSTheme.textSecondary)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(BSTheme.bgLockedRow)
            .overlay(alignment: .leading) { Rectangle().fill(BSTheme.sky).frame(width: 4) }
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.cobaltBright, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))

            if model.patrons.isEmpty {
                VStack(spacing: 8) {
                    Text("No Patrons Installed in \(model.displayPath(model.patronsDir))")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(BSTheme.textPrimary)
                    Text(model.techDetails
                         ? "Blacksmith Core boots standalone with 0 Patrons. Drop .patron bundles into your Patrons folder or click Import .patron… (overlay.patron is recommended for HUD/overlays)."
                         : "Blacksmith starts cleanly even with no plugins installed. Visit 03 Patrons to grab the starter pack or import a .patron plugin.")
                        .font(.system(size: 12))
                        .foregroundStyle(BSTheme.textSecondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 8) {
                        Button("Import .patron…") { model.promptImportPatronPanel() }
                            .buttonStyle(BSButtonStyle(kind: .primary))
                            .disabled(!model.canInstallLayers)
                        Button("Open Patrons Folder") { model.openPatronsFolder() }
                            .buttonStyle(BSButtonStyle(kind: .secondary))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .background(BSTheme.bgPanel)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
            } else {
                ForEach(Array(model.patrons.enumerated()), id: \.element.id) { idx, patron in
                    patronRowView(idx: idx, patron: patron)
                }
            }
        }

        // Bottom-Docked Collapsible Selected Patron Inspector
        if let sel = model.selectedPatron {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    model.inspectorOpen.toggle()
                } label: {
                    HStack(spacing: 10) {
                        Text("SELECTED PATRON INSPECTOR")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(BSTheme.sky)
                        Text(sel.displayName)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(BSTheme.textPrimary)
                        BSMonoPill(text: sel.stem)
                        Spacer()
                        Text(model.inspectorOpen ? "Hide ▾" : "Show ▸")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(BSTheme.sky)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if model.inspectorOpen {
                    Rectangle().fill(BSTheme.borderSubtle).frame(height: 1)
                    HStack(alignment: .top, spacing: 18) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("CAPABILITIES PROVIDED & REQUIRED")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(BSTheme.textMuted)
                            Text("Provides: \(sel.provides.isEmpty ? "None declared" : sel.provides.joined(separator: ", "))")
                                .font(.system(size: 12))
                                .foregroundStyle(BSTheme.textPrimary)
                            Text("Requires: \(sel.requires.isEmpty ? "None (loads directly onto Forge)" : sel.requires.joined(separator: ", "))")
                                .font(.system(size: 12))
                                .foregroundStyle(BSTheme.ice)
                            if sel.testMeta.hasTest {
                                Text("Self-Test (.test): \(sel.testMeta.kind.uppercased()) · \(sel.testMeta.name)\(sel.testMeta.desc.isEmpty ? "" : " — \(sel.testMeta.desc)")")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(BSTheme.sky)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(alignment: .leading, spacing: 5) {
                            Text("PACKAGE & PATH")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(BSTheme.textMuted)
                            Text("\(sel.filename) · v\(sel.version) · Forge ABI v\(sel.sdkAbi)\(sel.sdkMinVersion.isEmpty ? "" : " · Min SDK v\(sel.sdkMinVersion)")")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(BSTheme.sky)
                            Text(model.displayPath(sel.fullPath))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(BSTheme.textMuted)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 8) {
                            Button(sel.enabled ? "Disable" : "Enable") {
                                model.togglePatron(sel.stem)
                            }
                            .buttonStyle(BSButtonStyle(kind: .secondary))

                            Button("Reveal") {
                                NSWorkspace.shared.selectFile(sel.fullPath, inFileViewerRootedAtPath: model.patronsDir)
                            }
                            .buttonStyle(BSButtonStyle(kind: .secondary))

                            Button("Remove") {
                                model.removeSelectedPatron()
                            }
                            .buttonStyle(BSButtonStyle(kind: .danger))
                        }
                    }
                }
            }
            .padding(14)
            .background(BSTheme.bgInspector)
            .overlay(alignment: .top) { Rectangle().fill(BSTheme.sky).frame(height: 2) }
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }

        Text("Config: \(model.displayPath(model.patronsConfPath))")
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(BSTheme.textMuted)
    }

    private func patronRowView(idx: Int, patron: BSPatronRow) -> some View {
        let conflict = model.conflictForPatron(patron.stem)
        let isSelected = (model.selectedPatronStem == patron.stem)
        let isDropTarget = (dropTargetStem == patron.stem && draggedStem != patron.stem)

        let rowBg: Color = (conflict != nil) ? BSTheme.statusErrBg
            : (isSelected ? BSTheme.bgRowSelected : BSTheme.bgPanel)
        let rowBorder: Color = (conflict != nil) ? BSTheme.statusErr
            : (isSelected ? BSTheme.sky : BSTheme.borderDefault)

        return HStack(spacing: 12) {
            Text("⋮⋮")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(BSTheme.textMuted)

            Text(String(format: "%02d", idx + 1))
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(patron.enabled ? BSTheme.sky : BSTheme.textMuted)
                .frame(width: 28, height: 22)
                .background(BSTheme.bgSlotIdx)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderSubtle, lineWidth: 1))

            BSCheckbox(checked: patron.enabled) {
                model.togglePatron(patron.stem)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(patron.displayName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(BSTheme.textPrimary)
                    BSMonoPill(text: "v\(patron.version)")
                    if !patron.enabled {
                        BSStatusBadge(text: "DISABLED", tone: .muted)
                    } else if let c = conflict {
                        BSStatusBadge(
                            text: c.kind == BS_APP_CONFLICT_ABI_MISMATCH.rawValue ? "ABI MISMATCH" : "CONFLICT",
                            tone: .err
                        )
                    } else {
                        BSStatusBadge(text: "ACTIVE", tone: .ok)
                    }
                    if patron.testMeta.hasTest {
                        BSStatusBadge(text: ".TEST", tone: .sky)
                    }
                    if model.techDetails {
                        let provStr = patron.provides.isEmpty ? patron.filename : patron.provides.joined(separator: ", ")
                        BSMonoPill(text: "\(patron.stem) · \(provStr)")
                    }
                }
                if let c = conflict {
                    Text(c.message)
                        .font(.system(size: 12))
                        .foregroundStyle(BSTheme.statusErrText)
                } else {
                    Text(patron.provides.isEmpty
                         ? patron.filename
                         : "Provides: \(patron.provides.joined(separator: ", "))")
                        .font(.system(size: 12))
                        .foregroundStyle(BSTheme.textSecondary)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Button("↑") { model.movePatron(fromIdx: idx, toIdx: idx - 1) }
                    .buttonStyle(BSButtonStyle(kind: .icon))
                    .disabled(idx == 0)
                Button("↓") { model.movePatron(fromIdx: idx, toIdx: idx + 1) }
                    .buttonStyle(BSButtonStyle(kind: .icon))
                    .disabled(idx + 1 >= model.patrons.count)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(rowBg)
        .overlay(alignment: .top) {
            if isDropTarget {
                Rectangle().fill(BSTheme.sky).frame(height: 2)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(rowBorder, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        .opacity(patron.enabled ? 1.0 : 0.62)
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectedPatronStem = patron.stem
        }
        .onDrag {
            draggedStem = patron.stem
            return NSItemProvider(object: patron.stem as NSString)
        }
        .onDrop(of: [UTType.text], delegate: BSPatronDropDelegate(
            targetStem: patron.stem,
            draggedStem: $draggedStem,
            dropTargetStem: $dropTargetStem,
            model: model
        ))
    }
}

private struct BSPatronDropDelegate: DropDelegate {
    let targetStem: String
    @Binding var draggedStem: String?
    @Binding var dropTargetStem: String?
    let model: BSAppModel

    func validateDrop(info: DropInfo) -> Bool {
        _ = info
        return draggedStem != nil
    }

    func dropEntered(info: DropInfo) {
        _ = info
        dropTargetStem = targetStem
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        _ = info
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        _ = info
        if dropTargetStem == targetStem { dropTargetStem = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            draggedStem = nil
            dropTargetStem = nil
        }
        guard let fromStem = draggedStem, fromStem != targetStem,
              let fromIdx = model.patrons.firstIndex(where: { $0.stem == fromStem }),
              let toIdx = model.patrons.firstIndex(where: { $0.stem == targetStem }) else {
            return false
        }
        model.movePatron(fromIdx: fromIdx, toIdx: toIdx)
        return true
    }
}
