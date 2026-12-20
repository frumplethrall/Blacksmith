/*
 * BlacksmithApp/src/bs_app_selftest.swift
 * MainActor Test Build controller: reads Patron .test specs, runs preflight
 * dependency validation, spawns the isolated --test-build-window child process,
 * parses the showcase report, and shows natural conversational NSAlerts.
 */
import AppKit
import BsAppC
import Foundation

internal struct BSTestBuildStageRow: Identifiable, Equatable {
    let id: Int
    let capName: String
    let patronLabel: String
    let depName: String
    let detail: String
    let passed: Bool
    let errKind: UInt32
    let avgFps: Float
    let sampledTexels: UInt32
    let nonBlackTexels: UInt32
    let nanTexels: UInt32
    let infTexels: UInt32
    let nibblerFaults: UInt32
}

internal struct BSTestBuildState: Equatable {
    var running: Bool = false
    var hasRun: Bool = false
    var windowed: Bool = true
    var passed: Bool = false
    var overlayHudActive: Bool = false
    var profilerHudActive: Bool = false
    var winGpuName: String = ""
    var summary: String = ""
    var alertTitle: String = ""
    var alertBody: String = ""
    var canAutofix: Bool = false
    var stages: [BSTestBuildStageRow] = []
}

internal struct BSPatronTestMeta: Equatable {
    var hasTest: Bool = false
    var kind: String = ""
    var name: String = ""
    var cap: String = ""
    var desc: String = ""
    var stageMs: UInt32 = 0
    var showHuds: Bool = true
}

extension BSAppModel {
    internal static func readPatronTestMeta(_ raw: UnsafePointer<bs_app_patron_item_t>) -> BSPatronTestMeta {
        guard raw.pointee.has_test != 0 else { return BSPatronTestMeta() }
        let base = UnsafeRawPointer(raw)
        let kOff = MemoryLayout<bs_app_patron_item_t>.offset(of: \.test_kind) ?? 0
        let nOff = MemoryLayout<bs_app_patron_item_t>.offset(of: \.test_name) ?? 0
        let cOff = MemoryLayout<bs_app_patron_item_t>.offset(of: \.test_cap) ?? 0
        let dOff = MemoryLayout<bs_app_patron_item_t>.offset(of: \.test_desc) ?? 0
        return BSPatronTestMeta(
            hasTest: true,
            kind: appReadBoundedCString(base, offset: kOff, maxLen: 24),
            name: appReadBoundedCString(base, offset: nOff, maxLen: 64),
            cap: appReadBoundedCString(base, offset: cOff, maxLen: 64),
            desc: appReadBoundedCString(base, offset: dOff, maxLen: 160),
            stageMs: raw.pointee.test_stage_ms,
            showHuds: raw.pointee.test_show_huds != 0
        )
    }

    internal static func readAlertStrings(_ alert: bs_app_selftest_alert_t) -> (title: String, body: String) {
        var copy = alert
        return withUnsafeBytes(of: &copy) { buf in
            guard let base = buf.baseAddress else { return ("Test Build Error", "Something went wrong.") }
            let tOff = MemoryLayout<bs_app_selftest_alert_t>.offset(of: \.title) ?? 0
            let bOff = MemoryLayout<bs_app_selftest_alert_t>.offset(of: \.body) ?? 0
            return (appReadBoundedCString(base, offset: tOff, maxLen: 96),
                    appReadBoundedCString(base, offset: bOff, maxLen: 384))
        }
    }

    internal static func parseShowcaseReport(_ raw: UnsafePointer<bs_selftest_showcase_report_t>,
                                             windowed: Bool, exitOk: Bool) -> BSTestBuildState {
        let base = UnsafeRawPointer(raw)
        let gpuOff = MemoryLayout<bs_selftest_showcase_report_t>.offset(of: \.win_gpu_name) ?? 0
        let sumOff = MemoryLayout<bs_selftest_showcase_report_t>.offset(of: \.summary) ?? 0
        let stBase = base.advanced(by: MemoryLayout<bs_selftest_showcase_report_t>.offset(of: \.stages) ?? 0)
        let stStride = MemoryLayout<bs_selftest_gfx_stage_result_t>.stride
        let capO = MemoryLayout<bs_selftest_gfx_stage_result_t>.offset(of: \.cap_name) ?? 0
        let labO = MemoryLayout<bs_selftest_gfx_stage_result_t>.offset(of: \.patron_label) ?? 0
        let depO = MemoryLayout<bs_selftest_gfx_stage_result_t>.offset(of: \.dep_name) ?? 0
        let detO = MemoryLayout<bs_selftest_gfx_stage_result_t>.offset(of: \.detail) ?? 0
        var rows: [BSTestBuildStageRow] = []
        for i in 0..<min(Int(raw.pointee.stage_count), Int(BS_SELFTEST_MAX_STAGES)) {
            let sp = stBase.advanced(by: i * stStride)
            let st = sp.assumingMemoryBound(to: bs_selftest_gfx_stage_result_t.self).pointee
            rows.append(BSTestBuildStageRow(
                id: i, capName: appReadBoundedCString(sp, offset: capO, maxLen: 64),
                patronLabel: appReadBoundedCString(sp, offset: labO, maxLen: 64),
                depName: appReadBoundedCString(sp, offset: depO, maxLen: 64),
                detail: appReadBoundedCString(sp, offset: detO, maxLen: 160),
                passed: st.passed != 0, errKind: st.err_kind, avgFps: st.avg_fps,
                sampledTexels: st.sampled_texels, nonBlackTexels: st.non_black_texels,
                nanTexels: st.nan_texels, infTexels: st.inf_texels, nibblerFaults: st.nibbler_faults))
        }
        return BSTestBuildState(
            running: false, hasRun: true, windowed: windowed, passed: raw.pointee.passed != 0 && exitOk,
            overlayHudActive: raw.pointee.overlay_hud_active != 0,
            profilerHudActive: raw.pointee.profiler_hud_active != 0,
            winGpuName: appReadBoundedCString(base, offset: gpuOff, maxLen: 64),
            summary: appReadBoundedCString(base, offset: sumOff, maxLen: 192), stages: rows)
    }

    internal func presentTestBuildAlert(_ rawAlert: bs_app_selftest_alert_t, onAutoFixRetry: (() -> Void)? = nil) {
        let txt = Self.readAlertStrings(rawAlert)
        let alert = NSAlert()
        alert.alertStyle = (rawAlert.can_autofix != 0 || rawAlert.err_kind == BS_SELFTEST_ERR_MISSING_DEP.rawValue) ? .warning : .critical
        alert.messageText = txt.title
        alert.informativeText = txt.body
        if rawAlert.can_autofix != 0 {
            alert.addButton(withTitle: "Fix Boot Order & Retry")
            alert.addButton(withTitle: "Open Boot Order")
            alert.addButton(withTitle: "Cancel")
            let resp = alert.runModal()
            if resp == .alertFirstButtonReturn { autoFixBootOrder(); onAutoFixRetry?() }
            else if resp == .alertSecondButtonReturn { activeModal = .none; activeTab = .boot }
        } else if rawAlert.err_kind == BS_SELFTEST_ERR_MISSING_DEP.rawValue {
            alert.addButton(withTitle: "Open Patrons")
            alert.addButton(withTitle: "OK")
            if alert.runModal() == .alertFirstButtonReturn { activeModal = .none; activeTab = .catalog }
        } else {
            alert.addButton(withTitle: "OK")
            _ = alert.runModal()
        }
    }
}
