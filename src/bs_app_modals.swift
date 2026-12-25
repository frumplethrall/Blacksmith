/*
 * BlacksmithApp/src/bs_app_modals.swift
 * Solid opaque Enterprise modals for Blacksmith.app:
 *   1. Real Headless Pre-Flight Launch Test Console (via blacksmith.bsmith)
 *   2. About Blacksmith (live Apple Silicon / Metal 4 caps)
 *   3. Export Sanitized Compatibility Report Snippet
 */
import AVFAudio
import BsAppC
import SwiftUI

private final class BSModRenderHandle: @unchecked Sendable {
    let ptr: OpaquePointer
    init(_ ptr: OpaquePointer) { self.ptr = ptr }
}

@MainActor
internal final class BSAboutModPlayer: ObservableObject {
    @Published var isPlaying: Bool = false
    @Published var volume: Float = 0.25
    private var engine: AVAudioEngine? = nil
    private var sourceNode: AVAudioSourceNode? = nil
    private var handle: BSModRenderHandle? = nil

    func start() {
        stop()
        guard let url = Bundle.main.url(forResource: "shipyard", withExtension: "mod"),
              let raw = url.path.withCString({ bs_app_modplay_create_from_file($0, 44100) }),
              let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100.0, channels: 2) else { return }
        bs_app_modplay_set_volume(raw, volume)
        let h = BSModRenderHandle(raw)
        let node = AVAudioSourceNode(format: fmt) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard abl.count >= 2,
                  let lPtr = abl.first?.mData?.assumingMemoryBound(to: Float.self),
                  let rPtr = abl.dropFirst().first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            bs_app_modplay_render_stereo_f32(h.ptr, lPtr, rPtr, frameCount)
            return noErr
        }
        let eng = AVAudioEngine()
        eng.attach(node)
        eng.connect(node, to: eng.mainMixerNode, format: fmt)
        guard (try? eng.start()) != nil else {
            eng.detach(node)
            bs_app_modplay_destroy(h.ptr)
            return
        }
        handle = h; sourceNode = node; engine = eng; isPlaying = true
    }

    func togglePlay() {
        if isPlaying {
            engine?.pause()
            isPlaying = false
        } else if let eng = engine, (try? eng.start()) != nil {
            isPlaying = true
        } else {
            start()
        }
    }

    func setVolume(_ v: Float) {
        let clamped = min(1.0, max(0.0, v))
        volume = clamped
        if let h = handle { bs_app_modplay_set_volume(h.ptr, clamped) }
    }

    func stop() {
        if let eng = engine {
            eng.stop()
            if let node = sourceNode { eng.detach(node) }
        }
        engine = nil; sourceNode = nil
        if let h = handle { bs_app_modplay_destroy(h.ptr); handle = nil }
        isPlaying = false
    }
}

internal struct BSModalOverlayHost: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        ZStack {
            Color(red: 0x04 / 255.0, green: 0x09 / 255.0, blue: 0x12 / 255.0)
                .opacity(0.78)
                .ignoresSafeArea()
                .onTapGesture {
                    if !model.preflight.running && !model.testBuild.running { model.activeModal = .none }
                }

            switch model.activeModal {
            case .preflight:
                BSPreflightModal(model: model)
            case .testBuild:
                BSTestBuildModal(model: model)
            case .about:
                BSAboutModal(model: model, player: model.aboutMod)
            case .compatSnippet:
                BSCompatSnippetModal(model: model)
            case .scaffold:
                BSScaffoldModal(model: model)
            case .patronMasterlist:
                BSPatronMasterlistModal(model: model)
            case .shelvesMasterlist:
                BSShelvesMasterlistModal(model: model)
            case .wineInstallNotice:
                BSWineInstallNoticeModal(model: model)
            case .none:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BSPreflightModal: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        VStack(spacing: 0) {
            modalHeader(title: "Blacksmith Pre-Flight Launch Test") {
                if !model.preflight.running { model.activeModal = .none }
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(headlineText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(headlineColor)
                    Spacer()
                    if !model.preflight.running {
                        BSStatusBadge(
                            text: model.preflight.passed ? "PASSED" : "BLOCKED",
                            tone: model.preflight.passed ? .ok : .err
                        )
                    }
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: BSTheme.radiusSm)
                            .fill(BSTheme.bgCanvas)
                            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
                        RoundedRectangle(cornerRadius: BSTheme.radiusSm)
                            .fill(model.preflight.running ? BSTheme.sky : (model.preflight.passed ? BSTheme.statusOk : BSTheme.statusErr))
                            .frame(width: geo.size.width * (model.preflight.running ? 0.55 : 1.0))
                    }
                }
                .frame(height: 6)

                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if model.preflight.running {
                            Text("Booting headless blacksmith.bsmith (Bellows -> Core Metal 4 -> Forge -> Patrons)…")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(BSTheme.sky)
                        } else {
                            ForEach(model.preflight.steps) { st in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(String(format: "[%5.3fs]", Double(st.elapsedMs) / 1000.0))
                                        .foregroundStyle(BSTheme.textMuted)
                                    Text("[\(st.tag)]")
                                        .foregroundStyle(BSTheme.sky)
                                        .frame(width: 82, alignment: .leading)
                                    Text(st.text)
                                        .foregroundStyle(stepColor(st.severity))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .font(.system(size: 11.5, design: .monospaced))
                            }
                        }
                    }
                    .padding(12)
                }
                .frame(height: 240)
                .background(BSTheme.bgConsole)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
            }
            .padding(16)

            HStack(spacing: 8) {
                Spacer()
                if !model.preflight.running && model.preflight.conflictCount > 0 {
                    Button("Fix Order & Retry") {
                        model.autoFixBootOrder()
                        model.runPreflightTest()
                    }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                }
                Button("Re-run") {
                    model.runPreflightTest()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                .disabled(model.preflight.running)

                Button("Close") {
                    model.activeModal = .none
                }
                .buttonStyle(BSButtonStyle(kind: .primary))
                .disabled(model.preflight.running)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(BSTheme.bgCommand)
            .overlay(alignment: .top) { Rectangle().fill(BSTheme.borderDefault).frame(height: 1) }
        }
        .frame(maxWidth: 660)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .top) { Rectangle().fill(BSTheme.sky).frame(height: 2) }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderPill, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        .shadow(color: .black.opacity(0.75), radius: 28, y: 12)
    }

    private var headlineText: String {
        if model.preflight.running { return "Running live headless boot sequence via blacksmith.bsmith…" }
        if model.preflight.passed {
            return "Pre-Flight Passed — \(model.preflight.loadedPatrons) Patron(s), \(model.preflight.capCount) Forge Capabilities Verified."
        }
        return "Pre-Flight Halted — Resolve Boot Order Conflicts or Runtime Errors."
    }

    private var headlineColor: Color {
        if model.preflight.running { return BSTheme.textPrimary }
        return model.preflight.passed ? BSTheme.statusOk : BSTheme.statusErrText
    }

    private func stepColor(_ sev: UInt32) -> Color {
        switch sev {
        case 1: return BSTheme.statusOk
        case 2: return BSTheme.statusWarn
        case 3: return BSTheme.statusErr
        default: return Color(red: 0xC7 / 255.0, green: 0xDC / 255.0, blue: 0xFA / 255.0)
        }
    }
}

private struct BSAboutModal: View {
    @ObservedObject var model: BSAppModel
    @ObservedObject var player: BSAboutModPlayer
    @State private var showVolumePopover: Bool = false

    private var volumeIcon: String {
        if player.volume <= 0.001 { return "speaker.slash.fill" }
        if player.volume < 0.34 { return "speaker.wave.1.fill" }
        if player.volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    var body: some View {
        let pct = Int((player.volume * 100.0).rounded())
        VStack(spacing: 0) {
            modalHeader(title: "About Blacksmith") { model.activeModal = .none }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    BSAnvilMark(size: 48)
                    VStack(alignment: .leading, spacing: 5) {
                        BSBrandWordmark(height: 15)
                        Text("App v\(model.appVersion) · Core v\(model.hostVersion) (ABI Gen \(model.hostAbiGen))")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(BSTheme.textSecondary)
                    }
                }
                Text("It's basically DirectX meets RetroArch for MacOS drivers. :)")
                    .font(.system(size: 13))
                    .foregroundStyle(BSTheme.textSecondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Silicon: \(model.sysInfo.cpuBrand) (Apple\(model.sysInfo.gpuFamily) · \(model.sysInfo.ramGB) GB UMA)")
                    Text("Host Library: @rpath/blacksmith.bsmith v\(model.hostVersion) (Zero Static .a Linkage)")
                    Text("Spine: Smelter AIR · Anvil TBDR · Tongs Tier-2 Descriptors")
                    Text("Limits: \(model.sysInfo.maxArgTexs) tex / \(model.sysInfo.maxArgBufs) buf / \(model.sysInfo.maxTileKiB) KiB Tile SRAM")
                }
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(BSTheme.ice)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(BSTheme.bgMonoPill)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderPill, lineWidth: 1))
                Text("♪ \"Shipyard\" by Dan Nicholson (Star Control II / The Ur-Quan Masters) · CC BY-NC-SA 2.5")
                    .font(.system(size: 11))
                    .foregroundStyle(BSTheme.textMuted)
            }
            .padding(16)
            HStack(spacing: 8) {
                Button { player.togglePlay() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 10.5, weight: .bold))
                        Text(player.isPlaying ? "Pause" : "Play")
                    }
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                .help(player.isPlaying ? "Pause Shipyard.mod" : "Play Shipyard.mod")

                Button { showVolumePopover.toggle() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: volumeIcon).font(.system(size: 11, weight: .semibold))
                        Text("\(pct)%").font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    }
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                .help("Adjust Shipyard.mod volume")
                .popover(isPresented: $showVolumePopover, arrowEdge: .top) {
                    HStack(spacing: 10) {
                        Button { player.setVolume(player.volume > 0.001 ? 0.0 : 0.25) } label: {
                            Image(systemName: volumeIcon).font(.system(size: 12, weight: .semibold)).foregroundStyle(BSTheme.ice)
                        }
                        .buttonStyle(.plain)
                        Slider(value: Binding(get: { Double(player.volume) }, set: { player.setVolume(Float($0)) }), in: 0.0...1.0)
                            .frame(width: 120)
                        Text("\(pct)%").font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(BSTheme.textPrimary).frame(width: 36, alignment: .trailing)
                    }
                    .padding(12)
                    .background(BSTheme.bgPanel)
                }

                Spacer()
                Button("OK") { model.activeModal = .none }
                    .buttonStyle(BSButtonStyle(kind: .primary))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(BSTheme.bgCommand)
            .overlay(alignment: .top) { Rectangle().fill(BSTheme.borderDefault).frame(height: 1) }
        }
        .frame(maxWidth: 480)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .top) { Rectangle().fill(BSTheme.sky).frame(height: 2) }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderPill, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        .shadow(color: .black.opacity(0.75), radius: 28, y: 12)
        .onDisappear { model.stopAboutMusic() }
    }
}

private struct BSCompatSnippetModal: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        VStack(spacing: 0) {
            modalHeader(title: "Export Compatibility Report Snippet") { model.activeModal = .none }
            VStack(alignment: .leading, spacing: 10) {
                Text(model.techDetails
                     ? "Sanitized hardware, ABI, and Patron boot-order telemetry ready to paste into a bug or compatibility report."
                     : "A clean summary of your Mac, installed plugins, and boot order—safe to paste into a bug report or Discord.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(BSTheme.textSecondary)
                ScrollView {
                    Text(model.compatSnippetText)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Color(red: 0xC7 / 255.0, green: 0xDC / 255.0, blue: 0xFA / 255.0))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(height: 240)
                .background(BSTheme.bgConsole)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
            }
            .padding(16)
            HStack(spacing: 8) {
                Spacer()
                Button("Close") { model.activeModal = .none }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                Button("Copy Snippet") {
                    model.copyToClipboard(model.compatSnippetText, toast: "Copied compatibility snippet to clipboard")
                }
                .buttonStyle(BSButtonStyle(kind: .primary))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(BSTheme.bgCommand)
            .overlay(alignment: .top) { Rectangle().fill(BSTheme.borderDefault).frame(height: 1) }
        }
        .frame(maxWidth: 640)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .top) { Rectangle().fill(BSTheme.sky).frame(height: 2) }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderPill, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        .shadow(color: .black.opacity(0.75), radius: 28, y: 12)
    }
}

private struct BSScaffoldModal: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        VStack(spacing: 0) {
            modalHeader(title: "Out-of-Tree Patron C23 Starter Template") { model.activeModal = .none }
            VStack(alignment: .leading, spacing: 10) {
                Text("Minimal Pure-C23 Patron entry point compiled strictly against \(model.displayPath(model.sdkInfo.installPath.isEmpty ? model.sdkDir : model.sdkInfo.installPath)) with sealed Mach-O symbol visibility (_bs_forge_plugin_get_abi_v1 only).")
                    .font(.system(size: 12.5))
                    .foregroundStyle(BSTheme.textSecondary)
                ScrollView {
                    Text(model.scaffoldTemplateText)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Color(red: 0xC7 / 255.0, green: 0xDC / 255.0, blue: 0xFA / 255.0))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(height: 290)
                .background(BSTheme.bgConsole)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
            }
            .padding(16)
            HStack(spacing: 8) {
                Button("Save .c…") {
                    model.saveScaffoldTemplatePanel()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                Spacer()
                Button("Close") { model.activeModal = .none }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                Button("Copy Template") {
                    model.copyToClipboard(model.scaffoldTemplateText, toast: "Copied Patron C23 starter template to clipboard")
                }
                .buttonStyle(BSButtonStyle(kind: .primary))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(BSTheme.bgCommand)
            .overlay(alignment: .top) { Rectangle().fill(BSTheme.borderDefault).frame(height: 1) }
        }
        .frame(maxWidth: 680)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .top) { Rectangle().fill(BSTheme.sky).frame(height: 2) }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderPill, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        .shadow(color: .black.opacity(0.75), radius: 28, y: 12)
    }
}

private struct BSMasterlistModalShell<Actions: View, Content: View>: View {
    @ObservedObject var model: BSAppModel
    let title: String
    let subtitle: String
    let updateCount: Int
    @ViewBuilder let headerActions: () -> Actions
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            modalHeader(title: title) { model.activeModal = .none }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("GITHUB RELEASES (frumplethrall)")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(BSTheme.sky)
                            Text(subtitle)
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(BSTheme.textPrimary)
                        }
                        Spacer()
                        if updateCount > 0 {
                            BSStatusBadge(text: "\(updateCount) UPDATE\(updateCount == 1 ? "" : "S") AVAILABLE", tone: .warn)
                        }
                        headerActions()
                    }
                    content()
                }
                .padding(16)
            }
            .frame(maxHeight: 520)
            HStack(spacing: 10) {
                Button(model.updatesChecking ? "Checking…" : "↻ Check Updates") { model.checkUpdatesAsync(silent: false) }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                    .disabled(model.updatesChecking)
                if !model.updatesCheckedAt.isEmpty {
                    Text("Checked \(model.updatesCheckedAt)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(BSTheme.textMuted)
                }
                Spacer()
                Button("Close") { model.activeModal = .none }
                    .buttonStyle(BSButtonStyle(kind: .primary))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(BSTheme.bgCommand)
            .overlay(alignment: .top) { Rectangle().fill(BSTheme.borderDefault).frame(height: 1) }
        }
        .frame(maxWidth: 780)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .top) { Rectangle().fill(BSTheme.sky).frame(height: 2) }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderPill, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        .shadow(color: .black.opacity(0.75), radius: 28, y: 12)
    }
}

private struct BSPatronMasterlistModal: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        BSMasterlistModalShell(
            model: model,
            title: "Official Patron Masterlist",
            subtitle: model.techDetails
                ? "One-Click SHA-256 Verified Patron Install & Update"
                : "Browse verified graphics drivers, overlays, and upscalers you can install in one click.",
            updateCount: model.patronMasterlistUpdateCount,
            headerActions: { EmptyView() },
            content: { BSMasterlistPatronsSection(model: model) }
        )
    }
}

private struct BSShelvesMasterlistModal: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        let pending = model.shelvesMasterlistPendingItems
        let busyAll = (model.activeInstallKey == "all-shelves-casts")
        BSMasterlistModalShell(
            model: model,
            title: "Official Shelves & Casts Masterlist",
            subtitle: model.techDetails
                ? "One-Click Install & Update into App Support"
                : "Install helpful Windows runtimes and optional visual passes in one click.",
            updateCount: model.shelvesMasterlistUpdateCount,
            headerActions: {
                Button(busyAll ? "Installing All…" : (pending.isEmpty ? "All Up to Date" : "Install All (\(pending.count))")) {
                    model.installAllShelvesAndCasts()
                }
                .buttonStyle(BSButtonStyle(kind: pending.isEmpty ? .secondary : .primary))
                .disabled(!model.canInstallLayers || !model.activeInstallKey.isEmpty || pending.isEmpty)
            },
            content: { BSMasterlistShelvesAndCastsSection(model: model) }
        )
    }
}

private struct BSWineInstallNoticeModal: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        VStack(spacing: 0) {
            modalHeader(title: "Building Wine 11.23 + FEX") { model.activeModal = .none }
            VStack(alignment: .leading, spacing: 12) {
                BSStatusBadge(text: "RUNNING IN BACKGROUND · ~5 MIN · HEAVY CPU", tone: .warn)
                Text("Hey, sorry about this. This progress bar should give you a rough estimate of how long this process takes.")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(BSTheme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Apologies, but your machine is gonna be on fire for about 5 minutes while we download then compile WINE and its dependencies. It's making WINE in the background and will use heavy CPU. You never have to do this again unless we update the WINE version. You can click the arrow on the side to watch the terminal, if you want to see text moving at lightspeed — or in case it breaks. Which it shouldn't. But just in case it does, the logs are right there.")
                    .font(.system(size: 13))
                    .foregroundStyle(BSTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            HStack {
                Spacer()
                Button("Okay") { model.activeModal = .none }
                    .buttonStyle(BSButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(BSTheme.bgCommand)
            .overlay(alignment: .top) { Rectangle().fill(BSTheme.borderDefault).frame(height: 1) }
        }
        .frame(width: 500)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .top) { Rectangle().fill(BSTheme.statusWarn).frame(height: 2) }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderPill, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        .shadow(color: .black.opacity(0.75), radius: 28, y: 12)
    }
}

private func modalHeader(title: String, onClose: @escaping () -> Void) -> some View {
    HStack {
        Text(title)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(BSTheme.textPrimary)
        Spacer()
        Button("✕", action: onClose)
            .buttonStyle(BSButtonStyle(kind: .icon))
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(BSTheme.bgElevated)
    .overlay(alignment: .bottom) { Rectangle().fill(BSTheme.borderDefault).frame(height: 1) }
}
