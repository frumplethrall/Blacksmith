/*
 * BlacksmithApp/src/bs_app_temper_view.swift
 * Live Hardware-Family Temper Inspector & Developer Override UI (Tab 09).
 *
 * Displays the active Apple Silicon Temper profile resolved straight from
 * `blacksmith.bsmith` ("forge.temper.v1" / bs_host_get_temper_profile), lets
 * developers test downward-clamped Apple Silicon presets or custom `.temper`
 * files live, and visualizes all 24 canonical hardware feature fences.
 *
 * ZERO hardcoded chip tables, ZERO mutable globals (no stored static arrays),
 * ZERO unchecked `[0]` subscripts.
 */
import SwiftUI

internal enum BSTemperFeatStatus {
    case nativeHw
    case swEmulate
    case fencedOff
    case unsupported

    var badgeText: String {
        switch self {
        case .nativeHw: return "HW"
        case .swEmulate: return "SW"
        case .fencedOff: return "FENCED"
        case .unsupported: return "OFF"
        }
    }

    var badgeTone: BSBadgeTone {
        switch self {
        case .nativeHw: return .ok
        case .swEmulate: return .sky
        case .fencedOff: return .warn
        case .unsupported: return .muted
        }
    }
}

internal enum BSTemperFeature: UInt32, CaseIterable, Identifiable {
    case raytracingApi = 0
    case raytracingHw = 1
    case rtFromRender = 2
    case meshShaders = 3
    case dynamicCaching = 4
    case tensorNeural = 5
    case placementSparse = 6
    case sparseResources = 7
    case tileShaders = 8
    case imageblocks = 9
    case vrs = 10
    case multiview = 11
    case bcCompression = 12
    case float32Filter = 13
    case float32Msaa = 14
    case barycentrics = 15
    case pullModelInterp = 16
    case funcPtrs = 17
    case dynLibs = 18
    case atomicFloat = 19
    case atomicU64MinMax = 20
    case rgbTexBuf = 21
    case metal41 = 22
    case alpha0BorderErrata = 23

    var id: UInt32 { rawValue }

    var label: String {
        switch self {
        case .raytracingApi: return "Ray Tracing API"
        case .raytracingHw: return "HW RT Cores"
        case .rtFromRender: return "RT From Render"
        case .meshShaders: return "Mesh Shaders"
        case .dynamicCaching: return "Dynamic Caching"
        case .tensorNeural: return "Neural / Tensor"
        case .placementSparse: return "Placement Sparse"
        case .sparseResources: return "Sparse Resources"
        case .tileShaders: return "Tile Shaders"
        case .imageblocks: return "TBDR Imageblocks"
        case .vrs: return "Variable Rate Shading"
        case .multiview: return "Multiview / Amp"
        case .bcCompression: return "BC1-BC7 Decomp"
        case .float32Filter: return "Float32 Filtering"
        case .float32Msaa: return "Float32 MSAA"
        case .barycentrics: return "Barycentrics"
        case .pullModelInterp: return "Pull-Model Interp"
        case .funcPtrs: return "Visible Func Tables"
        case .dynLibs: return "Dynamic Libraries"
        case .atomicFloat: return "Atomic Float"
        case .atomicU64MinMax: return "Atomic U64 Min/Max"
        case .rgbTexBuf: return "RGB Tex Buffers"
        case .metal41: return "Metal 4.1"
        case .alpha0BorderErrata: return "Alpha0 Border Errata"
        }
    }

    func status(in sys: BSAppSysInfo) -> BSTemperFeatStatus {
        let bit: UInt64 = 1 << UInt64(rawValue)
        if (sys.temperHwFeatures & bit) != 0 { return .nativeHw }
        if (sys.temperSwEmulFeatures & bit) != 0 { return .swEmulate }
        if (sys.temperFencedOffFeatures & bit) != 0 { return .fencedOff }
        return .unsupported
    }
}

internal struct BSTemperPanel: View {
    @ObservedObject var model: BSAppModel

    private var sys: BSAppSysInfo { model.sysInfo }

    private var isCustomPathOverride: Bool {
        let ov = model.devFlags.temperOverride
        return !ov.isEmpty && !model.temperPresets.contains(where: { $0.temperId == ov })
    }

    private var coreSummary: String {
        var parts: [String] = []
        if sys.superCores > 0 { parts.append("\(sys.superCores)S") }
        if sys.pCores > 0 { parts.append("\(sys.pCores)P") }
        if sys.effCores > 0 { parts.append("\(sys.effCores)E") }
        return parts.isEmpty ? "\(sys.logicalCPUs) logical" : parts.joined(separator: " + ")
    }

    private var maxBufLabel: String {
        let mib = sys.maxBufferBytes / (1024 * 1024)
        if mib >= 1024 {
            return String(format: "%.1f GiB", Double(mib) / 1024.0)
        }
        return mib > 0 ? "\(mib) MiB" : "—"
    }

    private var workingSetLabel: String {
        let mib = sys.recommendedWorkingSet / (1024 * 1024)
        if mib >= 1024 {
            return String(format: "%.1f GiB", Double(mib) / 1024.0)
        }
        return mib > 0 ? "\(mib) MiB" : "—"
    }

    var body: some View {
        let activeId = sys.temperId.isEmpty ? "probing" : sys.temperId
        let fencedCount = sys.temperFencedOffFeatures.nonzeroBitCount
        let swCount = sys.temperSwEmulFeatures.nonzeroBitCount
        let hwCount = sys.temperHwFeatures.nonzeroBitCount

        VStack(alignment: .leading, spacing: 12) {
            // Header + Live Override Picker
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Hardware Temper & Feature Fences")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(BSTheme.textPrimary)
                        BSMonoPill(text: activeId, fg: sys.temperIsOverridden ? BSTheme.statusWarn : BSTheme.sky)
                        BSStatusBadge(
                            text: sys.temperIsOverridden ? "DEV OVERRIDE" : "LIVE AUTO-DETECT",
                            tone: sys.temperIsOverridden ? .warn : .ok
                        )
                    }
                    Text(
                        sys.temperIsOverridden
                            ? "Downward-clamped via BLACKSMITH_TEMPER=\(model.displayPath(sys.overrideSpec)) · Core enforces limits & fences at boot (never over-claims host silicon)."
                            : "Auto-detected from live macOS sysctl + Metal 4 device probe and exposed to Patrons through forge.temper.v1."
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(BSTheme.textSecondary)
                    if !sys.winGpuName.isEmpty {
                        let wgText = String(format: "Windows GPU: %@ (0x%04X:0x%04X · %llu GiB)", sys.winGpuName,
                                            sys.winGpuVendorId, sys.winGpuDeviceId, sys.winGpuVramBytes / (1024 * 1024 * 1024))
                        HStack(spacing: 6) {
                            BSMonoPill(text: wgText, fg: sys.winGpuIsOverridden ? BSTheme.statusWarn : BSTheme.ice)
                            BSStatusBadge(text: sys.winGpuIsOverridden ? "GPU OVERRIDE" : "AUTO EQUIVALENT",
                                          tone: sys.winGpuIsOverridden ? .warn : .sky)
                        }
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Picker("Target Temper", selection: Binding(
                        get: { model.devFlags.temperOverride },
                        set: { model.setTemperOverride($0) }
                    )) {
                        Text("Auto-Detect (Live Hardware)").tag("")
                        ForEach(model.temperPresets) { p in
                            Text("\(p.displayName) · Apple\(p.appleGpuFamily) (\(p.temperId))")
                                .tag(p.temperId)
                        }
                        if isCustomPathOverride {
                            Text("Custom: \(model.displayPath(model.devFlags.temperOverride))")
                                .tag(model.devFlags.temperOverride)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 265)

                    Button("Load .temper…") {
                        model.promptSelectTemperFilePanel()
                    }
                    .buttonStyle(BSButtonStyle(kind: .secondary))

                    if !model.devFlags.temperOverride.isEmpty {
                        Button("Reset Live") {
                            model.setTemperOverride("")
                        }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                    }
                }
            }

            // Clamped Hardware Specs Strip
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                temperSpecTile(
                    label: "Target Silicon",
                    value: sys.chipName.isEmpty ? sys.cpuBrand : sys.chipName,
                    sub: "\(sys.modelId.isEmpty ? "Apple Silicon" : sys.modelId) · \(sys.gpuArch.isEmpty ? "Apple\(sys.gpuFamily)" : sys.gpuArch)"
                )
                temperSpecTile(
                    label: "CPU Clusters & UMA",
                    value: "\(coreSummary) · \(sys.ramGB) GB",
                    sub: "Apple\(sys.gpuFamily) · \(sys.logicalCPUs) logical threads"
                )
                temperSpecTile(
                    label: "Buffer & Working Set",
                    value: "Max \(maxBufLabel)",
                    sub: "Working set: \(workingSetLabel)"
                )
                temperSpecTile(
                    label: "Textures & TBDR Tile",
                    value: "\(sys.maxTexDim2D)px 2D · \(sys.maxTexDim3D)px 3D",
                    sub: "\(sys.maxColorBppPerSample) B/px · \(sys.maxTileKiB) KiB SRAM · \(sys.maxTexArrayLayers) layers"
                )
            }

            // Feature Fence Matrix
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text("FEATURE FENCE MATRIX (24 HARDWARE FLAGS)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(BSTheme.textMuted)
                    Spacer()
                    BSStatusBadge(text: "HW: \(hwCount)", tone: .ok)
                    BSStatusBadge(text: "SW: \(swCount)", tone: .sky)
                    BSStatusBadge(text: "FENCED: \(fencedCount)", tone: fencedCount > 0 ? .warn : .muted)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(BSTemperFeature.allCases) { feat in
                        let st = feat.status(in: sys)
                        HStack(spacing: 6) {
                            Text(feat.label)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(st == .unsupported ? BSTheme.textMuted : BSTheme.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            BSStatusBadge(text: st.badgeText, tone: st.badgeTone)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(BSTheme.bgCanvas)
                        .overlay(
                            RoundedRectangle(cornerRadius: BSTheme.radiusSm)
                                .stroke(st == .fencedOff ? BSTheme.statusWarnBorder : BSTheme.borderSubtle, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusSm))
                    }
                }
            }
        }
        .padding(16)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .leading) {
            Rectangle().fill(sys.temperIsOverridden ? BSTheme.statusWarn : BSTheme.sky).frame(width: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
    }

    private func temperSpecTile(label: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(BSTheme.textMuted)
            Text(value)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(BSTheme.textPrimary)
                .lineLimit(1)
            Text(sub)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(BSTheme.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(BSTheme.bgCanvas)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderSubtle, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusSm))
    }
}
