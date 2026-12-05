import AppKit
import SwiftUI
import VaporMacCore
import VaporUI

struct PoolView: View {
    @Bindable var store: PoolStore
    let overlayCoordinator: VaporOverlayCoordinator
    @State private var isPromptFocused = false
    @State private var pendingForceRemove: (id: String, activeSessions: UInt32)?
    @State private var copiedInstall = false
    @State private var copiedBrowserInstall = false
    @State private var homeScrollReset = 0
    @State private var homeScrollController = VaporScrollController()

    private static let installCommand = LocalDaemonDiscovery.installCommand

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

                    // Grows with its text, takes ⌘V of files, images and long text, and
                    // accepts drops; Return makes a new line and ⌘↩ dispatches.
                    VaporComposer(
                        text: $store.dispatchPrompt,
                        attachments: composerAttachments,
                        placeholder: "Dispatch a task to Rex...",
                        isEnabled: isConnected,
                        focusRequest: store.promptFocusRequest,
                        onFocusChange: { isPromptFocused = $0 },
                        onSubmit: { submitDispatch() },
                        onNotice: { store.showNotice(VaporNotice(tone: .warning, message: $0)) }
                    )
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                // The whole box is the prompt: a click on its margin or its mark puts the
                // cursor in the text.
                .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                .onTapGesture {
                    store.promptFocusRequest &+= 1
                }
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
                        CappedWidthLayout(maxWidth: 150) {
                            VaporMenuTrigger(
                                id: "dispatch.project",
                                coordinator: overlayCoordinator,
                                minWidth: ProjectPickerMenu.minWidth,
                                maxWidth: ProjectPickerMenu.maxWidth,
                                alignment: .leading,
                                accessibilityId: "vapor.dispatch.project",
                                search: ProjectPickerMenu.search(store: store),
                                items: { ProjectPickerMenu.items(store: store, query: "") }
                            ) { isOpen, isHovered in
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(store.selectedProject == nil ? VaporTheme.inkSubtle : (projectActive ? VaporTheme.ok : VaporTheme.inkMuted))
                                        .frame(width: 5.5, height: 5.5)
                                    Text(store.selectedProject ?? "Auto")
                                        .font(VaporFont.regular(11.5))
                                        .foregroundStyle(isOpen || isHovered ? VaporTheme.ink : VaporTheme.ink.opacity(0.88))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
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
                                .help(
                                    store.selectedProject.map { "Project: \($0)" }
                                        ?? "Project: Auto — chosen from an @name in the prompt, or from what the prompt is about"
                                )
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
                        Button {
                            chooseAttachments()
                        } label: {
                            VaporGlyphIcon(glyph: .paperclip, size: 14)
                        }
                        .buttonStyle(VaporToolButtonStyle())
                        .disabled(!isConnected || !attachmentsReachTheAgent || store.isChoosingFiles)
                        .help(
                            attachmentsReachTheAgent
                                ? "Attach files or images (or paste, or drop them on the prompt)"
                                : Self.remoteAttachmentNotice
                        )
                        .accessibilityLabel("Attach files")
                        .accessibilityIdentifier("vapor.dispatch.attach")

                        Button {
                            submitDispatch()
                        } label: {
                            VaporGlyphIcon(glyph: .send, size: 14)
                                .foregroundStyle(canDispatch ? VaporTheme.panelBg : VaporTheme.inkSubtle)
                                .frame(width: 24, height: 24)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(canDispatch ? VaporTheme.ink : VaporTheme.fieldBg)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canDispatch)
                        .help("Dispatch (⌘↩)")
                        .accessibilityLabel("Dispatch")
                        .accessibilityIdentifier("vapor.dispatch.send")
                        .padding(.leading, 4)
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
        let activeCount = TaskPresentation.groups(store.state.filteredTasks).activeCount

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
                    // The keys alone: the footer also holds the browser action, and the lit
                    // send button above says what they do.
                    VaporKeycapGroup(tokens: [.command, .returnKey])
                        .fixedSize()
                        .padding(.trailing, 4)
                        .help("Dispatch (⌘↩)")
                        .accessibilityLabel("Dispatch with Command Return")
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 6, height: 6)
                    if !isConnected {
                        Text(connectionSubtitle)
                            .font(VaporFont.regular(10.5))
                            .foregroundStyle(VaporTheme.inkMuted)
                            .lineLimit(1)
                    }
                }
                .help(connectionSubtitle)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(connectionSubtitle)

                Button {
                    store.page = .settings
                } label: {
                    VaporGlyphIcon(glyph: .gear, size: 14.5)
                }
                .buttonStyle(VaporToolButtonStyle())
                .help("Settings")
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("vapor.header.settings")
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
        isConnected && !store.isBusy
            && ComposerPrompt.canSubmit(text: store.dispatchPrompt, attachments: store.composerAttachments)
    }

    /// Attachments are sent as paths on this Mac. An agent started by a daemon on another
    /// machine cannot open them.
    private var attachmentsReachTheAgent: Bool {
        store.connectionMode.isLocalLoopback
    }

    private static let remoteAttachmentNotice =
        "Attachments need a daemon on this Mac: an agent on another machine cannot open these files"

    /// The prompt's attachments. Files pasted or dropped while the daemon is on another
    /// machine are refused with the reason instead of being sent as paths that lead nowhere.
    private var composerAttachments: Binding<[ComposerAttachment]> {
        Binding(
            get: { store.composerAttachments },
            set: { updated in
                if updated.count > store.composerAttachments.count, !attachmentsReachTheAgent {
                    store.showNotice(VaporNotice(tone: .warning, message: Self.remoteAttachmentNotice))
                    return
                }
                store.composerAttachments = updated
            }
        )
    }

    /// Opens the system file chooser and attaches what was picked. The panel is kept open
    /// while the chooser is up, and the prompt takes focus again afterwards.
    private func chooseAttachments() {
        guard !store.isChoosingFiles, attachmentsReachTheAgent else { return }
        let chooser = NSOpenPanel()
        // Above the floating panel, which would otherwise cover part of the file list.
        chooser.level = .modalPanel
        chooser.canChooseFiles = true
        chooser.canChooseDirectories = true
        chooser.allowsMultipleSelection = true
        chooser.prompt = "Attach"
        chooser.message = "Attach files, images or folders to the prompt"
        store.isChoosingFiles = true
        NSApp.activate(ignoringOtherApps: true)
        chooser.begin { response in
            Task { @MainActor in
                store.isChoosingFiles = false
                if response == .OK {
                    let picked = ComposerAttachmentStore.importFileURLs(chooser.urls)
                    for attachment in picked
                    where !store.composerAttachments.contains(where: { $0.path == attachment.path }) {
                        store.composerAttachments.append(attachment)
                    }
                }
                // The chooser held the keyboard. Give it back to the panel, then to the
                // prompt, if the panel is still up and still talking to the daemon.
                if let panel = NSApp.windows.first(where: { $0 is FloatingPanel && $0.isVisible }) {
                    panel.makeKey()
                }
                if isConnected {
                    store.promptFocusRequest &+= 1
                }
            }
        }
    }

    private func focusPromptIfNeeded() {
        guard store.shouldFocusPrompt, isConnected else { return }
        store.promptFocusRequest &+= 1
        store.shouldFocusPrompt = false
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
        let groups = TaskPresentation.groups(store.state.filteredTasks)

        return VaporSmoothScrollView(scrollToTopTrigger: homeScrollReset, controller: homeScrollController) {
            VStack(alignment: .leading, spacing: 0) {
                if store.state.hosts.count > 1 {
                    hostFilterBar
                }
                // Sessions come first: what needs the person, then what is running.
                TasksView(
                    store: store,
                    overlayCoordinator: overlayCoordinator,
                    sections: [.needsYou, .working, .ready]
                )

                if groups.activeCount > 0 {
                    VaporHairline()
                        .padding(.horizontal, VaporTheme.horizontalMargin)
                        .padding(.top, 8)
                }

                VaporSectionHeader("Accounts") {
                    if !accounts.isEmpty {
                        HStack(spacing: 5) {
                            Text("\(readyCount) ready")
                                .font(VaporFont.regular(10.5))
                                .monospacedDigit()
                                .foregroundStyle(VaporTheme.inkSubtle)

                            LiveClock(store: store) { now in
                                if let freshness = UsageFreshnessFormatter.formatFreshness(
                                    accounts: accounts,
                                    lastSnapshotAtSecs: store.state.lastSnapshotAtSecs,
                                    nowSecs: now,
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
                }
                .padding(.horizontal, VaporTheme.horizontalMargin)

                if accounts.isEmpty {
                    emptyPoolView
                        .padding(.horizontal, VaporTheme.horizontalMargin)
                } else {
                    VStack(spacing: 0) {
                        ForEach(accounts, id: \.hostIdentity) { account in
                            accountRow(account)
                        }
                        InlineAddAccountSection(store: store, isExpanded: $store.isInlineAddExpanded)
                    }
                    .padding(.horizontal, VaporTheme.horizontalMargin)
                }

                VaporHairline()
                    .padding(.horizontal, VaporTheme.horizontalMargin)
                    .padding(.top, 8)

                browserSection

                if !groups.done.isEmpty {
                    VaporHairline()
                        .padding(.horizontal, VaporTheme.horizontalMargin)
                        .padding(.top, 8)
                    TasksView(store: store, overlayCoordinator: overlayCoordinator, sections: [.done])
                }
            }
            .padding(.top, 2)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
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
                    VaporGlyphIcon(glyph: .chevronDown, size: 10)
                        .foregroundStyle(VaporTheme.inkMuted)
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

        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 7) {
                VaporProviderIcon(
                    provider: account.provider,
                    size: 12.5,
                    tint: VaporTheme.providerColor(account.provider)
                )
                .frame(width: 14, alignment: .center)

                HStack(spacing: 6) {
                    Text(cleanTitle)
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    readinessLabel(account.readiness, showsText: !hasUsage)

                    if account.activeSessions > 0 {
                        Text("\(account.activeSessions) active")
                            .font(VaporFont.regular(10.5))
                            .monospacedDigit()
                            .foregroundStyle(VaporTheme.inkSubtle)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(account.label)

                if account.usage?.earnedResetAvailable == true {
                    Button("Claim Reset") {
                        Task { await store.claimReset(accountId: account.id, hostId: account.hostId ?? account.pinnedHost) }
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .accent, compact: true))
                    .disabled(store.isBusy)
                } else if let usage = account.usage, hasUsage {
                    LiveClock(store: store) { now in
                        HStack(spacing: 9) {
                            if let fiveHour = usage.fiveHour {
                                VaporMiniMeter(title: "5h", window: fiveHour, nowSecs: now)
                            }
                            if let weekly = usage.weekly {
                                VaporMiniMeter(title: "7d", window: weekly, nowSecs: now)
                            }
                        }
                        .fixedSize()
                    }
                } else {
                    Button(store.isSyncingUsage ? "Syncing…" : "Sync usage") {
                        Task { await store.syncUsage(userInitiated: true, hostId: account.hostId ?? account.pinnedHost) }
                    }
                    .buttonStyle(.plain)
                    .font(VaporFont.regular(10.5))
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
                    VaporGlyphIcon(glyph: .ellipsis, size: 14.5)
                        .foregroundStyle(isOpen || isHovered ? VaporTheme.ink : VaporTheme.inkMuted)
                        .frame(width: 22, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                .fill(isOpen ? VaporTheme.tabActiveBg : (isHovered ? VaporTheme.rowHover : Color.clear))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                }
                .fixedSize()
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
                .padding(.leading, 21)
                .padding(.vertical, 2)
            }
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .accessibilityIdentifier("vapor.account.row.\(account.id)")
    }

    /// Status dot, plus a word when the row has no usage meters to say the same thing.
    private func readinessLabel(_ readiness: AccountReadiness, showsText: Bool = true) -> some View {
        let color: Color = switch readiness {
        case .ready: VaporTheme.ok
        case .limited: VaporTheme.warn
        case .held: VaporTheme.inkSubtle
        case .signedOut: VaporTheme.err
        case .unknown: VaporTheme.inkSubtle
        }

        func labelText(_ now: UInt64) -> String? {
            switch readiness {
            case .ready:
                return nil
            case .limited(let resetsAtSecs, _):
                if let resetsAtSecs {
                    return DurationFormatter.formatResetCountdown(resetsAtSecs: resetsAtSecs, nowSecs: now)
                }
                return "limited"
            case .held:
                return "paused"
            case .signedOut:
                return "signed out"
            case .unknown:
                return nil
            }
        }

        return HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            if showsText || readiness.isHeld || readiness == .signedOut {
                LiveClock(store: store) { now in
                    if let text = labelText(now) {
                        Text(text)
                            .font(VaporFont.regular(10.5))
                            .monospacedDigit()
                            .foregroundStyle(color)
                            .lineLimit(1)
                    }
                }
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
                        VaporGlyphIcon(glyph: .refresh, size: 13.5)
                    }
                    .buttonStyle(VaporToolButtonStyle())
                    .help("Recheck Vapor Browser")
                    .accessibilityLabel("Recheck Vapor Browser")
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
                            VaporGlyphIcon(glyph: copiedBrowserInstall ? .check : .copy, size: 12)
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
                        .font(VaporFont.regular(12))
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
                VaporGlyphIcon(glyph: .close, size: 12)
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
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? VaporTheme.rowHover : Color.clear)
        )
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - Project Picker Rows

/// Rows for the project picker: "Auto" first (unless searching), then projects with
/// worktrees folded into their repository.
@MainActor
enum ProjectPickerMenu {
    static let minWidth: CGFloat = 340
    static let maxWidth: CGFloat = 372

    static func search(store: PoolStore) -> VaporMenuSearch {
        VaporMenuSearch(
            placeholder: "Search projects and worktrees",
            emptyText: "No project matches",
            items: { query in items(store: store, query: query) }
        )
    }

    static func items(store: PoolStore, query: String) -> [VaporMenuItem] {
        var items: [VaporMenuItem] = []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            items.append(
                VaporMenuItem(
                    id: "project.auto",
                    title: "Auto",
                    detail: "from @name or the prompt",
                    glyph: .search,
                    isSelected: store.selectedProject == nil,
                    accessibilityId: "vapor.dispatch.project.auto",
                    action: { store.selectedProject = nil }
                )
            )
        }
        let choices = ProjectCatalog.choices(
            projects: store.state.filteredProjects,
            recentProjectNames: ProjectCatalog.recentProjectNames(tasks: store.state.filteredTasks),
            selected: store.selectedProject,
            query: trimmed,
            homeDirectory: NSHomeDirectory()
        )
        for (index, choice) in choices.enumerated() {
            items.append(
                VaporMenuItem(
                    id: "project.\(choice.name)",
                    title: choice.name,
                    subtitle: choice.isActiveInRex ? "Rex" : nil,
                    detail: choice.detail,
                    glyph: choice.isWorktree ? .branch : .folder,
                    isSelected: store.selectedProject == choice.name,
                    isDividerBefore: index == 0 && trimmed.isEmpty,
                    accessibilityId: "vapor.dispatch.project.\(choice.name)",
                    action: { store.selectedProject = choice.name }
                )
            )
        }
        return items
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
