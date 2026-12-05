import os
import SwiftUI
import VaporMacCore

// MARK: - Cross-Platform Monospace Font Registry (Zero AppKit/UIKit Imports)

public enum VaporFontRegistry {
    public static let regularPostScriptName = "OpenMonoNerd-Regular"
    public static let boldPostScriptName = "OpenMonoNerd-Bold"

    private struct AvailabilityState: Sendable {
        var hasRegular = false
        var hasBold = false
    }

    private static let state = OSAllocatedUnfairLock(initialState: AvailabilityState())

    public static func setAvailable(regular: Bool, bold: Bool) {
        state.withLock { s in
            s.hasRegular = regular
            s.hasBold = bold
        }
    }

    public static var isRegularAvailable: Bool {
        state.withLock { $0.hasRegular }
    }

    public static var isBoldAvailable: Bool {
        state.withLock { $0.hasBold }
    }
}

public enum VaporFont {
    public static func regular(_ size: CGFloat) -> Font {
        if VaporFontRegistry.isRegularAvailable {
            return .custom(VaporFontRegistry.regularPostScriptName, size: size)
        }
        return .system(size: size, weight: .regular, design: .monospaced)
    }

    public static func bold(_ size: CGFloat) -> Font {
        if VaporFontRegistry.isBoldAvailable {
            return .custom(VaporFontRegistry.boldPostScriptName, size: size)
        }
        return .system(size: size, weight: .bold, design: .monospaced)
    }
}

// MARK: - Rex-Native Matte Charcoal Design Tokens

public enum VaporTheme {
    // MARK: - Surface Palette

    /// Primary panel surface (`#1e1f22`)
    public static let panelBg = Color(red: 0.118, green: 0.122, blue: 0.133)
    /// Recessed search/dispatch input & control pill fill (`#2a2b30`)
    public static let fieldBg = Color(red: 0.165, green: 0.169, blue: 0.188)
    /// Signature recessed inset callout box (`#26272b`)
    public static let calloutBg = Color(red: 0.149, green: 0.153, blue: 0.169)
    /// Borderless flat row hover fill (`#28292e`)
    public static let rowHover = Color(red: 0.157, green: 0.161, blue: 0.180)
    /// Active bottom-bar tab pill (`#2d2e34`)
    public static let tabActiveBg = Color(red: 0.176, green: 0.180, blue: 0.204)
    /// Keycap fill (`#2a2b30`)
    public static let keycapBg = Color(red: 0.165, green: 0.169, blue: 0.188)
    /// Elevated floating custom menu surface (`#232429`)
    public static let menuBg = Color(red: 0.137, green: 0.141, blue: 0.161)

    // MARK: - Interactive Fills & Structural Rules

    public static let hoverFill = Color.white.opacity(0.07)
    public static let pressFill = Color.white.opacity(0.12)
    public static let panelRim = Color.white.opacity(0.12)
    public static let menuRim = Color.white.opacity(0.13)
    public static let focusRing = Color.white.opacity(0.22)
    public static let keycapStroke = Color.white.opacity(0.14)

    /// Subtle horizontal section divider (`#ffffff` @ 10%)
    public static let rule = Color.white.opacity(0.10)
    /// Subtle inset row hairline (`#ffffff` @ 7%)
    public static let ruleSubtle = Color.white.opacity(0.07)

    // MARK: - Ink Hierarchy

    /// Primary ink (`#f0f0f2`)
    public static let ink = Color(red: 0.941, green: 0.941, blue: 0.949)
    /// Calm secondary ink (`#8e9198`)
    public static let inkMuted = Color(red: 0.557, green: 0.569, blue: 0.596)
    /// Placeholder / disabled ink (`#63666d`)
    public static let inkSubtle = Color(red: 0.388, green: 0.400, blue: 0.427)

    // MARK: - Semantic & Provider Accents

    /// Rex status blue (`#2e6be6`)
    public static let rexBlue = Color(red: 0.180, green: 0.420, blue: 0.902)
    /// Vapor terracotta accent (`#e85d2a`)
    public static let accent = Color(red: 0.910, green: 0.365, blue: 0.165)
    /// Emerald OK (`#32c478`)
    public static let ok = Color(red: 0.196, green: 0.769, blue: 0.471)
    /// Amber warn (`#e5a524`)
    public static let warn = Color(red: 0.898, green: 0.647, blue: 0.141)
    /// Crimson error (`#e5534b`)
    public static let err = Color(red: 0.898, green: 0.325, blue: 0.294)

    /// Claude warm ochre (`#d97547`)
    public static let claude = Color(red: 0.851, green: 0.459, blue: 0.278)
    /// Codex teal (`#38ab8f`)
    public static let codex = Color(red: 0.220, green: 0.671, blue: 0.561)
    /// Antigravity periwinkle (`#7c8cff`)
    public static let antigravity = Color(red: 0.486, green: 0.549, blue: 1.000)

    // MARK: - Panel Dimensions (macOS)

    public static let panelWidth: CGFloat = 420
    public static let panelHeight: CGFloat = 540
    public static let panelCornerRadius: CGFloat = 14
    public static let bottomBarHeight: CGFloat = 38
    public static let horizontalMargin: CGFloat = 14

    public static func providerColor(_ provider: ProviderKind) -> Color {
        switch provider {
        case .claude: return claude
        case .codex: return codex
        case .antigravity: return antigravity
        case .unknown: return inkMuted
        }
    }

    public static func providerGlyph(_ provider: ProviderKind) -> String {
        switch provider {
        case .claude: return "C"
        case .codex: return "X"
        case .antigravity: return "A"
        case .unknown(let raw):
            return raw.first.map { String($0).uppercased() } ?? "?"
        }
    }

    public static func quotaColor(for fraction: Double) -> Color {
        if fraction >= 0.90 {
            return err
        } else if fraction >= 0.72 {
            return warn
        } else {
            return ok
        }
    }

    /// Formats a relative timestamp, returning `"now"` for <10s and delegating to `DurationFormatter` otherwise.
    public static func relativeTime(since timestampSecs: UInt64, nowSecs: UInt64) -> String {
        if nowSecs <= timestampSecs || (nowSecs - timestampSecs) < 10 {
            return "now"
        }
        return DurationFormatter.formatElapsed(since: timestampSecs, nowSecs: nowSecs)
    }
}

// MARK: - Structural Hairlines

public struct VaporHairline: View {
    public var subtle: Bool

    public init(subtle: Bool = false) {
        self.subtle = subtle
    }

    public var body: some View {
        Rectangle()
            .fill(subtle ? VaporTheme.ruleSubtle : VaporTheme.rule)
            .frame(height: 0.5)
    }
}

// MARK: - Section Header

public struct VaporSectionHeader<Trailing: View>: View {
    public let title: String
    public var dotColor: Color?
    @ViewBuilder public var trailing: () -> Trailing

    public init(
        _ title: String,
        dotColor: Color? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.dotColor = dotColor
        self.trailing = trailing
    }

    public var body: some View {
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

public extension VaporSectionHeader where Trailing == EmptyView {
    init(_ title: String, dotColor: Color? = nil) {
        self.init(title, dotColor: dotColor) {
            EmptyView()
        }
    }
}

// MARK: - Provider Badge

public struct VaporProviderBadge: View {
    public let provider: ProviderKind

    public init(provider: ProviderKind) {
        self.provider = provider
    }

    public var body: some View {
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

// MARK: - Rex Keycap

public struct VaporKeycap: View {
    public let text: String
    public var highlighted: Bool

    public init(text: String, highlighted: Bool = false) {
        self.text = text
        self.highlighted = highlighted
    }

    public var body: some View {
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

// MARK: - Tool Icon Button

public struct VaporToolButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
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

// MARK: - Custom Action Button Styles

public enum VaporButtonVariant: Sendable {
    case inverted
    case accent
    case secondary
    case destructive
}

public struct VaporActionButtonStyle: ButtonStyle {
    public var variant: VaporButtonVariant
    public var compact: Bool

    public init(variant: VaporButtonVariant = .secondary, compact: Bool = false) {
        self.variant = variant
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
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

// MARK: - Mono Chip

public struct VaporMonoChip: View {
    public let text: String
    public var tint: Color?

    public init(text: String, tint: Color? = nil) {
        self.text = text
        self.tint = tint
    }

    public var body: some View {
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

// MARK: - Mini Segmented Control

public struct VaporMiniSegmentedOption<ID: Hashable>: Identifiable {
    public let id: ID
    public let label: String
    public let accessibilityId: String?

    public init(id: ID, label: String, accessibilityId: String? = nil) {
        self.id = id
        self.label = label
        self.accessibilityId = accessibilityId
    }
}

public struct VaporMiniSegmented<ID: Hashable>: View {
    @Binding public var selection: ID
    public let options: [VaporMiniSegmentedOption<ID>]

    public init(selection: Binding<ID>, options: [VaporMiniSegmentedOption<ID>]) {
        self._selection = selection
        self.options = options
    }

    public var body: some View {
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

// MARK: - Custom Matte Toggle Style

public struct VaporToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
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

// MARK: - Subpage Bottom Bar

public struct VaporSubpageBottomBar: View {
    public let leftLabel: String
    public let onBack: () -> Void

    public init(leftLabel: String, onBack: @escaping () -> Void) {
        self.leftLabel = leftLabel
        self.onBack = onBack
    }

    public var body: some View {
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
