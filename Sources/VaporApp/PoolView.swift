import AppKit
import SwiftUI
import VaporMacCore

struct PoolView: View {
    @Bindable var store: PoolStore
    let overlayCoordinator: VaporOverlayCoordinator
    @FocusState private var isPromptFocused: Bool
    @State private var pendingForceRemove: (id: String, activeSessions: UInt32)?
    @State private var copiedInstall = false
    @State private var copiedBrowserInstall = false
    @State private var homeScrollReset = 0
    @State private var homeScrollController = VaporScrollController()
    @State private var activeWorkOffsetY: CGFloat = 0

    private static let installCommand = "curl -fsSL https://raw.githubusercontent.com/hraness/vapor/main/scripts/install.sh | sh"

    var body: some View {
        VStack(spacing: 0) {
            topCommandArea

            if LocalDaemonDiscovery.isTranslocatedOrDMG(bundlePath: Bundle.main.bundlePath) {
                banner(
                    icon: "exclamationmark.triangle.fill",
                    tint: VaporTheme.warn,
                    text: "Move Vapor.app to /Applications to enable updates, built-in helpers, and Launch at Login.",
                    primaryAction: VaporNoticeAction(label: "Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                )
            }

            if let notice = store.notice {
                banner(
                    icon: iconForNotice(notice.tone),
                    tint: tintForNotice(notice.tone),
                    text: notice.message,
                    primaryAction: notice.primaryAction,
                    secondaryAction: notice.secondaryAction
                ) {
                    store.dismissNotice()
                }
            }

            if let count = store.lastImportedCount {
                banner(
                    icon: "checkmark.circle.fill",
                    tint: VaporTheme.ok,
                    text: count == 0 ? "No new local accounts found." : "Imported \(count) local account\(count == 1 ? "" : "s").",
                    primaryAction: count == 0 && store.state.accounts.isEmpty
                        ? VaporNoticeAction(label: "Add Account") {
                            store.lastImportedCount = nil
                            store.page = .addAccount
                        }
                        : nil
                ) {
                    store.lastImportedCount = nil
                }
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            bottomBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(VaporTheme.panelBg)
        .onChange(of: store.shouldFocusPrompt) { _, _ in
            focusPromptIfNeeded()
        }
        .onChange(of: isConnected) { _, _ in
            focusPromptIfNeeded()
        }
        .onAppear {
            focusPromptIfNeeded()
        }
    }

    // MARK: - Top Command / Dispatch Area (Strict 14pt Horizontal Symmetry)

    private var topCommandArea: some View {
        let projectActive = store.state.projects.first(where: { $0.name == store.selectedProject })?.activeRexSession ?? false
        let providerColor = VaporTheme.providerColor(store.selectedProvider)

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                // Recessed `#2a2b30` full-width dispatch pill (`38pt`-min, `8pt` radius)
                HStack(alignment: .top, spacing: 8) {
                    Text("›")
                        .font(VaporFont.bold(14))
                        .foregroundStyle(isPromptFocused || canDispatch ? VaporTheme.accent : VaporTheme.inkMuted)
                        .padding(.top, 1)

                    TextField(
                        "Dispatch a task to Rex...",
                        text: $store.dispatchPrompt,
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(VaporFont.regular(13.5))
                    .foregroundStyle(VaporTheme.ink)
                    .lineLimit(1...3)
                    .focused($isPromptFocused)
                    .disabled(!isConnected)
                    .onKeyPress(keys: [.return]) { press in
                        if press.modifiers.contains(.command) {
                            submitDispatch()
                            return .handled
                        }
                        return .ignored
                    }
                    .accessibilityIdentifier("vapor.dispatch.input")
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(VaporTheme.fieldBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            isPromptFocused ? VaporTheme.focusRing : Color.white.opacity(0.06),
                            lineWidth: isPromptFocused ? 1 : 0.5
                        )
                )

                // Slim `28pt` control row underneath — project pill capped at 148pt so right icons never shift
                HStack(spacing: 6) {
                    if isConnected {
                        CappedWidthLayout(maxWidth: 148) {
                            VaporMenuTrigger(
                                id: "dispatch.project",
                                coordinator: overlayCoordinator,
                                minWidth: 156,
                                maxWidth: 236,
                                alignment: .leading,
                                accessibilityId: "vapor.dispatch.project",
                                items: {
                                    var menuItems: [VaporMenuItem] = [
                                        VaporMenuItem(
                                            id: "project.auto",
                                            title: "Auto",
                                            dotColor: VaporTheme.inkSubtle,
                                            isSelected: store.selectedProject == nil,
                                            accessibilityId: "vapor.dispatch.project.auto",
                                            action: { store.selectedProject = nil }
                                        )
                                    ]
                                    for (idx, project) in store.state.projects.enumerated() {
                                        menuItems.append(
                                            VaporMenuItem(
                                                id: "project.\(project.name)",
                                                title: project.name,
                                                subtitle: project.activeRexSession ? "Rex" : nil,
                                                dotColor: project.activeRexSession ? VaporTheme.ok : VaporTheme.inkMuted,
                                                isSelected: store.selectedProject == project.name,
                                                isDividerBefore: idx == 0,
                                                accessibilityId: "vapor.dispatch.project.\(project.name)",
                                                action: { store.selectedProject = project.name }
                                            )
                                        )
                                    }
                                    return menuItems
                                }
                            ) { isOpen, isHovered in
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(store.selectedProject == nil ? VaporTheme.inkSubtle : (projectActive ? VaporTheme.ok : VaporTheme.inkMuted))
                                        .frame(width: 6, height: 6)
                                    Text(store.selectedProject ?? "Auto")
                                        .font(VaporFont.regular(12))
                                        .foregroundStyle(isOpen || isHovered ? VaporTheme.ink : VaporTheme.ink.opacity(0.90))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Text("▾")
                                        .font(VaporFont.regular(11.5))
                                        .foregroundStyle(isOpen ? VaporTheme.ink : VaporTheme.inkMuted)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isOpen ? VaporTheme.tabActiveBg : (isHovered ? VaporTheme.rowHover : VaporTheme.fieldBg))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(
                                            isOpen ? VaporTheme.focusRing : (isHovered ? VaporTheme.rule : Color.clear),
                                            lineWidth: 0.75
                                        )
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                        }

                        VaporMenuTrigger(
                            id: "dispatch.provider",
                            coordinator: overlayCoordinator,
                            minWidth: 136,
                            maxWidth: 176,
                            alignment: .leading,
                            accessibilityId: "vapor.dispatch.provider",
                            items: {
                                [ProviderKind.claude, .codex].map { provider in
                                    VaporMenuItem(
                                        id: "provider.\(provider.rawValue)",
                                        title: provider.displayName,
                                        dotColor: VaporTheme.providerColor(provider),
                                        isSelected: store.selectedProvider == provider,
                                        accessibilityId: "vapor.dispatch.provider.\(provider.rawValue)",
                                        action: { store.selectedProvider = provider }
                                    )
                                }
                            }
                        ) { isOpen, isHovered in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(providerColor)
                                    .frame(width: 6, height: 6)
                                Text(store.selectedProvider.displayName)
                                    .font(VaporFont.regular(12))
                                    .foregroundStyle(isOpen || isHovered ? VaporTheme.ink : VaporTheme.ink.opacity(0.90))
                                    .lineLimit(1)
                                Text("▾")
                                    .font(VaporFont.regular(11.5))
                                    .foregroundStyle(isOpen ? VaporTheme.ink : VaporTheme.inkMuted)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(isOpen ? VaporTheme.tabActiveBg : (isHovered ? VaporTheme.rowHover : VaporTheme.fieldBg))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(
                                        isOpen ? VaporTheme.focusRing : (isHovered ? VaporTheme.rule : Color.clear),
                                        lineWidth: 0.75
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .fixedSize()
                        .layoutPriority(1)
                    } else {
                        Text(connectionSubtitle)
                            .font(VaporFont.regular(12))
                            .foregroundStyle(VaporTheme.inkMuted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 2) {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 7, height: 7)
                            .help(connectionSubtitle)
                            .padding(.trailing, 4)

                        Button {
                            Task { await store.probeNow() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(VaporToolButtonStyle())
                        .help("Probe account usage now")
                        .disabled(!isConnected || store.isBusy)
                        .accessibilityIdentifier("vapor.header.probe")

                        Button {
                            store.page = .addAccount
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(VaporToolButtonStyle())
                        .help("Add account")
                        .disabled(!isConnected)
                        .accessibilityIdentifier("vapor.header.addAccount")

                        Button {
                            store.page = .settings
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .buttonStyle(VaporToolButtonStyle())
                        .help("Settings")
                        .accessibilityIdentifier("vapor.header.settings")
                    }
                    .fixedSize()
                    .layoutPriority(1)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 28)
            }
            .padding(.horizontal, VaporTheme.horizontalMargin)
            .padding(.top, 12)
            .padding(.bottom, 10)

            VaporHairline()
        }
    }

    // MARK: - Rex-Style Bottom Bar (`38pt` tall, `0.5pt` top hairline, 2 clean tabs)

    private var bottomBar: some View {
        let activeCount = store.state.tasks.filter { $0.state.isActive }.count

        return VStack(spacing: 0) {
            VaporHairline()

            HStack(spacing: 4) {
                bottomTabButton(
                    tab: .home,
                    title: "Home",
                    activeCount: activeCount,
                    accessibilityId: "vapor.tab.home"
                )
                bottomTabButton(
                    tab: .activity,
                    title: "Activity",
                    activeCount: 0,
                    accessibilityId: "vapor.tab.activity"
                )

                Spacer(minLength: 6)

                if canDispatch {
                    Button {
                        submitDispatch()
                    } label: {
                        HStack(spacing: 6) {
                            Text("Dispatch")
                                .font(VaporFont.bold(12))
                                .foregroundStyle(VaporTheme.ink)
                            VaporKeycap(text: "⌘↩", highlighted: true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Dispatch task (⌘↩)")
                    .accessibilityIdentifier("vapor.dispatch.send")
                } else {
                    HStack(spacing: 6) {
                        Text("Toggle")
                            .font(VaporFont.regular(12))
                            .foregroundStyle(VaporTheme.inkMuted)
                        VaporKeycap(text: "⌘⇧V")
                    }
                }
            }
            .padding(.horizontal, VaporTheme.horizontalMargin)
            .frame(height: VaporTheme.bottomBarHeight)
            .background(VaporTheme.panelBg)
        }
    }

    private func bottomTabButton(
        tab: MainTab,
        title: String,
        activeCount: Int,
        accessibilityId: String
    ) -> some View {
        let isSelected = store.selectedTab == tab

        return Button {
            store.selectedTab = tab
            if tab == .home {
                homeScrollReset += 1
            }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(isSelected ? VaporFont.bold(12) : VaporFont.regular(12))
                    .foregroundStyle(isSelected ? VaporTheme.ink : VaporTheme.inkMuted)

                if activeCount > 0 {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(VaporTheme.ok)
                            .frame(width: 5, height: 5)
                        Text("\(activeCount)")
                            .font(VaporFont.regular(11.5))
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? VaporTheme.ink : VaporTheme.inkMuted)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? VaporTheme.tabActiveBg : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isConnected)
        .accessibilityIdentifier(accessibilityId)
    }

    private var canDispatch: Bool {
        isConnected && !store.isBusy && !store.dispatchPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func focusPromptIfNeeded() {
        guard store.shouldFocusPrompt, isConnected else { return }
        Task { @MainActor in
            await Task.yield()
            isPromptFocused = true
            store.shouldFocusPrompt = false
        }
    }

    private func submitDispatch() {
        guard canDispatch else { return }
        Task { await store.dispatchTask() }
    }

    // MARK: - Body Content

    @ViewBuilder
    private var content: some View {
        if !isConnected {
            disconnectedView
        } else {
            switch store.selectedTab {
            case .home:
                homeContent
            case .activity:
                ActivityView(store: store)
            }
        }
    }

    // MARK: - Unified Home View (Work Summary -> Accounts & Usage -> Task Details -> Browser)

    private var homeContent: some View {
        let accounts = store.state.accounts
        let readyCount = accounts.filter { $0.readiness.isReady }.count
        let lastAccountId = accounts.last?.id
        let blockedCount = store.state.tasks.filter { $0.state == .waiting || $0.state == .failed }.count
        let workingCount = store.state.tasks.filter { $0.state == .working || $0.state == .launching }.count

        return VaporSmoothScrollView(scrollToTopTrigger: homeScrollReset, controller: homeScrollController) {
            VStack(alignment: .leading, spacing: 0) {
                if blockedCount + workingCount > 0 {
                    Button {
                        homeScrollController.scrollTo(y: activeWorkOffsetY, animated: true)
                    } label: {
                        HStack(spacing: 6) {
                            if blockedCount > 0 {
                                Text("\(blockedCount) blocked")
                                    .foregroundStyle(VaporTheme.err)
                            }
                            if blockedCount > 0 && workingCount > 0 {
                                Text("·")
                            }
                            if workingCount > 0 {
                                Text("\(workingCount) working")
                            }
                            Spacer(minLength: 8)
                            Text("View work")
                            Image(systemName: "arrow.down")
                        }
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.inkMuted)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("vapor.home.viewWork")
                    .padding(.horizontal, VaporTheme.horizontalMargin)
                }

                VaporSectionHeader("Accounts") {
                    if !accounts.isEmpty {
                        Text("\(readyCount) ready")
                            .font(VaporFont.regular(12))
                            .monospacedDigit()
                            .foregroundStyle(VaporTheme.inkMuted)
                    }
                }
                .padding(.horizontal, VaporTheme.horizontalMargin)

                if accounts.isEmpty {
                    emptyPoolView
                        .padding(.horizontal, VaporTheme.horizontalMargin)
                } else {
                    VStack(spacing: 0) {
                        ForEach(accounts) { account in
                            accountRow(account)
                            if account.id != lastAccountId {
                                VaporHairline(subtle: true)
                                    .padding(.leading, 38)
                            }
                        }
                    }
                    .padding(.horizontal, VaporTheme.horizontalMargin)
                }

                if blockedCount + workingCount > 0 {
                    VaporHairline()
                        .padding(.horizontal, VaporTheme.horizontalMargin)
                        .padding(.top, 8)
                    TasksView(store: store, overlayCoordinator: overlayCoordinator, completedOnly: false)
                        .background(
                            GeometryReader { geo in
                                Color.clear
                                    .preference(
                                        key: ActiveWorkOffsetKey.self,
                                        value: geo.frame(in: .named("vaporHomeScroll")).minY
                                    )
                            }
                        )
                }

                VaporHairline()
                    .padding(.horizontal, VaporTheme.horizontalMargin)
                    .padding(.top, 8)

                browserSection
                TasksView(store: store, overlayCoordinator: overlayCoordinator, completedOnly: true)
            }
            .padding(.top, 2)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .coordinateSpace(name: "vaporHomeScroll")
            .onPreferenceChange(ActiveWorkOffsetKey.self) { offset in
                if offset > 0 && abs(offset - activeWorkOffsetY) > 0.5 {
                    activeWorkOffsetY = offset
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Flat Account Row

    private func accountRow(_ account: AccountRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VaporProviderBadge(provider: account.provider)

                VStack(alignment: .leading, spacing: 2) {
                    Text(account.label)
                        .font(VaporFont.bold(13.5))
                        .foregroundStyle(VaporTheme.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    HStack(spacing: 6) {
                        readinessLabel(account.readiness)

                        if account.activeSessions > 0 {
                            Text("· \(account.activeSessions) active")
                                .font(VaporFont.regular(12))
                                .monospacedDigit()
                                .foregroundStyle(VaporTheme.inkMuted)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if account.usage?.earnedResetAvailable == true {
                    Button("Claim Reset") {
                        Task { await store.claimReset(accountId: account.id) }
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .accent, compact: true))
                    .disabled(store.isBusy)
                }

                VaporMenuTrigger(
                    id: "account.\(account.id)",
                    coordinator: overlayCoordinator,
                    minWidth: 136,
                    maxWidth: 168,
                    alignment: .trailing,
                    accessibilityId: "vapor.account.menu.\(account.id)",
                    items: {
                        var menuItems: [VaporMenuItem] = []
                        if account.provider == .claude && store.localClaudeResetPath != nil {
                            menuItems.append(
                                VaporMenuItem(
                                    id: "signin-reset.\(account.id)",
                                    title: "Sign In for Reset...",
                                    icon: "person.badge.key",
                                    action: { store.launchClaudeResetLogin(accountId: account.id) }
                                )
                            )
                        }
                        let holdItem: VaporMenuItem = account.readiness.isHeld
                            ? VaporMenuItem(
                                id: "unhold.\(account.id)",
                                title: "Unhold",
                                icon: "play.fill",
                                action: { Task { await store.unholdAccount(id: account.id) } }
                            )
                            : VaporMenuItem(
                                id: "hold.\(account.id)",
                                title: "Hold",
                                icon: "pause.fill",
                                action: { Task { await store.holdAccount(id: account.id) } }
                            )
                        let removeItem = VaporMenuItem(
                            id: "remove.\(account.id)",
                            title: "Remove",
                            icon: "trash",
                            isDestructive: true,
                            isDividerBefore: true,
                            action: {
                                Task {
                                    if let active = await store.removeAccount(id: account.id, force: false) {
                                        pendingForceRemove = (account.id, active)
                                    }
                                }
                            }
                        )
                        menuItems.append(holdItem)
                        menuItems.append(removeItem)
                        return menuItems
                    }
                ) { isOpen, isHovered in
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isOpen || isHovered ? VaporTheme.ink : VaporTheme.inkMuted)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isOpen ? VaporTheme.tabActiveBg : (isHovered ? VaporTheme.hoverFill : Color.clear))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .fixedSize()
            }

            if let usage = account.usage, (usage.fiveHour != nil || usage.weekly != nil) {
                VStack(spacing: 6) {
                    if let fiveHour = usage.fiveHour {
                        quotaBar(title: "5h", window: fiveHour)
                    }
                    if let weekly = usage.weekly {
                        quotaBar(title: "7d", window: weekly)
                    }
                }
                .padding(.leading, 38)
            } else {
                HStack(spacing: 8) {
                    Text("No usage probed yet")
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.inkSubtle)

                    Button("Probe") {
                        Task { await store.probeNow() }
                    }
                    .buttonStyle(.plain)
                    .font(VaporFont.regular(12))
                    .foregroundStyle(VaporTheme.inkMuted)
                    .disabled(store.isBusy)
                }
                .padding(.leading, 38)
            }

            if let pending = pendingForceRemove, pending.id == account.id {
                HStack(spacing: 8) {
                    Text("\(pending.activeSessions) active lease\(pending.activeSessions == 1 ? "" : "s"). Force remove?")
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.err)
                    Spacer()
                    Button("Cancel") {
                        pendingForceRemove = nil
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                    Button("Force Remove") {
                        pendingForceRemove = nil
                        Task { _ = await store.removeAccount(id: account.id, force: true) }
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .destructive, compact: true))
                }
                .padding(.leading, 38)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func quotaBar(title: String, window: QuotaWindow) -> some View {
        let fraction = window.clampedFractionUsed
        let barColor = VaporTheme.quotaColor(for: fraction)

        return HStack(spacing: 8) {
            Text(title)
                .font(VaporFont.regular(12))
                .foregroundStyle(VaporTheme.inkMuted)
                .frame(width: 20, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(VaporTheme.fieldBg)
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(fraction > 0 ? 5 : 0, geo.size.width * fraction))
                }
            }
            .frame(height: 5)

            Text("\(Int(window.percentUsed.rounded()))%")
                .font(VaporFont.regular(12))
                .monospacedDigit()
                .foregroundStyle(fraction >= 0.90 ? VaporTheme.err : VaporTheme.ink)
                .frame(width: 36, alignment: .trailing)

            if let resetsAt = window.resetsAtSecs {
                Text(DurationFormatter.formatResetCountdown(resetsAtSecs: resetsAt, nowSecs: store.nowSecs))
                    .font(VaporFont.regular(12))
                    .monospacedDigit()
                    .foregroundStyle(VaporTheme.inkMuted)
                    .frame(width: 52, alignment: .trailing)
            }
        }
    }

    private func readinessLabel(_ readiness: AccountReadiness) -> some View {
        let color: Color = switch readiness {
        case .ready: VaporTheme.ok
        case .limited: VaporTheme.warn
        case .held: VaporTheme.inkMuted
        case .signedOut: VaporTheme.err
        case .unknown: VaporTheme.inkMuted
        }

        let labelText: String = {
            if case .limited(let resetsAtSecs, _) = readiness, let resetsAtSecs {
                let countdown = DurationFormatter.formatResetCountdown(resetsAtSecs: resetsAtSecs, nowSecs: store.nowSecs)
                return "Limited · \(countdown)"
            }
            return readiness.displayLabel
        }()

        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(labelText)
                .font(VaporFont.regular(12))
                .monospacedDigit()
                .foregroundStyle(color == VaporTheme.inkMuted ? VaporTheme.inkMuted : color)
                .lineLimit(1)
        }
    }

    // MARK: - Flat Vapor Browser Section

    private var browserSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch store.browserStatus {
            case .notInstalled:
                VaporSectionHeader("Vapor Browser") {
                    Button {
                        store.refreshBrowserStatus()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(VaporToolButtonStyle())
                    .help("Recheck Vapor Browser")
                }
                .padding(.horizontal, VaporTheme.horizontalMargin)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Shared headless WebKit browser for agents.")
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.inkMuted)

                    HStack(spacing: 8) {
                        Button("Install Vapor Browser") {
                            store.installVaporBrowser()
                        }
                        .buttonStyle(VaporActionButtonStyle(variant: .inverted, compact: true))
                        .accessibilityIdentifier("vapor.browser.install")

                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(LocalBrowserDiscovery.installCommand, forType: .string)
                            copiedBrowserInstall = true
                        } label: {
                            Image(systemName: copiedBrowserInstall ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                        .help("Copy install command")
                    }
                }
                .padding(.horizontal, VaporTheme.horizontalMargin)
                .padding(.vertical, 6)

            case .stopped:
                VaporSectionHeader("Vapor Browser", dotColor: VaporTheme.warn) {
                    Text("Stopped")
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.warn)
                }
                .padding(.horizontal, VaporTheme.horizontalMargin)

                HStack(spacing: 8) {
                    Button("Start Daemon") {
                        Task { await store.startBrowserDaemon() }
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .inverted, compact: true))
                    .disabled(store.isBusy)
                    .accessibilityIdentifier("vapor.browser.start")

                    Button("Refresh") {
                        store.refreshBrowserStatus()
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                }
                .padding(.horizontal, VaporTheme.horizontalMargin)
                .padding(.vertical, 6)

            case .running(let version, let tabs, _):
                VaporSectionHeader("Vapor Browser", dotColor: VaporTheme.ok) {
                    HStack(spacing: 8) {
                        Text("v\(version) · \(tabs.count) \(tabs.count == 1 ? "tab" : "tabs")")
                            .font(VaporFont.regular(12))
                            .monospacedDigit()
                            .foregroundStyle(VaporTheme.inkMuted)

                        if tabs.count > 1 {
                            Button("Close All") {
                                Task { await store.closeAllBrowserTabs() }
                            }
                            .buttonStyle(.plain)
                            .font(VaporFont.regular(11.5))
                            .foregroundStyle(VaporTheme.inkSubtle)
                            .disabled(store.isBusy)
                            .accessibilityIdentifier("vapor.browser.closeAll")
                        }
                    }
                }
                .padding(.horizontal, VaporTheme.horizontalMargin)

                if tabs.isEmpty {
                    Text("No open browser tabs.")
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.inkMuted)
                        .padding(.horizontal, VaporTheme.horizontalMargin)
                        .padding(.vertical, 4)
                } else {
                    VStack(spacing: 2) {
                        ForEach(tabs.prefix(5)) { tab in
                            BrowserTabRowView(tab: tab, isBusy: store.isBusy) {
                                Task { await store.closeBrowserTab(tabId: tab.tabId) }
                            }
                        }

                        if tabs.count > 5 {
                            Text("+\(tabs.count - 5) more")
                                .font(VaporFont.regular(12))
                                .foregroundStyle(VaporTheme.inkMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.top, 2)
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }
        }
        .accessibilityIdentifier("vapor.browser.card")
    }

    // MARK: - Disconnected & Empty Pool States

    private var disconnectedView: some View {
        VStack(alignment: .leading, spacing: 12) {
            VaporSectionHeader("vapord offline", dotColor: VaporTheme.err)

            VStack(alignment: .leading, spacing: 10) {
                if store.endpoint.isLocalLoopback {
                    if store.localDaemonPath != nil {
                        Text("Local vapord is installed but not responding at \(store.endpoint.rawString).")
                            .font(VaporFont.regular(12.5))
                            .foregroundStyle(VaporTheme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button("Start Daemon") {
                                Task { await store.startLocalDaemon() }
                            }
                            .buttonStyle(VaporActionButtonStyle(variant: .inverted))
                            .disabled(store.isBusy)

                            Button("Retry") {
                                store.reconnect()
                            }
                            .buttonStyle(VaporActionButtonStyle(variant: .secondary))
                        }
                    } else {
                        Text("Install vapor & vapord locally to manage your account pool.")
                            .font(VaporFont.regular(12.5))
                            .foregroundStyle(VaporTheme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(Self.installCommand)
                            .font(VaporFont.regular(11.5))
                            .foregroundStyle(VaporTheme.inkMuted)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(VaporTheme.calloutBg)
                            )
                        HStack(spacing: 8) {
                            Button("Install in Terminal") {
                                store.installLocalDaemon()
                            }
                            .buttonStyle(VaporActionButtonStyle(variant: .inverted))

                            Button(copiedInstall ? "Copied" : "Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(Self.installCommand, forType: .string)
                                copiedInstall = true
                            }
                            .buttonStyle(VaporActionButtonStyle(variant: .secondary))

                            Button("Recheck") {
                                store.reconnect()
                            }
                            .buttonStyle(VaporActionButtonStyle(variant: .secondary))
                        }
                    }
                } else {
                    Text("Remote daemon: \(store.endpoint.rawString)")
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.inkMuted)
                    HStack(spacing: 8) {
                        Button("Reconnect") {
                            store.reconnect()
                        }
                        .buttonStyle(VaporActionButtonStyle(variant: .inverted))

                        Button("Settings") {
                            store.page = .settings
                        }
                        .buttonStyle(VaporActionButtonStyle(variant: .secondary))

                        Button("Use Local") {
                            store.daemonURLString = DaemonEndpoint.defaultLocal.rawString
                            store.reconnect()
                        }
                        .buttonStyle(VaporActionButtonStyle(variant: .secondary))
                    }
                }
            }
        }
        .padding(.horizontal, VaporTheme.horizontalMargin)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var emptyPoolView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Import existing local CLI logins or sign in to a new isolated profile.")
                .font(VaporFont.regular(12.5))
                .foregroundStyle(VaporTheme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Import Local Accounts") {
                    Task { await store.importLocalAccounts() }
                }
                .buttonStyle(VaporActionButtonStyle(variant: .inverted, compact: true))
                .disabled(store.isBusy)

                Button("Add Account") {
                    store.page = .addAccount
                }
                .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
            }
        }
        .padding(.vertical, 6)
    }

    private func iconForNotice(_ tone: VaporNoticeTone) -> String {
        switch tone {
        case .error: return "xmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        }
    }

    private func tintForNotice(_ tone: VaporNoticeTone) -> Color {
        switch tone {
        case .error: return VaporTheme.err
        case .warning: return VaporTheme.warn
        case .info: return VaporTheme.rexBlue
        case .success: return VaporTheme.ok
        }
    }

    private func banner(
        icon: String,
        tint: Color,
        text: String,
        primaryAction: VaporNoticeAction? = nil,
        secondaryAction: VaporNoticeAction? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: icon)
                        .foregroundStyle(tint)
                        .font(.system(size: 12))
                        .padding(.top, 2)
                    Text(text)
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let onDismiss {
                        Button(action: onDismiss) {
                            Image(systemName: "xmark")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(VaporTheme.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if primaryAction != nil || secondaryAction != nil {
                    HStack(spacing: 6) {
                        if let primaryAction {
                            Button(primaryAction.label, action: primaryAction.perform)
                                .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                        }
                        if let secondaryAction {
                            Button(secondaryAction.label, action: secondaryAction.perform)
                                .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                        }
                    }
                    .padding(.leading, 20)
                }
            }
            .padding(.horizontal, VaporTheme.horizontalMargin)
            .padding(.vertical, 8)
            .background(tint.opacity(0.12))

            VaporHairline(subtle: true)
        }
    }

    // MARK: - Helpers

    private var isConnected: Bool {
        if case .connected = store.state.connection { return true }
        return false
    }

    private var statusDotColor: Color {
        switch store.state.connection {
        case .connected: return VaporTheme.ok
        case .connecting, .reconnecting: return VaporTheme.warn
        case .disconnected: return VaporTheme.err
        }
    }

    private var connectionSubtitle: String {
        switch store.state.connection {
        case .connected:
            let readyCount = store.state.accounts.filter { $0.readiness.isReady }.count
            if store.state.accounts.isEmpty {
                return "vapord online"
            }
            return "\(readyCount) ready · vapord online"
        case .connecting:
            return "connecting..."
        case .reconnecting(let attempt, _):
            return "reconnecting (#\(attempt))..."
        case .disconnected:
            return "vapord offline"
        }
    }
}

private struct BrowserTabRowView: View {
    let tab: BrowserTab
    let isBusy: Bool
    let onClose: () -> Void
    @State private var isHovered = false

    var body: some View {
        let label = tab.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? tab.displayHost
            : tab.title

        HStack(spacing: 8) {
            Text(label)
                .font(VaporFont.regular(12.5))
                .foregroundStyle(VaporTheme.ink.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if !tab.profile.isEmpty {
                VaporMonoChip(text: tab.profile)
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isHovered ? VaporTheme.ink : VaporTheme.inkMuted)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close tab")
            .disabled(isBusy)
            .accessibilityIdentifier("vapor.browser.closeTab.\(tab.tabId)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? VaporTheme.rowHover : Color.clear)
        )
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

/// Shrink-wraps its child when narrower than `maxWidth`, and caps + truncates at `maxWidth` when wider.
private struct CappedWidthLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let cappedWidth = min(proposal.width ?? maxWidth, maxWidth)
        let ideal = subview.sizeThatFits(ProposedViewSize(width: cappedWidth, height: proposal.height))
        return CGSize(width: min(ideal.width, cappedWidth), height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

private struct ActiveWorkOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}
