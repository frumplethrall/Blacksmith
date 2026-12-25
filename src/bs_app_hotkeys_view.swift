/*
 * BlacksmithApp/src/bs_app_hotkeys_view.swift
 * Dynamic Nibbler & Profiler HUD Hotkey Recorder card (Tab 08 Config).
 *
 * Reads and persists `hotkeys.conf` strictly through `blacksmith.bsmith`
 * (`bs_shopkeep_hotkeys_*`). Active games reload changes live every ~2 seconds.
 *
 * ZERO mutable globals, ZERO unchecked `[0]` subscripts.
 */
import SwiftUI

internal struct BSHotkeysCard: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.hotkeyError.isEmpty {
                Text(model.redactHome(model.hotkeyError))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(BSTheme.statusErrText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BSTheme.statusErrBg)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.statusErrBorder, lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("BLACKSMITH HUD & NIBBLER")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(BSTheme.textMuted)
                    Spacer()
                    Button("Reset Defaults") { model.resetHotkeysToDefaults() }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                }
                ForEach(model.hotkeys) { row in
                    hotkeyRow(
                        label: row.label, keyTag: row.keyName, display: row.display,
                        isUnbound: row.isUnbound, isRec: model.recordingHotkeyId == row.hotkeyId,
                        onRecord: { model.startRecordingHotkey(row.hotkeyId) },
                        onUnbind: { model.unbindHotkey(row.hotkeyId) }
                    )
                }
            }

            if model.patronHotkeyGroups.isEmpty {
                Text("Installed Patrons that declare shortcuts automatically populate sections here.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(BSTheme.textMuted)
            } else {
                ForEach(model.patronHotkeyGroups) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(group.patronTitle.uppercased())
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(BSTheme.sky)
                            if !group.patronVersion.isEmpty {
                                BSMonoPill(text: "v\(group.patronVersion)")
                            }
                            BSStatusBadge(text: group.enabled ? "ENABLED" : "DISABLED", tone: group.enabled ? .ok : .muted)
                        }
                        .padding(.top, 4)
                        ForEach(group.rows) { row in
                            hotkeyRow(
                                label: row.label, keyTag: row.id, display: row.display,
                                isUnbound: row.isUnbound, isRec: model.recordingPatronHotkeyId == row.id,
                                onRecord: { model.startRecordingPatronHotkey(patronStem: row.patronStem, actionId: row.actionId) },
                                onUnbind: { model.unbindPatronHotkey(patronStem: row.patronStem, actionId: row.actionId) }
                            )
                        }
                    }
                }
            }

            if model.techDetails {
                Text("Config: \(model.displayPath(model.hotkeysConfPath))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(BSTheme.textMuted)
            }
        }
        .onDisappear {
            model.cancelHotkeyRecording()
        }
    }

    private func hotkeyRow(label: String, keyTag: String, display: String, isUnbound: Bool, isRec: Bool,
                           onRecord: @escaping () -> Void, onUnbind: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(BSTheme.textPrimary)
                if model.techDetails {
                    Text("key=\(keyTag)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(BSTheme.textMuted)
                }
            }
            Spacer(minLength: 8)
            Text(isRec ? "Press shortcut (Esc to cancel)…" : display)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(isRec ? BSTheme.iceBright : (isUnbound ? BSTheme.textMuted : BSTheme.sky))
                .padding(.horizontal, 10).padding(.vertical, 5).frame(minWidth: 120)
                .background(isRec ? BSTheme.bgRowSelected : BSTheme.bgMonoPill)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(isRec ? BSTheme.sky : BSTheme.borderPill, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusSm))
            if isRec {
                Button("Cancel") { model.cancelHotkeyRecording() }.buttonStyle(BSButtonStyle(kind: .secondary))
            } else {
                Button("Record", action: onRecord).buttonStyle(BSButtonStyle(kind: .primary))
            }
            Button("Unbind", action: onUnbind).buttonStyle(BSButtonStyle(kind: .secondary)).disabled(isUnbound || isRec)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(isRec ? BSTheme.bgElevated : BSTheme.bgCanvas)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(isRec ? BSTheme.sky : BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
    }
}
