import AppKit
import SwiftUI
import VaporMacCore
import VaporUI

struct PoolView: View {
    @Bindable var store: PoolStore
    let overlayCoordinator: VaporOverlayCoordinator
    @State private var copiedInstall = false
    @State private var homeScrollReset = 0
    @State private var homeScrollController = VaporScrollController()

    private static let installCommand = "curl -fsSL https://raw.githubusercontent.com/hraness/vapor/main/scripts/install.sh | sh"

    var body: some View {
        VStack(spacing: 0) {
            DispatchBar(store: store, overlayCoordinator: overlayCoordinator)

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
        DispatchBar.canDispatch(store)
    }

    private func focusPromptIfNeeded() {
        guard store.shouldFocusPrompt, isConnected else { return }
        store.promptFocusRequest &+= 1
        store.shouldFocusPrompt = false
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

                AccountsSection(store: store, overlayCoordinator: overlayCoordinator)

                VaporHairline()
                    .padding(.horizontal, VaporTheme.horizontalMargin)
                    .padding(.top, 8)

                BrowserSection(store: store)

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

    private var isConnected: Bool { store.isConnected }
    private var statusDotColor: Color { store.statusDotColor }
    private var connectionSubtitle: String { store.connectionSubtitle }
}
