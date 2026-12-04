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
            Divider()

            if LocalDaemonDiscovery.isTranslocatedOrDMG(bundlePath: Bundle.main.bundlePath) {
                banner(
                    icon: "exclamationmark.triangle.fill",
                    tint: .orange,
                    text: "Move Vapor.app to /Applications to enable updates and Launch at Login."
                )
            }

            if let error = store.errorMessage {
                banner(icon: "xmark.circle.fill", tint: .red, text: error) {
                    store.errorMessage = nil
                }
            }

            if let count = store.lastImportedCount {
                banner(
                    icon: "checkmark.circle.fill",
                    tint: .green,
                    text: count == 0 ? "No new local accounts found." : "Imported \(count) local account\(count == 1 ? "" : "s")."
                ) {
                    store.lastImportedCount = nil
                }
            }

            if isConnected {
                quickDispatchBar
                Divider()
                tabPicker
            }

            content
        }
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

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text("Vapor")
                    .font(.headline)
                Text(connectionSubtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task { await store.probeNow() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Probe account usage now")
            .disabled(!isConnected || store.isBusy)
            .accessibilityIdentifier("vapor.header.probe")

            Button {
                store.page = .addAccount
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .help("Add account")
            .disabled(!isConnected)
            .accessibilityIdentifier("vapor.header.addAccount")

            Button {
                store.page = .settings
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")
            .accessibilityIdentifier("vapor.header.settings")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var quickDispatchBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(
                "Dispatch a task to Rex… (⌘↵)",
                text: $store.dispatchPrompt,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.subheadline)
            .lineLimit(1...3)
            .focused($isPromptFocused)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 7))
            .onKeyPress(keys: [.return]) { press in
                if press.modifiers.contains(.command) {
                    submitDispatch()
                    return .handled
                }
                return .ignored
            }
            .accessibilityIdentifier("vapor.dispatch.input")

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
                    HStack(spacing: 3) {
                        Image(systemName: "folder")
                            .font(.caption2)
                        Text(store.selectedProject ?? "Auto")
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.secondary.opacity(0.14), in: Capsule())
                }
                .menuStyle(.borderlessButton)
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
                    HStack(spacing: 3) {
                        Text(store.selectedProvider.displayName)
                            .font(.caption2.weight(.medium))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.secondary.opacity(0.14), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityIdentifier("vapor.dispatch.provider")

                Spacer()

                Button {
                    submitDispatch()
                } label: {
                    Label("Send", systemImage: "arrow.up.circle.fill")
                        .labelStyle(.iconOnly)
                        .font(.title3)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(canDispatch ? Color.accentColor : Color.secondary.opacity(0.4))
                .disabled(!canDispatch)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Dispatch task (⌘↵)")
                .accessibilityIdentifier("vapor.dispatch.send")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var tabPicker: some View {
        let activeCount = store.state.tasks.filter { $0.state.isActive }.count
        let tasksTitle = activeCount > 0 ? "Tasks (\(activeCount))" : "Tasks"

        return Picker("", selection: $store.selectedTab) {
            Text(tasksTitle)
                .tag(MainTab.tasks)
                .accessibilityIdentifier("vapor.tab.tasks")
            Text("Pool")
                .tag(MainTab.pool)
                .accessibilityIdentifier("vapor.tab.pool")
            Text("Activity")
                .tag(MainTab.activity)
                .accessibilityIdentifier("vapor.tab.activity")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 4)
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

    @ViewBuilder
    private var poolContent: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if store.state.accounts.isEmpty {
                    emptyPoolCard
                } else {
                    ForEach(store.state.accounts) { account in
                        accountRow(account)
                    }
                }

                browserCompanionCard
            }
            .padding(12)
        }
    }

    private var browserCompanionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch store.browserStatus {
            case .notInstalled:
                HStack(spacing: 6) {
                    Image(systemName: "globe")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Vapor Browser")
                        .font(.caption.weight(.semibold))
                    Spacer()
                }
                Text("Shared headless WebKit browser for agents")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Button("Install Vapor Browser") {
                        store.installVaporBrowser()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityIdentifier("vapor.browser.install")

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(LocalBrowserDiscovery.installCommand, forType: .string)
                        copiedBrowserInstall = true
                    } label: {
                        Image(systemName: copiedBrowserInstall ? "checkmark" : "doc.on.doc")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Copy install command")

                    Spacer()

                    Button {
                        store.refreshBrowserStatus()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                    .help("Recheck Vapor Browser")
                }

            case .stopped:
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                    Text("Vapor Browser")
                        .font(.caption.weight(.semibold))
                    Text("Stopped")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                HStack(spacing: 6) {
                    Button("Start Daemon") {
                        Task { await store.startBrowserDaemon() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(store.isBusy)
                    .accessibilityIdentifier("vapor.browser.start")

                    Button("Refresh") {
                        store.refreshBrowserStatus()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

            case .running(let version, let tabs, let profiles):
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 7, height: 7)
                    Text("Vapor Browser v\(version)")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text("\(tabs.count) \(tabs.count == 1 ? "tab" : "tabs") · \(profiles.count) \(profiles.count == 1 ? "profile" : "profiles")")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if !tabs.isEmpty {
                    VStack(spacing: 4) {
                        ForEach(tabs.prefix(5)) { tab in
                            browserTabRow(tab)
                        }
                    }

                    HStack {
                        if tabs.count > 5 {
                            Text("+\(tabs.count - 5) more")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        if tabs.count > 1 {
                            Button("Close All") {
                                Task { await store.closeAllBrowserTabs() }
                            }
                            .buttonStyle(.borderless)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .disabled(store.isBusy)
                            .accessibilityIdentifier("vapor.browser.closeAll")
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("vapor.browser.card")
    }

    private func browserTabRow(_ tab: BrowserTab) -> some View {
        let label = tab.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? tab.displayHost
            : tab.title

        return HStack(spacing: 6) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if !tab.profile.isEmpty {
                Text(tab.profile)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
            }

            Button {
                Task { await store.closeBrowserTab(tabId: tab.tabId) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.borderless)
            .help("Close tab")
            .disabled(store.isBusy)
            .accessibilityIdentifier("vapor.browser.closeTab.\(tab.tabId)")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
    }

    private var disconnectedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("vapord is not connected", systemImage: "bolt.horizontal.circle")
                .font(.subheadline.weight(.semibold))

            if store.endpoint.isLocalLoopback {
                if store.localDaemonPath != nil {
                    Text("Local vapord is installed but not responding at \(store.endpoint.rawString).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Start Daemon") {
                            Task { await store.startLocalDaemon() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isBusy)

                        Button("Retry") {
                            store.reconnect()
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    Text("Install vapor & vapord locally to manage your account pool.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(Self.installCommand)
                        .font(.system(.caption2, design: .monospaced))
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                    HStack {
                        Button(copiedInstall ? "Copied" : "Copy Install Command") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Self.installCommand, forType: .string)
                            copiedInstall = true
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Recheck") {
                            store.reconnect()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                Text("Remote daemon: \(store.endpoint.rawString)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Reconnect") {
                    store.reconnect()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyPoolCard: some View {
        VStack(spacing: 10) {
            Text("No accounts in pool")
                .font(.subheadline.weight(.semibold))
            Text("Import existing local CLI logins or sign in to a new isolated profile.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack {
                Button("Import Local Accounts") {
                    Task { await store.importLocalAccounts() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isBusy)

                Button("Add Account") {
                    store.page = .addAccount
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
    }

    private func accountRow(_ account: AccountRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(providerShortName(account.provider))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))

                Text(account.label)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                Spacer()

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
                        .frame(width: 20, height: 20)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            if let usage = account.usage {
                if let fiveHour = usage.fiveHour {
                    quotaBar(title: "5h", window: fiveHour)
                }
                if let weekly = usage.weekly {
                    quotaBar(title: "7d", window: weekly)
                }
            }

            HStack(spacing: 8) {
                if account.activeSessions > 0 {
                    Label("\(account.activeSessions) active", systemImage: "terminal")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if account.usage?.earnedResetAvailable == true {
                    Button("Claim Reset") {
                        Task { await store.claimReset(accountId: account.id) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .disabled(store.isBusy)
                }
            }

            if let pending = pendingForceRemove, pending.id == account.id {
                HStack(spacing: 6) {
                    Text("\(pending.activeSessions) active lease\(pending.activeSessions == 1 ? "" : "s"). Force remove?")
                        .font(.caption2)
                        .foregroundStyle(.red)
                    Spacer()
                    Button("Cancel") {
                        pendingForceRemove = nil
                    }
                    .controlSize(.mini)
                    Button("Force Remove", role: .destructive) {
                        pendingForceRemove = nil
                        Task { _ = await store.removeAccount(id: account.id, force: true) }
                    }
                    .controlSize(.mini)
                }
                .padding(.top, 2)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    private func quotaBar(title: String, window: QuotaWindow) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .leading)
            ProgressView(value: window.clampedFractionUsed)
                .tint(window.clampedFractionUsed >= 0.9 ? .red : .accentColor)
            Text("\(Int(window.percentUsed.rounded()))%")
                .font(.caption2.monospacedDigit())
                .frame(width: 30, alignment: .trailing)
            if let resetsAt = window.resetsAtSecs {
                Text(DurationFormatter.formatResetCountdown(resetsAtSecs: resetsAt, nowSecs: store.nowSecs))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }

    private func readinessPill(_ readiness: AccountReadiness) -> some View {
        let color: Color = switch readiness {
        case .ready: .green
        case .limited: .orange
        case .held: .secondary
        case .signedOut: .red
        case .unknown: .secondary
        }
        return Text(readiness.displayLabel)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func banner(icon: String, tint: Color, text: String, onDismiss: (() -> Void)? = nil) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .font(.caption)
            Text(text)
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(tint.opacity(0.12))
    }

    private var isConnected: Bool {
        if case .connected = store.state.connection { return true }
        return false
    }

    private var statusDotColor: Color {
        switch store.state.connection {
        case .connected: return .green
        case .connecting, .reconnecting: return .orange
        case .disconnected: return .red
        }
    }

    private var connectionSubtitle: String {
        switch store.state.connection {
        case .connected: return "vapord connected"
        case .connecting: return "Connecting…"
        case .reconnecting(let attempt, _): return "Reconnecting (#\(attempt))…"
        case .disconnected: return "vapord offline"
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
