import SwiftUI
import VaporMacCore

/// Vapor Town dark-first Swiss-grid obsidian design tokens and micro-craft primitives.
enum VaporTheme {
    // MARK: - Surface Palette

    /// Primary canvas (`#121212`)
    static let canvas = Color(red: 0.071, green: 0.071, blue: 0.071)
    /// Standard surface (`#191919`)
    static let surface = Color(red: 0.098, green: 0.098, blue: 0.098)
    /// Card surface (`#181818`)
    static let card = Color(red: 0.094, green: 0.094, blue: 0.094)
    /// Header subtle elevation (`#161616`)
    static let header = Color(red: 0.086, green: 0.086, blue: 0.086)
    /// Micro footer surface (`#151515`)
    static let footer = Color(red: 0.082, green: 0.082, blue: 0.082)
    /// Elevated control surface (`#232323`)
    static let surfaceElevated = Color(red: 0.137, green: 0.137, blue: 0.137)
    /// Recessed input / track well (`#0d0d0d`)
    static let well = Color(red: 0.051, green: 0.051, blue: 0.051)

    // MARK: - Interactive Fills & Structural Rules

    static let hoverFill = Color.white.opacity(0.07)
    static let activeFill = Color.white.opacity(0.11)
    static let pressFill = Color.white.opacity(0.14)

    /// Primary hairline rule (`#f2f2f0` @ 14%)
    static let rule = Color(red: 0.949, green: 0.949, blue: 0.941, opacity: 0.14)
    /// Subtle hairline divider (`#f2f2f0` @ 8%)
    static let ruleSubtle = Color(red: 0.949, green: 0.949, blue: 0.941, opacity: 0.08)

    // MARK: - Ink Hierarchy

    /// Primary ink (`#f2f2f0`)
    static let ink = Color(red: 0.949, green: 0.949, blue: 0.941)
    /// Secondary ink (`#f2f2f0` @ 66%)
    static let inkMuted = Color(red: 0.949, green: 0.949, blue: 0.941, opacity: 0.66)
    /// Tertiary ink (`#f2f2f0` @ 38%)
    static let inkSubtle = Color(red: 0.949, green: 0.949, blue: 0.941, opacity: 0.38)

    // MARK: - Semantic & Provider Accents

    /// Terracotta accent (`#e85d2a`)
    static let accent = Color(red: 0.910, green: 0.365, blue: 0.165)
    /// Emerald OK (`#2fa36b`)
    static let ok = Color(red: 0.184, green: 0.639, blue: 0.420)
    /// Amber warn (`#d49b27`)
    static let warn = Color(red: 0.831, green: 0.608, blue: 0.153)
    /// Crimson error (`#d94b3d`)
    static let err = Color(red: 0.851, green: 0.294, blue: 0.239)

    /// Claude warm ochre (`#d97547`)
    static let claude = Color(red: 0.851, green: 0.459, blue: 0.278)
    /// Codex teal (`#38ab8f`)
    static let codex = Color(red: 0.220, green: 0.671, blue: 0.561)
    /// Antigravity periwinkle (`#7c8cff`)
    static let antigravity = Color(red: 0.486, green: 0.549, blue: 1.000)

    // MARK: - Panel Dimensions

    static let panelWidth: CGFloat = 400
    static let panelHeight: CGFloat = 520
    static let panelCornerRadius: CGFloat = 12
    static let headerHeight: CGFloat = 44
    static let footerHeight: CGFloat = 26

    static func providerColor(_ provider: ProviderKind) -> Color {
        switch provider {
        case .claude: return claude
        case .codex: return codex
        case .antigravity: return antigravity
        case .unknown: return inkMuted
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
                .font(.system(size: 12, weight: .medium))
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
            guard isEnabled else { return VaporTheme.inkSubtle.opacity(0.6) }
            return (isHovered || configuration.isPressed) ? VaporTheme.ink : VaporTheme.inkMuted
        }

        private var backgroundColor: Color {
            guard isEnabled else { return .clear }
            if configuration.isPressed { return VaporTheme.pressFill }
            if isHovered { return VaporTheme.hoverFill }
            return .clear
        }
    }
}

// MARK: - Custom Action Button Styles (Zero Stock Blue)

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
                .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                .foregroundStyle(textColor)
                .padding(.horizontal, compact ? 8 : 11)
                .padding(.vertical, compact ? 4 : 6)
                .background(
                    RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous)
                        .fill(fillColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous))
                .onHover { hovering in
                    isHovered = hovering
                }
        }

        private var textColor: Color {
            guard isEnabled else { return VaporTheme.inkSubtle }
            switch variant {
            case .inverted:
                return VaporTheme.canvas
            case .accent:
                return VaporTheme.ink
            case .secondary:
                return isHovered ? VaporTheme.ink : VaporTheme.ink.opacity(0.88)
            case .destructive:
                return VaporTheme.err
            }
        }

        private var fillColor: Color {
            guard isEnabled else { return Color.white.opacity(0.05) }
            switch variant {
            case .inverted:
                if configuration.isPressed { return VaporTheme.ink.opacity(0.82) }
                if isHovered { return Color.white }
                return VaporTheme.ink
            case .accent:
                if configuration.isPressed { return VaporTheme.accent.opacity(0.78) }
                if isHovered { return VaporTheme.accent.opacity(0.92) }
                return VaporTheme.accent
            case .secondary:
                if configuration.isPressed { return VaporTheme.pressFill }
                if isHovered { return VaporTheme.surfaceElevated.opacity(1.15) }
                return VaporTheme.surfaceElevated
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
                return VaporTheme.accent.opacity(0.4)
            case .secondary:
                return isHovered ? VaporTheme.ink.opacity(0.22) : VaporTheme.rule
            case .destructive:
                return VaporTheme.err.opacity(0.32)
            }
        }
    }
}

// MARK: - Status Pill (`6pt` dot + `10pt` semibold mono, Capsule)

struct VaporStatusPill: View {
    let text: String
    let color: Color
    var showDot: Bool = true

    var body: some View {
        HStack(spacing: 4) {
            if showDot {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(color.opacity(0.28), lineWidth: 0.5)
        )
    }
}

// MARK: - Mono Chip (`10pt` medium mono, `5pt` continuous radius)

struct VaporMonoChip: View {
    let text: String
    var tint: Color? = nil

    var body: some View {
        let fg = tint ?? VaporTheme.inkMuted
        let fill = tint.map { $0.opacity(0.10) } ?? Color.white.opacity(0.06)
        let stroke = tint.map { $0.opacity(0.22) } ?? VaporTheme.rule

        Text(text)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(fg)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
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

// MARK: - Underline Tabs (`34pt` tall, uppercase `10.5pt` bold mono + `2pt` terracotta indicator)

struct VaporUnderlineTabItem<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
    let count: Int?
    let accessibilityId: String

    init(id: ID, title: String, count: Int? = nil, accessibilityId: String) {
        self.id = id
        self.title = title
        self.count = count
        self.accessibilityId = accessibilityId
    }
}

struct VaporUnderlineTabs<ID: Hashable>: View {
    @Binding var selection: ID
    let items: [VaporUnderlineTabItem<ID>]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(items) { item in
                    VaporUnderlineTabButton(
                        item: item,
                        isSelected: selection == item.id
                    ) {
                        selection = item.id
                    }
                }
            }
            .frame(height: 34)
            .padding(.horizontal, 12)
            VaporHairline()
        }
        .background(VaporTheme.canvas)
    }

    private struct VaporUnderlineTabButton: View {
        let item: VaporUnderlineTabItem<ID>
        let isSelected: Bool
        let action: () -> Void
        @State private var isHovered = false

        var body: some View {
            Button(action: action) {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 5) {
                        Text(item.title.uppercased())
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .kerning(0.63)
                            .foregroundStyle(labelColor)
                        if let count = item.count, count > 0 {
                            Text("\(count)")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? VaporTheme.accent : VaporTheme.inkMuted)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(
                                    (isSelected ? VaporTheme.accent.opacity(0.16) : Color.white.opacity(0.07)),
                                    in: Capsule()
                                )
                        }
                    }
                    Spacer(minLength: 0)
                    Rectangle()
                        .fill(isSelected ? VaporTheme.accent : Color.clear)
                        .frame(height: 2)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(item.accessibilityId)
            .onHover { hovering in
                isHovered = hovering
            }
        }

        private var labelColor: Color {
            if isSelected { return VaporTheme.ink }
            if isHovered { return VaporTheme.ink.opacity(0.84) }
            return VaporTheme.inkSubtle
        }
    }
}

// MARK: - Mini Segmented Control (`oh-app` ComposerEffortControl style, zero stock blue)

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
        .background(Color.white.opacity(0.05), in: Capsule())
        .overlay(
            Capsule()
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
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium, design: .monospaced))
                    .foregroundStyle(foregroundColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(
                        isSelected ? Color.white.opacity(0.14) : (isHovered ? VaporTheme.hoverFill : Color.clear),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .modifier(OptionalAccessibilityIdentifier(id: option.accessibilityId))
            .onHover { hovering in
                isHovered = hovering
            }
        }

        private var foregroundColor: Color {
            if isSelected { return VaporTheme.ink }
            if isHovered { return VaporTheme.ink.opacity(0.82) }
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

// MARK: - Custom Obsidian Toggle Style (Zero Stock Blue)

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
                        .frame(width: 30, height: 17)
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    configuration.isOn ? VaporTheme.accent.opacity(0.5) : VaporTheme.rule,
                                    lineWidth: 0.5
                                )
                        )
                    Circle()
                        .fill(isEnabled ? VaporTheme.ink : VaporTheme.inkSubtle)
                        .frame(width: 13, height: 13)
                        .padding(2)
                }
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1.0 : 0.45)
        }
    }

    private func trackFill(isOn: Bool) -> Color {
        guard isEnabled else { return VaporTheme.well }
        return isOn ? VaporTheme.accent : VaporTheme.surfaceElevated
    }
}

// MARK: - Pinned Micro Footer (`26pt` tall, `#151515` + `0.5pt` top rule)

struct VaporMicroFooter: View {
    let store: PoolStore

    var body: some View {
        VStack(spacing: 0) {
            VaporHairline()
            HStack(spacing: 6) {
                Circle()
                    .fill(daemonConnected ? VaporTheme.ok : VaporTheme.err)
                    .frame(width: 5, height: 5)

                Text(daemonLabel)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(VaporTheme.inkMuted)
                    .lineLimit(1)

                Text("·")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(VaporTheme.inkSubtle)

                Text(browserLabel)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(VaporTheme.inkSubtle)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                Text("⌘⇧V")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(VaporTheme.inkSubtle)
            }
            .padding(.horizontal, 12)
            .frame(height: VaporTheme.footerHeight)
            .background(VaporTheme.footer)
        }
    }

    private var daemonConnected: Bool {
        if case .connected = store.state.connection { return true }
        return false
    }

    private var daemonLabel: String {
        guard daemonConnected else { return "vapord offline" }
        let version = store.daemonVersion ?? store.state.metadata["version"]
        if let version, !version.isEmpty {
            return "vapord \(version)"
        }
        return "vapord online"
    }

    private var browserLabel: String {
        switch store.browserStatus {
        case .running(let version, let tabs, _):
            let tabWord = tabs.count == 1 ? "tab" : "tabs"
            return "browser \(version) · \(tabs.count) \(tabWord)"
        case .stopped:
            return "browser stopped"
        case .notInstalled:
            return "browser offline"
        }
    }
}
