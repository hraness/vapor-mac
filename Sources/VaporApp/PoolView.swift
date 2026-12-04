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
            topCommandArea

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

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            bottomBar
        }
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

    // MARK: - Top Command / Dispatch Area (Zero Wasted Header Chrome)

    private var topCommandArea: some View {
        let projectActive = store.state.projects.first(where: { $0.name == store.selectedProject })?.activeRexSession ?? false
        let providerColor = VaporTheme.providerColor(store.selectedProvider)

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                // Recessed `#2a2b30` dispatch pill (`38pt`-min, `8pt` radius)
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
                .frame(minHeight: 38, alignment: .leading)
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

                // Slim `28pt` control row underneath
                HStack(spacing: 6) {
                    if isConnected {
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
                                    .frame(width: 6, height: 6)
                                Text(store.selectedProject ?? "Auto")
                                    .font(VaporFont.regular(12))
                                    .foregroundStyle(VaporTheme.ink.opacity(0.90))
                                    .lineLimit(1)
                                Text("▾")
                                    .font(VaporFont.regular(11.5))
                                    .foregroundStyle(VaporTheme.inkMuted)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(VaporTheme.fieldBg)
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
                                    .frame(width: 6, height: 6)
                                Text(store.selectedProvider.displayName)
                                    .font(VaporFont.regular(12))
                                    .foregroundStyle(VaporTheme.ink.opacity(0.90))
                                    .lineLimit(1)
                                Text("▾")
                                    .font(VaporFont.regular(11.5))
                                    .foregroundStyle(VaporTheme.inkMuted)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(VaporTheme.fieldBg)
                            )
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .fixedSize()
                        .accessibilityIdentifier("vapor.dispatch.provider")
                    } else {
                        Text(connectionSubtitle)
                            .font(VaporFont.regular(12))
                            .foregroundStyle(VaporTheme.inkMuted)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                        .help(connectionSubtitle)
                        .padding(.trailing, 4)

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
                .frame(height: 28)
            }
            .padding(12)

            VaporHairline()
        }
    }

    // MARK: - Rex-Style Bottom Bar (`38pt` tall, `0.5pt` top hairline)

    private var bottomBar: some View {
        let activeCount = store.state.tasks.filter { $0.state.isActive }.count

        return VStack(spacing: 0) {
            VaporHairline()

            HStack(spacing: 4) {
                bottomTabButton(
                    tab: .tasks,
                    title: "Tasks",
                    count: activeCount,
                    accessibilityId: "vapor.tab.tasks"
                )
                bottomTabButton(
                    tab: .pool,
                    title: "Pool",
                    count: nil,
                    accessibilityId: "vapor.tab.pool"
                )
                bottomTabButton(
                    tab: .activity,
                    title: "Activity",
                    count: nil,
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
            .padding(.horizontal, 12)
            .frame(height: VaporTheme.bottomBarHeight)
            .background(VaporTheme.panelBg)
        }
    }

    private func bottomTabButton(
        tab: MainTab,
        title: String,
        count: Int?,
        accessibilityId: String
    ) -> some View {
        let isSelected = store.selectedTab == tab

        return Button {
            store.selectedTab = tab
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(isSelected ? VaporFont.bold(12) : VaporFont.regular(12))
                    .foregroundStyle(isSelected ? VaporTheme.ink : VaporTheme.inkMuted)

                if let count, count > 0 {
                    Text("\(count)")
                        .font(VaporFont.regular(11.5))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? VaporTheme.ink : VaporTheme.inkMuted)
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
            case .tasks:
                TasksView(store: store)
            case .pool:
                poolContent
            case .activity:
                ActivityView(store: store)
            }
        }
    }

    // MARK: - Pool Tab (Flat Accounts + Flat Vapor Browser)

    private var poolContent: some View {
        let accounts = store.state.accounts
        let lastAccountId = accounts.last?.id

        return ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                VaporSectionHeader("Accounts")

                if accounts.isEmpty {
                    emptyPoolView
                } else {
                    VStack(spacing: 0) {
                        ForEach(accounts) { account in
                            accountRow(account)
                            if account.id != lastAccountId {
                                VaporHairline(subtle: true)
                                    .padding(.leading, 48)
                                    .padding(.trailing, 10)
                            }
                        }
                    }
                }

                VaporHairline()
                    .padding(.horizontal, 10)
                    .padding(.top, 8)

                browserSection
            }
            .padding(.horizontal, 8)
            .padding(.top, 2)
            .padding(.bottom, 12)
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

                    HStack(spacing: 8) {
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
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(VaporTheme.inkMuted)
                        .frame(width: 24, height: 24)
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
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
        .padding(.horizontal, 10)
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
                .frame(width: 38, alignment: .trailing)

            if let resetsAt = window.resetsAtSecs {
                Text(DurationFormatter.formatResetCountdown(resetsAtSecs: resetsAt, nowSecs: store.nowSecs))
                    .font(VaporFont.regular(12))
                    .monospacedDigit()
                    .foregroundStyle(VaporTheme.inkMuted)
                    .frame(width: 54, alignment: .trailing)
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
        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(readiness.displayLabel)
                .font(VaporFont.regular(12))
                .foregroundStyle(color == VaporTheme.inkMuted ? VaporTheme.inkMuted : color)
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
                .padding(.horizontal, 10)
                .padding(.vertical, 6)

            case .stopped:
                VaporSectionHeader("Vapor Browser", dotColor: VaporTheme.warn) {
                    Text("Stopped")
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.warn)
                }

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
                .padding(.horizontal, 10)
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

                if tabs.isEmpty {
                    Text("No open browser tabs.")
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.inkMuted)
                        .padding(.horizontal, 10)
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
                                .padding(.horizontal, 10)
                                .padding(.top, 2)
                        }
                    }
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
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.inkMuted)
                    Button("Reconnect") {
                        store.reconnect()
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .inverted))
                }
            }
            .padding(.horizontal, 10)
        }
        .padding(.horizontal, 8)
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
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func banner(icon: String, tint: Color, text: String, onDismiss: (() -> Void)? = nil) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .font(.system(size: 12))
                    .padding(.top, 2)
                Text(text)
                    .font(VaporFont.regular(12))
                    .foregroundStyle(VaporTheme.ink)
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
            .padding(.horizontal, 12)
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
        .padding(.horizontal, 10)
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
