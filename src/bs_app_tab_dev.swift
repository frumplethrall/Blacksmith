/*
 * BlacksmithApp/src/bs_app_tab_dev.swift
 * Tab 09: Developer & Out-of-Tree Patron SDK (unlocked when Technical Details is ON).
 *
 * Wired 100% to pure-C23 `bs_app_dev_*` backed by `blacksmith.bsmith`:
 *   - Real SDK probe, atomic install/verify/uninstall to ~/Library/Application Support/Blacksmith/SDK
 *   - Real Mach-O sealed-symbol & codesign audit (otool + nm -gU + codesign)
 *   - Compile-time Forge C23 Doorway Registry (10 contracts, live sizeof)
 *   - Real dev_flags.conf persistence & live Pre-Flight env bridge
 *
 * ZERO mutable globals, ZERO unchecked `[0]` subscripts, ZERO direct FileManager/POSIX.
 */
import AppKit
import SwiftUI

internal struct BSDeveloperTab: View {
    @ObservedObject var model: BSAppModel

    private var sdkPathRaw: String {
        model.sdkInfo.installPath.isEmpty ? model.sdkDir : model.sdkInfo.installPath
    }

    private var sdkPathDisplay: String {
        model.displayPath(sdkPathRaw)
    }

    private var sdkSizeLabel: String {
        let mb = Double(model.sdkInfo.totalBytes) / (1024.0 * 1024.0)
        return mb >= 0.1 ? String(format: "%.1f MB", mb) : "—"
    }

    private var buildCommandString: String {
        let sdk = model.shellPath(sdkPathRaw)
        return "clang -arch arm64 -O2 -std=c23 -fPIC -fvisibility=hidden -bundle " +
            "-I\"\(sdk)/include\" -DBS_PATRON_ENTRY_FN=p_custom_get_contract_v1 " +
            "\"\(sdk)/share/p_plugin_entry.c\" my_patron.c \"\(sdk)/lib/blacksmith.bsmith\" " +
            "-Wl,-exported_symbols_list,\"\(sdk)/share/p_plugin_entry.exp\" " +
            "-Wl,-rpath,\"\(sdk)/lib\" -Wl,-rpath,@loader_path/../../../../Runtime/bin -o custom.bundle && " +
            "\"\(sdk)/bin/bs-patron-pack\" --name custom --title \"Custom Patron\" --version 0.1.0.0 --min-sdk \(model.sdkInfo.version) --provides feature.custom --bin custom.bundle --out custom.patron"
    }

    private func clientsForDoorway(_ doorway: String) -> String {
        var matched: [String] = []
        for p in model.patrons {
            let caps = p.provides.joined(separator: " ")
            switch doorway {
            case "forge.resource.v1":
                if caps.contains("driver.vk") || caps.contains("driver.gdi") || caps.contains("feature.overlay") {
                    matched.append(p.stem)
                }
            case "forge.frame.v1":
                if caps.contains("driver.vk") || caps.contains("driver.d3d") || caps.contains("polish.") {
                    matched.append(p.stem)
                }
            case "forge.shader.v1", "forge.pso.v1", "forge.binding.v1":
                if caps.contains("driver.vk") { matched.append(p.stem) }
            case "forge.polish.v1":
                if caps.contains("polish.") || caps.contains("driver.vk") { matched.append(p.stem) }
            case "forge.sync.v1", "forge.display.v1":
                if caps.contains("driver.vk") || caps.contains("driver.display") { matched.append(p.stem) }
            case "host.window.v1":
                if caps.contains("feature.overlay") || caps.contains("driver.gdi") || caps.contains("driver.display") {
                    matched.append(p.stem)
                }
            case "forge.audio.v1":
                if caps.contains("audio.") { matched.append(p.stem) }
            case "forge.temper.v1", "forge.config.v1":
                return "All Patrons"
            default:
                break
            }
        }
        if !matched.isEmpty {
            return matched.joined(separator: ", ")
        }
        switch doorway {
        case "forge.resource.v1": return "vk, gdi, overlay"
        case "forge.frame.v1": return "vk, dxvk, vkd3d"
        case "forge.shader.v1", "forge.pso.v1", "forge.binding.v1": return "vk (any driver)"
        case "forge.polish.v1": return "xess, fsr, dlss"
        case "forge.sync.v1": return "vk, vkd3d"
        case "forge.display.v1": return "vk, display"
        case "forge.audio.v1": return "CoreAudio Patrons"
        case "forge.temper.v1", "forge.config.v1": return "All Patrons"
        case "host.window.v1": return "overlay, gdi, display"
        default: return "Any Patron"
        }
    }

    var body: some View {
        BSSectionHeader(kicker: "Out-of-Tree Patron SDK & Host Spine Internals", title: "Developer & SDK") {
            HStack(spacing: 8) {
                Button("Scaffold Patron C23…") {
                    model.openScaffoldModal()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))

                Button(model.symBusy ? "Verifying…" : "Verify Sealed Symbols") {
                    model.verifySealedSymbolsAsync()
                }
                .buttonStyle(BSButtonStyle(kind: .secondary))
                .disabled(model.symBusy)
            }
        }

        // Live Mach-O Verification Result Banner (when run)
        if let rep = model.symReport {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        BSStatusBadge(text: rep.passed ? "SEALED OK" : "AUDIT FAILED", tone: rep.passed ? .ok : .err)
                        Text(rep.summary)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(rep.passed ? BSTheme.textPrimary : BSTheme.statusErrText)
                    }
                    HStack(spacing: 12) {
                        Text("MH_DYLIB: \(rep.dylibOk ? "PASS" : "FAIL")")
                        Text("System-Only Deps: \(rep.depsOk ? "PASS" : "FAIL")")
                        Text("Codesign Strict: \(rep.codesignOk ? "PASS" : "FAIL")")
                        if !rep.hostUuid.isEmpty {
                            Text("LC_UUID: \(rep.hostUuid)")
                        }
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(BSTheme.textSecondary)
                }
                Spacer()
                Button("✕") { model.symReport = nil }
                    .buttonStyle(BSButtonStyle(kind: .icon))
            }
            .padding(12)
            .background(rep.passed ? BSTheme.statusOkBg : BSTheme.statusErrBg)
            .overlay(alignment: .leading) {
                Rectangle().fill(rep.passed ? BSTheme.statusOk : BSTheme.statusErr).frame(width: 4)
            }
            .overlay(
                RoundedRectangle(cornerRadius: BSTheme.radiusMd)
                    .stroke(rep.passed ? BSTheme.statusOkBorder : BSTheme.statusErrBorder, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }

        // 4 Live Developer Telemetry Cards
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
            BSTelemetryCard(
                label: "Patron SDK Status",
                value: model.sdkInfo.installed ? "Installed (v\(model.sdkInfo.version))" : "Not Installed",
                sub: sdkPathDisplay,
                accent: model.sdkInfo.installed ? BSTheme.statusOk : BSTheme.sky
            )
            BSTelemetryCard(
                label: "Host Binary",
                value: "blacksmith.bsmith",
                sub: model.sdkInfo.hostUuid.isEmpty ? "Probing Mach-O LC_UUID…" : "UUID: \(model.sdkInfo.hostUuid)",
                accent: BSTheme.cobaltBright
            )
            BSTelemetryCard(
                label: "ABI Contract",
                value: "Core v\(model.hostVersion) · Gen \(model.hostAbiGen)",
                sub: "Forge ABI v\(model.sdkInfo.abiVersion) · \(model.doorways.count) Doorways · \(model.hostSupportWindow)-Gen Window",
                accent: BSTheme.sky
            )
            BSTelemetryCard(
                label: "Apple Silicon / Metal 4",
                value: model.sysInfo.gpuFamily > 0
                    ? "Apple\(model.sysInfo.gpuFamily) · Metal \(model.sysInfo.metal41Ready ? "4.1" : (model.sysInfo.metal4Ready ? "4.0" : "3"))"
                    : "Probing Hardware…",
                sub: model.sysInfo.gpuFamily > 0
                    ? "\(model.sysInfo.maxArgTexs) tex / \(model.sysInfo.maxArgBufs) buf · \(model.sysInfo.maxTileKiB) KiB Tile SRAM"
                    : model.sysInfo.cpuBrand,
                accent: BSTheme.statusOk
            )
        }

        // Primary SDK Installation Panel
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("Blacksmith Out-of-Tree Patron SDK")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(BSTheme.textPrimary)
                        BSMonoPill(text: "v\(model.sdkInfo.version) · \(sdkSizeLabel) · \(model.sdkInfo.headerCount) headers")
                        BSStatusBadge(
                            text: model.sdkInfo.installed ? "INSTALLED" : "NOT INSTALLED",
                            tone: model.sdkInfo.installed ? .ok : .warn
                        )
                    }
                    Text("Installs frozen Pure-C23 headers (bs_abi_*.h, bs_forge_*.h, bs_bellows_*.h), sealed blacksmith.bsmith + blacksmith_vk_khronos.bsmith link targets, p_plugin_entry.{c,exp}, blacksmith-sdk.mk, blacksmith-sdk.pc, and bs-patron-pack so independent Patron repos build strictly against the ABI wall.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(BSTheme.textSecondary)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    if let sdkUpd = model.sdkUpdateItem {
                        let busy = (model.activeInstallKey == sdkUpd.uniqueKey)
                        Button(busy ? "Downloading SDK…" : (sdkUpd.updateAvailable ? "Update SDK v\(sdkUpd.remoteVer)" : (model.sdkInfo.installed ? "Download SDK v\(sdkUpd.remoteVer)" : "Install SDK v\(sdkUpd.remoteVer)"))) {
                            model.installUpdateItem(sdkUpd)
                        }
                        .buttonStyle(BSButtonStyle(kind: (sdkUpd.updateAvailable || !model.sdkInfo.installed) ? .primary : .secondary))
                        .disabled(model.sdkBusy || !model.activeInstallKey.isEmpty)
                    }
                    if !model.sdkInfo.installed {
                        Button(model.sdkBusy ? "Installing SDK…" : "Import Local SDK…") {
                            model.installOrReinstallSdk()
                        }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                        .disabled(model.sdkBusy)
                    } else {
                        Button(model.sdkBusy ? "Verifying…" : "Verify SDK") {
                            model.installOrReinstallSdk()
                        }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                        .disabled(model.sdkBusy)

                        Button("Reveal in Finder") {
                            model.revealSdkInFinder()
                        }
                        .buttonStyle(BSButtonStyle(kind: .secondary))

                        Button("Uninstall SDK") {
                            model.uninstallSdk()
                        }
                        .buttonStyle(BSButtonStyle(kind: .danger))
                        .disabled(model.sdkBusy)
                    }
                }
            }

            if model.sdkBusy || !model.sdkStatusMessage.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if !model.sdkStatusMessage.isEmpty {
                        Text(model.redactHome(model.sdkStatusMessage))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(BSTheme.sky)
                    }
                    if model.sdkBusy {
                        ProgressView()
                            .progressViewStyle(.linear)
                            .tint(BSTheme.sky)
                    }
                }
            }

            // Copyable Out-of-Tree Clang + bs-patron-pack Command
            VStack(alignment: .leading, spacing: 5) {
                Text("OUT-OF-TREE CLANG & BS-PATRON-PACK COMMAND")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(BSTheme.textMuted)
                HStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(buildCommandString)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(BSTheme.iceBright)
                            .textSelection(.enabled)
                            .lineLimit(1)
                    }
                    Button("Copy Flags") {
                        model.copyToClipboard(buildCommandString, toast: "Copied SDK clang & bs-patron-pack command to clipboard")
                    }
                    .buttonStyle(BSButtonStyle(kind: .secondary))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(BSTheme.bgConsole)
                .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusSm))
            }
        }
        .padding(16)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .leading) {
            Rectangle().fill(model.sdkInfo.installed ? BSTheme.statusOk : BSTheme.sky).frame(width: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))

        // Live Hardware-Family Temper Inspector & Developer Override Panel
        BSTemperPanel(model: model)

        // Two-Column: Forge C23 Doorways Registry + Spine Diagnostics Overrides
        HStack(alignment: .top, spacing: 12) {
            // Left: Forge C23 Doorway Registry Table
            VStack(spacing: 0) {
                HStack {
                    Text("FORGE C23 DOORWAY REGISTRY (\(model.doorways.count) CONTRACTS)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(BSTheme.ice)
                    Spacer()
                    BSStatusBadge(text: "SEALED", tone: .ok)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(BSTheme.bgPanel)
                .overlay(alignment: .bottom) { Rectangle().fill(BSTheme.borderDefault).frame(height: 1) }

                HStack(spacing: 8) {
                    Text("DOORWAY").frame(width: 132, alignment: .leading)
                    Text("OWNING BOX / LANE").frame(maxWidth: .infinity, alignment: .leading)
                    Text("SIZE").frame(width: 54, alignment: .trailing)
                    Text("CLIENTS").frame(width: 106, alignment: .leading)
                }
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(BSTheme.textMuted)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(BSTheme.bgElevated)
                .overlay(alignment: .bottom) { Rectangle().fill(BSTheme.borderDefault).frame(height: 1) }

                ForEach(model.doorways) { d in
                    HStack(spacing: 8) {
                        Text(d.name)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(BSTheme.sky)
                            .lineLimit(1)
                            .frame(width: 132, alignment: .leading)
                        Text(d.owner)
                            .font(.system(size: 11.5))
                            .foregroundStyle(BSTheme.textPrimary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(d.structBytes)B")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(BSTheme.textMuted)
                            .monospacedDigit()
                            .frame(width: 54, alignment: .trailing)
                        Text(clientsForDoorway(d.name))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(BSTheme.textSecondary)
                            .lineLimit(1)
                            .frame(width: 106, alignment: .leading)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) { Rectangle().fill(BSTheme.borderSubtle).frame(height: 1) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(BSTheme.bgPanel)
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))

            // Right: Spine Diagnostics & Environment Overrides
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("SPINE DIAGNOSTICS & ENV OVERRIDES")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(BSTheme.ice)
                    Spacer()
                    BSMonoPill(text: "dev_flags.conf")
                }

                devFlagRow(
                    title: "Strict Core Invariant Guards",
                    envKey: "BS_CORE_STRICT=1",
                    badge: "LIVE PRE-FLIGHT",
                    desc: "Enforces strict Core lane contract & resource invariants inside blacksmith.bsmith.",
                    isOn: Binding(
                        get: { model.devFlags.coreStrict },
                        set: { model.updateDevFlag(coreStrict: $0) }
                    )
                )

                devFlagRow(
                    title: "Strict Compute Hazard Barriers",
                    envKey: "BS_CORE_STRICT_COMP_BARRIERS=1",
                    badge: "LIVE PRE-FLIGHT",
                    desc: "Inserts conservative Metal 4 compute-stage barriers to isolate async shader hazards.",
                    isOn: Binding(
                        get: { model.devFlags.strictCompBarriers },
                        set: { model.updateDevFlag(strictCompBarriers: $0) }
                    )
                )

                devFlagRow(
                    title: "Metal 4 API Validation Layer",
                    envKey: "MTL_DEBUG_LAYER=1",
                    badge: "LAUNCH ENV",
                    desc: "Enables Apple's Metal API validation layer for newly launched game or test processes.",
                    isOn: Binding(
                        get: { model.devFlags.metalValidation },
                        set: { model.updateDevFlag(metalValidation: $0) }
                    )
                )

                devFlagRow(
                    title: "Nibbler .nibble Session Capture",
                    envKey: "BLACKSMITH_CAPTURE=1",
                    badge: "LAUNCH ENV",
                    desc: "Arms automatic per-game .nibble archive logging & frame dumps on launch.",
                    isOn: Binding(
                        get: { model.devFlags.nibblerCapture },
                        set: { model.updateDevFlag(nibblerCapture: $0) }
                    )
                )

                // Copyable Env Prefix Box
                let envPrefixRaw = model.formattedDevEnvPrefix
                let envPrefixDisplay = model.redactHome(envPrefixRaw)
                let envPrefixShell = model.redactHomeForShell(envPrefixRaw)
                VStack(alignment: .leading, spacing: 5) {
                    Text("ACTIVE LAUNCH ENV PREFIX")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(BSTheme.textMuted)
                    HStack(spacing: 8) {
                        Text(envPrefixDisplay.isEmpty ? "(no overrides enabled)" : envPrefixDisplay)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(envPrefixDisplay.isEmpty ? BSTheme.textMuted : BSTheme.iceBright)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Copy Env") {
                            model.copyToClipboard(envPrefixShell, toast: "Copied developer env overrides to clipboard")
                        }
                        .buttonStyle(BSButtonStyle(kind: .secondary))
                        .disabled(envPrefixRaw.isEmpty)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(BSTheme.bgConsole)
                    .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderDefault, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusSm))
                }

                Text("Saved atomically to \(model.displayPath(model.devFlagsConfPath)). Active Core & BLACKSMITH_TEMPER overrides apply immediately to hardware probes & Pre-Flight.")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(BSTheme.textMuted)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(14)
            .background(BSTheme.bgPanel)
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
        }
    }

    private func devFlagRow(title: String, envKey: String, badge: String, desc: String,
                            isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(BSTheme.textPrimary)
                    BSMonoPill(text: envKey, fg: BSTheme.sky)
                }
                Text(desc)
                    .font(.system(size: 11.5))
                    .foregroundStyle(BSTheme.textSecondary)
                Text(badge)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(BSTheme.textMuted)
            }
            Spacer(minLength: 6)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(BSTheme.bgCanvas)
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
    }
}
