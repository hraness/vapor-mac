import AppKit
import SwiftUI
import VaporMacCore
import VaporUI

/// The main window: sessions on the left, the selected one (or a new one, or Settings) on
/// the right. The menu bar panel stays the quick glance; this is where a session is read.
struct MainWindowView: View {
    @Bindable var store: PoolStore
    @Bindable var model: MainWindowModel
    let overlayCoordinator: VaporOverlayCoordinator
    let canCheckForUpdates: Bool
    let onCheckForUpdates: () -> Void
    let onQuit: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                MainSidebarView(store: store, model: model, overlayCoordinator: overlayCoordinator)
                    .frame(width: MainWindowMetrics.sidebarWidth)

                Rectangle()
                    .fill(VaporTheme.rule)
                    .frame(width: 0.5)

                VStack(spacing: 0) {
                    detailStrip
                    VaporHairline(subtle: true)
                    banners
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    hintBar
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(VaporTheme.panelBg)
            }

            VaporMenuOverlayHost(coordinator: overlayCoordinator)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .coordinateSpace(name: "vaporPanel")
        .frame(
            minWidth: MainWindowMetrics.minimumSize.width,
            maxWidth: .infinity,
            minHeight: MainWindowMetrics.minimumSize.height,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .background(VaporTheme.panelBg)
        .ignoresSafeArea()
        .onAppear { model.syncSelection(store) }
        .onChange(of: model.ordered(store).map(\.id)) { _, _ in
            model.syncSelection(store)
        }
        .onChange(of: model.filter) { _, _ in
            model.syncSelection(store)
        }
        .onChange(of: store.lastDispatchedTaskId) { _, id in
            // A session started from here is the one to look at next.
            guard let id, model.pane == .newSession else { return }
            model.filter = ""
            model.select(id)
        }
        .onChange(of: model.pane) { _, _ in
            overlayCoordinator.dismiss()
        }
    }

    // MARK: - Strip above the detail (shares the title bar)

    /// With nothing to list, the sessions pane is the place to start one.
    private var showsComposerInSessions: Bool {
        model.pane == .sessions && store.isConnected && store.state.filteredTasks.isEmpty
    }

    private var detailStrip: some View {
        HStack(spacing: 8) {
            switch model.pane {
            case .sessions:
                if store.isConnected, let task = model.selectedTask(store) {
                    SessionHeaderView(task: task, store: store, model: model, overlayCoordinator: overlayCoordinator)
                } else {
                    stripTitle(showsComposerInSessions ? "New session" : "Sessions")
                    Spacer()
                }
            case .newSession:
                stripTitle("New session")
                Spacer()
            case .settings:
                stripTitle("Settings")
                Spacer()
                Text("Vapor \(VaporMacVersion.current) (\(VaporMacVersion.buildNumber))")
                    .font(VaporFont.regular(10.5))
                    .monospacedDigit()
                    .foregroundStyle(VaporTheme.inkSubtle)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(height: model.titlebarHeight)
        .background(WindowDragArea())
    }

    private func stripTitle(_ text: String) -> some View {
        Text(text)
            .font(VaporFont.regular(13))
            .foregroundStyle(VaporTheme.ink)
            .padding(.leading, 6)
    }

    // MARK: - Notices

    @ViewBuilder
    private var banners: some View {
        if let notice = store.notice {
            MainNoticeBar(notice: notice) {
                store.dismissNotice()
            }
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        switch model.pane {
        case .settings:
            MainSettingsView(
                store: store,
                model: model,
                overlayCoordinator: overlayCoordinator,
                canCheckForUpdates: canCheckForUpdates,
                onCheckForUpdates: onCheckForUpdates,
                onQuit: onQuit
            )
        case .newSession:
            if store.isConnected {
                NewSessionView(store: store, model: model, overlayCoordinator: overlayCoordinator)
            } else {
                offline
            }
        case .sessions:
            if !store.isConnected {
                offline
            } else if let task = model.selectedTask(store) {
                SessionDetailView(task: task, store: store, model: model)
            } else if store.state.filteredTasks.isEmpty {
                // Nothing running: the useful thing to offer is a way to start.
                NewSessionView(store: store, model: model, overlayCoordinator: overlayCoordinator)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No session selected")
                        .font(VaporFont.regular(12.5))
                        .foregroundStyle(VaporTheme.inkMuted)
                    Text("Clear the filter to see every session.")
                        .font(VaporFont.regular(11.5))
                        .foregroundStyle(VaporTheme.inkSubtle)
                }
                .padding(MainWindowMetrics.detailPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private var offline: some View {
        DaemonRecoveryView(store: store, onShowSettings: { model.showSettings(.general) })
            .frame(maxWidth: 460, alignment: .leading)
            .padding(.horizontal, MainWindowMetrics.detailPadding - VaporTheme.horizontalMargin)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Keys

    private typealias Hint = (tokens: [VaporKeyToken], label: String)

    /// The keys that matter on this pane, most useful first.
    private var hints: [Hint] {
        switch model.pane {
        case .sessions:
            if showsComposerInSessions {
                return [([.command, .returnKey], "Dispatch")]
            }
            guard store.isConnected, model.selectedTask(store) != nil else {
                return [([.command, .text("N")], "New session"), ([.command, .text("K")], "Filter")]
            }
            return [
                ([.returnKey], "Open in Rex"),
                ([.text("↑"), .text("↓")], "Browse"),
                ([.command, .text("R")], "Rename"),
                ([.command, .text("N")], "New session"),
                ([.command, .text("K")], "Filter"),
            ]
        case .newSession:
            return [([.command, .returnKey], "Dispatch"), ([.text("esc")], "Back to sessions")]
        case .settings:
            return [([.text("esc")], "Back to sessions"), ([.command, .text("N")], "New session")]
        }
    }

    /// As many hints as the pane has room for; a narrow window drops the later ones
    /// instead of pushing the layout wider than the window.
    private var hintBar: some View {
        let all = hints
        return VStack(spacing: 0) {
            VaporHairline(subtle: true)
            ViewThatFits(in: .horizontal) {
                ForEach((1...all.count).reversed(), id: \.self) { count in
                    HStack(spacing: 14) {
                        ForEach(Array(all.prefix(count).enumerated()), id: \.offset) { _, item in
                            hint(item.tokens, item.label)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .frame(height: 30)
            .background(VaporTheme.footerBg)
        }
        .accessibilityHidden(true)
    }

    private func hint(_ tokens: [VaporKeyToken], _ label: String) -> some View {
        HStack(spacing: 5) {
            VaporKeycapGroup(tokens: tokens)
                .fixedSize()
            Text(label)
                .font(VaporFont.regular(10.5))
                .foregroundStyle(VaporTheme.inkSubtle)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// A notice across the top of the detail pane, with its actions and a way to close it.
private struct MainNoticeBar: View {
    let notice: VaporNotice
    let onDismiss: () -> Void

    private var tint: Color {
        switch notice.tone {
        case .error: return VaporTheme.err
        case .warning: return VaporTheme.warn
        case .info: return VaporTheme.inkMuted
        case .success: return VaporTheme.ok
        }
    }

    private var glyph: VaporGlyph {
        switch notice.tone {
        case .error: return .error
        case .warning: return .warning
        case .info: return .info
        case .success: return .pass
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VaporGlyphIcon(glyph: glyph, size: 13)
                    .foregroundStyle(tint)
                    .padding(.top, 1)
                Text(notice.message)
                    .font(VaporFont.regular(11.5))
                    .foregroundStyle(VaporTheme.ink.opacity(0.92))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let primary = notice.primaryAction {
                    Button(primary.label) { primary.perform() }
                        .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                }
                if let secondary = notice.secondaryAction {
                    Button(secondary.label) { secondary.perform() }
                        .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                }
                Button {
                    onDismiss()
                } label: {
                    VaporGlyphIcon(glyph: .close, size: 11)
                        .foregroundStyle(VaporTheme.inkMuted)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss notice")
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .background(tint.opacity(0.10))
            VaporHairline(subtle: true)
        }
        .accessibilityIdentifier("vapor.main.notice")
    }
}

/// Where a session starts in the main window: the prompt with its pickers, and the
/// projects to aim it at.
struct NewSessionView: View {
    @Bindable var store: PoolStore
    @Bindable var model: MainWindowModel
    let overlayCoordinator: VaporOverlayCoordinator

    var body: some View {
        VaporSmoothScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if store.state.filteredAccounts.isEmpty {
                    noAccounts
                        .padding(.horizontal, VaporTheme.horizontalMargin)
                }

                Text("Say what you want done. Vapor picks an account with room, opens a pane in Rex and starts the agent there.")
                    .font(VaporFont.regular(12))
                    .foregroundStyle(VaporTheme.inkMuted)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, VaporTheme.horizontalMargin)

                DispatchBar(
                    store: store,
                    overlayCoordinator: overlayCoordinator,
                    placeholder: "What should the agent do?",
                    showsRule: false
                )

                if !projects.isEmpty {
                    projectChips
                        .padding(.horizontal, VaporTheme.horizontalMargin)
                }
            }
            .padding(.horizontal, MainWindowMetrics.detailPadding - VaporTheme.horizontalMargin)
            .padding(.top, 18)
            .padding(.bottom, 24)
            .frame(maxWidth: MainWindowMetrics.readableWidth + MainWindowMetrics.detailPadding * 2, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// A session needs an account to run on. Without one, that is the first thing to do.
    private var noAccounts: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Add an account first")
                    .font(VaporFont.regular(12.5))
                    .foregroundStyle(VaporTheme.ink)
                Text("Sessions run on your Claude or Codex logins. Vapor has none yet.")
                    .font(VaporFont.regular(11.5))
                    .foregroundStyle(VaporTheme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Add Account") {
                store.isInlineAddExpanded = true
                model.showSettings(.accounts)
            }
            .buttonStyle(VaporActionButtonStyle(variant: .inverted, compact: true))
            .accessibilityIdentifier("vapor.main.new.addAccount")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(shape.fill(VaporTheme.fieldBg))
        .overlay(shape.strokeBorder(VaporTheme.ruleSubtle, lineWidth: 0.5))
    }

    /// Projects with a Rex session open come first: they are what is being worked on.
    private var projects: [ProjectInfo] {
        let all = store.state.filteredProjects
        let active = all.filter(\.activeRexSession)
        let rest = all.filter { !$0.activeRexSession }
        return Array((active + rest).prefix(12))
    }

    private var projectChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PROJECT")
                .font(VaporFont.regular(10))
                .tracking(0.8)
                .foregroundStyle(VaporTheme.inkSubtle)

            MainFlowLayout(spacing: 6, lineSpacing: 6) {
                chip(title: "Auto", isActive: false, isSelected: store.selectedProject == nil) {
                    store.selectedProject = nil
                }
                .help("Chosen from an @name in the prompt, or from what the prompt is about")
                ForEach(projects) { project in
                    chip(
                        title: project.name,
                        isActive: project.activeRexSession,
                        isSelected: store.selectedProject == project.name
                    ) {
                        store.selectedProject = project.name
                    }
                    .help(project.path)
                }
            }
        }
        .accessibilityIdentifier("vapor.main.new.projects")
    }

    private func chip(title: String, isActive: Bool, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isActive {
                    Circle().fill(VaporTheme.ok).frame(width: 5, height: 5)
                }
                Text(title)
                    .font(VaporFont.regular(11.5))
                    .foregroundStyle(isSelected ? VaporTheme.ink : VaporTheme.inkMuted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? VaporTheme.tabActiveBg : VaporTheme.fieldBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isSelected ? VaporTheme.focusRing : VaporTheme.ruleSubtle, lineWidth: isSelected ? 1 : 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Lays chips out left to right, wrapping to the next line when a row is full.
struct MainFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews: subviews, width: width)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let used = rows.map(\.width).max() ?? 0
        return CGSize(width: width.isFinite ? width : used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews: subviews, width: bounds.width) {
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: bounds.minX + item.x, y: bounds.minY + row.y),
                    proposal: ProposedViewSize(width: item.width, height: row.height)
                )
            }
        }
    }

    private struct Row {
        var y: CGFloat
        var height: CGFloat
        var width: CGFloat
        var items: [(index: Int, x: CGFloat, width: CGFloat)]
    }

    private func arrange(subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row(y: 0, height: 0, width: 0, items: [])
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let itemWidth = min(size.width, width)
            let x = current.items.isEmpty ? 0 : current.width + spacing
            if !current.items.isEmpty, x + itemWidth > width {
                rows.append(current)
                current = Row(y: current.y + current.height + lineSpacing, height: 0, width: 0, items: [])
                current.items.append((index, 0, itemWidth))
                current.width = itemWidth
            } else {
                current.items.append((index, x, itemWidth))
                current.width = x + itemWidth
            }
            current.height = max(current.height, size.height)
        }
        if !current.items.isEmpty {
            rows.append(current)
        }
        return rows
    }
}
