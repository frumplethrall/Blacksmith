/* BlacksmithApp/src/bs_app_selftest_ui.swift — Live Windowed Test Build modal. */
import SwiftUI

internal struct BSTestBuildModal: View {
    @ObservedObject var model: BSAppModel

    var body: some View {
        let tb = model.testBuild
        let queued = model.patrons.filter { $0.enabled && $0.testMeta.hasTest }
        VStack(spacing: 0) {
            HStack {
                Text("Blacksmith Live Test Build").font(.system(size: 14, weight: .bold)).foregroundStyle(BSTheme.textPrimary)
                Spacer()
                Button("✕") { if !tb.running { model.activeModal = .none } }.buttonStyle(BSButtonStyle(kind: .icon))
            }
            .padding(.horizontal, 16).padding(.vertical, 12).background(BSTheme.bgElevated)
            .overlay(alignment: .bottom) { Rectangle().fill(BSTheme.borderDefault).frame(height: 1) }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(tb.running ? (tb.windowed ? "Window open — cycling RGB triangles & HUDs…" : "Running headless Metal 4 self-tests…")
                                    : (tb.hasRun ? tb.summary : "Ready to test enabled Patrons in a live Blacksmith window."))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tb.running ? BSTheme.sky : (tb.passed ? BSTheme.statusOk : BSTheme.statusErrText))
                    Spacer()
                    if tb.hasRun && !tb.running { BSStatusBadge(text: tb.passed ? "PASSED" : "FAILED", tone: tb.passed ? .ok : .err) }
                }
                HStack(spacing: 6) {
                    if !tb.winGpuName.isEmpty { BSMonoPill(text: tb.winGpuName, fg: BSTheme.sky) }
                    if tb.profilerHudActive { BSStatusBadge(text: "PROFILER HUD", tone: .ok) }
                    if tb.overlayHudActive { BSStatusBadge(text: "OVERLAY HUD", tone: .ok) }
                    BSMonoPill(text: queued.isEmpty ? "Metal 4 Core Fallback" : "\(queued.count) .test Profile(s)")
                }
                if !tb.alertBody.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tb.alertTitle).font(.system(size: 12.5, weight: .bold)).foregroundStyle(BSTheme.statusErrText)
                        Text(tb.alertBody).font(.system(size: 12)).foregroundStyle(BSTheme.textPrimary)
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(BSTheme.statusErrBg)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.statusErrBorder, lineWidth: 1))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if tb.stages.isEmpty {
                            ForEach(queued) { p in
                                HStack(spacing: 8) {
                                    BSStatusBadge(text: p.testMeta.kind.uppercased(), tone: .sky)
                                    Text(p.testMeta.name.isEmpty ? p.displayName : p.testMeta.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(BSTheme.textPrimary)
                                    Text(p.testMeta.desc).font(.system(size: 11.5)).foregroundStyle(BSTheme.textSecondary).lineLimit(1)
                                    Spacer()
                                }
                            }
                            if queued.isEmpty { Text("No Patron .test profiles enabled — Test Build will verify Blacksmith Metal 4 Core directly.").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(BSTheme.textMuted) }
                        } else {
                            ForEach(tb.stages) { st in
                                HStack(spacing: 8) {
                                    BSStatusBadge(text: st.passed ? "PASS" : "FAIL", tone: st.passed ? .ok : .err)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(st.patronLabel.isEmpty ? st.capName : st.patronLabel).font(.system(size: 12, weight: .semibold)).foregroundStyle(BSTheme.textPrimary)
                                        Text("\(st.detail) · \(st.nonBlackTexels)/\(st.sampledTexels) px · \(String(format: "%.0f", st.avgFps)) fps · \(st.nibblerFaults) faults")
                                            .font(.system(size: 11, design: .monospaced)).foregroundStyle(st.passed ? BSTheme.textSecondary : BSTheme.statusErrText)
                                    }
                                    Spacer()
                                }.padding(8).background(BSTheme.bgElevated)
                                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderSubtle, lineWidth: 1))
                            }
                        }
                    }.padding(10)
                }.frame(height: 220).background(BSTheme.bgConsole)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
            }.padding(16)

            HStack(spacing: 8) {
                if tb.running { Button("Stop Test") { model.cancelTestBuildIfRunning() }.buttonStyle(BSButtonStyle(kind: .danger)) }
                else { Button("Headless Check") { model.runTestBuild(windowed: false) }.buttonStyle(BSButtonStyle(kind: .secondary)) }
                Spacer()
                if !tb.running && tb.canAutofix { Button("Fix Order & Retry") { model.autoFixBootOrder(); model.runTestBuild(windowed: tb.windowed) }.buttonStyle(BSButtonStyle(kind: .danger)) }
                Button("▶ Run Windowed Test") { model.runTestBuild(windowed: true) }.buttonStyle(BSButtonStyle(kind: .secondary)).disabled(tb.running)
                Button("Close") { model.activeModal = .none }.buttonStyle(BSButtonStyle(kind: .primary)).disabled(tb.running)
            }
            .padding(.horizontal, 16).padding(.vertical, 12).background(BSTheme.bgCommand)
            .overlay(alignment: .top) { Rectangle().fill(BSTheme.borderDefault).frame(height: 1) }
        }
        .frame(maxWidth: 680).background(BSTheme.bgPanel)
        .overlay(alignment: .top) { Rectangle().fill(BSTheme.sky).frame(height: 2) }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderPill, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd)).shadow(color: .black.opacity(0.75), radius: 28, y: 12)
    }
}
