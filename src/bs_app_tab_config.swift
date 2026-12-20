/*
 * BlacksmithApp/src/bs_app_tab_config.swift
 * Tab 09: Hot-Configurable Universal Configuration Manager.
 * Displays ONLY safe logical labels or leaf tags (never full host paths).
 */
import SwiftUI

internal struct BSConfigTab: View {
    @ObservedObject var model: BSAppModel

    private var hasAnyCustom: Bool { model.configFolders.contains(where: \.isCustom) }
    private var busySwitch: Bool { model.installerBusy || model.wineSetupBusy || model.notprotonSetup.busy }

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
                            Text("Universal Configuration Manager")
                                .font(.system(size: 16, weight: .bold)).foregroundStyle(BSTheme.textPrimary)
                            BSStatusBadge(text: hasAnyCustom ? "CUSTOM" : "DEFAULTS", tone: hasAnyCustom ? .warn : .ok)
                        }
                        Text("Single source of truth for BlacksmithApp, Forge, Patrons, Nibbler, Wine, and FEX. Switching a folder saves blacksmith.conf, creates missing folders, syncs Steam, and reloads live without moving or deleting existing files.")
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
                Text("PRIMARY FOLDER LOCATIONS (HOT-CONFIGURABLE)")
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(BSTheme.textMuted)
                ForEach(model.configFolders.filter(\.isPrimary)) { row in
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

            card {
                Text("DERIVED MANAGED FOLDERS (FOLLOW BLACKSMITH FOLDER LOCATION)")
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(BSTheme.textMuted)
                ForEach(model.configFolders.filter { !$0.isPrimary }) { row in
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
