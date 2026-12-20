/*
 * BlacksmithApp/src/bs_app_theme.swift
 * Enterprise Persona-3 Cobalt & Light-Blue SwiftUI design system & reusable
 * orthogonal components for Blacksmith.app.
 *
 * All theme tokens are computed `static var` properties so Swift emits ZERO
 * dispatch_once / __DATA,__bss mutable globals (Rule 6 clean).
 */
import AppKit
import BsAppC
import SwiftUI

internal func appAllocZeroed<T>(_ type: T.Type, count: Int = 1) -> UnsafeMutablePointer<T>? {
    guard let raw = bs_mem_host_calloc(nil, UInt64(count), UInt64(MemoryLayout<T>.stride)) else {
        return nil
    }
    return raw.assumingMemoryBound(to: T.self)
}

internal func appReadBoundedCString(_ base: UnsafeRawPointer, offset: Int, maxLen: Int) -> String {
    guard maxLen > 0, let tmp = appAllocZeroed(CChar.self, count: maxLen + 1) else { return "" }
    defer { bs_mem_host_free(nil, tmp) }
    _ = bs_mem_copy(nil, tmp, UInt64(maxLen), base.advanced(by: offset), UInt64(maxLen))
    tmp[maxLen] = 0
    return String(cString: tmp)
}

private func bsNormalizedHome(_ homeDir: String) -> String {
    var h = homeDir
    while h.count > 1 && h.hasSuffix("/") {
        h.removeLast()
    }
    return (h.isEmpty || h == "/") ? "" : h
}

private func bsStripHomePrefix(_ path: String, homeDir: String) -> Substring? {
    let norm = bsNormalizedHome(homeDir)
    guard !norm.isEmpty else { return nil }
    let priv = "/private" + norm
    for prefix in [priv, norm] {
        if path.count == prefix.count,
           path.compare(prefix, options: .caseInsensitive) == .orderedSame {
            return path[path.endIndex...]
        }
        let slashPrefix = prefix + "/"
        if path.count >= slashPrefix.count,
           let range = path.range(of: slashPrefix, options: [.anchored, .caseInsensitive]) {
            return path[range.upperBound...]
        }
    }
    return nil
}

/// Replaces the user's home directory prefix with `~` / `~/` for safe UI display.
internal func bsDisplayPath(_ path: String, homeDir: String) -> String {
    guard let rel = bsStripHomePrefix(path, homeDir: homeDir) else { return path }
    return rel.isEmpty ? "~" : "~/" + rel
}

/// Replaces the user's home directory prefix with `$HOME` / `$HOME/` for valid
/// double-quoted shell commands without leaking the local username.
internal func bsShellPath(_ path: String, homeDir: String) -> String {
    guard let rel = bsStripHomePrefix(path, homeDir: homeDir) else { return path }
    return rel.isEmpty ? "$HOME" : "$HOME/" + rel
}

private func bsReplaceHomeToken(_ text: String, target: String, with replacement: String) -> String {
    guard !target.isEmpty,
          let first = text.range(of: target, options: .caseInsensitive) else {
        return text
    }
    var out = ""
    out.reserveCapacity(text.count)
    var cur = text.startIndex
    var nextRange: Range<String.Index>? = first
    while let range = nextRange {
        out.append(contentsOf: text[cur..<range.lowerBound])
        let after = range.upperBound
        let replace: Bool
        if after == text.endIndex {
            replace = true
        } else {
            let ch = text[after]
            if ch == "/" || ch == " " || ch == "\t" || ch == "\n" || ch == "\r" ||
                ch == "\"" || ch == "'" || ch == ")" || ch == "]" || ch == "}" ||
                ch == "," || ch == ";" || ch == ":" {
                replace = true
            } else if ch == "." {
                let afterDot = text.index(after: after)
                if afterDot == text.endIndex {
                    replace = true
                } else {
                    let dn = text[afterDot]
                    replace = (dn == " " || dn == "\t" || dn == "\n" || dn == "\r" ||
                               dn == ")" || dn == "]" || dn == "\"" || dn == "'")
                }
            } else {
                replace = false
            }
        }
        if replace {
            out.append(contentsOf: replacement)
        } else {
            out.append(contentsOf: text[range])
        }
        cur = after
        nextRange = text.range(of: target, options: .caseInsensitive, range: cur..<text.endIndex)
    }
    out.append(contentsOf: text[cur..<text.endIndex])
    return out
}

/// Redacts all occurrences of the active user's home directory inside logs,
/// toasts, status text, and alerts to `~` / `~/`.
internal func bsRedactHomePaths(_ text: String, homeDir: String) -> String {
    let norm = bsNormalizedHome(homeDir)
    guard !norm.isEmpty, !text.isEmpty else { return text }
    let step1 = bsReplaceHomeToken(text, target: "/private" + norm, with: "~")
    return bsReplaceHomeToken(step1, target: norm, with: "~")
}

/// Redacts all occurrences of the active user's home directory inside shell
/// strings (e.g. copyable env prefixes) to `$HOME` / `$HOME/`.
internal func bsRedactHomePathsForShell(_ text: String, homeDir: String) -> String {
    let norm = bsNormalizedHome(homeDir)
    guard !norm.isEmpty, !text.isEmpty else { return text }
    let step1 = bsReplaceHomeToken(text, target: "/private" + norm, with: "$HOME")
    return bsReplaceHomeToken(step1, target: norm, with: "$HOME")
}

internal enum BSTheme {
    private static func hex(_ rgb: UInt32) -> Color {
        Color(
            red: Double((rgb >> 16) & 0xFF) / 255.0,
            green: Double((rgb >> 8) & 0xFF) / 255.0,
            blue: Double(rgb & 0xFF) / 255.0
        )
    }

    // Solid Opaque Surfaces
    static var bgCanvas: Color { hex(0x0A1220) }
    static var bgCommand: Color { hex(0x0D1729) }
    static var bgTabBar: Color { hex(0x0B1424) }
    static var bgPanel: Color { hex(0x0F1A2E) }
    static var bgElevated: Color { hex(0x14233C) }
    static var bgInspector: Color { hex(0x0D182B) }
    static var bgRowHover: Color { hex(0x13223B) }
    static var bgRowSelected: Color { hex(0x162B4D) }
    static var bgLockedRow: Color { hex(0x10203B) }
    static var bgConsole: Color { hex(0x060C18) }
    static var bgToast: Color { hex(0x12223B) }
    static var bgMonoPill: Color { hex(0x091324) }
    static var bgSlotIdx: Color { hex(0x0A1526) }
    static var bgTabActive: Color { hex(0x12213B) }
    static var bgTabHover: Color { hex(0x101E36) }

    // Cobalt & Light-Blue Accents
    static var cobalt: Color { hex(0x1D5FD6) }
    static var cobaltBright: Color { hex(0x2563EB) }
    static var cobaltHover: Color { hex(0x2E6FE8) }
    static var sky: Color { hex(0x38BDF8) }
    static var skySoft: Color { hex(0x60A5FA) }
    static var ice: Color { hex(0x7DD3FC) }
    static var iceBright: Color { hex(0xBAE6FD) }

    // Structural Borders
    static var borderDefault: Color { hex(0x1E365C) }
    static var borderSubtle: Color { hex(0x182C4C) }
    static var borderPill: Color { hex(0x24406B) }
    static var borderCheck: Color { hex(0x3A5E94) }

    // Text Hierarchy
    static var textPrimary: Color { hex(0xF0F7FF) }
    static var textSecondary: Color { hex(0x9CB4D4) }
    static var textMuted: Color { hex(0x6882A6) }

    // Semantic Status Colors
    static var statusOk: Color { hex(0x34D399) }
    static var statusOkBg: Color { hex(0x0D2926) }
    static var statusOkBorder: Color { hex(0x1C5C4E) }
    static var statusWarn: Color { hex(0xFBBF24) }
    static var statusWarnBg: Color { hex(0x2B2412) }
    static var statusWarnBorder: Color { hex(0x665018) }
    static var statusErr: Color { hex(0xF87171) }
    static var statusErrBg: Color { hex(0x2C151D) }
    static var statusErrBorder: Color { hex(0x6E2937) }
    static var statusErrText: Color { hex(0xFCA5A5) }

    static var radiusSm: CGFloat { 2 }
    static var radiusMd: CGFloat { 4 }

    static var nsBgCanvas: NSColor {
        NSColor(srgbRed: 0x0A / 255.0, green: 0x12 / 255.0, blue: 0x20 / 255.0, alpha: 1.0)
    }
}

internal enum BSBadgeTone {
    case ok, warn, err, muted, sky

    var fg: Color {
        switch self {
        case .ok: return BSTheme.statusOk
        case .warn: return BSTheme.statusWarn
        case .err: return BSTheme.statusErr
        case .muted: return BSTheme.textMuted
        case .sky: return BSTheme.ice
        }
    }

    var bg: Color {
        switch self {
        case .ok: return BSTheme.statusOkBg
        case .warn: return BSTheme.statusWarnBg
        case .err: return BSTheme.statusErrBg
        case .muted: return Color(red: 0x11 / 255.0, green: 0x1F / 255.0, blue: 0x36 / 255.0)
        case .sky: return Color(red: 0x19 / 255.0, green: 0x31 / 255.0, blue: 0x59 / 255.0)
        }
    }

    var border: Color {
        switch self {
        case .ok: return BSTheme.statusOkBorder
        case .warn: return BSTheme.statusWarnBorder
        case .err: return BSTheme.statusErrBorder
        case .muted: return BSTheme.borderSubtle
        case .sky: return Color(red: 0x2A / 255.0, green: 0x4C / 255.0, blue: 0x82 / 255.0)
        }
    }
}

internal struct BSStatusBadge: View {
    let text: String
    let tone: BSBadgeTone

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .tracking(0.4)
            .foregroundStyle(tone.fg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tone.bg)
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(tone.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusSm))
    }
}

internal struct BSMonoPill: View {
    let text: String
    var fg: Color = BSTheme.ice

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .regular, design: .monospaced))
            .foregroundStyle(fg)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(BSTheme.bgMonoPill)
            .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusSm).stroke(BSTheme.borderPill, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusSm))
    }
}

internal enum BSButtonKind {
    case primary, secondary, danger, icon, filter(Bool)
}

internal struct BSButtonStyle: ButtonStyle {
    let kind: BSButtonKind
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(fontForKind)
            .foregroundStyle(fgForKind)
            .padding(.horizontal, hPad)
            .padding(.vertical, vPad)
            .frame(minWidth: minW, minHeight: minH)
            .background(bgForKind(pressed: configuration.isPressed))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).stroke(borderForKind, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1.0 : 0.42)
    }

    private var fontForKind: Font {
        switch kind {
        case .icon: return .system(size: 12, weight: .semibold)
        case .filter: return .system(size: 12, weight: .semibold)
        default: return .system(size: 12.5, weight: .semibold)
        }
    }

    private var hPad: CGFloat {
        switch kind {
        case .icon: return 0
        case .filter: return 11
        case .primary: return 14
        default: return 12
        }
    }

    private var vPad: CGFloat {
        switch kind {
        case .icon: return 0
        case .filter: return 5
        default: return 6
        }
    }

    private var minW: CGFloat? {
        if case .icon = kind { return 26 }
        return nil
    }

    private var minH: CGFloat? {
        if case .icon = kind { return 26 }
        return nil
    }

    private var cornerRadius: CGFloat {
        if case .icon = kind { return BSTheme.radiusSm }
        return BSTheme.radiusMd
    }

    private var fgForKind: Color {
        switch kind {
        case .primary: return BSTheme.textPrimary
        case .secondary: return BSTheme.textPrimary
        case .danger: return BSTheme.statusErrText
        case .icon: return BSTheme.textSecondary
        case .filter(let active): return active ? BSTheme.textPrimary : BSTheme.textSecondary
        }
    }

    private func bgForKind(pressed: Bool) -> Color {
        switch kind {
        case .primary: return pressed ? BSTheme.cobaltHover : BSTheme.cobalt
        case .secondary: return pressed ? BSTheme.bgRowSelected : BSTheme.bgElevated
        case .danger: return pressed ? Color(red: 0x3E / 255.0, green: 0x1A / 255.0, blue: 0x24 / 255.0) : BSTheme.statusErrBg
        case .icon: return pressed ? BSTheme.bgRowSelected : BSTheme.bgElevated
        case .filter(let active): return active ? BSTheme.cobalt : BSTheme.bgPanel
        }
    }

    private var borderForKind: Color {
        switch kind {
        case .primary: return Color(red: 0x3B / 255.0, green: 0x82 / 255.0, blue: 0xF6 / 255.0)
        case .secondary: return BSTheme.borderDefault
        case .danger: return BSTheme.statusErrBorder
        case .icon: return BSTheme.borderDefault
        case .filter(let active): return active ? BSTheme.sky : BSTheme.borderDefault
        }
    }
}

internal struct BSCheckbox: View {
    let checked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: BSTheme.radiusSm)
                    .fill(checked ? BSTheme.sky : BSTheme.bgCanvas)
                    .frame(width: 16, height: 16)
                    .overlay(
                        RoundedRectangle(cornerRadius: BSTheme.radiusSm)
                            .stroke(checked ? BSTheme.sky : BSTheme.borderCheck, lineWidth: 1.5)
                    )
                if checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(Color(red: 0x06 / 255.0, green: 0x0B / 255.0, blue: 0x14 / 255.0))
                }
            }
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

internal struct BSTelemetryCard: View {
    let label: String
    let value: String
    let sub: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                .tracking(0.6)
                .foregroundStyle(BSTheme.textMuted)
            Text(value)
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(BSTheme.textPrimary)
                .lineLimit(1)
            Text(sub)
                .font(.system(size: 12))
                .foregroundStyle(BSTheme.textSecondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(BSTheme.bgPanel)
        .overlay(alignment: .top) {
            Rectangle().fill(accent).frame(height: 2)
        }
        .overlay(RoundedRectangle(cornerRadius: BSTheme.radiusMd).stroke(BSTheme.borderDefault, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: BSTheme.radiusMd))
    }
}

internal struct BSSectionHeader<Trailing: View>: View {
    let kicker: String
    let title: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kicker.uppercased())
                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(BSTheme.sky)
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(BSTheme.textPrimary)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.bottom, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(BSTheme.borderSubtle).frame(height: 1)
        }
    }
}

internal enum BSBrandAssets {
    static func loadImage(named name: String, ext: String = "png") -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else { return nil }
        return NSImage(contentsOf: url)
    }
}

internal struct BSAnvilMark: View {
    var size: CGFloat = 32
    @State private var iconImage: NSImage? = BSBrandAssets.loadImage(named: "blacksmith_icon")

    var body: some View {
        if let nsImg = iconImage {
            Image(nsImage: nsImg)
                .interpolation(.none)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            VStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 1).fill(BSTheme.textPrimary).frame(width: 16, height: 3.5)
                RoundedRectangle(cornerRadius: 1).fill(BSTheme.sky).frame(width: 11, height: 3.5)
                RoundedRectangle(cornerRadius: 1).fill(BSTheme.textSecondary).frame(width: 14, height: 2.8)
            }
            .frame(width: size, height: size)
        }
    }
}

internal struct BSBrandWordmark: View {
    var height: CGFloat = 15
    @State private var wordmarkImage: NSImage? = BSBrandAssets.loadImage(named: "blacksmith_wordmark")

    var body: some View {
        if let nsImg = wordmarkImage {
            Image(nsImage: nsImg)
                .interpolation(.none)
                .resizable()
                .aspectRatio(84.0 / 10.0, contentMode: .fit)
                .frame(height: height)
                .accessibilityLabel("Blacksmith")
        } else {
            HStack(spacing: 0) {
                Text("BLACK").foregroundStyle(BSTheme.textPrimary)
                Text("SMITH").foregroundStyle(BSTheme.sky)
            }
            .font(.system(size: 14, weight: .bold))
            .tracking(0.4)
        }
    }
}

internal struct BSNibblerPeekSprite: View {
    let peeking: Bool
    @State private var spriteImage: NSImage? = BSBrandAssets.loadImage(named: "nibbler_peek")

    var body: some View {
        Group {
            if let nsImg = spriteImage {
                Image(nsImage: nsImg)
                    .interpolation(.none)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 35, height: 28)
                    .offset(y: peeking ? -1 : 29)
            }
        }
        .accessibilityHidden(true)
    }
}
