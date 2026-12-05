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

@MainActor
@Observable
final class PoolStore {
    struct LocalResetActions {
        let configure: (Bool) -> Bool
        let restart: () async -> Int32
        let signIn: (String) -> Void
    }
    private static let daemonURLKey = "vapor.daemonURL"
    private static let notificationsKey = "vapor.notificationsEnabled"
    private static let useCloudRelayKey = "vapor.useCloudRelay"
    private static let cloudRelayURLKey = "vapor.cloudRelayURL"

    var state = PoolState()
    var page: PopoverPage = .pool
    var selectedTab: MainTab = .home
    var dispatchPrompt = ""
    var selectedProject: String?
    var selectedProvider: ProviderKind = .claude
    var shouldFocusPrompt = false
    var nowSecs: UInt64 = UInt64(Date().timeIntervalSince1970)
    var isBusy = false
    var errorMessage: String?
    var lastImportedCount: Int?
    var localDaemonPath: String?
    var localClaudeResetPath: String?
    var daemonVersion: String?
    var browserStatus: BrowserStatus = .notInstalled
    var isOpeningBrowser = false
    var activityFilter: ActivityCategory = .all

    // MARK: - Vapor Cloud Relay (`vapor.town`) State
    var useCloudRelay: Bool {
        didSet {
            if !hasDaemonURLEnvOverride {
                UserDefaults.standard.set(useCloudRelay, forKey: Self.useCloudRelayKey)
            }
        }
    }
    var cloudRelayURLString: String {
        didSet {
            UserDefaults.standard.set(cloudRelayURLString, forKey: Self.cloudRelayURLKey)
        }
    }
    var cloudToken: String?
    var cloudBilling: CloudBillingStatus?
    var cloudAuthSession: DeviceAuthStartResponse?
    var isSigningInToCloud = false
    var isLinkingCloudHost = false
    var cloudHostLinkError: String?
    private var pendingCloudHostId: String?

    var isSignedInToCloud: Bool {
        guard let cloudToken else { return false }
        return !cloudToken.isEmpty
    }

    var isPopoverOpen = false {
        didSet {
            NotificationManager.shared.isPopoverOpen = isPopoverOpen
            if isPopoverOpen {
                nowSecs = UInt64(Date().timeIntervalSince1970)
                startTickTimer()
                if case .connected = state.connection {
                    refreshTasksAndProjects()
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
    private let openVerificationURL: (URL) -> Void
    private let allowConnections: Bool
    private let storeCloudToken: (String) throws -> Void
    private let clearCloudToken: () -> Void
    private let linkCloudHost: (String, DaemonEndpoint) async throws -> Void
    private let unlinkCloudHost: (String, DaemonEndpoint) async throws -> Void
    private let findBrowserExecutable: () -> String?
    private let startBrowserService: (String) async throws -> Void
    private let installBrowser: () throws -> Void
    private let connectionModeOverride: RelayConnectionMode?
    private let localResetActions: LocalResetActions?
    private let keychain = KeychainTokenStore()
    private var wsLoopTask: Task<Void, Never>?
    private var activeSocket: URLSessionWebSocketTask?
    private var tickTask: Task<Void, Never>?
    private var refreshTasksTask: Task<Void, Never>?
    private var refreshBrowserTask: Task<Void, Never>?
    private var cloudAuthPollTask: Task<Void, Never>?
    private var cloudHostLinkTask: Task<Void, Error>?
    private var cloudHostLinkOperation: UUID?
    private var cloudAuthGeneration = UUID()
    private var cloudCleanupTask: Task<Void, Never>?
    private var browserRefreshGeneration: UInt64 = 0
    private var taskMutationGeneration: UInt64 = 0
    private var lastReportedBadge: PoolBadgeState = .offline
    private var inFlightCount = 0

    var endpoint: DaemonEndpoint {
        DaemonEndpoint.parse(daemonURLString) ?? DaemonEndpoint.defaultLocal
    }

    var connectionMode: RelayConnectionMode {
        if let connectionModeOverride { return connectionModeOverride }
        if useCloudRelay, !hasDaemonURLEnvOverride, let token = cloudToken, !token.isEmpty {
            let baseURL = URL(string: cloudRelayURLString) ?? RelayConnectionMode.defaultCloudRelayURL
            return .cloudRelay(baseURL: baseURL, token: token)
        }
        return .local(endpoint)
    }

    var client: VaporClient {
        VaporClient(mode: connectionMode, session: session)
    }

    init(session: URLSession? = nil, environment: [String: String]? = nil, openVerificationURL: ((URL) -> Void)? = nil,
         allowConnections: Bool = true, storeCloudToken: ((String) throws -> Void)? = nil,
         linkCloudHost: ((String, DaemonEndpoint) async throws -> Void)? = nil,
         clearCloudToken: (() -> Void)? = nil, unlinkCloudHost: ((String, DaemonEndpoint) async throws -> Void)? = nil,
         findBrowserExecutable: (() -> String?)? = nil, startBrowserService: ((String) async throws -> Void)? = nil,
         installBrowser: (() throws -> Void)? = nil, connectionModeOverride: RelayConnectionMode? = nil,
         localResetActions: LocalResetActions? = nil) {
        let env = environment ?? ProcessInfo.processInfo.environment
        let defaults = UserDefaults.standard
        let homeDir = NSHomeDirectory()

        if let envDaemonURL = env["VAPOR_DAEMON_URL"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envDaemonURL.isEmpty {
            self.daemonURLString = envDaemonURL
            self.hasDaemonURLEnvOverride = true
            self.useCloudRelay = false
        } else {
            self.daemonURLString = defaults.string(forKey: Self.daemonURLKey)
                ?? DaemonEndpoint.defaultLocal.rawString
            self.hasDaemonURLEnvOverride = false
            self.useCloudRelay = defaults.bool(forKey: Self.useCloudRelayKey)
        }

        self.cloudRelayURLString = defaults.string(forKey: Self.cloudRelayURLKey)
            ?? RelayConnectionMode.defaultCloudRelayURL.absoluteString
        self.cloudToken = self.hasDaemonURLEnvOverride ? nil : KeychainTokenStore().load()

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
        self.session = session ?? URLSession(configuration: config)
        self.openVerificationURL = openVerificationURL ?? { NSWorkspace.shared.open($0) }
        self.allowConnections = allowConnections
        self.storeCloudToken = storeCloudToken ?? { try KeychainTokenStore().save(token: $0) }
        self.clearCloudToken = clearCloudToken ?? { KeychainTokenStore().delete() }
        self.linkCloudHost = linkCloudHost ?? { try await CloudHostLinker.link(token: $0, endpoint: $1) }
        self.unlinkCloudHost = unlinkCloudHost ?? { try await CloudHostLinker.unlink(token: $0, endpoint: $1) }
        self.connectionModeOverride = connectionModeOverride
        self.localResetActions = localResetActions
        self.findBrowserExecutable = findBrowserExecutable ?? {
            LocalBrowserDiscovery.findExecutable(homeDir: homeDir, bundlePath: Bundle.main.bundlePath)
        }
        let browserURL = self.browserBaseURL
        self.startBrowserService = startBrowserService ?? { path in
            guard browserURL == LocalBrowserDiscovery.defaultBaseURL else {
                throw BrowserActionError.message("Start the configured VaporBrowser instance at \(browserURL.absoluteString), then try Open VaporBrowser again.")
            }
            do {
                _ = try await CloudHostLinker.run(executable: path,
                    arguments: ["service", "install"], endpoint: .defaultLocal)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw BrowserActionError.message("Could not start VaporBrowser. Try ‘vapor-browser service install’ in Terminal.")
            }
        }
        self.installBrowser = installBrowser ?? {
            guard browserURL == LocalBrowserDiscovery.defaultBaseURL else {
                throw BrowserActionError.message("Start the configured VaporBrowser instance at \(browserURL.absoluteString), then try Open VaporBrowser again.")
            }
            try TerminalLauncher.launchScript(LocalBrowserDiscovery.installScript(), prefix: "vapor-browser-install")
        }
        self.localDaemonPath = LocalDaemonDiscovery.findExecutable(homeDirectory: homeDir)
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

        return DiagnosticsSnapshot(
            capturedAtSecs: UInt64(Date().timeIntervalSince1970),
            daemonURL: connectionMode.displayURLString,
            browserURL: browserBaseURL.absoluteString,
            connectionState: connectionSummary,
            accountCount: state.accounts.count,
            readyAccountCount: state.accounts.filter { $0.readiness.isReady }.count,
            activeTaskCount: state.tasks.filter { $0.state.isActive }.count,
            totalTaskCount: state.tasks.count,
            browserSummary: browserSummary,
            errorMessage: errorMessage,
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
        guard allowConnections else { return }
        guard wsLoopTask == nil else { return }
        if connectionMode.isLocalLoopback {
            ensureBuiltInPluginsConfigured(restartDaemonIfInstalled: true)
        }
        if isSignedInToCloud {
            Task { [weak self] in await self?.refreshCloudBilling() }
        }
        wsLoopTask = Task { [weak self] in
            await self?.runWebSocketLoop()
        }
    }

    func reconnect() {
        errorMessage = nil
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
        state.hosts = []
        PoolReducer.clearSubscriptionRequired(state: &state)
        PoolReducer.markDisconnected(state: &state)
        notifyBadgeIfNeeded()
        start()
    }

    func selectHost(_ hostId: String?) {
        PoolReducer.selectHost(state: &state, hostId: hostId)
    }

    func setUseCloudRelay(_ enabled: Bool) {
        guard useCloudRelay != enabled else { return }
        useCloudRelay = enabled
        reconnect()
    }

    // MARK: - Vapor Cloud Auth & Billing (`vapor.town`)

    func startCloudSignIn() async {
        cancelCloudSignIn()
        let generation = cloudAuthGeneration
        isSigningInToCloud = true
        errorMessage = nil
        cloudHostLinkError = nil
        await cloudCleanupTask?.value
        guard cloudAuthGeneration == generation, !Task.isCancelled else { return }

        do {
            let localClient = VaporClient(mode: .local(endpoint), session: session)
            let hostId = endpoint.isLocalLoopback ? (try? await localClient.fetchHosts().first?.hostId) : nil
            guard cloudAuthGeneration == generation, !Task.isCancelled else { return }
            if endpoint.isLocalLoopback && hostId == nil {
                throw VaporClientError.httpError(statusCode: 0, message: "Update and start the Vapor daemon before connecting this Mac.")
            }
            pendingCloudHostId = hostId
            let startResp = try await client.startDeviceAuth(
                deviceName: Host.current().localizedName ?? "Vapor for Mac", kind: "mac", hostId: hostId
            )
            guard !Task.isCancelled, cloudAuthGeneration == generation else { return }
            cloudAuthSession = startResp
            recorder.record(level: .info, event: "cloud_auth_started", detail: startResp.userCode)
            if let url = startResp.preferredVerificationURL {
                openVerificationURL(url)
            }
            let pollInterval = max(2, startResp.interval)
            let deadline = Date(timeIntervalSince1970: Double(startResp.expiresAtMs) / 1_000)
            cloudAuthPollTask = Task { [weak self] in
                await self?.pollCloudAuthLoop(
                    deviceCode: startResp.deviceCode,
                    intervalSecs: pollInterval,
                    deadline: deadline,
                    generation: generation
                )
            }
        } catch {
            guard cloudAuthGeneration == generation, !Task.isCancelled else { return }
            isSigningInToCloud = false
            cloudAuthSession = nil
            errorMessage = error.localizedDescription
            recorder.record(level: .error, event: "cloud_auth_start_failed", detail: error.localizedDescription)
        }
    }

    func cancelCloudSignIn() {
        let previousPoll = cloudAuthPollTask
        let previousLink = cloudHostLinkTask
        cloudAuthGeneration = UUID()
        previousPoll?.cancel()
        previousLink?.cancel()
        cloudAuthPollTask = nil
        cloudHostLinkTask = nil
        cloudHostLinkOperation = nil
        isLinkingCloudHost = false
        isSigningInToCloud = false
        cloudAuthSession = nil
        pendingCloudHostId = nil
        if previousPoll != nil || previousLink != nil {
            let previousCleanup = cloudCleanupTask
            cloudCleanupTask = Task {
                await previousCleanup?.value
                _ = await previousLink?.result
                await previousPoll?.value
            }
        }
    }

    func refreshCloudBilling() async {
        guard let token = cloudToken, !token.isEmpty else {
            cloudBilling = nil
            return
        }
        do {
            let billing = try await client.fetchBillingStatus(token: token)
            guard cloudToken == token, !Task.isCancelled else { return }
            cloudBilling = billing
            if billing.subscriptionRequired && useCloudRelay {
                let url = billing.upgradeUrl.flatMap(URL.init(string:)) ?? RelayConnectionMode.defaultPricingURL
                PoolReducer.markSubscriptionRequired(state: &state, upgradeURL: url)
            } else {
                PoolReducer.clearSubscriptionRequired(state: &state)
            }
        } catch VaporClientError.unauthorized {
            if cloudToken == token { signOutOfCloud() }
        } catch {
            recorder.record(level: .warn, event: "cloud_billing_failed", detail: error.localizedDescription)
        }
    }

    func retryCloudConnection() async {
        let mode = connectionMode
        guard mode.isCloudRelay else { reconnect(); return }
        await refreshCloudBilling()
        guard connectionMode == mode, isSignedInToCloud, !state.subscriptionRequired else { return }
        reconnect()
    }

    func signOutOfCloud() {
        cancelCloudSignIn()
        let generation = cloudAuthGeneration
        cloudHostLinkError = nil
        if let token = cloudToken {
            let previousClient = client
            let localEndpoint = endpoint
            let unlink = unlinkCloudHost
            let previousCleanup = cloudCleanupTask
            cloudCleanupTask = Task { [weak self] in
                // Cancellation must finish before unlink: an exiting link
                // subprocess may still be completing its atomic config write.
                await previousCleanup?.value
                do { try await previousClient.revokeCurrentDevice(token: token) }
                catch {
                    if self?.cloudAuthGeneration == generation {
                        self?.errorMessage = "Cloud sign-out could not reach vapor.town. Revoke this device in your account when you reconnect."
                    }
                }
                do { try await unlink(token, localEndpoint) }
                catch {
                    if self?.cloudAuthGeneration == generation { self?.errorMessage = error.localizedDescription }
                }
            }
        }
        clearCloudToken()
        cloudToken = nil
        cloudBilling = nil
        useCloudRelay = false
        state = PoolState()
        PoolReducer.clearSubscriptionRequired(state: &state)
        recorder.record(level: .info, event: "cloud_signed_out")
        reconnect()
    }

    private func pollCloudAuthLoop(deviceCode: String, intervalSecs: Int, deadline: Date, generation: UUID) async {
        var currentInterval = intervalSecs
        while !Task.isCancelled && cloudAuthGeneration == generation && Date() < deadline {
            try? await Task.sleep(for: .seconds(currentInterval))
            if Task.isCancelled { return }
            do {
                let poll = try await client.pollDeviceAuth(deviceCode: deviceCode)
                guard !Task.isCancelled, cloudAuthGeneration == generation else { return }
                switch poll.status {
                case "approved", "complete", "authorized":
                    if let token = poll.accessToken, !token.isEmpty {
                        try storeCloudToken(token)
                        cloudToken = token
                        isSigningInToCloud = false
                        cloudAuthSession = nil
                        useCloudRelay = true
                        recorder.record(level: .info, event: "cloud_auth_approved", detail: poll.email)
                        if pendingCloudHostId != nil {
                            do { try await performCloudHostLink(token: token, generation: generation) }
                            catch {
                                if cloudAuthGeneration == generation, !Task.isCancelled { cloudHostLinkError = error.localizedDescription }
                            }
                            guard cloudAuthGeneration == generation, cloudToken == token, !Task.isCancelled else { return }
                        }
                        pendingCloudHostId = nil
                        await refreshCloudBilling()
                        guard cloudAuthGeneration == generation, cloudToken == token, !Task.isCancelled else { return }
                        reconnect()
                        return
                    }
                case "slow_down":
                    currentInterval = min(30, currentInterval + 5)
                case "expired", "denied":
                    isSigningInToCloud = false
                    cloudAuthSession = nil
                    errorMessage = poll.error ?? "Cloud sign-in \(poll.status)."
                    return
                default:
                    continue
                }
            } catch {
                guard !Task.isCancelled, cloudAuthGeneration == generation else { return }
                if case VaporClientError.httpError(let statusCode, _) = error,
                   statusCode == 404 || statusCode == 410 {
                    isSigningInToCloud = false
                    cloudAuthSession = nil
                    errorMessage = error.localizedDescription
                    return
                }
                recorder.record(level: .warn, event: "cloud_auth_poll_error", detail: error.localizedDescription)
            }
        }
        if !Task.isCancelled, cloudAuthGeneration == generation {
            isSigningInToCloud = false
            cloudAuthSession = nil
            errorMessage = "Cloud sign-in timed out. Please try again."
        }
    }

    func retryCloudHostLink() async {
        guard let token = cloudToken, !isLinkingCloudHost, !isSigningInToCloud else { return }
        let generation = cloudAuthGeneration
        do { try await performCloudHostLink(token: token, generation: generation) }
        catch {
            if cloudAuthGeneration == generation, cloudToken == token, !Task.isCancelled {
                cloudHostLinkError = error.localizedDescription
            }
        }
        guard cloudAuthGeneration == generation, cloudToken == token, !Task.isCancelled else { return }
        reconnect()
    }

    private func performCloudHostLink(token: String, generation: UUID) async throws {
        try Task.checkCancellation()
        guard cloudAuthGeneration == generation, cloudToken == token, cloudHostLinkTask == nil else {
            throw CancellationError()
        }
        let operation = UUID()
        let previousCleanup = cloudCleanupTask
        let link = linkCloudHost
        let localEndpoint = endpoint
        let task = Task {
            await previousCleanup?.value
            try Task.checkCancellation()
            try await link(token, localEndpoint)
        }
        // Publish ownership before the first suspension, for both auth and retry.
        cloudHostLinkTask = task
        cloudHostLinkOperation = operation
        isLinkingCloudHost = true
        cloudHostLinkError = nil
        defer {
            if cloudHostLinkOperation == operation {
                cloudHostLinkTask = nil
                cloudHostLinkOperation = nil
                isLinkingCloudHost = false
            }
        }
        try await withTaskCancellationHandler {
            try await task.value
            try Task.checkCancellation()
        } onCancel: {
            task.cancel()
        }
    }

    func refreshLocalDaemonPath() {
        localDaemonPath = LocalDaemonDiscovery.findExecutable(homeDirectory: NSHomeDirectory())
    }

    // MARK: - WebSocket Loop

    private func runWebSocketLoop() async {
        var attempt = 0
        let decoder = JSONDecoder()

        while !Task.isCancelled {
            let activeClient = client
            guard let wsURL = activeClient.mode.wsEventsURL,
                  let socket = try? activeClient.makeWebSocketTask() else {
                PoolReducer.markDisconnected(state: &state)
                notifyBadgeIfNeeded()
                errorMessage = "Unsupported daemon endpoint. Use http:// or https://."
                return
            }

            if attempt == 0 {
                PoolReducer.markConnecting(state: &state)
                notifyBadgeIfNeeded()
            }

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
                        let eventHost = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["host_id"] as? String
                        let intents = PoolReducer.reduce(state: &state, event: event, nowSecs: now, hostId: eventHost)
                        notifyBadgeIfNeeded()
                        if shouldFetchTasksAndProjects {
                            refreshTasksAndProjects()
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
        let activeClient = client
        refreshTasksTask = Task { [weak self] in
            guard let self else { return }
            async let tasksResult: Result<[TaskRecord], Error> = {
                do { return .success(try await activeClient.fetchTasks()) } catch { return .failure(error) }
            }()
            async let projectsResult: Result<[ProjectInfo], Error> = {
                do { return .success(try await activeClient.fetchProjects()) } catch { return .failure(error) }
            }()
            async let healthResult: Result<HealthResponse, Error> = {
                do { return .success(try await activeClient.fetchHealth()) } catch { return .failure(error) }
            }()
            async let hostsResult: [HostSummary]? = activeClient.mode.isCloudRelay
                ? (try? await activeClient.fetchHosts())
                : nil

            let (tasksRes, projectsRes, healthRes, hosts) = await (tasksResult, projectsResult, healthResult, hostsResult)
            guard !Task.isCancelled else { return }

            for err in [tasksRes.failureError, projectsRes.failureError, healthRes.failureError].compactMap({ $0 }) {
                if case VaporClientError.subscriptionRequired(let upgradeURL, _) = err {
                    PoolReducer.markSubscriptionRequired(state: &self.state, upgradeURL: upgradeURL)
                } else if case VaporClientError.unauthorized = err {
                    self.signOutOfCloud()
                    return
                }
            }

            if case .success(let tasks) = tasksRes, self.taskMutationGeneration == startGeneration {
                PoolReducer.setTasks(state: &self.state, tasks: tasks)
            }
            if case .success(let projects) = projectsRes {
                PoolReducer.setProjects(state: &self.state, projects: projects)
            }
            if case .success(let health) = healthRes {
                self.daemonVersion = health.version
            }
            if let hosts {
                PoolReducer.setHosts(state: &self.state, hosts: hosts)
            }
        }
    }

    func dispatchTask() async {
        let trimmed = dispatchPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let start = Date()
        await performBusyAction(eventName: "dispatch_task") {
            let req = DispatchRequest(
                prompt: trimmed,
                project: self.selectedProject,
                cwd: nil,
                provider: self.selectedProvider,
                hostId: self.state.selectedHostId
            )
            let resp = try await self.client.dispatchTask(req)
            let taskId = resp.task.id
            self.taskMutationGeneration &+= 1
            let now = UInt64(Date().timeIntervalSince1970)
            _ = PoolReducer.reduce(state: &self.state, event: .taskUpdated(resp.task), nowSecs: now)
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            self.recorder.record(
                level: .info,
                event: "dispatch_task",
                detail: "id=\(taskId) provider=\(self.selectedProvider.rawValue)",
                ms: elapsedMs
            )
            self.dispatchPrompt = ""
            self.selectedTab = .home
            self.refreshTasksAndProjects()
        }
    }

    func focusTask(_ task: TaskRecord) async {
        let start = Date()
        await performBusyAction(eventName: "focus_task") {
            let resp = try await self.client.focusTask(id: task.id, hostId: task.hostId)
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            self.recorder.record(
                level: .info,
                event: "focus_task",
                detail: "id=\(task.id) session=\(resp.rexSession)",
                ms: elapsedMs
            )
            if resp.needsAppActivate && !self.client.mode.isCloudRelay {
                Self.activateRex(sessionLabel: resp.rexSession)
            }
        }
    }

    func dismissTask(id: String) async {
        await performBusyAction {
            let hostId = self.state.tasks.first(where: { $0.id == id })?.hostId
            let resp = try await self.client.dismissTask(id: id, hostId: hostId)
            if resp.dismissed {
                self.taskMutationGeneration &+= 1
                let now = UInt64(Date().timeIntervalSince1970)
                _ = PoolReducer.reduce(state: &self.state, event: .taskRemoved(taskId: id), nowSecs: now)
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

    func probeNow(hostId: String? = nil) async {
        let start = Date()
        await performBusyAction(eventName: "probe_now") {
            try await self.client.probeNow(hostId: hostId ?? self.state.selectedHostId)
            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            self.recorder.record(level: .info, event: "probe_now", detail: "ok", ms: elapsedMs)
        }
    }

    @discardableResult
    func ensureBuiltInPluginsConfigured(restartDaemonIfInstalled: Bool) -> Bool {
        guard connectionMode.isLocalLoopback else { return false }
        if let localResetActions { return localResetActions.configure(restartDaemonIfInstalled) }
        let homeDir = NSHomeDirectory()
        localClaudeResetPath = LocalPluginDiscovery.findClaudeResetExecutable(
            homeDir: homeDir,
            bundlePath: Bundle.main.bundlePath
        )
        guard let executablePath = localClaudeResetPath else { return false }

        let manifestPath = LocalPluginDiscovery.claudeResetManifestPath(homeDir: homeDir)
        let fm = FileManager.default
        let alreadyConfigured = fm.fileExists(atPath: manifestPath)
        guard !alreadyConfigured else { return false }

        do {
            let manifestURL = URL(fileURLWithPath: manifestPath)
            try fm.createDirectory(
                at: manifestURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let manifest = LocalPluginDiscovery.renderClaudeResetManifest(executablePath: executablePath)
            try manifest.write(to: manifestURL, atomically: true, encoding: .utf8)

            // Best-effort CLI symlink in ~/.local/bin so CLI users also get vapor-plugin-claude-reset.
            let localBinDir = URL(fileURLWithPath: "\(homeDir)/.local/bin", isDirectory: true)
            try? fm.createDirectory(at: localBinDir, withIntermediateDirectories: true)
            let symlinkPath = localBinDir.appendingPathComponent("vapor-plugin-claude-reset").path
            if !fm.fileExists(atPath: symlinkPath) {
                try? fm.createSymbolicLink(atPath: symlinkPath, withDestinationPath: executablePath)
            }

            recorder.record(
                level: .info,
                event: "plugin_auto_configured",
                detail: "claude-reset -> \(executablePath)"
            )
            if restartDaemonIfInstalled {
                Task.detached {
                    _ = Self.restartLocalVaporDaemon()
                }
            }
            return true
        } catch {
            recorder.record(
                level: .error,
                event: "plugin_auto_config_failed",
                detail: error.localizedDescription
            )
            return false
        }
    }

    func canManageLocalAccount(hostId: String?) -> Bool {
        guard connectionMode.isLocalLoopback else { return false }
        guard let hostId else { return true }
        return state.hosts.count == 1 && state.hosts[0].hostId == hostId
    }

    func launchClaudeResetLogin(accountId: String, hostId: String? = nil) {
        guard canManageLocalAccount(hostId: hostId ?? state.selectedHostId) else {
            errorMessage = "Sign in for reset on the Mac that owns this account."
            return
        }
        if let localResetActions {
            localResetActions.signIn(accountId)
            return
        }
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

    private nonisolated static func restartLocalVaporDaemon() -> Int32 {
        let uid = getuid()
        return runProcess(
            executable: "/bin/launchctl",
            arguments: ["kickstart", "-k", "gui/\(uid)/town.vapor.vapord"]
        )
    }

    private func restartResetDaemon() async -> Int32 {
        if let localResetActions { return await localResetActions.restart() }
        return await Task.detached { Self.restartLocalVaporDaemon() }.value
    }

    func claimReset(accountId: String, hostId: String? = nil) async {
        let start = Date()
        let targetHostId = hostId ?? state.selectedHostId
        let targetClient = client
        await performBusyAction(eventName: "claim_reset") {
            var resp = try await targetClient.claimReset(accountId: accountId, hostId: targetHostId)

            // Self-heal: if vapord hasn't loaded our bundled claude-reset plugin yet, configure + kickstart + retry once.
            if LocalPluginDiscovery.isMissingClaimResetHandler(status: resp.status, reason: resp.reason),
               self.connectionMode == targetClient.mode,
               self.canManageLocalAccount(hostId: targetHostId) {
                _ = self.ensureBuiltInPluginsConfigured(restartDaemonIfInstalled: false)
                let status = await self.restartResetDaemon()
                if status == 0 {
                    try? await Task.sleep(for: .milliseconds(1200))
                    if self.connectionMode == targetClient.mode, self.canManageLocalAccount(hostId: targetHostId),
                       let retry = try? await targetClient.claimReset(accountId: accountId, hostId: targetHostId) {
                        resp = retry
                    }
                }
            }

            let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
            self.recorder.record(level: .info, event: "claim_reset",
                detail: "account=\(accountId) status=\(resp.status)", ms: elapsedMs)
            if !["restored", "submitted"].contains(resp.status) {
                if LocalPluginDiscovery.needsClaudeResetSignIn(status: resp.status, reason: resp.reason),
                   self.connectionMode == targetClient.mode, self.canManageLocalAccount(hostId: targetHostId),
                   self.localClaudeResetPath != nil {
                    self.launchClaudeResetLogin(accountId: accountId, hostId: targetHostId)
                    self.errorMessage = "Sign in to Claude in the Vapor Reset window, then click Claim Reset again."
                } else {
                    if let rawUrl = resp.claimUrl,
                       let url = URL(string: rawUrl),
                       let scheme = url.scheme?.lowercased(),
                       ["http", "https"].contains(scheme) {
                        NSWorkspace.shared.open(url)
                    }
                    if let reason = resp.reason, !reason.isEmpty {
                        self.errorMessage = reason
                    }
                }
            }
        }
    }

    func importLocalAccounts() async {
        let start = Date()
        await performBusyAction(eventName: "import_local_accounts") {
            let resp = try await self.client.importLocalAccounts()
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

    func holdAccount(id: String, reason: String? = "Held from Vapor menu bar", hostId: String? = nil) async {
        await performBusyAction {
            try await self.client.holdAccount(id: id, reason: reason, hostId: hostId ?? self.state.selectedHostId)
        }
    }

    func unholdAccount(id: String, hostId: String? = nil) async {
        await performBusyAction {
            try await self.client.unholdAccount(id: id, hostId: hostId ?? self.state.selectedHostId)
        }
    }

    /// Returns active session count when `vapord` replies with `409 Conflict`, or `nil` on success.
    func removeAccount(id: String, force: Bool = false, hostId: String? = nil) async -> UInt32? {
        beginBusy()
        defer { endBusy() }

        do {
            _ = try await client.removeAccount(id: id, force: force, hostId: hostId ?? state.selectedHostId)
            return nil
        } catch VaporClientError.conflict(let activeSessions) {
            return activeSessions
        } catch VaporClientError.subscriptionRequired(let upgradeURL, let message) {
            PoolReducer.markSubscriptionRequired(state: &state, upgradeURL: upgradeURL)
            errorMessage = message ?? VaporClientError.subscriptionRequired(upgradeURL: upgradeURL, message: message).localizedDescription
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
            try await client.addAccount(record)
            try? await client.probeNow()
            return true
        } catch VaporClientError.subscriptionRequired(let upgradeURL, let message) {
            PoolReducer.markSubscriptionRequired(state: &state, upgradeURL: upgradeURL)
            errorMessage = message ?? VaporClientError.subscriptionRequired(upgradeURL: upgradeURL, message: message).localizedDescription
            return false
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func startLocalDaemon() async {
        guard endpoint.isLocalLoopback else { return }
        refreshLocalDaemonPath()
        guard let vapordPath = localDaemonPath else {
            errorMessage = "Local vapord binary not found."
            return
        }

        beginBusy()
        defer { endBusy() }

        let vaporCLI = URL(fileURLWithPath: vapordPath)
            .deletingLastPathComponent()
            .appendingPathComponent("vapor")
            .path

        let launched: Bool = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            if fm.isExecutableFile(atPath: vaporCLI) {
                if Self.runProcess(executable: vaporCLI, arguments: ["daemon", "start"]) == 0 {
                    return true
                }
                return Self.runProcess(executable: vaporCLI, arguments: ["daemon", "install"]) == 0
            }
            return false
        }.value

        if !launched {
            errorMessage = "Could not start local vapord. Try `vapor daemon start` in Terminal."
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

    // These cases match VaporBrowserCore.DaemonCommand's synthesized Codable
    // representation, including openTab and showWindow's camel-case fields.
    private enum BrowserCommand: Encodable, Sendable {
        case listTabs(profile: String? = nil)
        case openTab(url: String, profile: String)
        case showWindow(tabId: String?, visible: Bool)
    }

    private struct BrowserWindowResult: Decodable, Sendable {
        let message: String
    }

    private enum BrowserActionError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self { case .message(let message): return message }
        }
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
            if let binaryPath = findBrowserExecutable() {
                browserStatus = .stopped(binaryPath: binaryPath)
            } else {
                browserStatus = .notInstalled
            }
            return
        }

        let listTabsBody = try? JSONEncoder().encode(BrowserCommand.listTabs())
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
        await performBusyAction(eventName: "start_browser_daemon") {
            guard let path = self.findBrowserExecutable() else {
                throw BrowserActionError.message("VaporBrowser is not installed. Choose Install Vapor Browser first.")
            }
            try await self.startInstalledBrowser(binaryPath: path)
        }
    }

    private func startInstalledBrowser(binaryPath: String) async throws {
        try await startBrowserService(binaryPath)
        for attempt in 0..<8 {
            try Task.checkCancellation()
            if attempt > 0 { try await Task.sleep(for: .milliseconds(400)) }
            await performBrowserStatusRefresh()
            if case .running = browserStatus { return }
        }
        throw BrowserActionError.message("VaporBrowser started but is not responding yet. Try Open VaporBrowser again.")
    }

    func openVaporBrowser(tabId: String? = nil) async {
        guard !isOpeningBrowser else { return }
        isOpeningBrowser = true
        defer { isOpeningBrowser = false }
        await performBusyAction(eventName: "open_vapor_browser") {
            await self.performBrowserStatusRefresh()
            try Task.checkCancellation()
            switch self.browserStatus {
            case .notInstalled:
                try self.installBrowser()
                self.errorMessage = "Finish installing VaporBrowser in Terminal, then choose Open VaporBrowser again."
                return
            case .stopped(let path):
                try await self.startInstalledBrowser(binaryPath: path)
            case .running:
                break
            }

            // A failed list must remain an error, rather than being interpreted
            // as an empty browser and creating an unexpected new tab.
            let tabs: [BrowserTab] = try await self.browserRPC(.listTabs())
            var target = tabId
            if let tabId {
                guard tabs.contains(where: { $0.tabId == tabId }) else {
                    throw BrowserActionError.message("This browser tab has closed. Refresh and choose another tab.")
                }
            } else if tabs.isEmpty {
                let created: BrowserTab = try await self.browserRPC(.openTab(url: "https://vapor.town", profile: "default"))
                target = created.tabId
            }
            let _: BrowserWindowResult = try await self.browserRPC(.showWindow(tabId: target, visible: true))
            await self.performBrowserStatusRefresh()
        }
    }

    func installVaporBrowser() {
        do {
            try installBrowser()
            recorder.record(level: .info, event: "install_vapor_browser", detail: "launched_terminal_script")
        } catch {
            errorMessage = error.localizedDescription
            recorder.record(level: .error, event: "install_vapor_browser", detail: error.localizedDescription)
        }
    }

    private func browserRPC<T: Decodable & Sendable>(_ command: BrowserCommand) async throws -> T {
        try Task.checkCancellation()
        let body = try JSONEncoder().encode(command)
        let data = try await sendBrowserRequest(method: "POST", path: "/rpc", body: body, baseURL: browserBaseURL)
        let envelope = try JSONDecoder().decode(BrowserRPCEnvelope<T>.self, from: data)
        guard envelope.ok, let payload = envelope.data else {
            throw BrowserActionError.message(envelope.error ?? "VaporBrowser returned an incomplete response. Try again.")
        }
        return payload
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
        } catch VaporClientError.subscriptionRequired(let upgradeURL, let message) {
            PoolReducer.markSubscriptionRequired(state: &state, upgradeURL: upgradeURL)
            errorMessage = message ?? VaporClientError.subscriptionRequired(upgradeURL: upgradeURL, message: message).localizedDescription
            if let eventName {
                recorder.record(level: .warn, event: "\(eventName)_subscription_required", detail: errorMessage)
            }
        } catch VaporClientError.unauthorized {
            errorMessage = VaporClientError.unauthorized.localizedDescription
            if let eventName {
                recorder.record(level: .warn, event: "\(eventName)_unauthorized")
            }
        } catch {
            errorMessage = error.localizedDescription
            if let eventName {
                recorder.record(level: .error, event: "\(eventName)_failed", detail: error.localizedDescription)
            }
        }
    }

    private nonisolated static func runProcess(executable: String, arguments: [String]) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return -1
        }
    }

    private func startTickTimer() {
        stopTickTimer()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.nowSecs = UInt64(Date().timeIntervalSince1970)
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

private extension Result {
    var failureError: Failure? {
        if case .failure(let err) = self { return err }
        return nil
    }
}
