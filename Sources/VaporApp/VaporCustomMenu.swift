import AppKit
import Observation
import SwiftUI
import VaporMacCore
import VaporUI

// MARK: - Custom Rex-Native Floating Menu System (Zero Stock NSMenu / NSPopover)

struct VaporMenuItem: Identifiable {
    let id: String
    let title: String
    var subtitle: String? = nil
    var providerIcon: ProviderKind? = nil
    var dotColor: Color? = nil
    var glyph: VaporGlyph? = nil
    var isSelected: Bool = false
    var isDestructive: Bool = false
    var isDividerBefore: Bool = false
    var accessibilityId: String? = nil
    let action: @MainActor () -> Void
}

struct VaporMenuPresentation {
    let id: String
    let anchorRect: CGRect
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let alignment: HorizontalAlignment
    let items: [VaporMenuItem]
}

/// Root-level coordinator for custom floating selectors and action menus.
/// Mounted once on `RootPopoverView` so menus never clip inside scroll views
/// and receive crisp `Esc` / `↑` / `↓` / `Return` keyboard navigation.
@MainActor
@Observable
final class VaporOverlayCoordinator {
    var activeMenu: VaporMenuPresentation?
    var highlightedIndex: Int?

    var isMenuOpen: Bool { activeMenu != nil }

    func isOpen(id: String) -> Bool {
        activeMenu?.id == id
    }

    func toggle(
        id: String,
        anchorRect: CGRect,
        minWidth: CGFloat = 156,
        maxWidth: CGFloat = 280,
        alignment: HorizontalAlignment = .leading,
        items: [VaporMenuItem]
    ) {
        if activeMenu?.id == id {
            dismiss()
            return
        }
        open(
            id: id,
            anchorRect: anchorRect,
            minWidth: minWidth,
            maxWidth: maxWidth,
            alignment: alignment,
            items: items
        )
    }

    func open(
        id: String,
        anchorRect: CGRect,
        minWidth: CGFloat = 156,
        maxWidth: CGFloat = 280,
        alignment: HorizontalAlignment = .leading,
        items: [VaporMenuItem]
    ) {
        guard !items.isEmpty else {
            dismiss()
            return
        }
        activeMenu = VaporMenuPresentation(
            id: id,
            anchorRect: anchorRect,
            minWidth: minWidth,
            maxWidth: maxWidth,
            alignment: alignment,
            items: items
        )
        highlightedIndex = items.firstIndex(where: \.isSelected) ?? 0
    }

    func dismiss() {
        activeMenu = nil
        highlightedIndex = nil
    }

    func moveHighlight(delta: Int) {
        guard let menu = activeMenu, !menu.items.isEmpty else { return }
        let count = menu.items.count
        let current = highlightedIndex ?? (delta > 0 ? -1 : 0)
        let next = (current + delta + count) % count
        highlightedIndex = next
    }

    @discardableResult
    func commitHighlighted() -> Bool {
        guard let menu = activeMenu,
              let idx = highlightedIndex,
              menu.items.indices.contains(idx) else {
            return false
        }
        let item = menu.items[idx]
        dismiss()
        item.action()
        return true
    }

    /// Handles Escape, Up/Down arrows, and Return/Enter while a custom menu is open.
    /// Returns `true` if the event was consumed.
    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard activeMenu != nil else { return false }
        switch event.keyCode {
        case 53: // Escape
            dismiss()
            return true
        case 125: // Down arrow
            moveHighlight(delta: 1)
            return true
        case 126: // Up arrow
            moveHighlight(delta: -1)
            return true
        case 36, 76: // Return / Keypad Enter
            return commitHighlighted()
        default:
            return false
        }
    }
}

// MARK: - Coordinate-Space Frame Capture (macOS 14+ Compatible)

private struct VaporFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

/// Custom matte selector/menu trigger button.
/// Captures its exact frame inside the `"vaporPanel"` coordinate space and opens
/// a GPU-composited floating `VaporCustomMenu` at the root overlay layer.
struct VaporMenuTrigger<Label: View>: View {
    let id: String
    let coordinator: VaporOverlayCoordinator
    var minWidth: CGFloat = 156
    var maxWidth: CGFloat = 280
    var alignment: HorizontalAlignment = .leading
    var accessibilityId: String? = nil
    let items: () -> [VaporMenuItem]
    @ViewBuilder let label: (_ isOpen: Bool, _ isHovered: Bool) -> Label

    @State private var anchorRect: CGRect = .zero
    @State private var isHovered = false

    private var isOpen: Bool {
        coordinator.isOpen(id: id)
    }

    var body: some View {
        Button {
            coordinator.toggle(
                id: id,
                anchorRect: anchorRect,
                minWidth: minWidth,
                maxWidth: maxWidth,
                alignment: alignment,
                items: items()
            )
        } label: {
            label(isOpen, isHovered)
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .preference(
                                key: VaporFramePreferenceKey.self,
                                value: geo.frame(in: .named("vaporPanel"))
                            )
                    }
                )
        }
        .buttonStyle(.plain)
        .onPreferenceChange(VaporFramePreferenceKey.self) { rect in
            if rect != .zero && rect != anchorRect {
                anchorRect = rect
            }
        }
        .onHover { hovering in
            isHovered = hovering
        }
        .modifier(VaporOptionalAccessibilityId(id: accessibilityId))
    }
}

private struct VaporOptionalAccessibilityId: ViewModifier {
    let id: String?

    func body(content: Content) -> some View {
        if let id {
            content.accessibilityIdentifier(id)
        } else {
            content
        }
    }
}

// MARK: - Secondary-Click (Right-Click) Custom Context Menu Modifier

private struct VaporRightClickCatcher: NSViewRepresentable {
    let onRightClick: @MainActor (CGPoint) -> Void

    func makeNSView(context: Context) -> RightClickCatcherView {
        let view = RightClickCatcherView()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ nsView: RightClickCatcherView, context: Context) {
        nsView.onRightClick = onRightClick
    }

    final class RightClickCatcherView: NSView {
        var onRightClick: (@MainActor (CGPoint) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            // Only intercept secondary (right) clicks; let normal left clicks & hover pass straight through.
            guard let event = NSApp.currentEvent,
                  event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else {
                return nil
            }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) {
            let local = convert(event.locationInWindow, from: nil)
            let flippedY = bounds.height - local.y
            let point = CGPoint(x: local.x, y: flippedY)
            Task { @MainActor [weak self] in
                self?.onRightClick?(point)
            }
        }
    }
}

extension View {
    /// Attaches a custom Rex-native right-click menu using `VaporOverlayCoordinator` (zero stock `.contextMenu`).
    func vaporContextMenu(
        id: String,
        coordinator: VaporOverlayCoordinator,
        minWidth: CGFloat = 156,
        items: @escaping () -> [VaporMenuItem]
    ) -> some View {
        modifier(VaporContextMenuModifier(id: id, coordinator: coordinator, minWidth: minWidth, items: items))
    }
}

private struct VaporContextMenuModifier: ViewModifier {
    let id: String
    let coordinator: VaporOverlayCoordinator
    let minWidth: CGFloat
    let items: () -> [VaporMenuItem]

    @State private var rowRect: CGRect = .zero

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { geo in
                    Color.clear
                        .preference(
                            key: VaporFramePreferenceKey.self,
                            value: geo.frame(in: .named("vaporPanel"))
                        )
                }
            )
            .onPreferenceChange(VaporFramePreferenceKey.self) { rect in
                if rect != .zero && rect != rowRect {
                    rowRect = rect
                }
            }
            .overlay(
                VaporRightClickCatcher { localPoint in
                    let anchor = CGRect(
                        x: rowRect.minX + localPoint.x,
                        y: rowRect.minY + localPoint.y,
                        width: 1,
                        height: 1
                    )
                    coordinator.open(
                        id: id,
                        anchorRect: anchor,
                        minWidth: minWidth,
                        maxWidth: 210,
                        alignment: .leading,
                        items: items()
                    )
                }
            )
    }
}

// MARK: - Root Floating Overlay Host

struct VaporMenuOverlayHost: View {
    let coordinator: VaporOverlayCoordinator

    private static let rowHeight: CGFloat = 28
    private static let dividerHeight: CGFloat = 9
    private static let verticalPadding: CGFloat = 4
    private static let maxMenuHeight: CGFloat = 236
    private static let edgeInset: CGFloat = 8
    private static let anchorGap: CGFloat = 4

    var body: some View {
        GeometryReader { container in
            if let menu = coordinator.activeMenu {
                ZStack(alignment: .topLeading) {
                    // Instant click-outside dismissal without dismissing the FloatingPanel
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            coordinator.dismiss()
                        }

                    let layout = computeLayout(for: menu, in: container.size)

                    VaporFloatingMenuSurface(
                        menu: menu,
                        coordinator: coordinator,
                        width: layout.width,
                        maxHeight: layout.height,
                        needsScroll: layout.needsScroll
                    )
                    .offset(x: layout.origin.x, y: layout.origin.y)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: layout.scaleAnchor)),
                            removal: .opacity
                        )
                    )
                }
                .frame(width: container.size.width, height: container.size.height, alignment: .topLeading)
            }
        }
        .animation(.easeOut(duration: 0.10), value: coordinator.activeMenu?.id)
    }

    private struct MenuLayout {
        let origin: CGPoint
        let width: CGFloat
        let height: CGFloat
        let needsScroll: Bool
        let scaleAnchor: UnitPoint
    }

    private func computeLayout(for menu: VaporMenuPresentation, in containerSize: CGSize) -> MenuLayout {
        let measureFont = NSFont(name: VaporFontRegistry.regularPostScriptName, size: 12)
            ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let widestRowPx = menu.items.map { item -> CGFloat in
            let titleWidth = (item.title as NSString).size(withAttributes: [.font: measureFont]).width
            let subWidth: CGFloat = item.subtitle.map {
                ($0 as NSString).size(withAttributes: [.font: measureFont]).width + 18
            } ?? 0
            let leadingWidth: CGFloat = (item.providerIcon != nil || item.dotColor != nil || item.glyph != nil) ? 24 : 0
            let trailingCheckWidth: CGFloat = item.isSelected ? 22 : 6
            return ceil(titleWidth + subWidth + leadingWidth + trailingCheckWidth + 28)
        }.max() ?? 140
        let width = min(
            max(menu.minWidth, widestRowPx),
            min(menu.maxWidth, containerSize.width - Self.edgeInset * 2)
        )

        let dividerCount = menu.items.filter(\.isDividerBefore).count
        let contentHeight = CGFloat(menu.items.count) * Self.rowHeight
            + CGFloat(dividerCount) * Self.dividerHeight
            + Self.verticalPadding * 2
        let height = min(contentHeight, Self.maxMenuHeight)
        let needsScroll = contentHeight > Self.maxMenuHeight

        let rawX: CGFloat = switch menu.alignment {
        case .trailing:
            menu.anchorRect.maxX - width
        case .center:
            menu.anchorRect.midX - width / 2
        default:
            menu.anchorRect.minX
        }
        let clampedX = min(
            max(Self.edgeInset, rawX),
            max(Self.edgeInset, containerSize.width - width - Self.edgeInset)
        )

        let spaceBelow = containerSize.height - menu.anchorRect.maxY - Self.edgeInset
        let openBelow = spaceBelow >= height + Self.anchorGap || menu.anchorRect.minY < height + Self.anchorGap

        let rawY: CGFloat = openBelow
            ? menu.anchorRect.maxY + Self.anchorGap
            : menu.anchorRect.minY - height - Self.anchorGap
        let clampedY = min(
            max(Self.edgeInset, rawY),
            max(Self.edgeInset, containerSize.height - height - Self.edgeInset)
        )

        let scaleAnchor: UnitPoint = openBelow
            ? (menu.alignment == .trailing ? .topTrailing : .topLeading)
            : (menu.alignment == .trailing ? .bottomTrailing : .bottomLeading)

        return MenuLayout(
            origin: CGPoint(x: clampedX, y: clampedY),
            width: width,
            height: height,
            needsScroll: needsScroll,
            scaleAnchor: scaleAnchor
        )
    }
}

private struct VaporFloatingMenuSurface: View {
    let menu: VaporMenuPresentation
    let coordinator: VaporOverlayCoordinator
    let width: CGFloat
    let maxHeight: CGFloat
    let needsScroll: Bool

    var body: some View {
        Group {
            if needsScroll {
                VaporSmoothScrollView {
                    itemsStack
                }
                .frame(height: maxHeight)
            } else {
                itemsStack
            }
        }
        .frame(width: width)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(VaporTheme.menuBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(VaporTheme.menuRim, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 14, x: 0, y: 6)
        .compositingGroup()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vapor.menu.\(menu.id)")
    }

    private var itemsStack: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(menu.items.enumerated()), id: \.element.id) { index, item in
                if item.isDividerBefore && index > 0 {
                    VaporHairline()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }

                VaporMenuRow(
                    item: item,
                    isHighlighted: coordinator.highlightedIndex == index
                ) {
                    coordinator.dismiss()
                    item.action()
                } onHoverChange: { hovering in
                    if hovering {
                        coordinator.highlightedIndex = index
                    } else if coordinator.highlightedIndex == index {
                        coordinator.highlightedIndex = nil
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
    }
}

private struct VaporMenuRow: View {
    let item: VaporMenuItem
    let isHighlighted: Bool
    let onSelect: () -> Void
    let onHoverChange: (Bool) -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                if let provider = item.providerIcon {
                    VaporProviderIcon(provider: provider, size: 13.5)
                        .frame(width: 15, alignment: .center)
                } else if let dotColor = item.dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                } else if let glyph = item.glyph {
                    VaporGlyphIcon(glyph: glyph, size: 14)
                        .foregroundStyle(iconColor)
                        .frame(width: 15, alignment: .center)
                }

                Text(item.title)
                    .font(VaporFont.regular(12))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(VaporFont.regular(10))
                        .foregroundStyle(VaporTheme.inkMuted)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(VaporTheme.fieldBg)
                        )
                }

                Spacer(minLength: 6)

                if item.isSelected {
                    VaporGlyphIcon(glyph: .check, size: 13)
                        .foregroundStyle(VaporTheme.ink)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(rowFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover(perform: onHoverChange)
        .modifier(VaporOptionalAccessibilityId(id: item.accessibilityId))
    }

    private var titleColor: Color {
        if item.isDestructive {
            return VaporTheme.err
        }
        return isHighlighted || item.isSelected ? VaporTheme.ink : VaporTheme.ink.opacity(0.88)
    }

    private var iconColor: Color {
        if item.isDestructive {
            return VaporTheme.err
        }
        return isHighlighted ? VaporTheme.ink : VaporTheme.inkMuted
    }

    private var rowFill: Color {
        guard isHighlighted else { return .clear }
        return item.isDestructive ? VaporTheme.err.opacity(0.14) : VaporTheme.rowHover
    }
}
