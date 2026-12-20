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
}
