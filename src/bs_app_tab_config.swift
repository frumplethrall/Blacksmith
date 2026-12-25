/*
 * BlacksmithApp/src/bs_app_tab_config.swift
 * Tab 08: Hot-Configurable Universal Configuration Manager.
 * Displays ONLY safe logical labels or leaf tags (never full host paths).
 */
import SwiftUI

internal struct BSConfigTab: View {
    @ObservedObject var model: BSAppModel
    @State private var hotkeysOpen: Bool = false
    @State private var primaryFoldersOpen: Bool = false
    @State private var derivedFoldersOpen: Bool = false

    private var hasAnyCustom: Bool { model.configFolders.contains(where: \.isCustom) }
    private var busySwitch: Bool {
        model.installerBusy || model.wineSetupBusy || model.notprotonSetup.busy || !model.activeInstallKey.isEmpty
    }

    private func card<C: View>(@ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(14).background(BSTheme.bgPanel)
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(model.techDetails ? "Universal Configuration Manager" : "Settings & Storage")
                                .font(.system(size: 16, weight: .bold)).foregroundStyle(BSTheme.textPrimary)
                            BSStatusBadge(text: hasAnyCustom ? "CUSTOM" : "DEFAULTS", tone: hasAnyCustom ? .warn : .ok)
                        }
                        Text(model.techDetails
                             ? "Single source of truth for BlacksmithApp, Forge, Patrons, Nibbler, Wine, and FEX. Switching a folder saves blacksmith.conf, creates missing folders, syncs Steam, and reloads live without moving or deleting existing files."
                             : "Choose where Blacksmith keeps your files, games, and shortcuts. Picking a new folder updates everything live without moving or deleting what you already have.")
                            .font(.system(size: 12)).foregroundStyle(BSTheme.textSecondary)
                    }
                    Spacer(minLength: 8)
                    Button("Reset All to Defaults") { model.resetAllConfigFolders() }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                        .disabled(!hasAnyCustom || busySwitch)
                }
                if !model.configStatusMessage.isEmpty {
                    Text(model.configStatusMessage)
                        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(BSTheme.sky)
                }
            }

            card {
                let activeName = model.sysInfo.winGpuName.isEmpty ? "Resolving…" : model.sysInfo.winGpuName
                let vramGb = model.sysInfo.winGpuVramBytes / (1024 * 1024 * 1024)
                let pciTag = model.sysInfo.winGpuVendorId != 0
                    ? String(format: "%@ · 0x%04X:0x%04X · %llu GiB", activeName, model.sysInfo.winGpuVendorId, model.sysInfo.winGpuDeviceId, vramGb)
                    : activeName
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(model.techDetails ? "Windows GPU Temper" : "Reported Windows Graphics Card")
                                .font(.system(size: 14, weight: .bold)).foregroundStyle(BSTheme.textPrimary)
                            BSStatusBadge(
                                text: model.winGpuSelection.isEmpty ? "AUTO EQUIVALENT" : "OVERRIDE",
                                tone: model.winGpuSelection.isEmpty ? .ok : .warn
                            )
                        }
                        Text(model.techDetails
                             ? "Single source of truth for the NVIDIA GPU reported to Windows games across Vulkan, Direct3D, DXGI, and upscaler Patrons."
                             : "Controls which NVIDIA graphics card Windows games see—Auto matches your Mac's Apple Silicon automatically.")
                            .font(.system(size: 11.5)).foregroundStyle(BSTheme.textSecondary)
                        BSMonoPill(text: pciTag, fg: model.winGpuSelection.isEmpty ? BSTheme.ice : BSTheme.statusWarn)
                    }
                    Spacer(minLength: 8)
                    Picker("Windows GPU Temper", selection: Binding(
                        get: { model.winGpuSelection },
                        set: { model.setWinGpuTemper($0) }
                    )) {
                        Text("Auto (Hardware Equivalent)").tag("")
                        ForEach(model.winGpuPresets) { p in
                            Text("\(p.displayName) (\(p.vramGb) GB)").tag(p.winGpuId)
                        }
                    }
                    .labelsHidden().frame(width: 240)
                    Button("Reset Auto") { model.setWinGpuTemper("") }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                        .disabled(model.winGpuSelection.isEmpty)
                }
            }

            BSCollapsibleConfigSection(
                title: "HUD & Patron Hotkeys",
                subtitle: model.techDetails
                    ? "Click Record, then press any key combination (Esc cancels). Installed Patrons declaring shortcuts appear automatically below."
                    : "Customize keyboard shortcuts for the in-game HUD, performance captures, and plugin overlays. Changes apply live while playing.",
                isExpanded: $hotkeysOpen,
                badges: {
                    BSMonoPill(text: "hotkeys.conf", fg: BSTheme.sky)
                    BSStatusBadge(text: "LIVE RELOAD", tone: .ok)
                }
            ) {
                BSHotkeysCard(model: model)
            }

            let primaryRows = model.configFolders.filter(\.isPrimary)
            let customPrimary = primaryRows.filter(\.isCustom).count
            BSCollapsibleConfigSection(
                title: "Primary Folder Locations",
                subtitle: model.techDetails
                    ? "Hot-configurable Blacksmith Data, Steam, and Prefix folders."
                    : "Choose where Blacksmith stores its files, finds Steam, or saves your Windows game folders.",
                isExpanded: $primaryFoldersOpen,
                badges: {
                    BSStatusBadge(
                        text: customPrimary > 0 ? "\(customPrimary) CUSTOM" : "\(primaryRows.count) DEFAULTS",
                        tone: customPrimary > 0 ? .warn : .sky
                    )
                }
            ) {
                ForEach(primaryRows) { row in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(row.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(BSTheme.textPrimary)
                                BSStatusBadge(text: row.isCustom ? "CUSTOM" : "DEFAULT", tone: row.isCustom ? .warn : .sky)
                            }
                            BSMonoPill(text: row.displayValue, fg: row.isCustom ? BSTheme.statusWarn : BSTheme.ice)
                        }
                        Spacer(minLength: 8)
                        Button("Choose Folder…") { model.promptChooseConfigFolder(kind: row.kind) }
                            .buttonStyle(BSButtonStyle(kind: .primary)).disabled(busySwitch)
                        Button("Reveal") { model.revealConfigFolder(kind: row.kind) }
                            .buttonStyle(BSButtonStyle(kind: .secondary))
                        Button("Reset") { model.setConfigFolder(kind: row.kind, newPath: nil) }
                            .buttonStyle(BSButtonStyle(kind: .secondary)).disabled(!row.isCustom || busySwitch)
                    }
                    .padding(12).background(BSTheme.bgElevated)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                }
            }

            let derivedRows = model.configFolders.filter { !$0.isPrimary }
            BSCollapsibleConfigSection(
                title: "Derived Managed Folders",
                subtitle: model.techDetails
                    ? "Subfolders that automatically follow your Blacksmith Folder location."
                    : "Automatic subfolders for Patrons, Shelves, Wine, and logs—they stay organized inside your main Blacksmith folder.",
                isExpanded: $derivedFoldersOpen,
                badges: { BSMonoPill(text: "\(derivedRows.count) folders", fg: BSTheme.textSecondary) }
            ) {
                ForEach(derivedRows) { row in
                    HStack(spacing: 10) {
                        Text(row.label).font(.system(size: 12.5, weight: .medium)).foregroundStyle(BSTheme.textPrimary)
                        BSMonoPill(text: row.displayValue, fg: BSTheme.textSecondary)
                        Spacer(minLength: 8)
                        Button("Reveal") { model.revealConfigFolder(kind: row.kind) }
                            .buttonStyle(BSButtonStyle(kind: .secondary))
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
}

private struct BSCollapsibleConfigSection<Badges: View, Content: View>: View {
    let title: String
    let subtitle: String
    @Binding var isExpanded: Bool
    @ViewBuilder let badges: () -> Badges
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { isExpanded.toggle() } label: {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(BSTheme.textPrimary)
                            badges()
                        }
                        Text(subtitle).font(.system(size: 11.5)).foregroundStyle(BSTheme.textSecondary)
                    }
                    Spacer(minLength: 8)
                    Text(isExpanded ? "Hide ▾" : "Show ▸")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(BSTheme.sky)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(BSTheme.bgElevated)
                        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusSm))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isExpanded {
                Rectangle().fill(BSTheme.borderSubtle).frame(height: 1)
                content()
            }
        }
        .padding(14).background(BSTheme.bgPanel)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
    }
}
