import AppKit
import Foundation
import Observation
import VaporMacCore

enum PopoverPage: Equatable {
    case pool
    case addAccount
    case settings
}

enum MainTab: String, CaseIterable, Equatable {
    case home
    case activity
}

enum VaporNoticeTone: String, Equatable {
    case error
    case warning
    case info
    case success
}

struct VaporNoticeAction: Identifiable {
    let id: String
    let label: String
    let perform: @MainActor () -> Void

    init(id: String? = nil, label: String, perform: @escaping @MainActor () -> Void) {
        self.id = id ?? label
        self.label = label
        self.perform = perform
    }
}

struct VaporNotice {
    let tone: VaporNoticeTone
    let message: String
    var primaryAction: VaporNoticeAction? = nil
    var secondaryAction: VaporNoticeAction? = nil
}

@MainActor
@Observable
final class PoolStore {
    private static let daemonURLKey = "vapor.daemonURL"
    private static let notificationsKey = "vapor.notificationsEnabled"

    var state = PoolState()
    var page: PopoverPage = .pool
    var selectedTab: MainTab = .home
    var dispatchPrompt = ""
    /// Files, images and long pasted text attached to the prompt being written.
    var composerAttachments: [ComposerAttachment] = []
    /// Bumped to ask the prompt field to take keyboard focus.
    var promptFocusRequest = 0
    /// A system file chooser is open: the panel must stay up while the person uses it.
    var isChoosingFiles = false
    var selectedProject: String?
    var selectedProvider: ProviderKind = .claude
    var shouldFocusPrompt = false
    var isInlineAddExpanded = false
    var nowSecs: UInt64 = UInt64(Date().timeIntervalSince1970)
    var isBusy = false
    var isSyncingUsage = false
    var errorMessage: String? {
        didSet {
            if let errorMessage, !errorMessage.isEmpty {
                if notice?.message != errorMessage {
                    notice = VaporNotice(tone: .error, message: errorMessage)
                }
            } else if notice?.tone == .error {
                notice = nil
            }
        }
    }
    var notice: VaporNotice?
    var lastImportedCount: Int?
    var localDaemonPath: String?
    var localBrowserPath: String?
    var localClaudeResetPath: String?
    var daemonVersion: String?
    var browserStatus: BrowserStatus = .notInstalled
    var activityFilter: ActivityCategory = .all

    var isPopoverOpen = false {
        didSet {
            NotificationManager.shared.isPopoverOpen = isPopoverOpen
            if isPopoverOpen {
                nowSecs = UInt64(Date().timeIntervalSince1970)
                startTickTimer()
                if case .connected = state.connection {
                    refreshTasksAndProjects()
                    maybeAutoSyncUsage(maxAgeSecs: 45)
                }
                refreshBrowserStatus()
            } else {
                stopTickTimer()
            }
        }
    }

    var daemonURLString: String {
        didSet {
            if !hasDaemonURLEnvOverride {
                UserDefaults.standard.set(daemonURLString, forKey: Self.daemonURLKey)
            }
        }
    }

    var notificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: Self.notificationsKey)
        }
    }

    let recorder: FlightRecorder
    let browserBaseURL: URL
    private let hasDaemonURLEnvOverride: Bool
    private let stateFileURL: URL

    var onBadgeChange: (@MainActor (PoolBadgeState) -> Void)?

    private let session: URLSession
    private var wsLoopTask: Task<Void, Never>?
    private var activeSocket: URLSessionWebSocketTask?
    private var tickTask: Task<Void, Never>?
    private var refreshTasksTask: Task<Void, Never>?
    private var refreshBrowserTask: Task<Void, Never>?
    private var syncUsageTask: Task<Void, Never>?
    private var lastUsageSyncAttemptSecs: UInt64 = 0
    private var browserRefreshGeneration: UInt64 = 0
    private var taskMutationGeneration: UInt64 = 0
    private var lastReportedBadge: PoolBadgeState = .offline
    private var inFlightCount = 0

    var endpoint: DaemonEndpoint {
        DaemonEndpoint.parse(daemonURLString) ?? DaemonEndpoint.defaultLocal
    }

    init() {
        let env = ProcessInfo.processInfo.environment
        let defaults = UserDefaults.standard
        let homeDir = NSHomeDirectory()

        if let envDaemonURL = env["VAPOR_DAEMON_URL"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envDaemonURL.isEmpty {
            self.daemonURLString = envDaemonURL
            self.hasDaemonURLEnvOverride = true
        } else {
            self.daemonURLString = defaults.string(forKey: Self.daemonURLKey)
                ?? DaemonEndpoint.defaultLocal.rawString
            self.hasDaemonURLEnvOverride = false
        }

        if let envBrowserURL = env["VAPOR_BROWSER_URL"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envBrowserURL.isEmpty,
           let parsedBrowserURL = URL(string: envBrowserURL) {
            self.browserBaseURL = parsedBrowserURL
        } else {
            self.browserBaseURL = LocalBrowserDiscovery.defaultBaseURL
        }

        let logURL: URL
        if let envLogPath = env["VAPOR_MAC_LOG_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envLogPath.isEmpty {
            logURL = URL(fileURLWithPath: envLogPath)
        } else {
            logURL = FlightRecorder.defaultLogFileURL(homeDirectory: homeDir)
        }
        self.recorder = FlightRecorder(logFileURL: logURL)

        if let envStatePath = env["VAPOR_MAC_STATE_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envStatePath.isEmpty {
            self.stateFileURL = URL(fileURLWithPath: envStatePath)
        } else {
            self.stateFileURL = FlightRecorder.defaultStateFileURL(homeDirectory: homeDir)
        }

        self.notificationsEnabled = defaults.bool(forKey: Self.notificationsKey)
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: config)
        self.localDaemonPath = LocalDaemonDiscovery.findExecutable(homeDirectory: homeDir)
        self.localBrowserPath = LocalBrowserDiscovery.findExecutable(
            homeDir: homeDir,
            bundlePath: Bundle.main.bundlePath
        )
        self.localClaudeResetPath = LocalPluginDiscovery.findClaudeResetExecutable(
            homeDir: homeDir,
            bundlePath: Bundle.main.bundlePath
        )

        self.recorder.record(
            level: .info,
            event: "app_initialized",
            detail: "daemon=\(self.daemonURLString) browser=\(self.browserBaseURL.absoluteString)"
        )
    }

    func setPopoverOpen(_ open: Bool) {
        isPopoverOpen = open
    }

    func makeDiagnosticsSnapshot() -> DiagnosticsSnapshot {
        let connectionSummary: String
        switch state.connection {
        case .disconnected:
            connectionSummary = "disconnected"
        case .connecting:
            connectionSummary = "connecting"
        case .connected(let hasInitialSnapshot):
            connectionSummary = hasInitialSnapshot ? "connected" : "connected_awaiting_snapshot"
        case .reconnecting(let attempt, _):
            connectionSummary = "reconnecting(attempt: \(attempt))"
        }

        let browserSummary: String
        switch browserStatus {
        case .notInstalled:
            browserSummary = "not_installed"
        case .stopped(let path):
            browserSummary = "stopped (\(path))"
        case .running(let version, let tabs, let profiles):
            browserSummary = "running v\(version) (\(tabs.count) tabs, \(profiles.count) profiles)"
        }

        let homeDir = NSHomeDirectory()
        let bundlePath = Bundle.main.bundlePath
        let claudeResetHealth = LocalPluginDiscovery.inspectManifest(
            atPath: LocalPluginDiscovery.claudeResetManifestPath(homeDir: homeDir)
        )
        let browserManifestHealth = LocalPluginDiscovery.inspectManifest(
            atPath: LocalPluginDiscovery.browserManifestPath(homeDir: homeDir)
        )
        let noticeActions = [notice?.primaryAction?.label, notice?.secondaryAction?.label].compactMap { $0 }

        return DiagnosticsSnapshot(
            capturedAtSecs: UInt64(Date().timeIntervalSince1970),
            daemonURL: daemonURLString,
            browserURL: browserBaseURL.absoluteString,
            connectionState: connectionSummary,
            accountCount: state.accounts.count,
            readyAccountCount: state.accounts.filter { $0.readiness.isReady }.count,
            activeTaskCount: state.tasks.filter { $0.state.isActive }.count,
            totalTaskCount: state.tasks.count,
            browserSummary: browserSummary,
            errorMessage: errorMessage ?? notice?.message,
            daemonVersion: daemonVersion,
            bundlePath: bundlePath,
            isTranslocatedOrDMG: LocalDaemonDiscovery.isTranslocatedOrDMG(bundlePath: bundlePath),
            currentPage: String(describing: page),
            selectedTab: selectedTab.rawValue,
            isPopoverOpen: isPopoverOpen,
            isBusy: isBusy,
            localDaemonPath: localDaemonPath,
            localBrowserPath: localBrowserPath,
            localClaudeResetPath: localClaudeResetPath,
            claudeResetManifestStatus: claudeResetHealth.summaryLabel,
            browserManifestStatus: browserManifestHealth.summaryLabel,
            activeNoticeTone: notice?.tone.rawValue,
            activeNoticeActions: noticeActions.isEmpty ? nil : noticeActions,
            recentEvents: recorder.recent(limit: FlightRecorder.defaultMaxEvents)
        )
    }

    @discardableResult
    func writeDiagnosticsSnapshot(to targetURL: URL? = nil) -> URL? {
        let destination = targetURL ?? stateFileURL
        let snapshot = makeDiagnosticsSnapshot()
        do {
            let data = try snapshot.prettyJSONData()
            let fm = FileManager.default
            let dir = destination.deletingLastPathComponent()
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            try data.write(to: destination, options: .atomic)
            recorder.record(level: .info, event: "diagnostics_snapshot_written", detail: destination.path)
            return destination
        } catch {
            recorder.record(level: .error, event: "diagnostics_snapshot_failed", detail: error.localizedDescription)
            return nil
        }
    }

    func start() {
        guard wsLoopTask == nil else { return }
        if endpoint.isLocalLoopback {
            ensureBuiltInPluginsConfigured(restartDaemonIfInstalled: true)
        }
        wsLoopTask = Task { [weak self] in
            await self?.runWebSocketLoop()
        }
    }

    func showNotice(_ newNotice: VaporNotice) {
        notice = newNotice
        if newNotice.tone == .error {
            errorMessage = newNotice.message
        } else {
            errorMessage = nil
        }
    }

    func dismissNotice() {
        notice = nil
        errorMessage = nil
    }

    func reconnect(preservingNotice: Bool = false) {
        if !preservingNotice {
            dismissNotice()
        }
        refreshLocalDaemonPath()
        wsLoopTask?.cancel()
        activeSocket?.cancel(with: .goingAway, reason: nil)
        wsLoopTask = nil
        activeSocket = nil
        refreshTasksTask?.cancel()
        refreshTasksTask = nil
        taskMutationGeneration &+= 1
        state.tasks = []
        state.projects = []
        PoolReducer.markDisconnected(state: &state)
        notifyBadgeIfNeeded()
        start()
    }

    func refreshLocalDaemonPath() {
        localDaemonPath = LocalDaemonDiscovery.findExecutable(homeDirectory: NSHomeDirectory())
    }

    // MARK: - WebSocket Loop

    private func runWebSocketLoop() async {
        var attempt = 0
        let decoder = JSONDecoder()

        while !Task.isCancelled {
            guard let wsURL = endpoint.wsEventsURL else {
                PoolReducer.markDisconnected(state: &state)
                notifyBadgeIfNeeded()
                errorMessage = "Unsupported daemon endpoint. Use http:// or https://."
                return
            }

            if attempt == 0 {
                PoolReducer.markConnecting(state: &state)
                notifyBadgeIfNeeded()
            }

            let socket = session.webSocketTask(with: wsURL)
            activeSocket = socket
            let connectStart = Date()
            var loggedConnect = false
            socket.resume()

            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    attempt = 0
                    errorMessage = nil
                    if !loggedConnect {
                        loggedConnect = true
                        let elapsedMs = Int(Date().timeIntervalSince(connectStart) * 1000)
                        recorder.record(level: .info, event: "ws_connected", detail: wsURL.absoluteString, ms: elapsedMs)
                    }
                    let data: Data
                    switch message {
                    case .string(let text):
                        data = Data(text.utf8)
                    case .data(let raw):
                        data = raw
                    @unknown default:
                        continue
                    }

                    do {
                        let event = try decoder.decode(PoolEvent.self, from: data)
                        var shouldFetchTasksAndProjects = false
                        if case .snapshot = event {
                            // PoolReducer.reduce transitions to .connected(hasInitialSnapshot: true)
                            shouldFetchTasksAndProjects = true
                        } else if case .connected = state.connection {
                            // Already connected; preserve hasInitialSnapshot
                        } else {
                            PoolReducer.markConnected(state: &state)
                            shouldFetchTasksAndProjects = true
                        }
                        if case .taskUpdated = event {
                            taskMutationGeneration &+= 1
                        } else if case .taskRemoved = event {
                            taskMutationGeneration &+= 1
                        }
                        let now = UInt64(Date().timeIntervalSince1970)
                        let intents = PoolReducer.reduce(state: &state, event: event, nowSecs: now)
                        notifyBadgeIfNeeded()
                        if shouldFetchTasksAndProjects {
                            refreshTasksAndProjects()
                            if isPopoverOpen {
                                maybeAutoSyncUsage(maxAgeSecs: 45)
                            }
                        }
                        if notificationsEnabled {
                            for intent in intents {
                                NotificationManager.shared.post(intent)
                            }
                        }
                    } catch {
                        recorder.record(level: .warn, event: "ws_decode_error", detail: error.localizedDescription)
                        if case .connected = state.connection {
                            // Already connected
                        } else {
                            PoolReducer.markConnected(state: &state)
                            notifyBadgeIfNeeded()
                            refreshTasksAndProjects()
                        }
                    }
                }
            } catch {
                socket.cancel(with: .abnormalClosure, reason: nil)
                if Task.isCancelled { return }
                if activeSocket === socket {
                    activeSocket = nil
                }
                attempt += 1
                recorder.record(
                    level: .warn,
                    event: "ws_disconnected",
                    detail: "attempt=\(attempt) error=\(error.localizedDescription)"
                )
                let delay = PoolReducer.markReconnecting(state: &state, attempt: attempt)
                notifyBadgeIfNeeded()
                refreshLocalDaemonPath()
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    // MARK: - Task Dispatch & Rex Focus

    func refreshTasksAndProjects() {
        refreshTasksTask?.cancel()
        let startGeneration = taskMutationGeneration
        refreshTasksTask = Task { [weak self] in
            guard let self else { return }
            async let tasksResult: Data? = try? self.sendRequest(method: "GET", path: "/v1/tasks")
            async let projectsResult: Data? = try? self.sendRequest(method: "GET", path: "/v1/projects")
            async let healthResult: Data? = try? self.sendRequest(method: "GET", path: "/v1/health")
            let (taskData, projectData, healthData) = await (tasksResult, projectsResult, healthResult)
            guard !Task.isCancelled else { return }

            let decoder = JSONDecoder()
            if let taskData,
               self.taskMutationGeneration == startGeneration,
               let tasks = try? decoder.decode([TaskRecord].self, from: taskData) {
                PoolReducer.setTasks(state: &self.state, tasks: tasks)
                // The menu bar count comes from the task list, which only this request
                // carries in full: sessions already waiting when the app starts or
                // reconnects must show at once.
                self.notifyBadgeIfNeeded()
            }
            if let projectData,
               let projects = try? decoder.decode([ProjectInfo].self, from: projectData) {
                PoolReducer.setProjects(state: &self.state, projects: projects)
            }
            if let healthData,
               let health = try? decoder.decode(HealthResponse.self, from: healthData) {
                self.daemonVersion = health.version
            }
        }
    }

    func dispatchTask() async {
        // A second ⌘↩ while the first is still on its way must not dispatch twice.
        guard !isBusy,
              ComposerPrompt.canSubmit(text: dispatchPrompt, attachments: composerAttachments)
        else { return }
        let trimmed = ComposerPrompt.assemble(text: dispatchPrompt, attachments: composerAttachments)

        let start = Date()
        await performBusyAction(eventName: "dispatch_task") {
            let req = DispatchRequest(
                prompt: trimmed,
                project: self.selectedProject,
                cwd: nil,
                provider: self.selectedProvider
            )
            let body = try JSONEncoder().encode(req)
            let data = try await self.sendRequest(method: "POST", path: "/v1/dispatch", body: body)
            var taskId = "unknown"
            if let resp = try? JSONDecoder().decode(DispatchResponse.self, from: data) {
                taskId = resp.task.id
                self.taskMutationGeneration &+= 1
                let now = UInt64(Date().timeIntervalSince1970)
                _ = PoolReducer.reduce(state: &self.state, event: .taskUpdated(resp.task), nowSecs: now)
            }
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            self.recorder.record(
                level: .info,
                event: "dispatch_task",
                detail: "id=\(taskId) provider=\(self.selectedProvider.rawValue)",
                ms: elapsedMs
            )
            self.dispatchPrompt = ""
            self.composerAttachments = []
            self.selectedTab = .home
            self.refreshTasksAndProjects()
        }
    }

    func focusTask(_ task: TaskRecord) async {
        let start = Date()
        await performBusyAction(eventName: "focus_task") {
            let encoded = Self.encodePathSegment(task.id)
            let data = try await self.sendRequest(method: "POST", path: "/v1/tasks/\(encoded)/focus")
            let resp = try JSONDecoder().decode(FocusTaskResponse.self, from: data)
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            self.recorder.record(
                level: .info,
                event: "focus_task",
                detail: "id=\(task.id) session=\(resp.rexSession)",
                ms: elapsedMs
            )
            if resp.needsAppActivate {
                Self.activateRex(sessionLabel: resp.rexSession)
            }
        }
    }

    func dismissTask(id: String) async {
        await performBusyAction {
            let encoded = Self.encodePathSegment(id)
            let data = try await self.sendRequest(method: "DELETE", path: "/v1/tasks/\(encoded)")
            if let resp = try? JSONDecoder().decode(DismissTaskResponse.self, from: data), resp.dismissed {
                self.taskMutationGeneration &+= 1
                let now = UInt64(Date().timeIntervalSince1970)
                _ = PoolReducer.reduce(state: &self.state, event: .taskRemoved(taskId: id), nowSecs: now)
                self.notifyBadgeIfNeeded()
            }
        }
    }

    private static func activateRex(sessionLabel: String) {
        let scriptSource = RexFocusHelper.appleScriptCommand(sessionLabel: sessionLabel)
        Task.detached(priority: .userInitiated) {
            if let script = NSAppleScript(source: scriptSource) {
                var errorInfo: NSDictionary?
                script.executeAndReturnError(&errorInfo)
            }
            await MainActor.run {
                let rexURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.superlogical.rex")
                    ?? {
                        let fallback = URL(fileURLWithPath: "/Applications/Rex.app")
                        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
                    }()
                if let rexURL {
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = true
                    NSWorkspace.shared.openApplication(at: rexURL, configuration: config)
                } else if let running = NSWorkspace.shared.runningApplications.first(where: {
                    $0.bundleIdentifier == "com.superlogical.rex" || $0.localizedName == "Rex"
                }) {
                    running.activate(options: [.activateAllWindows])
                }
            }
        }
    }

    // MARK: - HTTP Actions

    func maybeAutoSyncUsage(maxAgeSecs: UInt64 = 45, minAttemptGapSecs: UInt64 = 30) {
        guard case .connected = state.connection, !isSyncingUsage else { return }
        let now = UInt64(Date().timeIntervalSince1970)
        if lastUsageSyncAttemptSecs > 0 && now > lastUsageSyncAttemptSecs && (now - lastUsageSyncAttemptSecs) < minAttemptGapSecs {
            return
        }
        guard UsageFreshnessFormatter.shouldAutoSync(
            accounts: state.accounts,
            lastSnapshotAtSecs: state.lastSnapshotAtSecs,
            nowSecs: now,
            maxAgeSecs: maxAgeSecs
        ) else {
            return
        }
        syncUsageTask?.cancel()
        syncUsageTask = Task { [weak self] in
            await self?.syncUsage(userInitiated: false)
        }
    }

    func probeNow() async {
        await syncUsage(userInitiated: true)
    }

    func syncUsage(userInitiated: Bool = false) async {
        guard !isSyncingUsage else { return }
        isSyncingUsage = true
        let startSecs = UInt64(Date().timeIntervalSince1970)
        lastUsageSyncAttemptSecs = startSecs
        let previousLatest = UsageFreshnessFormatter.latestSyncTimestamp(
            accounts: state.accounts,
            lastSnapshotAtSecs: state.lastSnapshotAtSecs
        )
        let start = Date()
        defer { isSyncingUsage = false }

        do {
            let data = try await sendRequest(
                method: "POST",
                path: "/v1/probe",
                timeoutInterval: 45
            )
            let now = UInt64(Date().timeIntervalSince1970)
            if let snapshot = try? JSONDecoder().decode(PoolSnapshot.self, from: data) {
                _ = PoolReducer.reduce(state: &state, event: .snapshot(snapshot), nowSecs: now)
                notifyBadgeIfNeeded()
            }
            nowSecs = now
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            recorder.record(
                level: .info,
                event: userInitiated ? "probe_now" : "auto_sync_usage",
                detail: "ok",
                ms: elapsedMs
            )
        } catch {
            if Task.isCancelled { return }
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            recorder.record(
                level: .warn,
                event: userInitiated ? "probe_now_failed" : "auto_sync_usage_failed",
                detail: error.localizedDescription,
                ms: elapsedMs
            )
            let currentLatest = UsageFreshnessFormatter.latestSyncTimestamp(
                accounts: state.accounts,
                lastSnapshotAtSecs: state.lastSnapshotAtSecs
            )
            let receivedPartialUpdates = (currentLatest ?? 0) > (previousLatest ?? 0)
            if userInitiated && !receivedPartialUpdates {
                showNotice(
                    VaporNotice(
                        tone: .warning,
                        message: "Usage sync is taking longer than usual — Vapor will update automatically in the background.",
                        primaryAction: VaporNoticeAction(label: "Retry") { [weak self] in
                            Task { await self?.syncUsage(userInitiated: true) }
                        }
                    )
                )
            }
        }
    }

    @discardableResult
    func ensureBuiltInPluginsConfigured(restartDaemonIfInstalled: Bool) -> Bool {
        let homeDir = NSHomeDirectory()
        let bundlePath = Bundle.main.bundlePath
        localBrowserPath = LocalBrowserDiscovery.findExecutable(homeDir: homeDir, bundlePath: bundlePath)
        localClaudeResetPath = LocalPluginDiscovery.findClaudeResetExecutable(homeDir: homeDir, bundlePath: bundlePath)

        // Never persist ephemeral DMG or AppTranslocation paths into ~/.config/vapor/plugins or ~/.local/bin.
        if LocalDaemonDiscovery.isTranslocatedOrDMG(bundlePath: bundlePath) {
            recorder.record(level: .warn, event: "plugin_auto_config_skipped", detail: "translocated_or_dmg")
            return false
        }

        let fm = FileManager.default
        let localBinDir = URL(fileURLWithPath: "\(homeDir)/.local/bin", isDirectory: true)
        var changedAny = false

        if let claudeResetExec = localClaudeResetPath {
            let manifestPath = LocalPluginDiscovery.claudeResetManifestPath(homeDir: homeDir)
            let health = LocalPluginDiscovery.inspectManifest(atPath: manifestPath)
            if health.needsRepair {
                do {
                    let manifestURL = URL(fileURLWithPath: manifestPath)
                    try fm.createDirectory(at: manifestURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let manifest = LocalPluginDiscovery.renderClaudeResetManifest(executablePath: claudeResetExec)
                    try manifest.write(to: manifestURL, atomically: true, encoding: .utf8)

                    try? fm.createDirectory(at: localBinDir, withIntermediateDirectories: true)
                    let symlinkPath = localBinDir.appendingPathComponent("vapor-plugin-claude-reset").path
                    try? fm.removeItem(atPath: symlinkPath)
                    try? fm.createSymbolicLink(atPath: symlinkPath, withDestinationPath: claudeResetExec)

                    recorder.record(
                        level: .info,
                        event: "plugin_auto_configured",
                        detail: "claude-reset (\(health.summaryLabel)) -> \(claudeResetExec)"
                    )
                    changedAny = true
                } catch {
                    recorder.record(level: .error, event: "plugin_auto_config_failed", detail: "claude-reset: \(error.localizedDescription)")
                }
            }
        }

        if let browserExec = localBrowserPath {
            let manifestPath = LocalPluginDiscovery.browserManifestPath(homeDir: homeDir)
            let health = LocalPluginDiscovery.inspectManifest(atPath: manifestPath)
            if health.needsRepair {
                do {
                    let manifestURL = URL(fileURLWithPath: manifestPath)
                    try fm.createDirectory(at: manifestURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let manifest = LocalPluginDiscovery.renderBrowserManifest(executablePath: browserExec)
                    try manifest.write(to: manifestURL, atomically: true, encoding: .utf8)

                    try? fm.createDirectory(at: localBinDir, withIntermediateDirectories: true)
                    let symlinkPath = localBinDir.appendingPathComponent("vapor-browser").path
                    if !fm.fileExists(atPath: symlinkPath) {
                        try? fm.createSymbolicLink(atPath: symlinkPath, withDestinationPath: browserExec)
                    }

                    recorder.record(
                        level: .info,
                        event: "plugin_auto_configured",
                        detail: "browser (\(health.summaryLabel)) -> \(browserExec)"
                    )
                    changedAny = true
                } catch {
                    recorder.record(level: .error, event: "plugin_auto_config_failed", detail: "browser: \(error.localizedDescription)")
                }
            }
        }

        if changedAny && restartDaemonIfInstalled {
            Task.detached {
                _ = Self.restartLocalVaporDaemon()
            }
        }
        return changedAny
    }

    func launchClaudeResetLogin(accountId: String) {
        let homeDir = NSHomeDirectory()
        let executablePath = localClaudeResetPath
            ?? LocalPluginDiscovery.findClaudeResetExecutable(homeDir: homeDir, bundlePath: Bundle.main.bundlePath)
        guard let executablePath else {
            errorMessage = "Built-in Claude Reset helper not found."
            return
        }
        localClaudeResetPath = executablePath

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["login", accountId]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            recorder.record(level: .info, event: "claude_reset_login_launched", detail: accountId)
        } catch {
            errorMessage = "Could not open Claude Reset sign-in window: \(error.localizedDescription)"
            recorder.record(level: .error, event: "claude_reset_login_failed", detail: error.localizedDescription)
        }
    }

    private nonisolated static func restartLocalVaporDaemon() -> (status: Int32, stderr: String) {
        let uid = getuid()
        return runProcess(
            executable: "/bin/launchctl",
            arguments: ["kickstart", "-k", "gui/\(uid)/town.vapor.vapord"]
        )
    }

    func claimReset(accountId: String) async {
        let start = Date()
        await performBusyAction(eventName: "claim_reset") { [self] in
            let encoded = Self.encodePathSegment(accountId)
            var data = try await self.sendRequest(method: "POST", path: "/v1/accounts/\(encoded)/claim-reset")
            var resp = try? JSONDecoder().decode(ClaimResetResponse.self, from: data)

            // Self-heal: if vapord hasn't loaded our bundled claude-reset plugin or manifest is stale, repair + kickstart + retry once.
            if let initial = resp,
               self.endpoint.isLocalLoopback,
               (LocalPluginDiscovery.isMissingClaimResetHandler(status: initial.status, reason: initial.reason)
                || (initial.status == "unavailable" && LocalPluginDiscovery.inspectManifest(atPath: LocalPluginDiscovery.claudeResetManifestPath(homeDir: NSHomeDirectory())).needsRepair)) {
                _ = self.ensureBuiltInPluginsConfigured(restartDaemonIfInstalled: false)
                let restart = await Task.detached { Self.restartLocalVaporDaemon() }.value
                self.recorder.record(
                    level: restart.status == 0 ? .info : .warn,
                    event: "claim_reset_self_heal_restart",
                    detail: "status=\(restart.status) \(restart.stderr)"
                )
                if restart.status == 0 {
                    try? await Task.sleep(for: .milliseconds(1200))
                    if let retryData = try? await self.sendRequest(method: "POST", path: "/v1/accounts/\(encoded)/claim-reset") {
                        data = retryData
                        resp = try? JSONDecoder().decode(ClaimResetResponse.self, from: retryData)
                    }
                }
            }

            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            if let resp {
                self.recorder.record(
                    level: .info,
                    event: "claim_reset",
                    detail: "account=\(accountId) status=\(resp.status)",
                    ms: elapsedMs
                )
                if ["restored", "submitted"].contains(resp.status) {
                    self.showNotice(
                        VaporNotice(
                            tone: .success,
                            message: "Reset claimed for \(accountId)."
                        )
                    )
                } else if LocalPluginDiscovery.needsClaudeResetSignIn(status: resp.status, reason: resp.reason),
                          self.localClaudeResetPath != nil {
                    self.launchClaudeResetLogin(accountId: accountId)
                    self.showNotice(
                        VaporNotice(
                            tone: .warning,
                            message: "Sign in to Claude in the Vapor Reset window, then retry.",
                            primaryAction: VaporNoticeAction(label: "Open Sign-In") { [weak self] in
                                self?.launchClaudeResetLogin(accountId: accountId)
                            },
                            secondaryAction: VaporNoticeAction(label: "Retry") { [weak self] in
                                Task { await self?.claimReset(accountId: accountId) }
                            }
                        )
                    )
                } else if LocalPluginDiscovery.isMissingClaimResetHandler(status: resp.status, reason: resp.reason) {
                    self.showNotice(
                        VaporNotice(
                            tone: .warning,
                            message: "Restart vapord so it loads the built-in Claude Reset plugin.",
                            primaryAction: VaporNoticeAction(label: "Start Daemon") { [weak self] in
                                Task { await self?.startLocalDaemon() }
                            },
                            secondaryAction: VaporNoticeAction(label: "Retry") { [weak self] in
                                Task { await self?.claimReset(accountId: accountId) }
                            }
                        )
                    )
                } else {
                    let message = (resp.reason?.isEmpty == false)
                        ? resp.reason!
                        : "Reset could not be claimed (\(resp.status))."
                    let claimURL: URL? = resp.claimUrl.flatMap { raw in
                        guard let url = URL(string: raw),
                              let scheme = url.scheme?.lowercased(),
                              ["http", "https"].contains(scheme) else { return nil }
                        return url
                    }
                    self.showNotice(
                        VaporNotice(
                            tone: resp.status == "not_offered" ? .info : .error,
                            message: message,
                            primaryAction: claimURL.map { url in
                                VaporNoticeAction(label: "Open Claude Usage") {
                                    NSWorkspace.shared.open(url)
                                }
                            },
                            secondaryAction: VaporNoticeAction(label: "Retry") { [weak self] in
                                Task { await self?.claimReset(accountId: accountId) }
                            }
                        )
                    )
                }
            } else {
                self.recorder.record(level: .info, event: "claim_reset", detail: "account=\(accountId)", ms: elapsedMs)
            }
        }
    }

    func importLocalAccounts() async {
        let start = Date()
        await performBusyAction(eventName: "import_local_accounts") {
            let data = try await self.sendRequest(method: "POST", path: "/v1/accounts/import")
            let resp = try JSONDecoder().decode(ImportAccountsResponse.self, from: data)
            self.lastImportedCount = resp.imported.count
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            self.recorder.record(
                level: .info,
                event: "import_local_accounts",
                detail: "imported=\(resp.imported.count) skipped=\(resp.skipped.count)",
                ms: elapsedMs
            )
        }
    }

    func holdAccount(id: String, reason: String? = "Held from Vapor menu bar") async {
        await performBusyAction {
            let encoded = Self.encodePathSegment(id)
            let body = try JSONEncoder().encode(HoldAccountRequest(reason: reason))
            _ = try await self.sendRequest(method: "POST", path: "/v1/accounts/\(encoded)/hold", body: body)
        }
    }

    func unholdAccount(id: String) async {
        await performBusyAction {
            let encoded = Self.encodePathSegment(id)
            _ = try await self.sendRequest(method: "POST", path: "/v1/accounts/\(encoded)/unhold")
        }
    }

    /// Returns active session count when `vapord` replies with `409 Conflict`, or `nil` on success.
    func removeAccount(id: String, force: Bool = false) async -> UInt32? {
        beginBusy()
        defer { endBusy() }

        do {
            let encoded = Self.encodePathSegment(id)
            let query = force ? "?force=true" : ""
            guard let url = endpointURL(path: "/v1/accounts/\(encoded)\(query)") else {
                errorMessage = "Invalid daemon URL."
                return nil
            }
            var request = URLRequest(url: url)
            request.httpMethod = "DELETE"
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            if http.statusCode == 409,
               let conflict = try? JSONDecoder().decode(DeleteAccountConflict.self, from: data) {
                return conflict.activeSessions
            }
            guard (200...299).contains(http.statusCode) else {
                errorMessage = String(data: data, encoding: .utf8) ?? "Delete failed (\(http.statusCode))."
                return nil
            }
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func addAccount(record: AccountRecord) async -> Bool {
        beginBusy()
        defer { endBusy() }

        do {
            let body = try JSONEncoder().encode(record)
            _ = try await sendRequest(method: "POST", path: "/v1/accounts", body: body)
            _ = try? await sendRequest(method: "POST", path: "/v1/probe")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func installLocalDaemon() {
        do {
            try TerminalLauncher.launchScript(
                LocalDaemonDiscovery.installScript(),
                prefix: "vapor-daemon-install"
            )
            recorder.record(level: .info, event: "install_local_daemon", detail: "launched_terminal_script")
        } catch {
            showNotice(
                VaporNotice(
                    tone: .error,
                    message: error.localizedDescription,
                    primaryAction: VaporNoticeAction(label: "Copy Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(LocalDaemonDiscovery.installCommand, forType: .string)
                    }
                )
            )
        }
    }

    func startLocalDaemon() async {
        guard endpoint.isLocalLoopback else { return }
        refreshLocalDaemonPath()
        guard let vapordPath = localDaemonPath else {
            showNotice(
                VaporNotice(
                    tone: .warning,
                    message: "Local vapord binary not found.",
                    primaryAction: VaporNoticeAction(label: "Install in Terminal") { [weak self] in
                        self?.installLocalDaemon()
                    }
                )
            )
            return
        }

        beginBusy()
        defer { endBusy() }

        let vaporCLI = URL(fileURLWithPath: vapordPath)
            .deletingLastPathComponent()
            .appendingPathComponent("vapor")
            .path

        let result: (ok: Bool, detail: String) = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            if fm.isExecutableFile(atPath: vaporCLI) {
                let startRes = Self.runProcess(executable: vaporCLI, arguments: ["daemon", "start"])
                if startRes.status == 0 {
                    return (true, "daemon start ok")
                }
                let installRes = Self.runProcess(executable: vaporCLI, arguments: ["daemon", "install"])
                if installRes.status == 0 {
                    return (true, "daemon install ok")
                }
                let detail = !installRes.stderr.isEmpty ? installRes.stderr : startRes.stderr
                return (false, detail)
            }
            return (false, "vapor CLI not found alongside vapord")
        }.value

        recorder.record(
            level: result.ok ? .info : .error,
            event: "start_local_daemon",
            detail: result.detail.isEmpty ? (result.ok ? "ok" : "failed") : result.detail
        )

        if !result.ok {
            let summary = result.detail.isEmpty
                ? "Could not start local vapord."
                : "Could not start vapord: \(result.detail)"
            showNotice(
                VaporNotice(
                    tone: .error,
                    message: summary,
                    primaryAction: VaporNoticeAction(label: "Open in Terminal") { [weak self] in
                        let script = "#!/bin/zsh -l\ntrap 'rm -f \"$0\"' EXIT\nvapor daemon start || vapor daemon install\n"
                        try? TerminalLauncher.launchScript(script, prefix: "vapor-daemon-start")
                        self?.dismissNotice()
                    },
                    secondaryAction: VaporNoticeAction(label: "Copy Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("vapor daemon start", forType: .string)
                    }
                )
            )
            try? await Task.sleep(for: .milliseconds(500))
            reconnect(preservingNotice: true)
            return
        }

        try? await Task.sleep(for: .milliseconds(500))
        reconnect()
    }

    // MARK: - Activity Log

    func clearActivity() {
        PoolReducer.clearActivity(state: &state)
    }

    // MARK: - Vapor Browser Companion (127.0.0.1:7846)

    private struct BrowserRPCStatus: Decodable {
        let ok: Bool
        let error: String?
    }

    func refreshBrowserStatus() {
        refreshBrowserTask?.cancel()
        refreshBrowserTask = Task { [weak self] in
            await self?.performBrowserStatusRefresh(cancelExistingTask: false)
        }
    }

    private func performBrowserStatusRefresh(cancelExistingTask: Bool = true) async {
        if cancelExistingTask {
            refreshBrowserTask?.cancel()
            refreshBrowserTask = nil
        }
        browserRefreshGeneration &+= 1
        let generation = browserRefreshGeneration

        let baseURL = browserBaseURL
        let decoder = JSONDecoder()

        guard let healthData = try? await sendBrowserRequest(method: "GET", path: "/health", baseURL: baseURL),
              let health = try? decoder.decode(BrowserHealthResponse.self, from: healthData) else {
            guard !Task.isCancelled, browserRefreshGeneration == generation else { return }
            if let binaryPath = LocalBrowserDiscovery.findExecutable(
                homeDir: NSHomeDirectory(),
                bundlePath: Bundle.main.bundlePath
            ) {
                browserStatus = .stopped(binaryPath: binaryPath)
            } else {
                browserStatus = .notInstalled
            }
            return
        }

        let listTabsBody = Data("{\"listTabs\":{}}".utf8)
        async let tabsDataResult: Data? = try? self.sendBrowserRequest(
            method: "POST",
            path: "/rpc",
            body: listTabsBody,
            baseURL: baseURL
        )
        async let profilesDataResult: Data? = try? self.sendBrowserRequest(
            method: "GET",
            path: "/profiles",
            baseURL: baseURL
        )
        let (tabsData, profilesData) = await (tabsDataResult, profilesDataResult)
        guard !Task.isCancelled, browserRefreshGeneration == generation else { return }

        let tabs: [BrowserTab] = {
            guard let tabsData,
                  let envelope = try? decoder.decode(BrowserRPCEnvelope<[BrowserTab]>.self, from: tabsData),
                  envelope.ok,
                  let list = envelope.data else {
                return []
            }
            return list
        }()

        let profiles: [BrowserProfileSummary] = {
            guard let profilesData,
                  let envelope = try? decoder.decode(BrowserRPCEnvelope<BrowserProfilesPayload>.self, from: profilesData),
                  envelope.ok,
                  let payload = envelope.data else {
                return []
            }
            return payload.profiles
        }()

        browserStatus = .running(version: health.version, tabs: tabs, profiles: profiles)
    }

    func closeBrowserTab(tabId: String) async {
        let start = Date()
        await performBusyAction(eventName: "close_browser_tab") {
            let payload: [String: [String: String]] = ["closeTab": ["tabId": tabId]]
            let body = try JSONSerialization.data(withJSONObject: payload)
            let data = try await self.sendBrowserRequest(
                method: "POST",
                path: "/rpc",
                body: body,
                baseURL: self.browserBaseURL
            )
            var rpcError: String?
            if let status = try? JSONDecoder().decode(BrowserRPCStatus.self, from: data), !status.ok {
                rpcError = status.error ?? "Failed to close browser tab."
            }
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            self.recorder.record(
                level: rpcError == nil ? .info : .warn,
                event: "close_browser_tab",
                detail: rpcError == nil ? "tabId=\(tabId)" : "tabId=\(tabId) error=\(rpcError!)",
                ms: elapsedMs
            )
            await self.performBrowserStatusRefresh()
            if let rpcError {
                self.errorMessage = rpcError
            }
        }
    }

    func closeAllBrowserTabs() async {
        guard case .running(_, let tabs, _) = browserStatus, !tabs.isEmpty else { return }
        await performBusyAction(eventName: "close_all_browser_tabs") {
            let baseURL = self.browserBaseURL
            for tab in tabs {
                let payload: [String: [String: String]] = ["closeTab": ["tabId": tab.tabId]]
                let body = try JSONSerialization.data(withJSONObject: payload)
                _ = try? await self.sendBrowserRequest(
                    method: "POST",
                    path: "/rpc",
                    body: body,
                    baseURL: baseURL
                )
            }
            await self.performBrowserStatusRefresh()
        }
    }

    func startBrowserDaemon() async {
        let start = Date()
        let binaryPath: String?
        if case .stopped(let path) = browserStatus {
            binaryPath = path
        } else {
            binaryPath = LocalBrowserDiscovery.findExecutable(
                homeDir: NSHomeDirectory(),
                bundlePath: Bundle.main.bundlePath
            )
        }
        guard let binaryPath else {
            errorMessage = "Vapor Browser binary not found."
            recorder.record(level: .error, event: "start_browser_daemon", detail: "binary_not_found")
            return
        }

        if LocalDaemonDiscovery.isTranslocatedOrDMG(bundlePath: Bundle.main.bundlePath) {
            showNotice(
                VaporNotice(
                    tone: .warning,
                    message: "Move Vapor.app to /Applications before starting the bundled Vapor Browser.",
                    primaryAction: VaporNoticeAction(label: "Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                )
            )
            return
        }

        beginBusy()
        defer { endBusy() }

        let launchResult = await Task.detached(priority: .userInitiated) {
            Self.runProcess(executable: binaryPath, arguments: ["service", "install"])
        }.value

        let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
        if launchResult.status != 0 {
            let detail = launchResult.stderr.isEmpty ? "exit \(launchResult.status)" : launchResult.stderr
            recorder.record(level: .error, event: "start_browser_daemon", detail: detail, ms: elapsedMs)
            showNotice(
                VaporNotice(
                    tone: .error,
                    message: "Could not start Vapor Browser (\(detail)).",
                    primaryAction: VaporNoticeAction(label: "Retry") { [weak self] in
                        Task { await self?.startBrowserDaemon() }
                    }
                )
            )
            return
        }

        recorder.record(level: .info, event: "start_browser_daemon", detail: "launched", ms: elapsedMs)
        for _ in 0..<5 {
            try? await Task.sleep(for: .milliseconds(400))
            await performBrowserStatusRefresh()
            if case .running = browserStatus {
                return
            }
        }
        recorder.record(level: .error, event: "start_browser_daemon", detail: "health_check_timeout")
        showNotice(
            VaporNotice(
                tone: .warning,
                message: "Vapor Browser did not respond on :7846 (port may be in use).",
                primaryAction: VaporNoticeAction(label: "Retry") { [weak self] in
                    Task { await self?.startBrowserDaemon() }
                }
            )
        )
    }

    func installVaporBrowser() {
        do {
            try TerminalLauncher.launchScript(
                LocalBrowserDiscovery.installScript(),
                prefix: "vapor-browser-install"
            )
            recorder.record(level: .info, event: "install_vapor_browser", detail: "launched_terminal_script")
        } catch {
            errorMessage = error.localizedDescription
            recorder.record(level: .error, event: "install_vapor_browser", detail: error.localizedDescription)
        }
    }

    private func sendBrowserRequest(
        method: String,
        path: String,
        body: Data? = nil,
        baseURL: URL
    ) async throws -> Data {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 2.5
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(
                domain: "VaporBrowser",
                code: code,
                userInfo: [NSLocalizedDescriptionKey: "Vapor Browser returned HTTP \(code)"]
            )
        }
        return data
    }

    // MARK: - Helpers

    private func beginBusy() {
        inFlightCount += 1
        isBusy = true
        errorMessage = nil
    }

    private func endBusy() {
        inFlightCount = max(0, inFlightCount - 1)
        isBusy = inFlightCount > 0
    }

    private func performBusyAction(
        eventName: String? = nil,
        _ work: @escaping () async throws -> Void
    ) async {
        beginBusy()
        defer { endBusy() }
        do {
            try await work()
        } catch {
            errorMessage = error.localizedDescription
            if let eventName {
                recorder.record(level: .error, event: "\(eventName)_failed", detail: error.localizedDescription)
            }
        }
    }

    private func sendRequest(
        method: String,
        path: String,
        body: Data? = nil,
        timeoutInterval: TimeInterval? = nil
    ) async throws -> Data {
        guard let url = endpointURL(path: path) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let timeoutInterval {
            request.timeoutInterval = timeoutInterval
        }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let msg = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(
                domain: "VaporStore",
                code: code,
                userInfo: [NSLocalizedDescriptionKey: (msg?.isEmpty == false ? msg! : "Daemon returned HTTP \(code)")]
            )
        }
        return data
    }

    private func endpointURL(path: String) -> URL? {
        guard let base = endpoint.httpBaseURL else { return nil }
        return URL(string: path, relativeTo: base)
    }

    private static func encodePathSegment(_ segment: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    private nonisolated static func runProcess(executable: String, arguments: [String]) -> (status: Int32, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        let errPipe = Pipe()
        proc.standardError = errPipe
        do {
            try proc.run()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let errText = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let firstLine = errText.split(separator: "\n").first.map(String.init) ?? ""
            return (proc.terminationStatus, firstLine)
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    private func startTickTimer() {
        stopTickTimer()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.nowSecs = UInt64(Date().timeIntervalSince1970)
                if self.isPopoverOpen {
                    self.maybeAutoSyncUsage(maxAgeSecs: 90, minAttemptGapSecs: 60)
                }
            }
        }
    }

    private func stopTickTimer() {
        tickTask?.cancel()
        tickTask = nil
    }

    private func notifyBadgeIfNeeded() {
        let badge = state.statusBadge
        if badge != lastReportedBadge {
            lastReportedBadge = badge
            onBadgeChange?(badge)
        }
    }
}
