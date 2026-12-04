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
    case tasks
    case pool
    case activity
}

@MainActor
@Observable
final class PoolStore {
    private static let daemonURLKey = "vapor.daemonURL"
    private static let notificationsKey = "vapor.notificationsEnabled"

    var state = PoolState()
    var page: PopoverPage = .pool
    var selectedTab: MainTab = .tasks
    var dispatchPrompt = ""
    var selectedProject: String?
    var selectedProvider: ProviderKind = .claude
    var shouldFocusPrompt = false
    var nowSecs: UInt64 = UInt64(Date().timeIntervalSince1970)
    var isBusy = false
    var errorMessage: String?
    var lastImportedCount: Int?
    var localDaemonPath: String?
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
                }
                refreshBrowserStatus()
            } else {
                stopTickTimer()
            }
        }
    }

    var daemonURLString: String {
        didSet {
            UserDefaults.standard.set(daemonURLString, forKey: Self.daemonURLKey)
        }
    }

    var notificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: Self.notificationsKey)
        }
    }

    var onBadgeChange: (@MainActor (PoolBadgeState) -> Void)?

    private let session: URLSession
    private var wsLoopTask: Task<Void, Never>?
    private var activeSocket: URLSessionWebSocketTask?
    private var tickTask: Task<Void, Never>?
    private var refreshTasksTask: Task<Void, Never>?
    private var refreshBrowserTask: Task<Void, Never>?
    private var browserRefreshGeneration: UInt64 = 0
    private var taskMutationGeneration: UInt64 = 0
    private var lastReportedBadge: PoolBadgeState = .offline
    private var inFlightCount = 0

    var endpoint: DaemonEndpoint {
        DaemonEndpoint.parse(daemonURLString) ?? DaemonEndpoint.defaultLocal
    }

    init() {
        let defaults = UserDefaults.standard
        self.daemonURLString = defaults.string(forKey: Self.daemonURLKey)
            ?? DaemonEndpoint.defaultLocal.rawString
        self.notificationsEnabled = defaults.bool(forKey: Self.notificationsKey)
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: config)
        self.localDaemonPath = LocalDaemonDiscovery.findExecutable(homeDirectory: NSHomeDirectory())
    }

    func start() {
        guard wsLoopTask == nil else { return }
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
            socket.resume()

            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    attempt = 0
                    errorMessage = nil
                    let data: Data
                    switch message {
                    case .string(let text):
                        data = Data(text.utf8)
                    case .data(let raw):
                        data = raw
                    @unknown default:
                        continue
                    }

                    if let event = try? decoder.decode(PoolEvent.self, from: data) {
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
                        }
                        if notificationsEnabled {
                            for intent in intents {
                                NotificationManager.shared.post(intent)
                            }
                        }
                    } else if case .connected = state.connection {
                        // Already connected
                    } else {
                        PoolReducer.markConnected(state: &state)
                        notifyBadgeIfNeeded()
                        refreshTasksAndProjects()
                    }
                }
            } catch {
                socket.cancel(with: .abnormalClosure, reason: nil)
                if Task.isCancelled { return }
                if activeSocket === socket {
                    activeSocket = nil
                }
                attempt += 1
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
            let (taskData, projectData) = await (tasksResult, projectsResult)
            guard !Task.isCancelled else { return }

            let decoder = JSONDecoder()
            if let taskData,
               self.taskMutationGeneration == startGeneration,
               let tasks = try? decoder.decode([TaskRecord].self, from: taskData) {
                PoolReducer.setTasks(state: &self.state, tasks: tasks)
            }
            if let projectData,
               let projects = try? decoder.decode([ProjectInfo].self, from: projectData) {
                PoolReducer.setProjects(state: &self.state, projects: projects)
            }
        }
    }

    func dispatchTask() async {
        let trimmed = dispatchPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        await performBusyAction {
            let req = DispatchRequest(
                prompt: trimmed,
                project: self.selectedProject,
                cwd: nil,
                provider: self.selectedProvider
            )
            let body = try JSONEncoder().encode(req)
            let data = try await self.sendRequest(method: "POST", path: "/v1/dispatch", body: body)
            if let resp = try? JSONDecoder().decode(DispatchResponse.self, from: data) {
                self.taskMutationGeneration &+= 1
                let now = UInt64(Date().timeIntervalSince1970)
                _ = PoolReducer.reduce(state: &self.state, event: .taskUpdated(resp.task), nowSecs: now)
            }
            self.dispatchPrompt = ""
            self.selectedTab = .tasks
            self.refreshTasksAndProjects()
        }
    }

    func focusTask(_ task: TaskRecord) async {
        await performBusyAction {
            let encoded = Self.encodePathSegment(task.id)
            let data = try await self.sendRequest(method: "POST", path: "/v1/tasks/\(encoded)/focus")
            let resp = try JSONDecoder().decode(FocusTaskResponse.self, from: data)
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

    func probeNow() async {
        await performBusyAction {
            _ = try await self.sendRequest(method: "POST", path: "/v1/probe")
        }
    }

    func claimReset(accountId: String) async {
        await performBusyAction {
            let encoded = Self.encodePathSegment(accountId)
            let data = try await self.sendRequest(method: "POST", path: "/v1/accounts/\(encoded)/claim-reset")
            if let resp = try? JSONDecoder().decode(ClaimResetResponse.self, from: data),
               !["restored", "submitted"].contains(resp.status) {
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

    func importLocalAccounts() async {
        await performBusyAction {
            let data = try await self.sendRequest(method: "POST", path: "/v1/accounts/import")
            let resp = try JSONDecoder().decode(ImportAccountsResponse.self, from: data)
            self.lastImportedCount = resp.imported.count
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

        let baseURL = LocalBrowserDiscovery.defaultBaseURL
        let decoder = JSONDecoder()

        guard let healthData = try? await sendBrowserRequest(method: "GET", path: "/health", baseURL: baseURL),
              let health = try? decoder.decode(BrowserHealthResponse.self, from: healthData) else {
            guard !Task.isCancelled, browserRefreshGeneration == generation else { return }
            if let binaryPath = LocalBrowserDiscovery.findExecutable(homeDir: NSHomeDirectory()) {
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
        await performBusyAction {
            let payload: [String: [String: String]] = ["closeTab": ["tabId": tabId]]
            let body = try JSONSerialization.data(withJSONObject: payload)
            let data = try await self.sendBrowserRequest(
                method: "POST",
                path: "/rpc",
                body: body,
                baseURL: LocalBrowserDiscovery.defaultBaseURL
            )
            var rpcError: String?
            if let status = try? JSONDecoder().decode(BrowserRPCStatus.self, from: data), !status.ok {
                rpcError = status.error ?? "Failed to close browser tab."
            }
            await self.performBrowserStatusRefresh()
            if let rpcError {
                self.errorMessage = rpcError
            }
        }
    }

    func closeAllBrowserTabs() async {
        guard case .running(_, let tabs, _) = browserStatus, !tabs.isEmpty else { return }
        await performBusyAction {
            let baseURL = LocalBrowserDiscovery.defaultBaseURL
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
        let binaryPath: String?
        if case .stopped(let path) = browserStatus {
            binaryPath = path
        } else {
            binaryPath = LocalBrowserDiscovery.findExecutable(homeDir: NSHomeDirectory())
        }
        guard let binaryPath else {
            errorMessage = "Vapor Browser binary not found."
            return
        }

        beginBusy()
        defer { endBusy() }

        let launched: Bool = await Task.detached(priority: .userInitiated) {
            Self.runProcess(executable: binaryPath, arguments: ["service", "install"]) == 0
        }.value

        if !launched {
            errorMessage = "Could not start Vapor Browser daemon."
        }
        for _ in 0..<4 {
            try? await Task.sleep(for: .milliseconds(400))
            await performBrowserStatusRefresh()
            if case .running = browserStatus {
                break
            }
        }
    }

    func installVaporBrowser() {
        do {
            try TerminalLauncher.launchScript(
                LocalBrowserDiscovery.installScript(),
                prefix: "vapor-browser-install"
            )
        } catch {
            errorMessage = error.localizedDescription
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

    private func performBusyAction(_ work: @escaping () async throws -> Void) async {
        beginBusy()
        defer { endBusy() }
        do {
            try await work()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func sendRequest(method: String, path: String, body: Data? = nil) async throws -> Data {
        guard let url = endpointURL(path: path) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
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
