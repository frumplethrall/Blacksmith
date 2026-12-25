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
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Nibbler & Profiler HUD Hotkeys")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(BSTheme.textPrimary)
                        BSMonoPill(text: "hotkeys.conf", fg: BSTheme.sky)
                        BSStatusBadge(text: "LIVE RELOAD", tone: .ok)
                    }
                    Text("Click Record, then press any key combination (Esc cancels). Saved atomically and hot-reloaded mid-game by blacksmith.bsmith without restarting.")
                        .font(.system(size: 12))
                        .foregroundStyle(BSTheme.textSecondary)
                }
                Spacer(minLength: 8)
                Button("Reset Defaults") {
                    model.resetHotkeysToDefaults()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
            }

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

            VStack(spacing: 6) {
                ForEach(model.hotkeys) { row in
                    let isRec = (model.recordingHotkeyId == row.hotkeyId)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.label)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(BSTheme.textPrimary)
                            if model.techDetails {
                                Text("key=\(row.keyName)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(BSTheme.textMuted)
                            }
                        }
                        Spacer(minLength: 8)

                        Text(isRec ? "Press shortcut (Esc to cancel)…" : row.display)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isRec ? BSTheme.iceBright : (row.isUnbound ? BSTheme.textMuted : BSTheme.sky))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .frame(minWidth: 120)
                            .background(isRec ? BSTheme.bgRowSelected : BSTheme.bgMonoPill)
                            .overlay(
                                RoundedRectangle(cornerRadius: BSTheme.radiusSm)
                                    .stroke(isRec ? BSTheme.sky : BSTheme.borderPill, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusSm))

                        if isRec {
                            Button("Cancel") {
                                model.cancelHotkeyRecording()
                            }
                            .buttonStyle(BSButtonStyle(kind: .secondary))
                        } else {
                            Button("Record") {
                                model.startRecordingHotkey(row.hotkeyId)
                            }
                            .buttonStyle(BSButtonStyle(kind: .primary))
                        }

                        Button("Unbind") {
                            model.unbindHotkey(row.hotkeyId)
                        }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                        .disabled(row.isUnbound || isRec)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(isRec ? BSTheme.bgElevated : BSTheme.bgCanvas)
                    .overlay(
                        RoundedRectangle(cornerRadius: BSTheme.radiusMd)
                            .stroke(isRec ? BSTheme.sky : BSTheme.borderDefault, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
                }
            }

            if model.techDetails {
                Text("Config: \(model.displayPath(model.hotkeysConfPath))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(BSTheme.textMuted)
            }
        }
        .padding(14)
        .background(BSTheme.bgPanel)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        .onDisappear {
            model.cancelHotkeyRecording()
        }
    }
}
