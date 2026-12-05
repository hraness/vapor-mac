import AppKit
import CoreText
import os
import SwiftUI
import VaporMacCore

// MARK: - Bundled OpenMono Nerd Font Registration

enum VaporFonts {
    static let regularPostScriptName = "OpenMonoNerd-Regular"
    static let boldPostScriptName = "OpenMonoNerd-Bold"

    private struct State: Sendable {
        var registered = false
        var hasRegular = false
        var hasBold = false
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())

    static func register() {
        state.withLock { s in
            guard !s.registered else { return }
            s.registered = true

            var candidateDirs: [URL] = []
            if let moduleRes = Bundle.module.resourceURL {
                candidateDirs.append(moduleRes.appendingPathComponent("Fonts", isDirectory: true))
            }
            if let resourceURL = Bundle.main.resourceURL {
                candidateDirs.append(resourceURL.appendingPathComponent("Fonts", isDirectory: true))
                candidateDirs.append(
                    resourceURL
                        .appendingPathComponent("VaporMac_VaporApp.bundle", isDirectory: true)
                        .appendingPathComponent("Fonts", isDirectory: true)
                )
                candidateDirs.append(
                    resourceURL
                        .appendingPathComponent("VaporMac_VaporApp.bundle", isDirectory: true)
                        .appendingPathComponent("Contents/Resources/Fonts", isDirectory: true)
                )
            }
            let executableDir = Bundle.main.executableURL?.deletingLastPathComponent()
            if let executableDir {
                candidateDirs.append(
                    executableDir
                        .appendingPathComponent("VaporMac_VaporApp.bundle", isDirectory: true)
                        .appendingPathComponent("Fonts", isDirectory: true)
                )
                candidateDirs.append(
                    executableDir
                        .appendingPathComponent("VaporMac_VaporApp.bundle", isDirectory: true)
                        .appendingPathComponent("Contents/Resources/Fonts", isDirectory: true)
                )
            }

            let fm = FileManager.default
            var seenPaths = Set<String>()
            for dir in candidateDirs {
                guard let entries = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) else {
                    continue
                }
                for url in entries where url.pathExtension.lowercased() == "ttf" {
                    let standardized = url.standardizedFileURL.path
                    guard seenPaths.insert(standardized).inserted else { continue }
                    CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
                }
            }

            s.hasRegular = NSFont(name: regularPostScriptName, size: 12) != nil
            s.hasBold = NSFont(name: boldPostScriptName, size: 12) != nil
        }
    }

    static var isRegularAvailable: Bool {
        state.withLock { $0.hasRegular }
    }

    static var isBoldAvailable: Bool {
        state.withLock { $0.hasBold }
    }
}

enum VaporFont {
    static func regular(_ size: CGFloat) -> Font {
        if VaporFonts.isRegularAvailable {
            return .custom(VaporFonts.regularPostScriptName, size: size)
        }
        return .system(size: size, weight: .regular, design: .monospaced)
    }

    static func bold(_ size: CGFloat) -> Font {
        if VaporFonts.isBoldAvailable {
            return .custom(VaporFonts.boldPostScriptName, size: size)
        }
        return .system(size: size, weight: .semibold, design: .monospaced)
    }
}

// MARK: - Verified OpenMono Nerd Font Glyphs (Mirrors vapor.town @vaportown/ui NERD_GLYPHS)

/// The app's icon set, drawn from the bundled OpenMono Nerd font so every icon shares one
/// weight and grid. Codicons throughout; an Octicon only where Codicons has no equivalent.
/// Every code point here is verified present in the bundled font.
enum VaporGlyph: String {
    // Navigation and chrome
    case gear = "\u{EB51}"         // cod-settings_gear: settings
    case search = "\u{EA6D}"       // cod-search
    case send = "\u{EAA1}"         // cod-arrow_up: dispatch
    case refresh = "\u{EB37}"      // cod-refresh
    case folder = "\u{EA83}"       // cod-folder: project
    case branch = "\u{EA68}"       // cod-git_branch: worktree
    // Task state marks
    // (needs you uses `warning`)
    case stateWorking = "\u{EA71}"   // cod-circle_filled
    case stateLaunching = "\u{EBB5}" // cod-circle_large
    case stateReady = "\u{EABC}"     // cod-circle_outline
    // Existing set
    case sync = "\u{F46A}"         // oct-sync
    case add = "\u{EA60}"          // cod-add
    case sliders = "\u{EB52}"      // cod-settings
    case ellipsis = "\u{EA7C}"     // cod-ellipsis
    case check = "\u{EAB2}"        // cod-check
    case close = "\u{EA76}"        // cod-close
    case chevronDown = "\u{EAB4}"  // cod-chevron_down
    case chevronRight = "\u{EAB6}" // cod-chevron_right
    case chevronLeft = "\u{EAB5}"  // cod-chevron_left
    case arrowDown = "\u{F433}"    // oct-arrow_down
    case key = "\u{F43D}"          // oct-key
    case pause = "\u{EAD1}"        // cod-debug_pause
    case play = "\u{EB2C}"         // cod-play
    case trash = "\u{EA81}"        // cod-trash
    case warning = "\u{EA6C}"      // cod-warning
    case error = "\u{EA87}"        // cod-error
    case pass = "\u{EBA4}"         // cod-pass
    case info = "\u{EA74}"         // cod-info
    case globe = "\u{EB01}"        // cod-globe
    case terminal = "\u{EA85}"     // cod-terminal
    case external = "\u{EB14}"     // cod-link_external
    case copy = "\u{EBCC}"         // cod-copy
    case file = "\u{EA7B}"         // cod-file
    case fileMedia = "\u{EAEA}"    // cod-file_media
    case folder = "\u{EA83}"       // cod-folder
    case paperclip = "\u{F440}"    // oct-paperclip
}

struct VaporGlyphIcon: View {
    let glyph: VaporGlyph
    var size: CGFloat = 13

    var body: some View {
        Text(glyph.rawValue)
            .font(VaporFont.regular(size))
            .lineLimit(1)
    }
}

// MARK: - vapor.town Warm-Neutral Swiss-Grid Obsidian Design Tokens

enum VaporTheme {
    // MARK: - Surface Palette (Aligned with vapor.town --black #121212 / --dark #232323)

    /// Primary panel surface (`#141414`)
    static let panelBg = Color(red: 0.078, green: 0.078, blue: 0.078)
    /// Footer bar deeper obsidian (`#101010`)
    static let footerBg = Color(red: 0.063, green: 0.063, blue: 0.063)
    /// Recessed search/dispatch input & control pill fill (`#1c1c1c`)
    static let fieldBg = Color(red: 0.110, green: 0.110, blue: 0.110)
    /// Recessed inset callout box (`#181818`)
    static let calloutBg = Color(red: 0.094, green: 0.094, blue: 0.094)
    /// Flat row hover fill (`#222222`)
    static let rowHover = Color(red: 0.133, green: 0.133, blue: 0.133)
    /// Active tab / selected pill fill (`#252525`)
    static let tabActiveBg = Color(red: 0.145, green: 0.145, blue: 0.145)
    /// Keycap fill (`#1d1d1d`)
    static let keycapBg = Color(red: 0.114, green: 0.114, blue: 0.114)
    /// Elevated floating custom menu surface (`#1b1b1b`)
    static let menuBg = Color(red: 0.106, green: 0.106, blue: 0.106)

    // MARK: - Warm Paper-White Structural Rules (`#f2f2f0` alpha ramp)

    private static let paperWhite = Color(red: 0.949, green: 0.949, blue: 0.941)

    static let hoverFill = paperWhite.opacity(0.06)
    static let pressFill = paperWhite.opacity(0.11)
    static let panelRim = paperWhite.opacity(0.12)
    static let menuRim = paperWhite.opacity(0.14)
    static let focusRing = paperWhite.opacity(0.24)
    static let keycapStroke = paperWhite.opacity(0.13)

    /// Crisp horizontal section divider (`#f2f2f0` @ 10%)
    static let rule = paperWhite.opacity(0.10)
    /// Subtle inset row hairline (`#f2f2f0` @ 6%)
    static let ruleSubtle = paperWhite.opacity(0.06)
    /// Meter track background (`#f2f2f0` @ 8%)
    static let meterTrack = paperWhite.opacity(0.08)

    // MARK: - Ink Hierarchy (`vapor.town` --ink-light #f2f2f0)

    /// Primary ink (`#f2f2f0`)
    static let ink = paperWhite
    /// Calm secondary ink (`#f2f2f0` @ 66%)
    static let inkMuted = paperWhite.opacity(0.66)
    /// Placeholder / micro-label ink (`#f2f2f0` @ 40%)
    static let inkSubtle = paperWhite.opacity(0.40)

    // MARK: - Semantic & Provider Accents (100% vapor.town vapor.css)

    /// Rex status blue (`#3b82f6`)
    static let rexBlue = Color(red: 0.231, green: 0.510, blue: 0.965)
    /// Vapor terracotta accent (`#e85d2a`)
    static let accent = Color(red: 0.910, green: 0.365, blue: 0.165)
    /// Emerald OK (`#2fa36b`)
    static let ok = Color(red: 0.184, green: 0.639, blue: 0.420)
    /// Amber warn (`#d49b27`)
    static let warn = Color(red: 0.831, green: 0.608, blue: 0.153)
    /// Crimson error (`#d94b3d`)
    static let err = Color(red: 0.851, green: 0.294, blue: 0.239)

    // MARK: - 6-Slot Perceptual Provider Color Space (3 Active + 3 Reserved Future Slots)
    // Calibrated in perceptual OKLCH (~60° hue spacing on `#141414` obsidian, orthogonal to ok/warn/err).

    /// Slot 1 — Claude warm clay-terracotta (`#e57b4e`)
    static let claude = Color(red: 0.898, green: 0.482, blue: 0.306)
    /// Slot 2 — Codex glacier cyan-sky (`#38bdf8`, cleanly distinct from status emerald `#2fa36b`)
    static let codex = Color(red: 0.220, green: 0.741, blue: 0.973)
    /// Slot 3 — Antigravity cosmic iris-violet (`#9482ff`)
    static let antigravity = Color(red: 0.580, green: 0.510, blue: 1.000)
    /// Slot 4 (Reserved Future A) — Rose-orchid (`#e879d8`)
    static let providerSlot4 = Color(red: 0.910, green: 0.475, blue: 0.847)
    /// Slot 5 (Reserved Future B) — Citron-chartreuse (`#b8d84e`)
    static let providerSlot5 = Color(red: 0.722, green: 0.847, blue: 0.306)
    /// Slot 6 (Reserved Future C) — Seafoam aqua-teal (`#2dd4bf`)
    static let providerSlot6 = Color(red: 0.176, green: 0.831, blue: 0.749)

    // MARK: - Compact Raycast-Grade Panel Dimensions

    static let panelWidth: CGFloat = 396
    static let panelHeight: CGFloat = 516
    static let panelCornerRadius: CGFloat = 12
    static let bottomBarHeight: CGFloat = 32
    static let horizontalMargin: CGFloat = 12

    static func color(for slot: ProviderPaletteSlot) -> Color {
        switch slot {
        case .slot1Claude: return claude
        case .slot2Codex: return codex
        case .slot3Antigravity: return antigravity
        case .slot4ReservedA: return providerSlot4
        case .slot5ReservedB: return providerSlot5
        case .slot6ReservedC: return providerSlot6
        }
    }

    static func providerColor(_ provider: ProviderKind) -> Color {
        color(for: ProviderPaletteSlot.slot(for: provider))
    }

    static func providerGlyph(_ provider: ProviderKind) -> String {
        switch provider {
        case .claude: return "C"
        case .codex: return "X"
        case .antigravity: return "A"
        case .unknown(let raw):
            return raw.first.map { String($0).uppercased() } ?? "?"
        }
    }

    static func quotaColor(for fraction: Double) -> Color {
        if fraction >= 0.90 {
            return err
        } else if fraction >= 0.72 {
            return warn
        } else {
            return ok
        }
    }

    /// Formats a relative timestamp, returning `"now"` for <10s and delegating to `DurationFormatter` otherwise.
    static func relativeTime(since timestampSecs: UInt64, nowSecs: UInt64) -> String {
        if nowSecs <= timestampSecs || (nowSecs - timestampSecs) < 10 {
            return "now"
        }
        return DurationFormatter.formatElapsed(since: timestampSecs, nowSecs: nowSecs)
    }
}

// MARK: - Structural Hairlines

struct VaporHairline: View {
    var subtle: Bool = false

    var body: some View {
        Rectangle()
            .fill(subtle ? VaporTheme.ruleSubtle : VaporTheme.rule)
            .frame(height: 0.5)
    }
}

// MARK: - Swiss-Grid Section Header (`10pt` uppercase tracked OpenMonoNerd-Regular)

struct VaporSectionHeader<Trailing: View>: View {
    let title: String
    var dotColor: Color? = nil
    @ViewBuilder var trailing: () -> Trailing

    init(
        _ title: String,
        dotColor: Color? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.dotColor = dotColor
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 5) {
            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)
            }

            Text(title.uppercased())
                .font(VaporFont.regular(10))
                .tracking(0.8)
                .foregroundStyle(VaporTheme.inkSubtle)

            Spacer(minLength: 4)

            trailing()
        }
        .padding(.top, 9)
        .padding(.bottom, 4)
    }
}

extension VaporSectionHeader where Trailing == EmptyView {
    init(_ title: String, dotColor: Color? = nil) {
        self.init(title, dotColor: dotColor) {
            EmptyView()
        }
    }
}

// MARK: - Vector Provider Badge (`20×20pt` compact / `24×24pt` regular, semantic 6-slot tint)

struct VaporProviderBadge: View {
    let provider: ProviderKind
    var compact: Bool = true

    var body: some View {
        let tint = VaporTheme.providerColor(provider)
        let dim: CGFloat = compact ? 20 : 24
        let iconSize: CGFloat = compact ? 12.5 : 15
        let radius: CGFloat = compact ? 5 : 6
        VaporProviderIcon(provider: provider, size: iconSize, tint: tint)
            .frame(width: dim, height: dim)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(tint.opacity(0.13))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(tint.opacity(0.28), lineWidth: 0.5)
            )
    }
}

// MARK: - Precision Swiss-Grid Usage Meter (`3pt` architectural bar with 25/50/75% ticks)

struct VaporPrecisionMeter: View {
    let title: String
    let window: QuotaWindow
    let nowSecs: UInt64

    var body: some View {
        let fraction = window.clampedFractionUsed
        let barColor = VaporTheme.quotaColor(for: fraction)

        HStack(spacing: 7) {
            Text(title)
                .font(VaporFont.regular(10.5))
                .foregroundStyle(VaporTheme.inkSubtle)
                .frame(width: 18, alignment: .leading)

            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(VaporTheme.meterTrack)

                    if fraction > 0 {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(barColor)
                            .frame(width: max(3, w * fraction))
                    }

                    // Crisp Swiss-grid quartile notch hairlines at 25%, 50%, 75%
                    ForEach([0.25, 0.50, 0.75], id: \.self) { mark in
                        Rectangle()
                            .fill(VaporTheme.panelBg.opacity(0.65))
                            .frame(width: 1, height: 3.5)
                            .offset(x: w * mark)
                    }
                }
            }
            .frame(height: 3.5)

            Text("\(Int(window.percentUsed.rounded()))%")
                .font(VaporFont.regular(10.5))
                .monospacedDigit()
                .foregroundStyle(fraction >= 0.90 ? VaporTheme.err : VaporTheme.inkMuted)
                .frame(width: 30, alignment: .trailing)

            if let resetsAt = window.resetsAtSecs {
                Text(DurationFormatter.formatResetCountdown(resetsAtSecs: resetsAt, nowSecs: nowSecs))
                    .font(VaporFont.regular(10.5))
                    .monospacedDigit()
                    .foregroundStyle(VaporTheme.inkSubtle)
                    .frame(width: 46, alignment: .trailing)
            } else {
                Spacer()
                    .frame(width: 46)
            }
        }
    }
}

// MARK: - Inline Usage Meter (one account row holds both windows)

/// A quota window in ~70pt: label, a short bar and the percent used. The reset time is in
/// the tooltip, and replaces the percent once the window is nearly spent, when it is the
/// number that matters.
struct VaporMiniMeter: View {
    let title: String
    let window: QuotaWindow
    let nowSecs: UInt64

    var body: some View {
        let fraction = window.clampedFractionUsed
        let barColor = VaporTheme.quotaColor(for: fraction)
        let percent = Int(window.percentUsed.rounded())
        let reset = window.resetsAtSecs.map {
            DurationFormatter.formatResetCountdown(resetsAtSecs: $0, nowSecs: nowSecs)
        }
        let nearlySpent = fraction >= 0.90

        HStack(spacing: 4) {
            Text(title)
                .font(VaporFont.regular(10))
                .foregroundStyle(VaporTheme.inkSubtle)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(VaporTheme.meterTrack)
                if fraction > 0 {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(barColor)
                        .frame(width: max(2.5, 30 * fraction))
                }
            }
            .frame(width: 30, height: 3.5)

            Text(nearlySpent ? (reset ?? "\(percent)%") : "\(percent)%")
                .font(VaporFont.regular(10))
                .monospacedDigit()
                .foregroundStyle(nearlySpent ? VaporTheme.err : VaporTheme.inkMuted)
                .lineLimit(1)
                .frame(minWidth: 26, alignment: .trailing)
        }
        .help(
            "\(title) window · \(percent)% used" + (reset.map { " · resets in \($0)" } ?? "")
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(title) usage \(percent) percent" + (reset.map { ", resets in \($0)" } ?? "")
        )
    }
}

// MARK: - Individual Crisp Keycaps (`VaporKeycap` & `VaporKeycapGroup`, matches vapor.town Kbd)

enum VaporKeyToken: Hashable {
    case command
    case shift
    case returnKey
    case text(String)
}

struct VaporKeycap: View {
    let token: VaporKeyToken
    var highlighted: Bool = false

    init(text: String, highlighted: Bool = false) {
        self.token = .text(text)
        self.highlighted = highlighted
    }

    init(token: VaporKeyToken, highlighted: Bool = false) {
        self.token = token
        self.highlighted = highlighted
    }

    var body: some View {
        let fg = highlighted ? VaporTheme.ink : VaporTheme.inkMuted
        Group {
            switch token {
            case .command:
                Image(systemName: "command")
                    .font(.system(size: 8.5, weight: .regular))
            case .shift:
                Image(systemName: "shift")
                    .font(.system(size: 8.5, weight: .regular))
            case .returnKey:
                Image(systemName: "return")
                    .font(.system(size: 8.5, weight: .regular))
            case .text(let s):
                Text(s)
                    .font(VaporFont.regular(10))
            }
        }
        .foregroundStyle(fg)
        .frame(minWidth: 16, minHeight: 16)
        .padding(.horizontal, isSymbolToken ? 3 : 5)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(highlighted ? VaporTheme.tabActiveBg : VaporTheme.keycapBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(
                    highlighted ? VaporTheme.focusRing : VaporTheme.keycapStroke,
                    lineWidth: 0.5
                )
        )
    }

    private var isSymbolToken: Bool {
        switch token {
        case .command, .shift, .returnKey: return true
        case .text: return false
        }
    }
}

struct VaporKeycapGroup: View {
    let tokens: [VaporKeyToken]
    var highlighted: Bool = false

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                VaporKeycap(token: token, highlighted: highlighted)
            }
        }
    }
}

// MARK: - Tool Icon Button (`28×28pt`, `6pt` continuous radius, OpenMonoNerd glyphs)

struct VaporToolButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        VaporToolButtonBody(configuration: configuration)
    }

    private struct VaporToolButtonBody: View {
        let configuration: Configuration
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundStyle(foregroundColor)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(backgroundColor)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .onHover { hovering in
                    isHovered = hovering
                }
        }

        private var foregroundColor: Color {
            guard isEnabled else { return VaporTheme.inkSubtle }
            return (isHovered || configuration.isPressed) ? VaporTheme.ink : VaporTheme.inkMuted
        }

        private var backgroundColor: Color {
            guard isEnabled else { return .clear }
            if configuration.isPressed { return VaporTheme.pressFill }
            if isHovered { return VaporTheme.rowHover }
            return .clear
        }
    }
}

// MARK: - Restrained Action Button Styles (Thin OpenMono Regular, vapor.town Industrial Aesthetic)

enum VaporButtonVariant {
    case inverted
    case accent
    case secondary
    case destructive
}

struct VaporActionButtonStyle: ButtonStyle {
    var variant: VaporButtonVariant = .secondary
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        VaporActionButtonBody(
            configuration: configuration,
            variant: variant,
            compact: compact
        )
    }

    private struct VaporActionButtonBody: View {
        let configuration: Configuration
        let variant: VaporButtonVariant
        let compact: Bool
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(VaporFont.regular(compact ? 11 : 11.5))
                .foregroundStyle(foregroundColor)
                .padding(.horizontal, compact ? 8 : 10)
                .padding(.vertical, compact ? 3.5 : 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(backgroundColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.75)
                )
                .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                .opacity(isEnabled ? 1.0 : 0.45)
                .onHover { hovering in
                    isHovered = hovering
                }
        }

        private var foregroundColor: Color {
            guard isEnabled else { return VaporTheme.inkSubtle }
            switch variant {
            case .inverted:
                return VaporTheme.panelBg
            case .accent:
                return isHovered ? VaporTheme.ink : VaporTheme.accent
            case .secondary:
                return isHovered ? VaporTheme.ink : VaporTheme.ink.opacity(0.86)
            case .destructive:
                return VaporTheme.err
            }
        }

        private var backgroundColor: Color {
            guard isEnabled else { return VaporTheme.calloutBg }
            switch variant {
            case .inverted:
                if configuration.isPressed { return VaporTheme.ink.opacity(0.80) }
                if isHovered { return VaporTheme.ink.opacity(0.92) }
                return VaporTheme.ink
            case .accent:
                if configuration.isPressed { return VaporTheme.accent.opacity(0.28) }
                if isHovered { return VaporTheme.accent.opacity(0.22) }
                return VaporTheme.accent.opacity(0.13)
            case .secondary:
                if configuration.isPressed { return VaporTheme.pressFill }
                if isHovered { return VaporTheme.rowHover }
                return VaporTheme.fieldBg
            case .destructive:
                if configuration.isPressed { return VaporTheme.err.opacity(0.22) }
                if isHovered { return VaporTheme.err.opacity(0.16) }
                return VaporTheme.err.opacity(0.10)
            }
        }

        private var borderColor: Color {
            guard isEnabled else { return VaporTheme.ruleSubtle }
            switch variant {
            case .inverted:
                return .clear
            case .accent:
                return VaporTheme.accent.opacity(isHovered ? 0.65 : 0.42)
            case .secondary:
                return isHovered ? VaporTheme.focusRing : VaporTheme.rule
            case .destructive:
                return VaporTheme.err.opacity(0.32)
            }
        }
    }
}

// MARK: - Mono Chip (`11pt` OpenMonoNerd-Regular, `4.5pt` continuous radius)

struct VaporMonoChip: View {
    let text: String
    var tint: Color? = nil

    var body: some View {
        let fg = tint ?? VaporTheme.inkMuted
        let fill = tint.map { $0.opacity(0.12) } ?? VaporTheme.fieldBg
        let stroke = tint.map { $0.opacity(0.26) } ?? VaporTheme.rule

        Text(text)
            .font(VaporFont.regular(11))
            .foregroundStyle(fg)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(stroke, lineWidth: 0.5)
            )
    }
}

// MARK: - Mini Segmented Control (`11pt` OpenMonoNerd-Regular, zero stock blue)

struct VaporMiniSegmentedOption<ID: Hashable>: Identifiable {
    let id: ID
    let label: String
    let provider: ProviderKind?
    let accessibilityId: String?

    init(id: ID, label: String, provider: ProviderKind? = nil, accessibilityId: String? = nil) {
        self.id = id
        self.label = label
        self.provider = provider
        self.accessibilityId = accessibilityId
    }
}

struct VaporMiniSegmented<ID: Hashable>: View {
    @Binding var selection: ID
    let options: [VaporMiniSegmentedOption<ID>]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                SegmentPill(
                    option: option,
                    isSelected: selection == option.id
                ) {
                    selection = option.id
                }
            }
        }
        .padding(2)
        .background(VaporTheme.fieldBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
        )
        .fixedSize()
    }

    private struct SegmentPill: View {
        let option: VaporMiniSegmentedOption<ID>
        let isSelected: Bool
        let action: () -> Void
        @State private var isHovered = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 5) {
                    if let provider = option.provider {
                        VaporProviderIcon(
                            provider: provider,
                            size: 11.5,
                            tint: isSelected ? VaporTheme.providerColor(provider) : VaporTheme.providerColor(provider).opacity(0.75)
                        )
                    }
                    Text(option.label)
                        .font(VaporFont.regular(11))
                        .foregroundStyle(foregroundColor)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    isSelected ? VaporTheme.tabActiveBg : (isHovered ? VaporTheme.hoverFill : Color.clear),
                    in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
            }
            .buttonStyle(.plain)
            .modifier(OptionalAccessibilityIdentifier(id: option.accessibilityId))
            .onHover { hovering in
                isHovered = hovering
            }
        }

        private var foregroundColor: Color {
            if isSelected { return VaporTheme.ink }
            if isHovered { return VaporTheme.ink.opacity(0.84) }
            return VaporTheme.inkMuted
        }
    }
}

private struct OptionalAccessibilityIdentifier: ViewModifier {
    let id: String?

    func body(content: Content) -> some View {
        if let id {
            content.accessibilityIdentifier(id)
        } else {
            content
        }
    }
}

// MARK: - Custom Matte Toggle Style (Zero Stock Blue)

struct VaporToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            Button {
                configuration.isOn.toggle()
            } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(trackFill(isOn: configuration.isOn))
                        .frame(width: 30, height: 16)
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    configuration.isOn ? VaporTheme.accent.opacity(0.50) : VaporTheme.rule,
                                    lineWidth: 0.5
                                )
                        )
                    Circle()
                        .fill(isEnabled ? VaporTheme.ink : VaporTheme.inkSubtle)
                        .frame(width: 12, height: 12)
                        .padding(2)
                }
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1.0 : 0.45)
        }
    }

    private func trackFill(isOn: Bool) -> Color {
        guard isEnabled else { return VaporTheme.calloutBg }
        return isOn ? VaporTheme.accent : VaporTheme.fieldBg
    }
}

// MARK: - Subpage Bottom Bar (`32pt` tall, Raycast-grade obsidian footer)

struct VaporSubpageBottomBar: View {
    let leftLabel: String
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VaporHairline()
            HStack(spacing: 8) {
                Text(leftLabel)
                    .font(VaporFont.regular(11))
                    .foregroundStyle(VaporTheme.inkSubtle)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button(action: onBack) {
                    HStack(spacing: 5) {
                        Text("Back")
                            .font(VaporFont.regular(11))
                            .foregroundStyle(VaporTheme.inkMuted)
                        VaporKeycap(text: "Esc")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, VaporTheme.horizontalMargin)
            .frame(height: VaporTheme.bottomBarHeight)
            .background(VaporTheme.footerBg)
        }
    }
}
