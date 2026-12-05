import AppKit
import CoreText
import os
import SwiftUI
import VaporMacCore

// MARK: - OpenMono Nerd Font Registration & Helpers

enum VaporFonts {
    static let regularPostScriptName = "OpenMonoNerd-Regular"
    static let boldPostScriptName = "OpenMonoNerd-Bold"

    private struct RegistrationState: Sendable {
        var didRegister = false
        var hasRegular = false
        var hasBold = false
    }

    private static let state = OSAllocatedUnfairLock(initialState: RegistrationState())

    /// Registers bundled `OpenMonoNerd-Regular.ttf` and `OpenMonoNerd-Bold.ttf` via CoreText.
    /// Safe to call multiple times; searches `.app` bundle resources and SwiftPM resource bundles.
    static func register() {
        state.withLock { s in
            if s.didRegister { return }
            s.didRegister = true

            var candidateDirs: [URL] = []
            if let resourceURL = Bundle.main.resourceURL {
                candidateDirs.append(resourceURL.appendingPathComponent("Fonts", isDirectory: true))
                let resSwiftPM = resourceURL.appendingPathComponent("VaporMac_VaporApp.bundle", isDirectory: true)
                candidateDirs.append(resSwiftPM.appendingPathComponent("Fonts", isDirectory: true))
                candidateDirs.append(resSwiftPM)
            }
            if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
                let devSwiftPM = execDir.appendingPathComponent("VaporMac_VaporApp.bundle", isDirectory: true)
                candidateDirs.append(devSwiftPM.appendingPathComponent("Fonts", isDirectory: true))
                candidateDirs.append(devSwiftPM)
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
        return .system(size: size, weight: .bold, design: .monospaced)
    }
}

// MARK: - Rex-Native Matte Charcoal Design Tokens

enum VaporTheme {
    // MARK: - Surface Palette

    /// Primary panel surface (`#1e1f22`)
    static let panelBg = Color(red: 0.118, green: 0.122, blue: 0.133)
    /// Recessed search/dispatch input & control pill fill (`#2a2b30`)
    static let fieldBg = Color(red: 0.165, green: 0.169, blue: 0.188)
    /// Signature recessed inset callout box (`#26272b`)
    static let calloutBg = Color(red: 0.149, green: 0.153, blue: 0.169)
    /// Borderless flat row hover fill (`#28292e`)
    static let rowHover = Color(red: 0.157, green: 0.161, blue: 0.180)
    /// Active bottom-bar tab pill (`#2d2e34`)
    static let tabActiveBg = Color(red: 0.176, green: 0.180, blue: 0.204)
    /// Keycap fill (`#2a2b30`)
    static let keycapBg = Color(red: 0.165, green: 0.169, blue: 0.188)
    /// Elevated floating custom menu surface (`#232429`)
    static let menuBg = Color(red: 0.137, green: 0.141, blue: 0.161)

    // MARK: - Interactive Fills & Structural Rules

    static let hoverFill = Color.white.opacity(0.07)
    static let pressFill = Color.white.opacity(0.12)
    static let panelRim = Color.white.opacity(0.12)
    static let menuRim = Color.white.opacity(0.13)
    static let focusRing = Color.white.opacity(0.22)
    static let keycapStroke = Color.white.opacity(0.14)

    /// Subtle horizontal section divider (`#ffffff` @ 10%)
    static let rule = Color.white.opacity(0.10)
    /// Subtle inset row hairline (`#ffffff` @ 7%)
    static let ruleSubtle = Color.white.opacity(0.07)

    // MARK: - Ink Hierarchy

    /// Primary ink (`#f0f0f2`)
    static let ink = Color(red: 0.941, green: 0.941, blue: 0.949)
    /// Calm secondary ink (`#8e9198`)
    static let inkMuted = Color(red: 0.557, green: 0.569, blue: 0.596)
    /// Placeholder / disabled ink (`#63666d`)
    static let inkSubtle = Color(red: 0.388, green: 0.400, blue: 0.427)

    // MARK: - Semantic & Provider Accents

    /// Rex status blue (`#2e6be6`)
    static let rexBlue = Color(red: 0.180, green: 0.420, blue: 0.902)
    /// Vapor terracotta accent (`#e85d2a`)
    static let accent = Color(red: 0.910, green: 0.365, blue: 0.165)
    /// Emerald OK (`#32c478`)
    static let ok = Color(red: 0.196, green: 0.769, blue: 0.471)
    /// Amber warn (`#e5a524`)
    static let warn = Color(red: 0.898, green: 0.647, blue: 0.141)
    /// Crimson error (`#e5534b`)
    static let err = Color(red: 0.898, green: 0.325, blue: 0.294)

    /// Claude warm ochre (`#d97547`)
    static let claude = Color(red: 0.851, green: 0.459, blue: 0.278)
    /// Codex teal (`#38ab8f`)
    static let codex = Color(red: 0.220, green: 0.671, blue: 0.561)
    /// Antigravity periwinkle (`#7c8cff`)
    static let antigravity = Color(red: 0.486, green: 0.549, blue: 1.000)

    // MARK: - Panel Dimensions

    static let panelWidth: CGFloat = 420
    static let panelHeight: CGFloat = 540
    static let panelCornerRadius: CGFloat = 14
    static let bottomBarHeight: CGFloat = 38
    static let horizontalMargin: CGFloat = 14

    static func providerColor(_ provider: ProviderKind) -> Color {
        switch provider {
        case .claude: return claude
        case .codex: return codex
        case .antigravity: return antigravity
        case .unknown: return inkMuted
        }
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

// MARK: - Section Header (`12pt` bold title-case OpenMono Nerd)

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
        HStack(spacing: 6) {
            Text(title)
                .font(VaporFont.bold(12))
                .foregroundStyle(VaporTheme.inkMuted)

            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
            }

            Spacer(minLength: 4)

            trailing()
        }
        .padding(.top, 10)
        .padding(.bottom, 5)
    }
}

extension VaporSectionHeader where Trailing == EmptyView {
    init(_ title: String, dotColor: Color? = nil) {
        self.init(title, dotColor: dotColor) {
            EmptyView()
        }
    }
}

// MARK: - Provider Badge (`28×28pt` rounded square, `7pt` radius, `OpenMono Nerd` bold initial)

struct VaporProviderBadge: View {
    let provider: ProviderKind

    var body: some View {
        let tint = VaporTheme.providerColor(provider)
        Text(VaporTheme.providerGlyph(provider))
            .font(VaporFont.bold(13.5))
            .foregroundStyle(tint)
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(0.16))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(tint.opacity(0.28), lineWidth: 0.5)
            )
    }
}

// MARK: - Rex Keycap (`5pt` radius, `0.5pt` `#ffffff@14%` stroke, `11.5pt` OpenMonoNerd-Regular)

struct VaporKeycap: View {
    let text: String
    var highlighted: Bool = false

    var body: some View {
        Text(text)
            .font(VaporFont.regular(11.5))
            .foregroundStyle(highlighted ? VaporTheme.ink : VaporTheme.inkMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(highlighted ? VaporTheme.tabActiveBg : VaporTheme.keycapBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(
                        highlighted ? VaporTheme.focusRing : VaporTheme.keycapStroke,
                        lineWidth: 0.5
                    )
            )
    }
}

// MARK: - Tool Icon Button (`26×26pt`, `6pt` continuous radius)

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
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(foregroundColor)
                .frame(width: 26, height: 26)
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

// MARK: - Custom Action Button Styles (Zero Stock Blue, >= 11.5pt OpenMono Nerd)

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
                .font(VaporFont.bold(compact ? 11.5 : 12))
                .foregroundStyle(textColor)
                .padding(.horizontal, compact ? 10 : 12)
                .padding(.vertical, compact ? 5 : 6.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(fillColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .onHover { hovering in
                    isHovered = hovering
                }
        }

        private var textColor: Color {
            guard isEnabled else { return VaporTheme.inkSubtle }
            switch variant {
            case .inverted:
                return VaporTheme.panelBg
            case .accent:
                return VaporTheme.ink
            case .secondary:
                return isHovered ? VaporTheme.ink : VaporTheme.ink.opacity(0.90)
            case .destructive:
                return VaporTheme.err
            }
        }

        private var fillColor: Color {
            guard isEnabled else { return Color.white.opacity(0.05) }
            switch variant {
            case .inverted:
                if configuration.isPressed { return VaporTheme.ink.opacity(0.84) }
                if isHovered { return Color.white }
                return VaporTheme.ink
            case .accent:
                if configuration.isPressed { return VaporTheme.accent.opacity(0.78) }
                if isHovered { return VaporTheme.accent.opacity(0.92) }
                return VaporTheme.accent
            case .secondary:
                if configuration.isPressed { return VaporTheme.pressFill }
                if isHovered { return VaporTheme.tabActiveBg }
                return VaporTheme.fieldBg
            case .destructive:
                if configuration.isPressed { return VaporTheme.err.opacity(0.24) }
                if isHovered { return VaporTheme.err.opacity(0.18) }
                return VaporTheme.err.opacity(0.12)
            }
        }

        private var borderColor: Color {
            guard isEnabled else { return VaporTheme.ruleSubtle }
            switch variant {
            case .inverted:
                return .clear
            case .accent:
                return VaporTheme.accent.opacity(0.40)
            case .secondary:
                return isHovered ? VaporTheme.focusRing : VaporTheme.rule
            case .destructive:
                return VaporTheme.err.opacity(0.32)
            }
        }
    }
}

// MARK: - Mono Chip (`11.5pt` OpenMonoNerd-Regular, `5pt` continuous radius)

struct VaporMonoChip: View {
    let text: String
    var tint: Color? = nil

    var body: some View {
        let fg = tint ?? VaporTheme.inkMuted
        let fill = tint.map { $0.opacity(0.12) } ?? VaporTheme.fieldBg
        let stroke = tint.map { $0.opacity(0.26) } ?? VaporTheme.rule

        Text(text)
            .font(VaporFont.regular(11.5))
            .foregroundStyle(fg)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(stroke, lineWidth: 0.5)
            )
    }
}

// MARK: - Mini Segmented Control (`11.5pt` OpenMono Nerd, zero stock blue)

struct VaporMiniSegmentedOption<ID: Hashable>: Identifiable {
    let id: ID
    let label: String
    let accessibilityId: String?

    init(id: ID, label: String, accessibilityId: String? = nil) {
        self.id = id
        self.label = label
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
        .background(VaporTheme.fieldBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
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
                Text(option.label)
                    .font(isSelected ? VaporFont.bold(11.5) : VaporFont.regular(11.5))
                    .foregroundStyle(foregroundColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        isSelected ? VaporTheme.tabActiveBg : (isHovered ? VaporTheme.hoverFill : Color.clear),
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)
            .modifier(OptionalAccessibilityIdentifier(id: option.accessibilityId))
            .onHover { hovering in
                isHovered = hovering
            }
        }

        private var foregroundColor: Color {
            if isSelected { return VaporTheme.ink }
            if isHovered { return VaporTheme.ink.opacity(0.86) }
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
                        .frame(width: 32, height: 18)
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    configuration.isOn ? VaporTheme.accent.opacity(0.50) : VaporTheme.rule,
                                    lineWidth: 0.5
                                )
                        )
                    Circle()
                        .fill(isEnabled ? VaporTheme.ink : VaporTheme.inkSubtle)
                        .frame(width: 14, height: 14)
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

// MARK: - Subpage Bottom Bar (`38pt` tall, matches Rex bottom bar)

struct VaporSubpageBottomBar: View {
    let leftLabel: String
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VaporHairline()
            HStack(spacing: 8) {
                Text(leftLabel)
                    .font(VaporFont.regular(12))
                    .foregroundStyle(VaporTheme.inkMuted)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button(action: onBack) {
                    HStack(spacing: 6) {
                        Text("Back")
                            .font(VaporFont.regular(12))
                            .foregroundStyle(VaporTheme.inkMuted)
                        VaporKeycap(text: "Esc")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, VaporTheme.horizontalMargin)
            .frame(height: VaporTheme.bottomBarHeight)
            .background(VaporTheme.panelBg)
        }
    }
}
