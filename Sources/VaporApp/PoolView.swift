import AppKit
import SwiftUI
import VaporMacCore

struct PoolView: View {
    @Bindable var store: PoolStore
    @FocusState private var isPromptFocused: Bool
    @State private var pendingForceRemove: (id: String, activeSessions: UInt32)?
    @State private var copiedInstall = false
    @State private var copiedBrowserInstall = false

    private static let installCommand = "curl -fsSL https://raw.githubusercontent.com/hraness/vapor/main/scripts/install.sh | sh"

    var body: some View {
        VStack(spacing: 0) {
            header

            if LocalDaemonDiscovery.isTranslocatedOrDMG(bundlePath: Bundle.main.bundlePath) {
                banner(
                    icon: "exclamationmark.triangle.fill",
                    tint: VaporTheme.warn,
                    text: "Move Vapor.app to /Applications to enable updates and Launch at Login."
                )
            }

            if let error = store.errorMessage {
                banner(icon: "xmark.circle.fill", tint: VaporTheme.err, text: error) {
                    store.errorMessage = nil
                }
            }

            if let count = store.lastImportedCount {
                banner(
                    icon: "checkmark.circle.fill",
                    tint: VaporTheme.ok,
                    text: count == 0 ? "No new local accounts found." : "Imported \(count) local account\(count == 1 ? "" : "s")."
                ) {
                    store.lastImportedCount = nil
                }
            }

            if isConnected {
                commandComposer
                tabStrip
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            VaporMicroFooter(store: store)
        }
        .background(VaporTheme.canvas)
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

    // MARK: - Header (`44pt`, `#161616` + `0.5pt` bottom rule)

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 7, height: 7)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("VAPOR")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .kerning(1.2)
                        .foregroundStyle(VaporTheme.ink)

                    Text(connectionSubtitle)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(VaporTheme.inkMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 4)

                HStack(spacing: 2) {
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
            }
            .padding(.horizontal, 12)
            .frame(height: VaporTheme.headerHeight)
            .background(VaporTheme.header)

            VaporHairline()
        }
    }

    // MARK: - Unified Command Composer (`#0d0d0d` well, terracotta focus border)

    private var commandComposer: some View {
        let projectActive = store.state.projects.first(where: { $0.name == store.selectedProject })?.activeRexSession ?? false
        let providerColor = VaporTheme.providerColor(store.selectedProvider)

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 7) {
                    Text("›")
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundStyle(VaporTheme.accent)
                        .padding(.top, -1)

                    TextField(
                        "Dispatch a task to Rex…",
                        text: $store.dispatchPrompt,
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(VaporTheme.ink)
                    .lineLimit(1...3)
                    .focused($isPromptFocused)
                    .onKeyPress(keys: [.return]) { press in
                        if press.modifiers.contains(.command) {
                            submitDispatch()
                            return .handled
                        }
                        return .ignored
                    }
                    .accessibilityIdentifier("vapor.dispatch.input")
                }
                .padding(.horizontal, 10)
                .padding(.top, 9)

                HStack(spacing: 6) {
                    Menu {
                        Button {
                            store.selectedProject = nil
                        } label: {
                            if store.selectedProject == nil {
                                Label("Auto", systemImage: "checkmark")
                            } else {
                                Text("Auto")
                            }
                        }

                        if !store.state.projects.isEmpty {
                            Divider()
                            ForEach(store.state.projects) { project in
                                Button {
                                    store.selectedProject = project.name
                                } label: {
                                    let label = project.activeRexSession ? "\(project.name) (Rex)" : project.name
                                    if store.selectedProject == project.name {
                                        Label(label, systemImage: "checkmark")
                                    } else {
                                        Text(label)
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(store.selectedProject == nil ? VaporTheme.inkSubtle : (projectActive ? VaporTheme.ok : VaporTheme.inkMuted))
                                .frame(width: 5.5, height: 5.5)
                            Text(store.selectedProject ?? "Auto")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(VaporTheme.ink.opacity(0.86))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(VaporTheme.inkSubtle)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.05), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
                        )
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityIdentifier("vapor.dispatch.project")

                    Menu {
                        ForEach([ProviderKind.claude, .codex], id: \.rawValue) { provider in
                            Button {
                                store.selectedProvider = provider
                            } label: {
                                if store.selectedProvider == provider {
                                    Label(provider.displayName, systemImage: "checkmark")
                                } else {
                                    Text(provider.displayName)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(providerColor)
                                .frame(width: 5.5, height: 5.5)
                            Text(store.selectedProvider.displayName)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(providerColor)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(providerColor.opacity(0.7))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(providerColor.opacity(0.11), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(providerColor.opacity(0.28), lineWidth: 0.5)
                        )
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityIdentifier("vapor.dispatch.provider")

                    Spacer(minLength: 4)

                    Button {
                        submitDispatch()
                    } label: {
                        HStack(spacing: 4) {
                            Text("Dispatch")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("⌘↵")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .opacity(canDispatch ? 0.72 : 0.65)
                        }
                        .foregroundStyle(canDispatch ? VaporTheme.canvas : VaporTheme.inkSubtle)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(
                            Capsule()
                                .fill(canDispatch ? VaporTheme.ink : Color.white.opacity(0.06))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(canDispatch ? Color.clear : VaporTheme.ruleSubtle, lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canDispatch)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Dispatch task (⌘↵)")
                    .accessibilityIdentifier("vapor.dispatch.send")
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(VaporTheme.well)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isPromptFocused ? VaporTheme.accent.opacity(0.65) : VaporTheme.rule,
                        lineWidth: 0.75
                    )
            )
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 4)
        }
    }

    // MARK: - Custom Underline Tabs

    private var tabStrip: some View {
        let activeCount = store.state.tasks.filter { $0.state.isActive }.count
        return VaporUnderlineTabs(
            selection: $store.selectedTab,
            items: [
                VaporUnderlineTabItem(
                    id: .tasks,
                    title: "Tasks",
                    count: activeCount,
                    accessibilityId: "vapor.tab.tasks"
                ),
                VaporUnderlineTabItem(
                    id: .pool,
                    title: "Pool",
                    accessibilityId: "vapor.tab.pool"
                ),
                VaporUnderlineTabItem(
                    id: .activity,
                    title: "Activity",
                    accessibilityId: "vapor.tab.activity"
                ),
            ]
        )
    }

    private var canDispatch: Bool {
        !store.isBusy && !store.dispatchPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
            disconnectedCard
        } else {
            switch store.selectedTab {
            case .tasks:
                TasksView(store: store)
            case .pool:
                poolContent
            case .activity:
                ActivityView(store: store)
            }
        }
    }

    private var poolContent: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if store.state.accounts.isEmpty {
                    emptyPoolCard
                } else {
                    ForEach(store.state.accounts) { account in
                        accountCard(account)
                    }
                }

                browserCompanionCard
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Account Card

    private func accountCard(_ account: AccountRecord) -> some View {
        let providerColor = VaporTheme.providerColor(account.provider)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Circle()
                    .fill(providerColor)
                    .frame(width: 7, height: 7)

                Text(account.label)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(VaporTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                readinessPill(account.readiness)

                Menu {
                    if account.readiness.isHeld {
                        Button("Unhold") {
                            Task { await store.unholdAccount(id: account.id) }
                        }
                    } else {
                        Button("Hold") {
                            Task { await store.holdAccount(id: account.id) }
                        }
                    }
                    Divider()
                    Button("Remove", role: .destructive) {
                        Task {
                            if let active = await store.removeAccount(id: account.id, force: false) {
                                pendingForceRemove = (account.id, active)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(VaporTheme.inkMuted)
                        .frame(width: 22, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.white.opacity(0.04))
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            if let usage = account.usage, (usage.fiveHour != nil || usage.weekly != nil) {
                VStack(spacing: 5) {
                    if let fiveHour = usage.fiveHour {
                        quotaBar(title: "5h", window: fiveHour)
                    }
                    if let weekly = usage.weekly {
                        quotaBar(title: "7d", window: weekly)
                    }
                }
            }

            let showFooterRow = account.activeSessions > 0 || account.usage?.earnedResetAvailable == true
            if showFooterRow {
                HStack(spacing: 8) {
                    VaporMonoChip(
                        text: providerShortName(account.provider).lowercased(),
                        tint: providerColor
                    )

                    if account.activeSessions > 0 {
                        Text("\(account.activeSessions) active")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(VaporTheme.inkMuted)
                    }

                    Spacer()

                    if account.usage?.earnedResetAvailable == true {
                        Button("Claim Reset") {
                            Task { await store.claimReset(accountId: account.id) }
                        }
                        .buttonStyle(VaporActionButtonStyle(variant: .accent, compact: true))
                        .disabled(store.isBusy)
                    }
                }
            }

            if let pending = pendingForceRemove, pending.id == account.id {
                VaporHairline(subtle: true)
                HStack(spacing: 6) {
                    Text("\(pending.activeSessions) active lease\(pending.activeSessions == 1 ? "" : "s"). Force remove?")
                        .font(.system(size: 10.5, weight: .medium))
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
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(VaporTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
        )
    }

    private func quotaBar(title: String, window: QuotaWindow) -> some View {
        let fraction = window.clampedFractionUsed
        let barColor = VaporTheme.quotaColor(for: fraction)

        return HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(VaporTheme.inkSubtle)
                .frame(width: 18, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(VaporTheme.well)
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(fraction > 0 ? 4 : 0, geo.size.width * fraction))
                }
            }
            .frame(height: 4)

            Text("\(Int(window.percentUsed.rounded()))%")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(fraction >= 0.90 ? VaporTheme.err : VaporTheme.inkMuted)
                .frame(width: 32, alignment: .trailing)

            if let resetsAt = window.resetsAtSecs {
                Text(DurationFormatter.formatResetCountdown(resetsAtSecs: resetsAt, nowSecs: store.nowSecs))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(VaporTheme.inkSubtle)
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }

    private func readinessPill(_ readiness: AccountReadiness) -> some View {
        let color: Color = switch readiness {
        case .ready: VaporTheme.ok
        case .limited: VaporTheme.warn
        case .held: VaporTheme.inkMuted
        case .signedOut: VaporTheme.err
        case .unknown: VaporTheme.inkMuted
        }
        return VaporStatusPill(text: readiness.displayLabel, color: color, showDot: true)
    }

    // MARK: - Vapor Browser Companion Card

    private var browserCompanionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch store.browserStatus {
            case .notInstalled:
                HStack(spacing: 6) {
                    Image(systemName: "globe")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(VaporTheme.inkMuted)
                    Text("VAPOR BROWSER")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .kerning(0.6)
                        .foregroundStyle(VaporTheme.ink)
                    Spacer()
                    Button {
                        store.refreshBrowserStatus()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .buttonStyle(VaporToolButtonStyle())
                    .help("Recheck Vapor Browser")
                }

                Text("Shared headless WebKit browser for agents")
                    .font(.system(size: 11.5))
                    .foregroundStyle(VaporTheme.inkMuted)

                HStack(spacing: 6) {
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
                            .font(.system(size: 10))
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                    .help("Copy install command")
                }

            case .stopped:
                HStack(spacing: 7) {
                    Circle()
                        .fill(VaporTheme.warn)
                        .frame(width: 7, height: 7)
                    Text("VAPOR BROWSER")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .kerning(0.6)
                        .foregroundStyle(VaporTheme.ink)
                    Spacer()
                    VaporStatusPill(text: "Stopped", color: VaporTheme.warn, showDot: false)
                }

                HStack(spacing: 6) {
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

            case .running(let version, let tabs, let profiles):
                HStack(spacing: 6) {
                    Circle()
                        .fill(VaporTheme.ok)
                        .frame(width: 7, height: 7)
                    Text("VAPOR BROWSER")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .kerning(0.6)
                        .foregroundStyle(VaporTheme.ink)
                    VaporMonoChip(text: "v\(version)")
                    Spacer()
                    Text("\(tabs.count) \(tabs.count == 1 ? "tab" : "tabs") · \(profiles.count) \(profiles.count == 1 ? "profile" : "profiles")")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(VaporTheme.inkSubtle)
                }

                if !tabs.isEmpty {
                    VStack(spacing: 4) {
                        ForEach(tabs.prefix(5)) { tab in
                            browserTabRow(tab)
                        }
                    }

                    if tabs.count > 5 || tabs.count > 1 {
                        HStack {
                            if tabs.count > 5 {
                                Text("+\(tabs.count - 5) more")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(VaporTheme.inkSubtle)
                            }
                            Spacer()
                            if tabs.count > 1 {
                                Button("Close All") {
                                    Task { await store.closeAllBrowserTabs() }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(VaporTheme.inkSubtle)
                                .disabled(store.isBusy)
                                .accessibilityIdentifier("vapor.browser.closeAll")
                            }
                        }
                    }
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(VaporTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
        )
        .accessibilityIdentifier("vapor.browser.card")
    }

    private func browserTabRow(_ tab: BrowserTab) -> some View {
        let label = tab.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? tab.displayHost
            : tab.title

        return HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(VaporTheme.ink.opacity(0.88))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if !tab.profile.isEmpty {
                VaporMonoChip(text: tab.profile)
            }

            Button {
                Task { await store.closeBrowserTab(tabId: tab.tabId) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(VaporTheme.inkSubtle)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help("Close tab")
            .disabled(store.isBusy)
            .accessibilityIdentifier("vapor.browser.closeTab.\(tab.tabId)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(VaporTheme.well)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(VaporTheme.ruleSubtle, lineWidth: 0.5)
        )
    }

    // MARK: - Disconnected & Empty Pool States

    private var disconnectedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(VaporTheme.err)
                    .frame(width: 7, height: 7)
                Text("VAPORD OFFLINE")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .kerning(0.6)
                    .foregroundStyle(VaporTheme.ink)
            }

            if store.endpoint.isLocalLoopback {
                if store.localDaemonPath != nil {
                    Text("Local vapord is installed but not responding at \(store.endpoint.rawString).")
                        .font(.system(size: 12))
                        .foregroundStyle(VaporTheme.inkMuted)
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
                        .font(.system(size: 12))
                        .foregroundStyle(VaporTheme.inkMuted)
                    Text(Self.installCommand)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(VaporTheme.inkMuted)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(VaporTheme.well)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
                        )
                    HStack(spacing: 8) {
                        Button(copiedInstall ? "Copied" : "Copy Install Command") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Self.installCommand, forType: .string)
                            copiedInstall = true
                        }
                        .buttonStyle(VaporActionButtonStyle(variant: .inverted))

                        Button("Recheck") {
                            store.reconnect()
                        }
                        .buttonStyle(VaporActionButtonStyle(variant: .secondary))
                    }
                }
            } else {
                Text("Remote daemon: \(store.endpoint.rawString)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(VaporTheme.inkMuted)
                Button("Reconnect") {
                    store.reconnect()
                }
                .buttonStyle(VaporActionButtonStyle(variant: .inverted))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(VaporTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
        )
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var emptyPoolCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("NO ACCOUNTS IN POOL")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .kerning(0.6)
                .foregroundStyle(VaporTheme.inkSubtle)
            Text("Import existing local CLI logins or sign in to a new isolated profile.")
                .font(.system(size: 12))
                .foregroundStyle(VaporTheme.inkMuted)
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
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(VaporTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
        )
    }

    private func banner(icon: String, tint: Color, text: String, onDismiss: (() -> Void)? = nil) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .font(.system(size: 11))
                    .padding(.top, 1)
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(VaporTheme.ink.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(VaporTheme.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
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
        switch store.state.connection {
        case .connected:
            let readyCount = store.state.accounts.filter { $0.readiness.isReady }.count
            if store.state.accounts.isEmpty {
                return "vapord online"
            }
            return "\(readyCount) ready · vapord online"
        case .connecting:
            return "connecting…"
        case .reconnecting(let attempt, _):
            return "reconnecting (#\(attempt))…"
        case .disconnected:
            return "vapord offline"
        }
    }

    private func providerShortName(_ provider: ProviderKind) -> String {
        switch provider {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Agy"
        case .unknown(let raw): return raw.capitalized
        }
    }
}
