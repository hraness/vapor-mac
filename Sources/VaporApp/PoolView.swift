import AppKit
import SwiftUI
import VaporMacCore
import VaporUI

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
    @State private var inlineAddOffsetY: CGFloat = 0

    private static let installCommand = "curl -fsSL https://raw.githubusercontent.com/hraness/vapor/main/scripts/install.sh | sh"

    var body: some View {
        VStack(spacing: 0) {
            topCommandArea

            if LocalDaemonDiscovery.isTranslocatedOrDMG(bundlePath: Bundle.main.bundlePath) {
                banner(
                    glyph: .warning,
                    tint: VaporTheme.warn,
                    text: "Move Vapor.app to /Applications to enable updates, built-in helpers, and Launch at Login.",
                    primaryAction: VaporNoticeAction(label: "Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                )
            }

            if store.state.subscriptionRequired {
                VaporUpgradeBanner(
                    upgradeURL: store.state.upgradeURL ?? RelayConnectionMode.defaultPricingURL
                ) {
                    let url = store.state.upgradeURL ?? RelayConnectionMode.defaultPricingURL
                    NSWorkspace.shared.open(url)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }

            if let notice = store.notice {
                banner(
                    glyph: glyphForNotice(notice.tone),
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
                    glyph: .pass,
                    tint: VaporTheme.ok,
                    text: count == 0 ? "No new local accounts found." : "Imported \(count) local account\(count == 1 ? "" : "s").",
                    primaryAction: count == 0 && store.state.accounts.isEmpty
                        ? VaporNoticeAction(label: "Add Account") {
                            store.lastImportedCount = nil
                            store.isInlineAddExpanded = true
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
        let projectActive = store.state.filteredProjects.first(where: { $0.name == store.selectedProject })?.activeRexSession ?? false
        let providerColor = VaporTheme.providerColor(store.selectedProvider)

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                // Compact recessed `#1c1c1c` dispatch input (`32pt`-min, `6.5pt` radius)
                HStack(alignment: .top, spacing: 7) {
                    VaporGlyphIcon(glyph: .chevronRight, size: 12)
                        .foregroundStyle(isPromptFocused || canDispatch ? VaporTheme.accent : VaporTheme.inkSubtle)
                        .padding(.top, 2)

                    TextField(
                        "Dispatch a task to Rex...",
                        text: $store.dispatchPrompt,
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(VaporFont.regular(12.5))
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
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(VaporTheme.fieldBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .strokeBorder(
                            isPromptFocused ? VaporTheme.focusRing : VaporTheme.ruleSubtle,
                            lineWidth: isPromptFocused ? 1 : 0.5
                        )
                )

                // Compact `24pt` control row underneath — project pill capped at 140pt so right icons never shift
                HStack(spacing: 5) {
                    if isConnected {
                        CappedWidthLayout(maxWidth: 140) {
                            VaporMenuTrigger(
                                id: "dispatch.project",
                                coordinator: overlayCoordinator,
                                minWidth: 152,
                                maxWidth: 228,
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
                                    for (idx, project) in store.state.filteredProjects.enumerated() {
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
                                        .frame(width: 5.5, height: 5.5)
                                    Text(store.selectedProject ?? "Auto")
                                        .font(VaporFont.regular(11.5))
                                        .foregroundStyle(isOpen || isHovered ? VaporTheme.ink : VaporTheme.ink.opacity(0.88))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    VaporGlyphIcon(glyph: .chevronDown, size: 12)
                                        .foregroundStyle(isOpen ? VaporTheme.ink : VaporTheme.inkMuted)
                                }
                                .padding(.horizontal, 8.5)
                                .padding(.vertical, 4.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isOpen ? VaporTheme.tabActiveBg : (isHovered ? VaporTheme.rowHover : VaporTheme.fieldBg))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(
                                            isOpen ? VaporTheme.focusRing : (isHovered ? VaporTheme.rule : VaporTheme.ruleSubtle),
                                            lineWidth: 0.5
                                        )
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                        }

                        VaporMenuTrigger(
                            id: "dispatch.provider",
                            coordinator: overlayCoordinator,
                            minWidth: 140,
                            maxWidth: 184,
                            alignment: .leading,
                            accessibilityId: "vapor.dispatch.provider",
                            items: {
                                [ProviderKind.claude, .codex].map { provider in
                                    VaporMenuItem(
                                        id: "provider.\(provider.rawValue)",
                                        title: provider.displayName,
                                        providerIcon: provider,
                                        isSelected: store.selectedProvider == provider,
                                        accessibilityId: "vapor.dispatch.provider.\(provider.rawValue)",
                                        action: { store.selectedProvider = provider }
                                    )
                                }
                            }
                        ) { isOpen, isHovered in
                            HStack(spacing: 5.5) {
                                VaporProviderIcon(
                                    provider: store.selectedProvider,
                                    size: 12,
                                    tint: providerColor
                                )
                                Text(store.selectedProvider.displayName)
                                    .font(VaporFont.regular(11.5))
                                    .foregroundStyle(isOpen || isHovered ? VaporTheme.ink : VaporTheme.ink.opacity(0.88))
                                    .lineLimit(1)
                                VaporGlyphIcon(glyph: .chevronDown, size: 12)
                                    .foregroundStyle(isOpen ? VaporTheme.ink : VaporTheme.inkMuted)
                            }
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4.5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isOpen ? VaporTheme.tabActiveBg : (isHovered ? VaporTheme.rowHover : VaporTheme.fieldBg))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(
                                        isOpen ? VaporTheme.focusRing : (isHovered ? VaporTheme.rule : VaporTheme.ruleSubtle),
                                        lineWidth: 0.5
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .fixedSize()
                        .layoutPriority(1)
                    } else {
                        Text(connectionSubtitle)
                            .font(VaporFont.regular(11.5))
                            .foregroundStyle(VaporTheme.inkMuted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 2) {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 6.5, height: 6.5)
                            .help(connectionSubtitle)
                            .padding(.trailing, 4)

                        Button {
                            store.selectedTab = .home
                            store.isInlineAddExpanded = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                                homeScrollController.scrollTo(y: max(0, inlineAddOffsetY - 120), animated: true)
                            }
                        } label: {
                            VaporGlyphIcon(glyph: .add, size: 16)
                        }
                        .buttonStyle(VaporToolButtonStyle())
                        .help("Add account")
                        .disabled(!isConnected)
                        .accessibilityIdentifier("vapor.header.addAccount")

                        Button {
                            store.page = .settings
                        } label: {
                            VaporGlyphIcon(glyph: .sliders, size: 15.5)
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
            .padding(.top, 10)
            .padding(.bottom, 8)

            VaporHairline()
        }
    }

    // MARK: - Rex-Style Bottom Bar (`38pt` tall, `0.5pt` top hairline, 2 clean tabs)

    private var bottomBar: some View {
        let activeCount = store.state.tasks.filter { $0.state.isActive }.count

        return VStack(spacing: 0) {
            VaporHairline()

            HStack(spacing: 3) {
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

                Spacer(minLength: 4)

                Button {
                    Task { await store.openVaporBrowser() }
                } label: {
                    Text(store.isOpeningBrowser ? "Opening…" : "Open VaporBrowser")
                        .font(VaporFont.regular(11))
                        .foregroundStyle(VaporTheme.ink)
                        .padding(.horizontal, 2)
                        .padding(.vertical, 6)
                        .fixedSize(horizontal: true, vertical: false)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(store.isOpeningBrowser)
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .help("Open VaporBrowser (⌘⇧B)")
                .accessibilityLabel("Open VaporBrowser")
                .accessibilityIdentifier("vapor.browser.open")

                if canDispatch {
                    Button {
                        submitDispatch()
                    } label: {
                        HStack(spacing: 5) {
                            Text("Dispatch")
                                .font(VaporFont.regular(11))
                                .foregroundStyle(VaporTheme.ink)
                            VaporKeycapGroup(tokens: [.command, .returnKey], highlighted: true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Dispatch task (⌘↩)")
                    .accessibilityIdentifier("vapor.dispatch.send")
                }
            }
            .padding(.horizontal, VaporTheme.horizontalMargin)
            .frame(height: VaporTheme.bottomBarHeight)
            .background(VaporTheme.footerBg)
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
            HStack(spacing: 4) {
                Text(title)
                    .font(VaporFont.regular(11))
                    .foregroundStyle(isSelected ? VaporTheme.ink : VaporTheme.inkMuted)

                if activeCount > 0 {
                    HStack(spacing: 3) {
                        Circle()
                            .fill(VaporTheme.ok)
                            .frame(width: 4.5, height: 4.5)
                        Text("\(activeCount)")
                            .font(VaporFont.regular(10.5))
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? VaporTheme.ink : VaporTheme.inkMuted)
                    }
                }
            }
            .padding(.horizontal, 5.5)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isSelected ? VaporTheme.tabActiveBg : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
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
        let accounts = store.state.filteredAccounts
        let readyCount = accounts.filter { $0.readiness.isReady }.count
        let lastAccountId = accounts.last?.hostIdentity
        let blockedCount = store.state.filteredTasks.filter { $0.state == .waiting || $0.state == .failed }.count
        let workingCount = store.state.filteredTasks.filter { $0.state == .working || $0.state == .launching }.count

        return VaporSmoothScrollView(scrollToTopTrigger: homeScrollReset, controller: homeScrollController) {
            VStack(alignment: .leading, spacing: 0) {
                if store.state.hosts.count > 1 {
                    hostFilterBar
                }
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
                            VaporGlyphIcon(glyph: .arrowDown, size: 11)
                        }
                        .font(VaporFont.regular(11))
                        .foregroundStyle(VaporTheme.inkMuted)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("vapor.home.viewWork")
                    .padding(.horizontal, VaporTheme.horizontalMargin)
                }

                VaporSectionHeader("Accounts") {
                    if !accounts.isEmpty {
                        HStack(spacing: 5) {
                            Text("\(readyCount) ready")
                                .font(VaporFont.regular(10.5))
                                .monospacedDigit()
                                .foregroundStyle(VaporTheme.inkSubtle)

                            if let freshness = UsageFreshnessFormatter.formatFreshness(
                                accounts: accounts,
                                lastSnapshotAtSecs: store.state.lastSnapshotAtSecs,
                                nowSecs: store.nowSecs,
                                isSyncing: store.isSyncingUsage
                            ) {
                                Text("·")
                                    .font(VaporFont.regular(10.5))
                                    .foregroundStyle(VaporTheme.inkSubtle)

                                Button {
                                    Task { await store.syncUsage(userInitiated: true) }
                                } label: {
                                    Text(freshness)
                                        .font(VaporFont.regular(10.5))
                                        .monospacedDigit()
                                        .foregroundStyle(
                                            store.isSyncingUsage ? VaporTheme.inkMuted : VaporTheme.inkSubtle
                                        )
                                }
                                .buttonStyle(.plain)
                                .disabled(store.isSyncingUsage)
                                .help("Usage syncs automatically · Click to sync now")
                                .accessibilityIdentifier("vapor.accounts.freshness")
                            }
                        }
                    }
                }
                .padding(.horizontal, VaporTheme.horizontalMargin)

                if accounts.isEmpty {
                    emptyPoolView
                        .padding(.horizontal, VaporTheme.horizontalMargin)
                } else {
                    VStack(spacing: 0) {
                        ForEach(accounts, id: \.hostIdentity) { account in
                            accountRow(account)
                            if account.hostIdentity != lastAccountId {
                                VaporHairline(subtle: true)
                                    .padding(.leading, 25)
                            }
                        }
                        InlineAddAccountSection(store: store, isExpanded: $store.isInlineAddExpanded)
                            .background(
                                GeometryReader { geo in
                                    Color.clear
                                        .preference(
                                            key: InlineAddOffsetKey.self,
                                            value: geo.frame(in: .named("vaporHomeScroll")).minY
                                        )
                                }
                            )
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
            .fixedSize(horizontal: false, vertical: true)
            .coordinateSpace(name: "vaporHomeScroll")
            .onPreferenceChange(ActiveWorkOffsetKey.self) { offset in
                if offset > 0 && abs(offset - activeWorkOffsetY) > 0.5 {
                    activeWorkOffsetY = offset
                }
            }
            .onPreferenceChange(InlineAddOffsetKey.self) { offset in
                if offset > 0 && abs(offset - inlineAddOffsetY) > 0.5 {
                    inlineAddOffsetY = offset
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Compact Swiss-Grid Account Row

    private var hostFilterBar: some View {
        let selected = store.state.hosts.first { $0.hostId == store.state.selectedHostId }
        return HStack {
            VaporMenuTrigger(id: "hosts", coordinator: overlayCoordinator, minWidth: 180, maxWidth: 280,
                             alignment: .leading, accessibilityId: "vapor.hosts.select", items: {
                [VaporMenuItem(id: "hosts.all", title: "All Macs", isSelected: store.state.selectedHostId == nil,
                              action: { store.selectHost(nil) })] + store.state.hosts.map { host in
                    VaporMenuItem(id: "hosts.\(host.hostId)", title: host.name,
                                  dotColor: host.online ? VaporTheme.ok : VaporTheme.inkSubtle,
                                  isSelected: store.state.selectedHostId == host.hostId,
                                  action: { store.selectHost(host.hostId) })
                }
            }) { _, _ in
                HStack(spacing: 6) {
                    Image(systemName: "desktopcomputer")
                    Text(selected?.name ?? "All Macs")
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                }
                .font(VaporFont.regular(11.5))
                .foregroundStyle(VaporTheme.ink)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            Spacer(minLength: 8)
            Text("\(store.state.hosts.filter(\.online).count) online")
                .font(VaporFont.regular(11.5))
                .foregroundStyle(VaporTheme.inkMuted)
        }
        .padding(.horizontal, VaporTheme.horizontalMargin)
    }

    private func accountRow(_ account: AccountRecord) -> some View {
        let hasUsage = account.usage?.fiveHour != nil || account.usage?.weekly != nil
        let cleanTitle = AccountDisplayFormatter.cleanLabel(account.label)
        let isSystemSource = AccountDisplayFormatter.isSystemLogin(account.label)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 7) {
                VaporProviderBadge(provider: account.provider, compact: true)

                HStack(spacing: 6) {
                    Text(cleanTitle)
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    readinessLabel(account.readiness)

                    if account.activeSessions > 0 {
                        Text("\(account.activeSessions) active")
                            .font(VaporFont.regular(10.5))
                            .monospacedDigit()
                            .foregroundStyle(VaporTheme.inkSubtle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if account.usage?.earnedResetAvailable == true {
                    Button("Claim Reset") {
                        Task { await store.claimReset(accountId: account.id, hostId: account.hostId ?? account.pinnedHost) }
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .accent, compact: true))
                    .disabled(store.isBusy)
                } else if !hasUsage {
                    Button(store.isSyncingUsage ? "Syncing…" : "Sync") {
                        Task { await store.syncUsage(userInitiated: true, hostId: account.hostId ?? account.pinnedHost) }
                    }
                    .buttonStyle(.plain)
                    .font(VaporFont.regular(11))
                    .foregroundStyle(VaporTheme.inkMuted)
                    .disabled(store.isSyncingUsage)
                }

                VaporMenuTrigger(
                    id: "account.\(account.hostIdentity)",
                    coordinator: overlayCoordinator,
                    minWidth: 184,
                    maxWidth: 280,
                    alignment: .trailing,
                    accessibilityId: "vapor.account.menu.\(account.hostIdentity)",
                    items: {
                        var menuItems: [VaporMenuItem] = []
                        if account.provider == .claude && store.localClaudeResetPath != nil,
                           store.canManageLocalAccount(hostId: account.hostId ?? account.pinnedHost) {
                            menuItems.append(
                                VaporMenuItem(
                                    id: "signin-reset.\(account.id)",
                                    title: "Connect Reset Browser",
                                    glyph: .key,
                                    action: { store.launchClaudeResetLogin(accountId: account.id, hostId: account.hostId ?? account.pinnedHost) }
                                )
                            )
                        }
                        let pauseItem: VaporMenuItem = account.readiness.isHeld
                            ? VaporMenuItem(
                                id: "unhold.\(account.id)",
                                title: "Resume Routing",
                                glyph: .play,
                                action: { Task { await store.unholdAccount(id: account.id, hostId: account.hostId ?? account.pinnedHost) } }
                            )
                            : VaporMenuItem(
                                id: "hold.\(account.id)",
                                title: "Pause Routing",
                                glyph: .pause,
                                action: { Task { await store.holdAccount(id: account.id, hostId: account.hostId ?? account.pinnedHost) } }
                            )
                        let removeItem = VaporMenuItem(
                            id: "remove.\(account.id)",
                            title: "Remove Account",
                            subtitle: isSystemSource ? "CLI" : nil,
                            glyph: .trash,
                            isDestructive: true,
                            isDividerBefore: true,
                            action: {
                                Task {
                                    if let active = await store.removeAccount(id: account.id, force: false, hostId: account.hostId) {
                                        pendingForceRemove = (account.hostIdentity, active)
                                    }
                                }
                            }
                        )
                        menuItems.append(pauseItem)
                        menuItems.append(removeItem)
                        return menuItems
                    }
                ) { isOpen, isHovered in
                    VaporGlyphIcon(glyph: .ellipsis, size: 15.5)
                        .foregroundStyle(isOpen || isHovered ? VaporTheme.ink : VaporTheme.inkMuted)
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                .fill(isOpen ? VaporTheme.tabActiveBg : (isHovered ? VaporTheme.rowHover : Color.clear))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                }
                .fixedSize()
            }

            if let usage = account.usage, hasUsage {
                VStack(spacing: 3.5) {
                    if let fiveHour = usage.fiveHour {
                        VaporPrecisionMeter(title: "5h", window: fiveHour, nowSecs: store.nowSecs)
                    }
                    if let weekly = usage.weekly {
                        VaporPrecisionMeter(title: "7d", window: weekly, nowSecs: store.nowSecs)
                    }
                }
                .padding(.leading, 27)
            }

            if let pending = pendingForceRemove, pending.id == account.hostIdentity {
                HStack(spacing: 8) {
                    Text("\(pending.activeSessions) active lease\(pending.activeSessions == 1 ? "" : "s"). Force remove?")
                        .font(VaporFont.regular(11))
                        .foregroundStyle(VaporTheme.err)
                    Spacer()
                    Button("Cancel") {
                        pendingForceRemove = nil
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                    Button("Force Remove") {
                        pendingForceRemove = nil
                        Task { _ = await store.removeAccount(id: account.id, force: true, hostId: account.hostId) }
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .destructive, compact: true))
                }
                .padding(.leading, 25)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func readinessLabel(_ readiness: AccountReadiness) -> some View {
        let color: Color = switch readiness {
        case .ready: VaporTheme.ok
        case .limited: VaporTheme.warn
        case .held: VaporTheme.inkSubtle
        case .signedOut: VaporTheme.err
        case .unknown: VaporTheme.inkSubtle
        }

        let labelText: String? = {
            switch readiness {
            case .ready:
                return nil
            case .limited(let resetsAtSecs, _):
                if let resetsAtSecs {
                    return DurationFormatter.formatResetCountdown(resetsAtSecs: resetsAtSecs, nowSecs: store.nowSecs)
                }
                return "limited"
            case .held:
                return "paused"
            case .signedOut:
                return "signed out"
            case .unknown:
                return nil
            }
        }()

        return HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            if let labelText {
                Text(labelText)
                    .font(VaporFont.regular(10.5))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(1)
            }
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
                            .font(VaporFont.regular(10.5))
                            .monospacedDigit()
                            .foregroundStyle(VaporTheme.inkSubtle)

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

                if !tabs.isEmpty {
                    VStack(spacing: 2) {
                        ForEach(tabs.prefix(5)) { tab in
                            BrowserTabRowView(tab: tab, isBusy: store.isBusy, onShow: {
                                Task { await store.openVaporBrowser(tabId: tab.tabId) }
                            }) {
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
            VaporSectionHeader(store.connectionMode.isCloudRelay ? "Cloud Relay" : "vapord offline", dotColor: VaporTheme.err)

            VStack(alignment: .leading, spacing: 10) {
                if store.connectionMode.isCloudRelay {
                    Text(store.state.subscriptionRequired
                         ? "Upgrade to Vapor Pro, then check your subscription to reconnect your Macs."
                         : "Reconnect to vapor.town to see your Macs, tasks and accounts.")
                        .font(VaporFont.regular(12.5))
                        .foregroundStyle(VaporTheme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        if store.isSignedInToCloud {
                            Button(store.state.subscriptionRequired ? "Check Subscription" : "Retry Cloud Relay") {
                                Task { await store.retryCloudConnection() }
                            }
                            .buttonStyle(VaporActionButtonStyle(variant: .inverted))
                            .disabled(store.isBusy)
                            .accessibilityIdentifier("vapor.cloud.retry")
                        }
                        Button(store.isSignedInToCloud ? "Sign In Again" : "Sign In") {
                            store.page = .settings
                            Task { await store.startCloudSignIn() }
                        }
                        .buttonStyle(VaporActionButtonStyle(variant: .secondary))
                        .disabled(store.isSigningInToCloud)
                        .accessibilityIdentifier("vapor.cloud.recoverySignIn")
                    }
                } else if store.connectionMode.isLocalLoopback {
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
                    Text("Remote daemon: \(store.connectionMode.displayURLString)")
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
            if !store.isInlineAddExpanded {
                Text(store.connectionMode.isLocalLoopback
                     ? "Sync existing CLI logins on this Mac or add a new isolated account."
                     : "Add accounts on the Mac that owns them. Copy a setup command to run there.")
                    .font(VaporFont.regular(12))
                    .foregroundStyle(VaporTheme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    if store.connectionMode.isLocalLoopback {
                        Button("Sync Local Logins") {
                            Task { await store.importLocalAccounts() }
                        }
                        .buttonStyle(VaporActionButtonStyle(variant: .inverted, compact: true))
                        .disabled(store.isBusy)
                    }

                    Button("Add Account") {
                        store.isInlineAddExpanded = true
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                }
            } else {
                InlineAddAccountSection(store: store, isExpanded: $store.isInlineAddExpanded)
            }
        }
        .padding(.vertical, 6)
    }

    private func glyphForNotice(_ tone: VaporNoticeTone) -> VaporGlyph {
        switch tone {
        case .error: return .error
        case .warning: return .warning
        case .info: return .info
        case .success: return .pass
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
        glyph: VaporGlyph,
        tint: Color,
        text: String,
        primaryAction: VaporNoticeAction? = nil,
        secondaryAction: VaporNoticeAction? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 7) {
                    VaporGlyphIcon(glyph: glyph, size: 12)
                        .foregroundStyle(tint)
                        .padding(.top, 1)
                    Text(text)
                        .font(VaporFont.regular(11.5))
                        .foregroundStyle(VaporTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let onDismiss {
                        Button(action: onDismiss) {
                            VaporGlyphIcon(glyph: .close, size: 11)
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
                    .padding(.leading, 19)
                }
            }
            .padding(.horizontal, VaporTheme.horizontalMargin)
            .padding(.vertical, 7)
            .background(tint.opacity(0.11))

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
        let service = store.connectionMode.isCloudRelay ? "Cloud Relay" : "vapord"
        switch store.state.connection {
        case .connected:
            let readyCount = store.state.accounts.filter { $0.readiness.isReady }.count
            if store.state.accounts.isEmpty {
                return "\(service) online"
            }
            return "\(readyCount) ready · \(service) online"
        case .connecting:
            return "connecting..."
        case .reconnecting(let attempt, _):
            return "reconnecting (#\(attempt))..."
        case .disconnected:
            return "\(service) offline"
        }
    }
}

private struct BrowserTabRowView: View {
    let tab: BrowserTab
    let isBusy: Bool
    let onShow: () -> Void
    let onClose: () -> Void
    @State private var isHovered = false

    var body: some View {
        let label = tab.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? tab.displayHost
            : tab.title

        HStack(spacing: 8) {
            Button(action: onShow) {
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
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show \(label) in VaporBrowser")
            .disabled(isBusy)
            .accessibilityLabel("Open browser tab: \(label)")
            .accessibilityIdentifier("vapor.browser.showTab.\(tab.tabId)")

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

private struct InlineAddOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}
