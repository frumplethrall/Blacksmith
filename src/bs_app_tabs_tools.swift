/*
 * BlacksmithApp/src/bs_app_tabs_tools.swift
 * Enterprise SwiftUI views for Tabs 03–07:
 *   03 PATRONS   — Local .patron drag-and-drop import, installed overview, Masterlist popup button
 *   04 RUNTIMES  — Real Runner Shelves scanned from shelf.conf + Wine 11.23 & NotProton setup
 *   05 SHELVES   — Real declarative Shelves & Casts discovered on disk, Masterlist popup button
 *   06 STORES    — Live Steam connector (config.vdf) + planned storefront Shelves
 *   07 LOGS/CACHE — Real .nibble archive reader (via blacksmith.bsmith) & per-game cache purge
 */
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - TAB 03: PATRONS (LOCAL IMPORT & MASTERLIST POPUP)

internal struct BSPatronsCatalogTab: View {
    @ObservedObject var model: BSAppModel
    @State private var searchText: String = ""
    @State private var dropTargeted: Bool = false

    private var filteredInstalled: [BSPatronRow] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return model.patrons }
        return model.patrons.filter { p in
            p.displayName.lowercased().contains(q)
                || p.stem.lowercased().contains(q)
                || p.provides.joined(separator: " ").lowercased().contains(q)
        }
    }

    var body: some View {
        BSSectionHeader(kicker: model.techDetails ? "Out-of-Tree .patron Packages" : "Graphics, Windowing & Overlay Plugins", title: "Patrons") {
            HStack(spacing: 8) {
                BSMasterlistButton(
                    title: "Masterlist",
                    hasAlert: model.hasPatronMasterlistUpdateAlert,
                    helpText: model.patronMasterlistUpdateCount > 0
                        ? "\(model.patronMasterlistUpdateCount) Patron update\(model.patronMasterlistUpdateCount == 1 ? "" : "s") available in the Official Masterlist"
                        : "Browse & install official Patrons from the Masterlist"
                ) { model.openPatronMasterlistModal() }
                Button("Open Patrons Folder") { model.openPatronsFolder() }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                Button("+ Import .patron…") { model.promptImportPatronPanel() }
                    .buttonStyle(BSButtonStyle(kind: .primary))
                    .disabled(!model.canInstallLayers)
            }
        }

        BSEngineRequiredBanner(model: model)

        // One-click Recommended First Patrons starter pack (Vulkan, DXVK, DX12, Display, GDI, Overlay)
        if !model.starterPatronsInstalled || !model.starterPatronsStatus.isEmpty {
            BSRecommendedFirstPatronsCard(model: model)
        }

        // Search installed Patrons
        HStack(spacing: 10) {
            TextField("Filter installed Patrons by name, stem, or capability…", text: $searchText)
                .textFieldStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(BSTheme.bgElevated)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
            Button("Manage Boot Order →") { model.activeTab = .boot }
                .buttonStyle(BSButtonStyle(kind: .secondary))
        }

        if !filteredInstalled.isEmpty {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(filteredInstalled) { p in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(p.displayName)
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(BSTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            BSMonoPill(text: "v\(p.version)")
                        }
                        Text(p.provides.isEmpty
                             ? p.filename
                             : "Provides: \(p.provides.joined(separator: ", "))")
                            .font(.system(size: 12))
                            .foregroundStyle(BSTheme.textSecondary)
                        if model.techDetails {
                            Text("\(p.stem) · ABI v\(p.sdkAbi) · \(model.displayPath(p.fullPath))")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(BSTheme.sky)
                                .lineLimit(2)
                        }
                        HStack {
                            BSStatusBadge(
                                text: p.enabled ? "INSTALLED · ACTIVE" : "INSTALLED · DISABLED",
                                tone: p.enabled ? .ok : .muted
                            )
                            Spacer()
                            if let upd = model.updateInfoForPatron(p.stem), upd.updateAvailable {
                                let busy = (model.activeInstallKey == upd.uniqueKey)
                                Button(busy ? "Updating…" : "Update → v\(upd.remoteVer)") {
                                    model.installUpdateItem(upd)
                                }
                                .buttonStyle(BSButtonStyle(kind: .primary))
                                .disabled(!model.canInstallLayers || !model.activeInstallKey.isEmpty || !upd.compatible)
                            }
                            Button(p.enabled ? "Disable" : "Enable") {
                                model.togglePatron(p.stem)
                            }
                            .buttonStyle(BSButtonStyle(kind: .secondary))
                        }
                    }
                    .padding(14)
                    .background(BSTheme.bgPanel)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                }
            }
        } else if !model.patrons.isEmpty {
            Text("No installed Patrons match '\(searchText)'.")
                .font(.system(size: 12.5))
                .foregroundStyle(BSTheme.textMuted)
                .frame(maxWidth: .infinity)
                .padding(20)
                .background(BSTheme.bgPanel)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }

        patronDropZone

        if model.patrons.isEmpty {
            VStack(spacing: 10) {
                Text(model.techDetails
                     ? "No Patrons currently installed. Drag a .patron bundle above, click Import .patron…, or browse the Official Masterlist."
                     : "No plugins installed yet. Grab the starter pack above, browse the Masterlist, or drop a .patron file here.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(BSTheme.textMuted)
                    .multilineTextAlignment(.center)
                BSMasterlistButton(
                    title: "Browse Patron Masterlist…",
                    hasAlert: model.hasPatronMasterlistUpdateAlert,
                    helpText: "Open the Official Patron Masterlist",
                    kind: .primary
                ) { model.openPatronMasterlistModal() }
            }
            .frame(maxWidth: .infinity)
            .padding(20)
            .background(BSTheme.bgPanel)
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }
    }

    private var patronDropZone: some View {
        VStack(spacing: 8) {
            Text("Drop a .patron Bundle Here to Install")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(dropTargeted ? BSTheme.iceBright : BSTheme.textPrimary)
            Text(model.techDetails
                 ? "Patrons are verified statically via Contents/Resources/manifest.conf (zero dlopen) and copied into \(model.displayPath(model.patronsDir))."
                 : "Drag any .patron plugin here to safety-check and add it to Blacksmith automatically.")
                .font(.system(size: 12))
                .foregroundStyle(BSTheme.textSecondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                BSMonoPill(text: model.techDetails ? "Verified against Forge C23 ABI v1" : "Verified before install")
                BSStatusBadge(
                    text: model.installerState.overlayPatronInstalled ? "OVERLAY PATRON READY" : "OVERLAY PATRON RECOMMENDED",
                    tone: model.installerState.overlayPatronInstalled ? .ok : .warn
                )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(dropTargeted ? BSTheme.bgRowSelected : BSTheme.bgElevated)
        .overlay(
            RoundedRectangle(cornerRadius: BSTheme.radiusMd)
                .stroke(dropTargeted ? BSTheme.sky : BSTheme.borderDefault, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        )
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            guard !providers.isEmpty else { return false }
            for provider in providers {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    var url: URL? = nil
                    if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                    else if let direct = item as? URL { url = direct }
                    guard let path = url?.path else { return }
                    Task { @MainActor in model.importPatronFromPath(path) }
                }
            }
            return true
        }
    }
}

// MARK: - TAB 04: RUNTIMES & HOOKS

private struct BSWineSetupTerminalDrawer: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("WINE 11.23 LIVE TERMINAL")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(BSTheme.textMuted)
                Spacer()
                Button("Copy Log") {
                    model.copyToClipboard(model.wineSetupLog, toast: "Copied Wine setup log")
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(model.wineSetupLog)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color(red: 0xC7 / 255.0, green: 0xDC / 255.0, blue: 0xFA / 255.0))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(height: 1).id("wine-log-bottom")
                    }
                    .padding(10)
                }
                .onChange(of: model.wineSetupLog) { _, _ in
                    if model.wineSetupBusy { proxy.scrollTo("wine-log-bottom", anchor: .bottom) }
                }
            }
            .frame(minHeight: 140, maxHeight: 240)
            .background(BSTheme.bgConsole)
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
        }
    }
}

private struct BSWineSetupProgressPanel: View {
    @ObservedObject var model: BSAppModel

    private var barColor: Color {
        switch model.wineSetupProgress.outcome {
        case .succeeded: return BSTheme.statusOk
        case .failed: return BSTheme.statusErr
        case .idle, .running: return BSTheme.sky
        }
    }

    var body: some View {
        let prog = model.wineSetupProgress
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(prog.stageLabel.isEmpty ? model.redactHome(model.wineSetupStatus) : prog.stageLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(BSTheme.textPrimary)
                    if !prog.etaHint.isEmpty {
                        Text(prog.etaHint)
                            .font(.system(size: 11))
                            .foregroundStyle(prog.outcome == .failed ? BSTheme.statusErrText : BSTheme.textSecondary)
                    }
                }
                Spacer(minLength: 8)
                Text(prog.percentText)
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(barColor)
                if !model.wineSetupBusy {
                    Button("Clear") {
                        model.wineSetupLog = ""
                        model.wineSetupProgress.reset()
                    }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { model.wineSetupProgress.terminalExpanded.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text("Terminal").font(.system(size: 11, weight: .semibold))
                        Image(systemName: prog.terminalExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(BSTheme.ice)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(BSTheme.bgElevated)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusSm))
                }
                .buttonStyle(.plain)
                .help(prog.terminalExpanded ? "Hide live terminal output" : "Watch live terminal output")
            }

            GeometryReader { geo in
                let clamped = min(1.0, max(0.02, prog.fraction))
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: BSTheme.radiusSm)
                        .fill(BSTheme.bgConsole)
                        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
                    RoundedRectangle(cornerRadius: BSTheme.radiusSm)
                        .fill(barColor)
                        .frame(width: geo.size.width * clamped)
                        .animation(.easeOut(duration: 0.25), value: clamped)
                }
            }
            .frame(height: 8)

            if prog.terminalExpanded {
                BSWineSetupTerminalDrawer(model: model)
            }
        }
        .padding(10)
        .background(BSTheme.bgCanvas)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusSm))
    }
}

internal struct BSRuntimesTab: View {
    @ObservedObject var model: BSAppModel
    @State private var wineDropTargeted: Bool = false

    private var runnerShelves: [BSShelfRow] {
        model.shelves.filter { $0.kind == "runner" }
    }

    var body: some View {
        BSSectionHeader(kicker: model.techDetails ? "Execution Layer & On-Demand Wine Setup" : "Windows Translation & Game Launchers", title: model.techDetails ? "Runtimes & Hooks" : "Runtimes") {
            HStack(spacing: 8) {
                Button("Open Runners Folder") { model.openRunnersFolder() }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                Button("Rescan") {
                    model.refreshInstallerStatus()
                    model.reloadWineStatus()
                    model.reloadShelves()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
            }
        }

        // Guided one-click sequential Auto-Setup (Engine -> Wine -> Steam -> NotProton -> Compat -> Patrons -> Shelves)
        BSGuidedAutoSetupCard(model: model)

        // Step 1: Core Forge Runtime Card (Required First)
        BSCoreRuntimeUpdateCard(model: model)

        // On-Demand Upstream Wine 11.23 + Bundled MIT FEX-Emu 2611.1 Setup Card
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.wineStatus.bridgeSynced ? "STEP 2 · WINE READY" : (model.canInstallWineStep ? "STEP 2 · INSTALL NEXT" : "STEP 2 · LOCKED UNTIL STEP 1 (ENGINE)"))
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(model.wineStatus.bridgeSynced ? BSTheme.statusOk : (model.canInstallWineStep ? BSTheme.sky : BSTheme.textMuted))
                    HStack(spacing: 8) {
                        Text(model.techDetails ? "Upstream Wine 11.23 + MIT FEX-Emu 2611.1" : "Windows Runner (Wine 11.23 + FEX)")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(BSTheme.textPrimary)
                        BSStatusBadge(
                            text: !model.canInstallWineStep ? "LOCKED · ENGINE FIRST"
                                : (model.wineStatus.bridgeSynced ? "READY"
                                   : (model.wineStatus.wineInstalled ? "BRIDGE SYNC NEEDED" : "NOT INSTALLED")),
                            tone: !model.canInstallWineStep ? .muted : (model.wineStatus.bridgeSynced ? .ok : .warn)
                        )
                    }
                    Text(model.techDetails
                         ? "Blacksmith.app bundles zero LGPL Wine binaries or patches. Setup downloads upstream Wine 11.23 and Blacksmith.vineyard on demand, applies the Wine patches locally, builds guest_window-aware lsteamclient.so for 32-bit Steamworks, packages BlacksmithWINE.app with MIT FEX-Emu 2611.1, and registers shelf_wine1123 inside Application Support/Blacksmith."
                         : "Runs Windows games on your Mac by translating Windows system calls and x86 code to Apple Silicon. Setup downloads and builds Wine and Blacksmith's patches fresh on your Mac so nothing extra is pre-bundled.")
                        .font(.system(size: 12))
                        .foregroundStyle(BSTheme.textSecondary)
                }
                Spacer(minLength: 8)
            }

            HStack(spacing: 6) {
                BSStatusBadge(
                    text: model.wineStatus.fexStagedInApp ? "✓ MIT FEX 2611.1 BUNDLED" : "! FEX MISSING",
                    tone: model.wineStatus.fexStagedInApp ? .ok : .warn
                )
                BSStatusBadge(
                    text: model.wineStatus.patchesStagedInApp ? "✓ VINEYARD SETUP READY" : "! SETUP SCRIPT MISSING",
                    tone: model.wineStatus.patchesStagedInApp ? .ok : .warn
                )
                BSStatusBadge(
                    text: model.wineStatus.clangReady ? "✓ XCODE CLT" : "! INSTALL XCODE CLT",
                    tone: model.wineStatus.clangReady ? .ok : .warn
                )
                BSStatusBadge(
                    text: model.wineStatus.wineDepsReady
                        ? (model.wineStatus.mediaLibsReady ? "✓ WINE DEPS READY" : "✓ CORE WINE DEPS")
                        : (model.wineStatus.brewReady ? "! INSTALL WINE DEPS" : "! INSTALL HOMEBREW"),
                    tone: model.wineStatus.wineDepsReady ? .ok : .warn
                )
                BSStatusBadge(
                    text: model.wineStatus.llvmMingwReady ? "✓ LLVM-MINGW READY" : "AUTO-FETCHES LLVM-MINGW",
                    tone: model.wineStatus.llvmMingwReady ? .ok : .sky
                )
                if model.wineStatus.wineInstalled {
                    BSStatusBadge(
                        text: model.wineStatus.lsteamclientReady ? "✓ 32-BIT STEAM BRIDGE" : "! REBUILD FOR 32-BIT STEAM",
                        tone: model.wineStatus.lsteamclientReady ? .ok : .warn
                    )
                }
            }

            if !model.canInstallWineStep {
                Text("Install Step 1 (Blacksmith Engine) above first to unlock Wine 11.23 + FEX setup.")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(BSTheme.statusWarn)
            } else if !model.wineStatus.clangReady {
                Text("Step 1: Click 'Install Xcode CLT' below to open Apple's installer, then click Rescan (or drop an existing BlacksmithWINE.app below).")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(BSTheme.statusWarn)
            } else if !model.wineStatus.wineDepsReady && !model.wineStatus.wineInstalled {
                if !model.wineStatus.brewReady {
                    Text("Missing Wine dependencies (\(model.wineStatus.missingWineDeps)). Click 'Install Homebrew…' to open Terminal, then click Rescan and 'Install Wine Dependencies'.")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(BSTheme.statusWarn)
                } else {
                    Text("Missing Wine dependencies (\(model.wineStatus.missingWineDeps)). Click 'Install Wine Dependencies' or click 'Download & Install Wine 11.23 + FEX' directly (auto-installs via Homebrew).")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(BSTheme.statusWarn)
                }
            } else if model.wineStatus.wineInstalled && !model.wineStatus.lsteamclientReady {
                Text("Installed BlacksmithWINE.app is missing guest_window-patched lsteamclient.so (32-bit Steam games will crash in steamclient_init). Click 'Rebuild Upstream Wine 11.23 + FEX' below to build and install it.")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(BSTheme.statusWarn)
            } else if !model.wineStatus.llvmMingwReady && !model.wineStatus.wineInstalled {
                Text("Click 'Install LLVM-MinGW' now or click 'Download & Install Wine 11.23 + FEX' directly (auto-downloads mstorsjo/llvm-mingw alongside Wine 11.23).")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(BSTheme.textSecondary)
            }

            if !model.wineSetupStatus.isEmpty {
                Text(model.redactHome(model.wineSetupStatus))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(BSTheme.ice)
            }

            HStack(spacing: 8) {
                if !model.wineStatus.clangReady {
                    Button("Install Xcode CLT") {
                        model.installXcodeCommandLineTools()
                    }
                    .buttonStyle(BSButtonStyle(kind: .primary))
                    .disabled(!model.canInstallWineStep || model.wineSetupBusy)
                }

                if !model.wineStatus.wineDepsReady || !model.wineStatus.mediaLibsReady {
                    if !model.wineStatus.brewReady {
                        Button("Install Homebrew…") {
                            model.installHomebrewInTerminal()
                        }
                        .buttonStyle(BSButtonStyle(kind: model.wineStatus.clangReady ? .primary : .secondary))
                        .disabled(!model.canInstallWineStep || model.wineSetupBusy)
                    } else {
                        Button(model.wineStatus.wineDepsReady ? "Install Wine Media Codecs" : "Install Wine Dependencies") {
                            model.startWineDepsInstall()
                        }
                        .buttonStyle(BSButtonStyle(kind: (model.wineStatus.clangReady && !model.wineStatus.wineDepsReady) ? .primary : .secondary))
                        .disabled(!model.canInstallWineStep || model.wineSetupBusy || !model.wineStatus.patchesStagedInApp)
                    }
                }

                if !model.wineStatus.llvmMingwReady {
                    Button("Install LLVM-MinGW") {
                        model.startLlvmMingwInstall()
                    }
                    .buttonStyle(BSButtonStyle(kind: model.wineStatus.clangReady ? .secondary : .secondary))
                    .disabled(!model.canInstallWineStep || model.wineSetupBusy || !model.wineStatus.patchesStagedInApp)
                }

                if model.wineSetupBusy {
                    Button("Cancel Setup") { model.cancelWineSetupIfRunning() }
                        .buttonStyle(BSButtonStyle(kind: .danger))
                } else {
                    Button(model.wineStatus.wineInstalled
                           ? "Rebuild Upstream Wine 11.23 + FEX"
                           : "Download & Install Wine 11.23 + FEX") {
                        model.startUpstreamWineSetup()
                    }
                    .buttonStyle(BSButtonStyle(kind: (model.canInstallWineStep && model.wineStatus.clangReady && (model.wineStatus.wineDepsReady || model.wineStatus.brewReady)) ? .primary : .secondary))
                    .disabled(!model.canInstallWineStep || !(model.wineStatus.patchesStagedInApp && model.wineStatus.fexStagedInApp && model.wineStatus.clangReady && (model.wineStatus.wineDepsReady || model.wineStatus.brewReady)))
                }

                Button("Import BlacksmithWINE.app…") {
                    model.promptImportWineAppPanel()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                .disabled(!model.canInstallWineStep || model.wineSetupBusy)

                if model.wineStatus.wineInstalled {
                    Button("Re-Apply Bridge & Shelf") {
                        model.reapplyWineBridge()
                    }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                    .disabled(!model.canInstallWineStep || model.wineSetupBusy)
                }
            }

            // Drop zone for existing BlacksmithWINE.app
            VStack(spacing: 4) {
                Text("Drop an Existing BlacksmithWINE.app Here to Import & Sync Bridge")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(wineDropTargeted ? BSTheme.iceBright : BSTheme.textSecondary)
                Text(model.techDetails ? "Target: \(model.displayPath(model.runnersDir))/BlacksmithWINE.app" : "Already built BlacksmithWINE.app? Drop it here to link it right away.")
                    .font(.system(size: 11, design: model.techDetails ? .monospaced : .default))
                    .foregroundStyle(BSTheme.textMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(12)
            .background(wineDropTargeted ? BSTheme.bgRowSelected : BSTheme.bgCanvas)
            .overlay(
                RoundedRectangle(cornerRadius: BSTheme.radiusMd)
                    .stroke(wineDropTargeted ? BSTheme.sky : BSTheme.borderDefault, style: StrokeStyle(lineWidth: 1.2, dash: [6, 4]))
            )
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
            .onDrop(of: [UTType.fileURL], isTargeted: $wineDropTargeted) { providers in
                guard let provider = providers.first else { return false }
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    var url: URL? = nil
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let direct = item as? URL {
                        url = direct
                    }
                    guard let path = url?.path else { return }
                    Task { @MainActor in
                        model.importWineAppFromPath(path)
                    }
                }
                return true
            }

            if model.wineSetupBusy || !model.wineSetupLog.isEmpty {
                BSWineSetupProgressPanel(model: model)
            }
        }
        .padding(14)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .leading) {
            Rectangle().fill(model.wineStatus.bridgeSynced ? BSTheme.statusOk : BSTheme.sky).frame(width: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))

        // Steps 3 -> 4 -> 5: Steam -> NotProton -> Force Compatibility Layer (strictly ordered after Engine & Wine)
        if !model.steamReady || !model.installerState.notprotonSteamHooked || !model.installerState.steamDefaultIsBlacksmith {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.canInstallSteamStep
                             ? "STEPS 3 → 4 → 5 · STEAM, NOTPROTON & COMPATIBILITY LAYER"
                             : "STEPS 3 → 4 → 5 · LOCKED UNTIL ENGINE & WINE ARE READY")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(model.canInstallSteamStep ? BSTheme.sky : BSTheme.textMuted)
                        Text(model.techDetails ? "Steam → NotProton Compatibility Unlock → Force Blacksmith Default" : "Connect Steam, Unlock with NotProton, Then Set Compatibility Layer")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(BSTheme.textPrimary)
                    }
                    Spacer()
                    Button("Open 06 Stores →") { model.activeTab = .stores }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                }
                Text(model.techDetails
                     ? "Complete strictly in order after Engine & Wine: (3) Steam installed and launched once, (4) pull & enable NotProton, (5) force Blacksmith as Steam's default compatibility tool."
                     : "Follow these three steps in order once Engine and Wine are ready: set up Steam, unlock Windows games with NotProton, then force Blacksmith as Steam's compatibility layer.")
                    .font(.system(size: 12))
                    .foregroundStyle(BSTheme.textSecondary)

                HStack(spacing: 6) {
                    BSStatusBadge(
                        text: model.steamReady ? "✓ 3. STEAM READY"
                            : (!model.canInstallSteamStep ? "LOCKED · 3. STEAM"
                               : (model.installerState.steamAppFound ? "! 3. LAUNCH STEAM ONCE" : "! 3. INSTALL STEAM")),
                        tone: model.steamReady ? .ok : (model.canInstallSteamStep ? .warn : .muted)
                    )
                    BSStatusBadge(
                        text: model.installerState.notprotonSteamHooked
                            ? "✓ 4. NOTPROTON HOOKED\(model.installerState.notprotonVersion.isEmpty ? "" : " v\(model.installerState.notprotonVersion)")"
                            : (!model.canInstallNotProtonStep ? "LOCKED · 4. NOTPROTON"
                               : (model.installerState.notprotonAppFound ? "! 4. OPEN NOTPROTON" : "! 4. INSTALL NOTPROTON")),
                        tone: model.installerState.notprotonSteamHooked ? .ok : (model.canInstallNotProtonStep ? .warn : .muted)
                    )
                    BSStatusBadge(
                        text: model.installerState.steamDefaultIsBlacksmith ? "✓ 5. COMPAT LAYER FORCED"
                            : (!model.canForceCompatStep ? "LOCKED · 5. FORCE COMPAT" : "○ 5. FORCE COMPAT LAYER"),
                        tone: model.installerState.steamDefaultIsBlacksmith ? .ok : (model.canForceCompatStep ? .warn : .muted)
                    )
                }

                if !model.canInstallSteamStep {
                    Text("Complete Step 1 (Engine) and Step 2 (Wine 11.23 + FEX) above first to unlock Steps 3–5.")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(BSTheme.statusWarn)
                }

                if !model.notprotonSetup.status.isEmpty {
                    Text(model.redactHome(model.notprotonSetup.status))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(BSTheme.ice)
                }

                HStack(spacing: 8) {
                    if !model.installerState.steamAppFound {
                        Button("3. Download Steam…") { model.openSteamDownloadPage() }
                            .buttonStyle(BSButtonStyle(kind: model.canInstallSteamStep ? .primary : .secondary))
                            .disabled(!model.canInstallSteamStep)
                    } else if !model.installerState.steamConfigFound {
                        Button("3. Launch Steam Once") { model.openSteamApp() }
                            .buttonStyle(BSButtonStyle(kind: model.canInstallSteamStep ? .primary : .secondary))
                            .disabled(!model.canInstallSteamStep)
                    }

                    if model.notprotonSetup.busy {
                        Button("Cancel NotProton Download") { model.cancelNotProtonSetupIfRunning() }
                            .buttonStyle(BSButtonStyle(kind: .danger))
                    } else {
                        Button(model.installerState.notprotonAppFound ? "4. Update NotProton" : "4. Download NotProton") {
                            model.startNotProtonDownload(openAfter: true)
                        }
                        .buttonStyle(BSButtonStyle(kind: (model.canInstallNotProtonStep && !model.installerState.notprotonAppFound) ? .primary : .secondary))
                        .disabled(!model.canInstallNotProtonStep || !model.installerState.notprotonSetupReady)
                    }

                    if model.installerState.notprotonAppFound && !model.installerState.notprotonSteamHooked {
                        Button("4. Open NotProton") { model.openNotProtonApp() }
                            .buttonStyle(BSButtonStyle(kind: model.canInstallNotProtonStep ? .primary : .secondary))
                            .disabled(!model.canInstallNotProtonStep)
                    }

                    if !model.installerState.steamDefaultIsBlacksmith {
                        Button("5. Force Compatibility Layer") { model.requestInstallBlacksmith() }
                            .buttonStyle(BSButtonStyle(kind: model.canForceCompatStep ? .primary : .secondary))
                            .disabled(model.installerBusy || !model.canForceCompatStep)
                    }
                }
            }
            .padding(14)
            .background(BSTheme.bgPanel)
            .overlay(alignment: .leading) {
                Rectangle().fill(model.installerState.notprotonSteamHooked ? BSTheme.statusOk : BSTheme.statusWarn).frame(width: 3)
            }
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }

        // Discovered Runner Shelves (strictly from App Data Root)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.techDetails ? "INSTALLED RUNNER SHELVES (\(model.displayPath(model.shelvesDir)))" : "ACTIVE RUNNERS (WINDOWS & NATIVE MACOS)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(BSTheme.textMuted)
                Spacer()
                if !model.hasNativeRunnerShelf {
                    Button("+ Register Native macOS Runner") { model.ensureNativeRunnerShelf() }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                        .disabled(!model.canInstallLayers)
                }
            }

            if runnerShelves.isEmpty {
                Text(model.techDetails
                     ? "No runner Shelves installed yet (empty by default). Register Native macOS Runner or install Wine 11.23 + FEX above."
                     : "No runners set up yet. Register the Native macOS Runner or install Wine 11.23 + FEX above.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(BSTheme.textSecondary)
                    .padding(12)
            } else {
                ForEach(runnerShelves) { rt in
                    Button {
                        model.setDefaultRunnerShelf(rt)
                    } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .stroke(rt.isDefault ? BSTheme.sky : BSTheme.borderCheck, lineWidth: 1.5)
                                .frame(width: 16, height: 16)
                                .overlay {
                                    if rt.isDefault {
                                        Circle().fill(BSTheme.sky).frame(width: 8, height: 8)
                                    }
                                }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text(rt.title)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(BSTheme.textPrimary)
                                    if !rt.version.isEmpty { BSMonoPill(text: "v\(rt.version)") }
                                    if !rt.abi.isEmpty { BSMonoPill(text: rt.abi, fg: BSTheme.textSecondary) }
                                }
                                if model.techDetails {
                                    Text(model.displayPath(rt.path))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(BSTheme.textMuted)
                                }
                            }
                            Spacer()
                            BSStatusBadge(text: rt.isDefault ? "ACTIVE DEFAULT" : "CLICK TO SELECT", tone: rt.isDefault ? .ok : .sky)
                        }
                        .padding(12)
                        .background(rt.isDefault ? BSTheme.bgRowSelected : BSTheme.bgCanvas)
                        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(rt.isDefault ? BSTheme.sky : BSTheme.borderDefault, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .background(BSTheme.bgPanel)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))

        // Generic Shelf-Driven Executable Launcher (Windows .exe or Native macOS ARM64)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("DIRECT RUNTIME LAUNCHER")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(BSTheme.sky)
                    Text("Launch Executable with Runner")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(BSTheme.textPrimary)
                }
                Spacer()
                if !runnerShelves.isEmpty {
                    Picker("Runner", selection: Binding(
                        get: { model.runnerLaunch.runnerId.isEmpty ? (runnerShelves.first?.id ?? "") : model.runnerLaunch.runnerId },
                        set: { model.runnerLaunch.runnerId = $0 }
                    )) {
                        ForEach(runnerShelves) { rt in Text(rt.title).tag(rt.id) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)
                }
            }
            HStack(spacing: 8) {
                Text(model.runnerLaunch.exePath.isEmpty
                     ? "No executable selected (pick any native macOS binary or Windows .exe)"
                     : model.displayPath(model.runnerLaunch.exePath))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(model.runnerLaunch.exePath.isEmpty ? BSTheme.textMuted : BSTheme.textPrimary)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(BSTheme.bgCanvas)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
                Button("Choose…") { model.promptLaunchExecutablePanel() }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
            }
            HStack(spacing: 8) {
                TextField("Optional arguments (e.g. -window -width 1280 -height 720)…", text: $model.runnerLaunch.args)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(BSTheme.bgCanvas)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
                Button(model.runnerLaunch.busy ? "Running…" : "Launch") { model.launchExecutableWithRunner() }
                    .buttonStyle(BSButtonStyle(kind: .primary))
                    .disabled(model.runnerLaunch.busy || !model.canInstallLayers || runnerShelves.isEmpty || model.runnerLaunch.exePath.isEmpty)
            }
            if !model.runnerLaunch.status.isEmpty {
                Text(model.redactHome(model.runnerLaunch.status))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(BSTheme.ice)
            }
            if !model.runnerLaunch.log.isEmpty {
                ScrollView {
                    Text(model.redactHome(model.runnerLaunch.log))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(BSTheme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(minHeight: 80, maxHeight: 160)
                .background(BSTheme.bgConsole)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
            }
        }
        .padding(14)
        .background(BSTheme.bgPanel)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
    }
}

// MARK: - TAB 05: SHELVES & CASTS (USER-INSTALLED IN APP DATA ROOT)

internal struct BSShelvesTab: View {
    @ObservedObject var model: BSAppModel
    @State private var shelfDropTargeted: Bool = false
    @State private var castDropTargeted: Bool = false

    var body: some View {
        BSSectionHeader(kicker: model.techDetails ? "Declarative App Data Layers" : "Helper Runtimes & Visual Passes", title: "Shelves (\(model.shelves.count)) & Casts (\(model.casts.count))") {
            HStack(spacing: 8) {
                BSMasterlistButton(
                    title: "Masterlist",
                    hasAlert: model.hasShelvesMasterlistUpdateAlert,
                    helpText: model.shelvesMasterlistUpdateCount > 0
                        ? "\(model.shelvesMasterlistUpdateCount) Shelf/Cast update\(model.shelvesMasterlistUpdateCount == 1 ? "" : "s") available in the Official Masterlist"
                        : "Browse & install official Shelves and Casts from the Masterlist"
                ) { model.openShelvesMasterlistModal() }
                Button("Rescan") {
                    model.reloadShelves()
                    model.reloadCasts()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                Button("Reveal Shelves Folder") {
                    model.openShelvesFolder()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                Button("+ Import Shelf…") {
                    model.promptImportShelfPanel()
                }
                .buttonStyle(BSButtonStyle(kind: .primary))
                .disabled(!model.canInstallLayers)
            }
        }

        BSEngineRequiredBanner(model: model)

        if !model.starterShelvesInstalled || !model.starterShelvesStatus.isEmpty {
            BSRecommendedFirstShelvesCard(model: model)
        }

        if !model.shelves.isEmpty {
            VStack(spacing: 8) {
                ForEach(model.shelves) { s in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(s.title)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(BSTheme.textPrimary)
                                BSMonoPill(text: s.kind.uppercased())
                                if !s.version.isEmpty { BSMonoPill(text: "v\(s.version)") }
                                BSStatusBadge(text: "INSTALLED", tone: .ok)
                                if s.hasSha256 {
                                    BSStatusBadge(text: "SHA-256", tone: .ok)
                                }
                            }
                            Text("ID: \(s.id) · ABI: \(s.abi.isEmpty ? "any" : s.abi)")
                                .font(.system(size: 12))
                                .foregroundStyle(BSTheme.textSecondary)
                            if model.techDetails {
                                Text(model.displayPath(s.path))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(BSTheme.textMuted)
                            }
                        }
                        Spacer()
                        Button("Reveal") {
                            NSWorkspace.shared.selectFile(s.path, inFileViewerRootedAtPath: "")
                        }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                        Button("Remove") {
                            model.removeShelf(s)
                        }
                        .buttonStyle(BSButtonStyle(kind: .danger))
                    }
                    .padding(12)
                    .background(BSTheme.bgPanel)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                }
            }
        }

        // Scene Casts (`*.bsmith`) Section
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.techDetails ? "OPTIONAL ANVIL SCENE CASTS (*.BSMITH)" : "OPTIONAL VISUAL EFFECTS PASSES")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(BSTheme.sky)
                    Text("Installed Casts (\(model.casts.count))")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(BSTheme.textPrimary)
                }
                Spacer()
                Button("Reveal Casts Folder") { model.openCastsFolder() }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                Button("+ Import Cast…") { model.promptImportCastPanel() }
                    .buttonStyle(BSButtonStyle(kind: .primary))
                    .disabled(!model.canInstallLayers)
            }

            VStack(spacing: 6) {
                Text("Drop a .bsmith Scene Cast Here (e.g. vol.bsmith)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(castDropTargeted ? BSTheme.iceBright : BSTheme.textPrimary)
                Text(model.techDetails
                     ? "Verified as a 64-bit Mach-O .bsmith library, ad-hoc signed, and installed into \(model.displayPath(model.castsDir))."
                     : "Drop an optional .bsmith visual pass here to verify and add it to Blacksmith.")
                    .font(.system(size: 12))
                    .foregroundStyle(BSTheme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(14)
            .background(castDropTargeted ? BSTheme.bgRowSelected : BSTheme.bgCanvas)
            .overlay(
                RoundedRectangle(cornerRadius: BSTheme.radiusMd)
                    .stroke(castDropTargeted ? BSTheme.sky : BSTheme.borderDefault, style: StrokeStyle(lineWidth: 1.4, dash: [6, 4]))
            )
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
            .onDrop(of: [UTType.fileURL], isTargeted: $castDropTargeted) { providers in
                guard !providers.isEmpty else { return false }
                for provider in providers {
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        var url: URL? = nil
                        if let data = item as? Data {
                            url = URL(dataRepresentation: data, relativeTo: nil)
                        } else if let direct = item as? URL {
                            url = direct
                        }
                        guard let path = url?.path else { return }
                        Task { @MainActor in
                            model.installCastFromPath(path)
                        }
                    }
                }
                return true
            }

            if model.casts.isEmpty {
                Text(model.techDetails
                     ? "No scene Casts installed yet (empty by default). Drop a .bsmith Cast above or click + Import Cast…."
                     : "No extra visual passes installed yet. Open the Masterlist to add optional passes like Volumetric Shadows, or drop one above.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(BSTheme.textMuted)
                    .padding(.vertical, 6)
            } else {
                ForEach(model.casts) { c in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(c.filename)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(BSTheme.textPrimary)
                                BSMonoPill(text: c.stem)
                                BSMonoPill(text: "\(max(1, c.byteSize / 1024)) KB", fg: BSTheme.textSecondary)
                                BSStatusBadge(text: "INSTALLED", tone: .ok)
                            }
                            if model.techDetails {
                                Text(model.displayPath(c.fullPath))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(BSTheme.textMuted)
                            }
                        }
                        Spacer()
                        Button("Reveal") {
                            NSWorkspace.shared.selectFile(c.fullPath, inFileViewerRootedAtPath: "")
                        }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                        Button("Remove") {
                            model.removeCast(c)
                        }
                        .buttonStyle(BSButtonStyle(kind: .danger))
                    }
                    .padding(12)
                    .background(BSTheme.bgCanvas)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                }
            }
        }
        .padding(14)
        .background(BSTheme.bgPanel)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))

        // Shelves Drag-and-Drop Drop Zone
        VStack(spacing: 6) {
            Text("Drop a Shelf Folder (containing shelf.conf) Here to Install")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(shelfDropTargeted ? BSTheme.iceBright : BSTheme.textPrimary)
            Text(model.techDetails
                 ? "Empty by default. Installed into \(model.displayPath(model.shelvesDir)) without modifying sealed Blacksmith.app."
                 : "Drop a Shelf folder here to add extra runtimes or store helpers without modifying Blacksmith.app.")
                .font(.system(size: 12))
                .foregroundStyle(BSTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(shelfDropTargeted ? BSTheme.bgRowSelected : BSTheme.bgElevated)
        .overlay(
            RoundedRectangle(cornerRadius: BSTheme.radiusMd)
                .stroke(shelfDropTargeted ? BSTheme.sky : BSTheme.borderDefault, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        )
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        .onDrop(of: [UTType.fileURL], isTargeted: $shelfDropTargeted) { providers in
            guard !providers.isEmpty else { return false }
            for provider in providers {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    var url: URL? = nil
                    if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                    else if let direct = item as? URL { url = direct }
                    guard let path = url?.path else { return }
                    Task { @MainActor in model.installShelfFromPath(path) }
                }
            }
            return true
        }

        if model.shelves.isEmpty {
            VStack(spacing: 10) {
                Text(model.techDetails
                     ? "No Shelves installed yet in \(model.displayPath(model.shelvesDir)). Drag a Shelf folder above, click + Import Shelf…, browse the Official Masterlist, or install Wine 11.23 + FEX in 04 Runtimes."
                     : "No Shelves installed yet. Shelves add helper toolkits like .NET and Steamworks—open the Masterlist to install them in one click, or drop a Shelf folder above.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(BSTheme.textSecondary)
                    .multilineTextAlignment(.center)
                BSMasterlistButton(
                    title: "Browse Shelves & Casts Masterlist…",
                    hasAlert: model.hasShelvesMasterlistUpdateAlert,
                    helpText: "Open the Official Shelves & Casts Masterlist",
                    kind: .primary
                ) { model.openShelvesMasterlistModal() }
            }
            .frame(maxWidth: .infinity)
            .padding(20)
            .background(BSTheme.bgPanel)
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }
    }
}

// MARK: - TAB 06: GAME STORES

internal struct BSStoresTab: View {
    @ObservedObject var model: BSAppModel

    private var hasNotProtonUpdate: Bool {
        let latest = model.notprotonSetup.latestVersion
        let cur = model.installerState.notprotonVersion
        return !latest.isEmpty && !cur.isEmpty && latest != cur
    }

    var body: some View {
        BSSectionHeader(kicker: model.techDetails ? "Storefront Connectors" : "Connect Your Game Libraries", title: "Game Stores") {
            HStack(spacing: 8) {
                Button(model.notprotonSetup.checkingLatest ? "Checking…" : "Check Latest NotProton") {
                    model.checkLatestNotProtonVersion()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                .disabled(model.notprotonSetup.checkingLatest || model.notprotonSetup.busy || !model.installerState.notprotonSetupReady)

                Button("Re-check") {
                    model.refreshInstallerStatus()
                    model.reloadWineStatus()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
            }
        }

        BSEngineRequiredBanner(model: model)

        // Full-width Live Steam + NotProton Connector Card
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.techDetails ? "STEAM PLAY COMPATIBILITY + BLACKSMITH INTERCEPT" : "PC LIBRARY ON MACOS")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(BSTheme.sky)
                    Text(model.techDetails ? "Steam (via NotProton Compatibility Hook)" : "Steam")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(BSTheme.textPrimary)
                }
                Spacer()
                BSStatusBadge(
                    text: model.installerState.steamDefaultIsBlacksmith && model.installerState.notprotonSteamHooked
                        ? "INTERCEPT ACTIVE"
                        : (model.installerState.notprotonSteamHooked ? "READY TO CONFIGURE" : "NOTPROTON SETUP NEEDED"),
                    tone: (model.installerState.steamDefaultIsBlacksmith && model.installerState.notprotonSteamHooked) ? .ok : .warn
                )
            }

            Text(model.techDetails
                 ? "NotProton (GPL-3.0) is pulled unmodified from github.com/NotProtonNot/NotProton on demand (zero GPL binaries bundled). NotProton unlocks Steam Play Compatibility Mode on macOS Steam, and Blacksmith registers compatibilitytools.d/notproton-blacksmith-c4 to intercept NotProton's calls straight into Blacksmith's Metal 4 Shopkeep runner."
                 : "Lets macOS Steam download and launch your Windows games straight through Blacksmith. NotProton is fetched on demand to unlock Steam Play, and Blacksmith steps in automatically whenever you press Play.")
                .font(.system(size: 12))
                .foregroundStyle(BSTheme.textSecondary)

            HStack(spacing: 6) {
                BSStatusBadge(
                    text: model.installerState.steamAppFound ? "✓ Steam.app" : "! Steam Missing",
                    tone: model.installerState.steamAppFound ? .ok : .warn
                )
                BSStatusBadge(
                    text: model.installerState.steamConfigFound ? "✓ config.vdf" : "! Launch Steam Once",
                    tone: model.installerState.steamConfigFound ? .ok : .warn
                )
                BSStatusBadge(
                    text: model.installerState.notprotonSteamHooked
                        ? "✓ NotProton Hooked\(model.installerState.notprotonVersion.isEmpty ? "" : " v\(model.installerState.notprotonVersion)")"
                        : (model.installerState.notprotonAppFound ? "! Open NotProton to Hook Steam" : "! NotProton Missing"),
                    tone: model.installerState.notprotonSteamHooked ? .ok : .warn
                )
                if hasNotProtonUpdate {
                    BSStatusBadge(text: "↑ v\(model.notprotonSetup.latestVersion) AVAILABLE", tone: .sky)
                }
                BSStatusBadge(
                    text: model.installerState.notprotonBridgeReady ? "✓ Steamworks Bridge" : "○ Bridge Pending",
                    tone: model.installerState.notprotonBridgeReady ? .ok : .muted
                )
                BSStatusBadge(
                    text: model.wineStatus.bridgeSynced ? "✓ Wine 11.23 Ready" : "! Wine Not Set Up",
                    tone: model.wineStatus.bridgeSynced ? .ok : .warn
                )
                if model.installerState.steamRunning {
                    BSStatusBadge(text: "! STEAM RUNNING", tone: .warn)
                }
            }

            if !model.notprotonSetup.status.isEmpty {
                Text(model.redactHome(model.notprotonSetup.status))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(BSTheme.ice)
            }
            if !model.installerMessage.isEmpty {
                Text(model.redactHome(model.installerMessage))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(BSTheme.statusWarn)
            }

            HStack(spacing: 8) {
                if !model.installerState.steamAppFound {
                    Button("Download Steam…") { model.openSteamDownloadPage() }
                        .buttonStyle(BSButtonStyle(kind: .primary))
                } else if !model.installerState.steamConfigFound {
                    Button("Launch Steam Once") { model.openSteamApp() }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                }

                if model.notprotonSetup.busy {
                    Button("Cancel Download") { model.cancelNotProtonSetupIfRunning() }
                        .buttonStyle(BSButtonStyle(kind: .danger))
                } else {
                    let pullTitle: String = hasNotProtonUpdate
                        ? "Update NotProton → v\(model.notprotonSetup.latestVersion)"
                        : (model.installerState.notprotonAppFound ? "Pull Latest NotProton" : "Download Latest NotProton")
                    Button(pullTitle) {
                        model.startNotProtonDownload(openAfter: true)
                    }
                    .buttonStyle(BSButtonStyle(kind: (!model.installerState.notprotonAppFound || hasNotProtonUpdate) ? .primary : .secondary))
                    .disabled(!model.canInstallNotProtonStep || !model.installerState.notprotonSetupReady)
                }

                if model.installerState.notprotonAppFound {
                    Button("Open NotProton") { model.openNotProtonApp() }
                        .buttonStyle(BSButtonStyle(kind: !model.installerState.notprotonSteamHooked ? .primary : .secondary))
                        .disabled(!model.canInstallNotProtonStep)
                }

                if !model.wineStatus.bridgeSynced {
                    Button("Setup Wine 11.23 →") { model.activeTab = .runtimes }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                }

                Spacer()

                if model.installerState.steamDefaultIsBlacksmith {
                    Button("Restore Prior Default") {
                        model.requestUninstallBlacksmith()
                    }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                    .disabled(model.installerBusy)
                } else {
                    Button("Configure Steam Default") {
                        model.requestInstallBlacksmith()
                    }
                    .buttonStyle(BSButtonStyle(kind: model.canForceCompatStep ? .primary : .secondary))
                    .disabled(model.installerBusy || !model.canForceCompatStep)
                }
            }

            if model.notprotonSetup.busy || !model.notprotonSetup.log.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("NOTPROTON SETUP LOG")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(BSTheme.textMuted)
                        Spacer()
                        Button("Copy Log") {
                            model.copyToClipboard(model.notprotonSetup.log, toast: "Copied NotProton setup log")
                        }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                        if !model.notprotonSetup.busy {
                            Button("Clear") { model.notprotonSetup.log = "" }
                                .buttonStyle(BSButtonStyle(kind: .secondary))
                        }
                    }
                    ScrollView {
                        Text(model.notprotonSetup.log)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color(red: 0xC7 / 255.0, green: 0xDC / 255.0, blue: 0xFA / 255.0))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(minHeight: 96, maxHeight: 190)
                    .background(BSTheme.bgConsole)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
                }
            }
        }
        .padding(14)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .leading) {
            Rectangle().fill(model.installerState.notprotonSteamHooked ? BSTheme.statusOk : BSTheme.sky).frame(width: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))

        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            plannedStoreCard("Epic Games Store", desc: model.techDetails ? "Planned Storefront Shelf for Epic Online Services & Unreal Engine titles." : "Coming later — launch Epic Games and Unreal titles right from Blacksmith.")
            plannedStoreCard("EA App", desc: model.techDetails ? "Planned Storefront Shelf for Electronic Arts desktop client & background services." : "Coming later — run Electronic Arts PC titles and their companion launcher.")
            plannedStoreCard("Battle.net / Activision", desc: model.techDetails ? "Planned Storefront Shelf with Darwin-MSync threading integration." : "Coming later — play Battle.net games with smooth multi-threaded performance.")
            plannedStoreCard("GOG Galaxy", desc: model.techDetails ? "Planned Storefront Shelf for DRM-free library launches & cloud saves." : "Coming later — launch your DRM-free GOG library with cloud save support.")
        }
    }

    private func plannedStoreCard(_ name: String, desc: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(BSTheme.textPrimary)
                Spacer()
                BSStatusBadge(text: "PLANNED SHELF", tone: .muted)
            }
            Text(desc)
                .font(.system(size: 12))
                .foregroundStyle(BSTheme.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(BSTheme.bgPanel)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        .opacity(0.76)
    }
}

// MARK: - TAB 07: LOGS (.nibble ARCHIVES) & CACHE

internal struct BSLogsAndCacheTab: View {
    @ObservedObject var model: BSAppModel
    @State private var onlyWithData: Bool = true
    @State private var gameFilterQuery: String = ""
    @State private var visitedCacheSinceNibbler: Bool = false
    @State private var nibblerPeeking: Bool = false
    @State private var nibblerPeekGen: UInt64 = 0

    private var visibleGames: [BSGameRow] {
        let q = gameFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = onlyWithData
            ? model.games.filter { $0.nibbleCount > 0 || $0.cacheFileCount > 0 }
            : model.games
        let pool = base.isEmpty ? model.games : base
        if q.isEmpty { return pool }
        return pool.filter { $0.name.lowercased().contains(q) }
    }

    private func gameSummaryLabel(_ g: BSGameRow) -> String {
        let cacheMb = Double(g.cacheBytes) / 1048576.0
        let cacheStr = cacheMb >= 0.1 ? String(format: "%.1f MB cache", cacheMb) : "\(g.cacheFileCount) cache"
        return "\(g.name)  (\(g.nibbleCount) .nibble · \(cacheStr))"
    }

    private func stepGame(delta: Int) {
        let list = visibleGames
        guard !list.isEmpty else { return }
        if let cur = model.activeGame, let idx = list.firstIndex(where: { $0.id == cur.id }) {
            let next = (idx + delta + list.count) % list.count
            model.selectGame(list[next].id)
        } else if let first = list.first {
            model.selectGame(first.id)
        }
    }

    private func triggerNibblerPeek() {
        nibblerPeekGen &+= 1
        let gen = nibblerPeekGen
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
            nibblerPeeking = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            guard nibblerPeekGen == gen else { return }
            withAnimation(.easeIn(duration: 0.28)) {
                nibblerPeeking = false
            }
        }
    }

    var body: some View {
        let withDataCount = model.games.filter { $0.nibbleCount > 0 || $0.cacheFileCount > 0 }.count

        BSSectionHeader(kicker: model.techDetails ? "Per-Game Diagnostics & Shader Cache" : "Crash Logs, Captures & Shader Cache", title: model.techDetails ? "Nibbler .nibble Archives & Cache" : "Logs & Cache") {
            HStack(spacing: 4) {
                Button("Nibbler Archives") {
                    let shouldPeek = visitedCacheSinceNibbler && model.logsSubView == .cache
                    model.logsSubView = .nibbler
                    if shouldPeek {
                        visitedCacheSinceNibbler = false
                        triggerNibblerPeek()
                    }
                }
                .buttonStyle(BSButtonStyle(kind: .filter(model.logsSubView == .nibbler)))
                .background(alignment: .top) {
                    BSNibblerPeekSprite(peeking: nibblerPeeking)
                        .frame(width: 44, height: 32, alignment: .bottom)
                        .clipped()
                        .offset(y: -31)
                        .allowsHitTesting(false)
                }
                Button("Blacksmith Cache (\(model.cacheFiles.count))") {
                    visitedCacheSinceNibbler = true
                    nibblerPeekGen &+= 1
                    if nibblerPeeking {
                        withAnimation(.easeIn(duration: 0.16)) { nibblerPeeking = false }
                    }
                    model.logsSubView = .cache
                }
                .buttonStyle(BSButtonStyle(kind: .filter(model.logsSubView == .cache)))
            }
        }
        .onAppear {
            model.reloadGames()
        }
        .onDisappear {
            nibblerPeekGen &+= 1
            nibblerPeeking = false
        }

        // Scalable Game Selector Command Bar (zero clipping for 1..256 games)
        HStack(spacing: 10) {
            if !model.games.isEmpty {
                HStack(spacing: 6) {
                    Text("GAME")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(BSTheme.textMuted)

                    Menu {
                        ForEach(visibleGames) { g in
                            Button {
                                model.selectGame(g.id)
                            } label: {
                                let mark = (model.activeGame?.id == g.id) ? "✓ " : ""
                                Text("\(mark)\(gameSummaryLabel(g))")
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text(model.activeGame?.name ?? "Select Game")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BSTheme.iceBright)
                                .lineLimit(1)
                            if let cur = model.activeGame {
                                BSMonoPill(text: "\(cur.nibbleCount) .nibble")
                                if cur.cacheBytes > 0 {
                                    BSMonoPill(text: String(format: "%.1f MB", Double(cur.cacheBytes) / 1048576.0), fg: BSTheme.sky)
                                }
                            }
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(BSTheme.sky)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(BSTheme.bgElevated)
                        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.sky, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Button("‹") { stepGame(delta: -1) }
                        .buttonStyle(BSButtonStyle(kind: .icon))
                        .disabled(visibleGames.count <= 1)
                    Button("›") { stepGame(delta: 1) }
                        .buttonStyle(BSButtonStyle(kind: .icon))
                        .disabled(visibleGames.count <= 1)
                }

                if model.games.count > 6 {
                    TextField("Filter games…", text: $gameFilterQuery)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .frame(width: 150)
                        .background(BSTheme.bgElevated)
                        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                }

                if withDataCount > 0 && withDataCount < model.games.count {
                    HStack(spacing: 4) {
                        Button("With Data (\(withDataCount))") {
                            onlyWithData = true
                            if let cur = model.activeGame, cur.nibbleCount == 0 && cur.cacheFileCount == 0,
                               let first = visibleGames.first {
                                model.selectGame(first.id)
                            }
                        }
                        .buttonStyle(BSButtonStyle(kind: .filter(onlyWithData)))
                        Button("All (\(model.games.count))") { onlyWithData = false }
                            .buttonStyle(BSButtonStyle(kind: .filter(!onlyWithData)))
                    }
                }
            }

            Spacer(minLength: 6)

            Button("↻ Refresh") {
                model.refreshLogsAndCache()
            }
            .buttonStyle(BSButtonStyle(kind: .secondary))

            Button("+ Add Game Folder…") {
                model.promptAddGameFolder()
            }
            .buttonStyle(BSButtonStyle(kind: .secondary))
        }

        if let game = model.activeGame {
            // Game Folder Header Bar
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.displayPath(game.blacksmithDir))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(BSTheme.ice)
                        .lineLimit(1)
                    HStack(spacing: 14) {
                        Text("Nibbler Archives: \(game.nibbleCount) (\(String(format: "%.2f", Double(game.nibbleBytes) / 1048576.0)) MB)")
                        Text("Cache Files: \(game.cacheFileCount) (\(String(format: "%.1f", Double(game.cacheBytes) / 1048576.0)) MB)")
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(BSTheme.textSecondary)
                }
                Spacer()
                if model.logsLoading {
                    BSStatusBadge(text: "LOADING…", tone: .sky)
                }
                if game.isCustom {
                    Button("Remove Folder") {
                        model.removeCustomGameFolder(game)
                    }
                    .buttonStyle(BSButtonStyle(kind: .danger))
                }
                Button("Reveal in Finder") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: game.blacksmithDir)
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                Button("Export Compat Snippet") {
                    model.openCompatSnippetModal()
                }
                .buttonStyle(BSButtonStyle(kind: .primary))
            }
            .padding(14)
            .background(BSTheme.bgElevated)
            .overlay(alignment: .leading) { Rectangle().fill(BSTheme.sky).frame(width: 3) }
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))

            if model.logsSubView == .nibbler {
                nibblerSubView
            } else {
                cacheSubView(game: game)
            }
        } else {
            VStack(spacing: 10) {
                Text(model.techDetails ? "No Per-Game Blacksmith Folders Discovered Yet" : "No Game Logs or Caches Found Yet")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(BSTheme.textPrimary)
                Text(model.techDetails
                     ? "Launch a game with Blacksmith (which creates <GameFolder>/Blacksmith/Nibbler/*.nibble) or click + Add Game Folder… to point directly at a game or capture directory."
                     : "Once you launch a game through Blacksmith, its crash logs, captures, and shader caches show up here automatically. You can also add a game folder manually.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(BSTheme.textSecondary)
                    .multilineTextAlignment(.center)
                Button("+ Add Game Folder…") { model.promptAddGameFolder() }
                    .buttonStyle(BSButtonStyle(kind: .primary))
            }
            .frame(maxWidth: .infinity)
            .padding(28)
            .background(BSTheme.bgPanel)
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }
    }

    @ViewBuilder
    private var nibblerSubView: some View {
        let sevs = ["ALL", "INFO", "CONTRACT", "WARN", "ERR"]
        let allFiltered = model.filteredLogLines
        let visibleSlice = Array(allFiltered.prefix(model.logDisplayLimit))
        let capHotkey = model.hotkeyDisplay(for: 4)
        let frameHotkey = model.hotkeyDisplay(for: 5)

        HStack(spacing: 8) {
            if !model.nibbles.isEmpty {
                Picker("Archive", selection: Binding(
                    get: { model.selectedNibblePath ?? model.nibbles.first?.fullPath ?? "" },
                    set: { if !$0.isEmpty { model.selectNibble($0) } }
                )) {
                    ForEach(model.nibbles) { nb in
                        let kb = max(1, nb.byteSize / 1024)
                        let frameTag = nb.frameCount > 0 ? " · \(nb.frameCount) frame(s)" : ""
                        Text("\(nb.filename) (\(kb) KB\(frameTag))").tag(nb.fullPath)
                    }
                }
                .id("\(model.activeGame?.blacksmithDir ?? ""):\(model.nibbles.count):\(model.activeGame?.nibbleBytes ?? 0):\(model.nibbles.first?.mtimeSec ?? 0):\(model.nibbles.first?.frameCount ?? 0)")
                .labelsHidden()
                .frame(maxWidth: 280)
            }

            if model.nibbleEntries.count > 1 {
                Picker("Entry", selection: Binding(
                    get: { model.selectedEntryName },
                    set: { if !$0.isEmpty { model.selectNibbleEntry($0) } }
                )) {
                    ForEach(model.nibbleEntries) { ent in
                        let kb = max(1, ent.rawBytes / 1024)
                        Text("\(ent.name) (\(kb) KB)").tag(ent.name)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 210)
            }

            ForEach(sevs, id: \.self) { sv in
                Button(sv) { model.logSeverityFilter = sv }
                    .buttonStyle(BSButtonStyle(kind: .filter(model.logSeverityFilter == sv)))
            }

            Spacer(minLength: 6)

            TextField("Filter log entries…", text: $model.logSearch)
                .textFieldStyle(.plain)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(width: 170)
                .background(BSTheme.bgElevated)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))

            Button("Copy Log") {
                let txt = allFiltered.map(\.text).joined(separator: "\n")
                model.copyToClipboard(txt, toast: "Copied \(allFiltered.count) log lines to clipboard")
            }
            .buttonStyle(BSButtonStyle(kind: .secondary))
            .disabled(allFiltered.isEmpty)

            Button("Prune Old") {
                model.pruneOldNibbles()
            }
            .buttonStyle(BSButtonStyle(kind: .danger))
            .disabled(model.nibbles.count <= 1)
        }

        // Solid dark console viewport
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if !model.activeBinaryEntryNote.isEmpty {
                    Text(model.activeBinaryEntryNote)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(BSTheme.ice)
                        .padding(16)
                } else if visibleSlice.isEmpty {
                    Text(model.nibbles.isEmpty
                         ? (model.techDetails
                            ? "No .nibble archives or logs in this folder yet. Press \(capHotkey) or \(frameHotkey) in-game to capture a .nibble archive."
                            : "No logs captured for this game yet. Press \(capHotkey) or \(frameHotkey) while playing to save a diagnostic snapshot.")
                         : (model.logsLoading ? "Extracting archive in background…" : "No log lines match the active severity/search filter."))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(BSTheme.textMuted)
                        .padding(16)
                } else {
                    ForEach(visibleSlice) { ln in
                        HStack(alignment: .top, spacing: 10) {
                            Text(String(format: "%04d", ln.id))
                                .foregroundStyle(BSTheme.textMuted)
                                .frame(width: 42, alignment: .trailing)
                            Text(ln.severity)
                                .fontWeight(.bold)
                                .foregroundStyle(colorForSeverity(ln.severity))
                                .frame(width: 68, alignment: .leading)
                            Text(ln.text)
                                .foregroundStyle(Color(red: 0xC7 / 255.0, green: 0xDC / 255.0, blue: 0xFA / 255.0))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.system(size: 11.5, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .frame(minHeight: 280, maxHeight: 380)
        .background(BSTheme.bgConsole)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))

        if allFiltered.count > visibleSlice.count {
            HStack(spacing: 10) {
                Text("Showing \(visibleSlice.count) of \(allFiltered.count) lines")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(BSTheme.textSecondary)
                Spacer()
                Button("Load +2,000 Lines") {
                    model.logDisplayLimit += 2000
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                Button("Show All (\(allFiltered.count))") {
                    model.logDisplayLimit = allFiltered.count
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
            }
        }
    }

    private func colorForSeverity(_ sev: String) -> Color {
        switch sev {
        case "ERR": return BSTheme.statusErr
        case "WARN": return BSTheme.statusWarn
        case "CONTRACT": return BSTheme.ice
        default: return BSTheme.sky
        }
    }

    @ViewBuilder
    private func cacheSubView(game: BSGameRow) -> some View {
        HStack(spacing: 8) {
            Button(model.selectedCachePaths.count == model.cacheFiles.count && !model.cacheFiles.isEmpty ? "Deselect All" : "Select All") {
                if model.selectedCachePaths.count == model.cacheFiles.count {
                    model.selectedCachePaths.removeAll()
                } else {
                    model.selectedCachePaths = Set(model.cacheFiles.map(\.relPath))
                }
            }
            .buttonStyle(BSButtonStyle(kind: .secondary))
            .disabled(model.cacheFiles.isEmpty)

            Button("Purge Selected (\(model.selectedCachePaths.count))") {
                model.purgeSelectedCacheFiles()
            }
            .buttonStyle(BSButtonStyle(kind: .danger))
            .disabled(model.selectedCachePaths.isEmpty)

            Spacer()
        }

        VStack(spacing: 0) {
            HStack {
                Text("").frame(width: 28)
                Text("RELATIVE PATH").frame(maxWidth: .infinity, alignment: .leading)
                Text("CATEGORY").frame(width: 210, alignment: .leading)
                Text("SIZE").frame(width: 90, alignment: .trailing)
            }
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(BSTheme.textMuted)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(BSTheme.bgElevated)

            if model.cacheFiles.isEmpty {
                Text("No cache files present under \(model.displayPath(game.blacksmithDir))/Cache/.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(BSTheme.textMuted)
                    .padding(20)
            } else {
                ForEach(model.cacheFiles) { f in
                    let isSel = model.selectedCachePaths.contains(f.relPath)
                    HStack {
                        BSCheckbox(checked: isSel) {
                            if isSel { model.selectedCachePaths.remove(f.relPath) }
                            else { model.selectedCachePaths.insert(f.relPath) }
                        }
                        .frame(width: 28)
                        Text("Blacksmith/\(f.relPath)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(BSTheme.ice)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(f.category)
                            .font(.system(size: 12))
                            .foregroundStyle(BSTheme.textSecondary)
                            .frame(width: 210, alignment: .leading)
                        Text(formatBytes(f.byteSize))
                            .font(.system(size: 12, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(BSTheme.textPrimary)
                            .frame(width: 90, alignment: .trailing)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .overlay(alignment: .top) { Rectangle().fill(BSTheme.borderSubtle).frame(height: 1) }
                }
            }
        }
        .background(BSTheme.bgPanel)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
    }

    private func formatBytes(_ bytes: UInt64) -> String {
        if bytes >= 1048576 {
            return String(format: "%.1f MB", Double(bytes) / 1048576.0)
        }
        return String(format: "%llu KB", max(1, bytes / 1024))
    }
}
