import Foundation
import Observation
import UIKit
import VaporMacCore

enum IOSTab: String, CaseIterable, Hashable, Sendable {
    case tasks
    case pool
    case hosts
    case forum
    case settings
}

@MainActor
@Observable
final class IOSPoolStore {
    /// The shown error, when it came from the relay being unreachable.
    private var connectionErrorMessage: String?
    private struct SavedSessions: Codable, Sendable {
        let tasks: [TaskRecord]
        let projects: [ProjectInfo]
        let hosts: [HostSummary]
        let confirmedAt: UInt64
    }
    var state = PoolState()
    var cachedSessionsAt: UInt64?
    private var liveSessionsReceived = false
    private var saveViewsTask: Task<Void, Never>?
    var confirmedCache: PairedDeviceCache? {
        isPreview || state.subscriptionRequired ? nil : PairedDeviceCache(mode: client.mode)
    }
    var workspacePageHandoff: WorkspacePageHandoff?
    private var openPageTask: Task<Void, Never>?
    var selectedTab: IOSTab = .tasks
    var inspectedTaskIdentity: String?
    var pushTaskId: String?
    var nowSecs: UInt64 = UInt64(Date().timeIntervalSince1970)
    var isBusy = false
    var errorMessage: String?

    // Auth & Billing
    var cloudToken: String?
    var billing: CloudBillingStatus?
    var deviceAuth: DeviceAuthStartResponse?
    var isSigningIn = false

    // Push Registration
    var apnsTokenHex: String?
    var registeredDevice: RegisteredDevice?
    var pushError: String?

    let recorder: FlightRecorder
    let isPreview: Bool
    private let keychain = KeychainTokenStore()
    private let session: URLSession
    private var wsLoopTask: Task<Void, Never>?
    private var activeSocket: URLSessionWebSocketTask?
    private var refreshTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var authPollTask: Task<Void, Never>?
    private var authGeneration = UUID()
    private var inFlightCount = 0
    private var taskMutationGeneration: UInt64 = 0

    var isSignedIn: Bool {
        guard let cloudToken else { return false }
        return !cloudToken.isEmpty
    }

    var apnsEnvironment: String {
        Bundle.main.object(forInfoDictionaryKey: "VaporAPNSEnvironment") as? String == "development"
            ? "sandbox" : "production"
    }

    var client: VaporClient {
        let mode: RelayConnectionMode = .cloudRelay(
            baseURL: RelayConnectionMode.defaultCloudRelayURL,
            token: cloudToken ?? ""
        )
        return VaporClient(mode: mode, session: session)
    }

    init() {
        self.isPreview = false
        let config = URLSessionConfiguration.default
        // Fail fast offline: waiting for connectivity holds the request (and the busy
        // spinner) until the resource timeout, which defaults to seven days.
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: config)
        self.recorder = FlightRecorder(logFileURL: FlightRecorder.defaultLogFileURL())
        self.cloudToken = KeychainTokenStore().load()
        let expectedToken = self.cloudToken
        if let cache = self.confirmedCache {
            Task { [weak self] in
                guard let rows = await cache.load(SavedSessions.self, name: "sessions"), let self,
                      self.cloudToken == expectedToken, !self.liveSessionsReceived, !self.state.subscriptionRequired else { return }
                self.state.tasks = rows.tasks
                self.state.hosts = rows.hosts
                self.state.projects = rows.projects
                self.cachedSessionsAt = rows.confirmedAt
            }
        }
        self.recorder.record(level: .info, event: "ios_app_initialized", detail: "signedIn=\(self.cloudToken != nil)")
    }

    #if DEBUG
    init(preview scenario: IOSPreviewScenario) {
        self.isPreview = true
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [IOSPreviewNetworkBlocker.self]
        self.session = URLSession(configuration: config)
        self.recorder = FlightRecorder()
        self.cloudToken = nil
        IOSPreview.configure(self, scenario: scenario)
    }
    #endif

    // MARK: - Lifecycle

    func handleSceneBecameActive() {
        guard !isPreview else { return }
        nowSecs = UInt64(Date().timeIntervalSince1970)
        startTickTimer()
        guard isSignedIn else { return }
        if wsLoopTask == nil {
            start()
        } else {
            refreshAll()
        }
        Task { [weak self] in
            await self?.refreshBilling()
            await self?.registerPushTokenIfReady()
        }
    }

    func handleSceneDidEnterBackground() {
        stopTickTimer()
        stopConnection()
    }

    func start() {
        guard !isPreview else { return }
        guard isSignedIn, wsLoopTask == nil else { return }
        wsLoopTask = Task { [weak self] in
            await self?.runWebSocketLoop()
        }
        refreshAll()
    }

    func reconnect() {
        errorMessage = nil
        stopConnection()
        PoolReducer.markDisconnected(state: &state)
        if isSignedIn { start() }
    }

    private func stopConnection() {
        wsLoopTask?.cancel()
        activeSocket?.cancel(with: .goingAway, reason: nil)
        wsLoopTask = nil
        activeSocket = nil
        refreshTask?.cancel()
        refreshTask = nil
        taskMutationGeneration &+= 1
    }

    // MARK: - Sign In / Sign Out (`vapor.town`)

    func startSignIn() async -> URL? {
        guard !isPreview else { return nil }
        cancelSignIn()
        let generation = authGeneration
        isSigningIn = true
        errorMessage = nil

        do {
            let startResp = try await client.startDeviceAuth(deviceName: UIDevice.current.name, kind: "ios")
            guard !Task.isCancelled, authGeneration == generation else { return nil }
            deviceAuth = startResp
            recorder.record(level: .info, event: "ios_auth_started")
            let interval = max(2, startResp.interval)
            let deadline = Date(timeIntervalSince1970: Double(startResp.expiresAtMs) / 1_000)
            authPollTask = Task { [weak self] in
                await self?.pollAuthLoop(
                    deviceCode: startResp.deviceCode,
                    intervalSecs: interval,
                    deadline: deadline,
                    generation: generation
                )
            }
            return startResp.preferredVerificationURL
        } catch {
            guard authGeneration == generation, !Task.isCancelled else { return nil }
            isSigningIn = false
            deviceAuth = nil
            errorMessage = error.localizedDescription
            recorder.record(level: .error, event: "ios_auth_start_failed", detail: error.localizedDescription)
            return nil
        }
    }

    func cancelSignIn() {
        authGeneration = UUID()
        authPollTask?.cancel()
        authPollTask = nil
        isSigningIn = false
        deviceAuth = nil
    }

    private func clearConfirmedViews() {
        saveViewsTask?.cancel()
        if !isPreview { PairedDeviceCache(mode: client.mode)?.clear() }
        cachedSessionsAt = nil
        liveSessionsReceived = false
    }

    private func confirmSessions() {
        guard let cache = confirmedCache else { return }
        liveSessionsReceived = true
        cachedSessionsAt = nil
        saveViewsTask?.cancel()
        let saved = SavedSessions(tasks: state.tasks, projects: state.projects, hosts: state.hosts, confirmedAt: nowSecs)
        saveViewsTask = Task {
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            cache.save(saved, name: "sessions")
        }
    }

    func signOut() {
        clearConfirmedViews()
        inspectedTaskIdentity = nil
        pushTaskId = nil
        guard !isPreview else {
            cloudToken = nil
            billing = nil
            registeredDevice = nil
            state = PoolState()
            errorMessage = nil
            return
        }
        cancelSignIn()
        stopConnection()
        if let token = cloudToken {
            let previousClient = client
            Task { [weak self] in
                do { try await previousClient.revokeCurrentDevice(token: token) }
                catch {
                    self?.pushError = "Device sign-out could not reach vapor.town. Revoke this device from your account when you reconnect."
                }
            }
        }
        UIApplication.shared.unregisterForRemoteNotifications()
        keychain.delete()
        cloudToken = nil
        billing = nil
        registeredDevice = nil
        state = PoolState()
        errorMessage = nil
        recorder.record(level: .info, event: "ios_signed_out")
    }

    func refreshBilling() async {
        guard !isPreview else { return }
        guard let token = cloudToken, !token.isEmpty else {
            billing = nil
            return
        }
        do {
            let status = try await client.fetchBillingStatus(token: token)
            guard cloudToken == token, !Task.isCancelled else { return }
            billing = status
            if status.subscriptionRequired {
                clearConfirmedViews()
                let url = status.upgradeUrl.flatMap(URL.init(string:)) ?? RelayConnectionMode.defaultPricingURL
                PoolReducer.markSubscriptionRequired(state: &state, upgradeURL: url)
            } else {
                PoolReducer.clearSubscriptionRequired(state: &state)
            }
        } catch VaporClientError.unauthorized {
            if cloudToken == token { signOut() }
        } catch {
            recorder.record(level: .warn, event: "ios_billing_failed", detail: error.localizedDescription)
        }
    }

    private func pollAuthLoop(deviceCode: String, intervalSecs: Int, deadline: Date, generation: UUID) async {
        var currentInterval = intervalSecs
        while !Task.isCancelled && authGeneration == generation && Date() < deadline {
            try? await Task.sleep(for: .seconds(currentInterval))
            if Task.isCancelled { return }
            do {
                let poll = try await client.pollDeviceAuth(deviceCode: deviceCode)
                guard !Task.isCancelled, authGeneration == generation else { return }
                switch poll.status {
                case "approved", "complete", "authorized":
                    if let token = poll.accessToken, !token.isEmpty {
                        try keychain.save(token: token)
                        cloudToken = token
                        isSigningIn = false
                        deviceAuth = nil
                        recorder.record(level: .info, event: "ios_auth_approved")
                        await refreshBilling()
                        guard !Task.isCancelled, authGeneration == generation, cloudToken == token else { return }
                        await registerPushTokenIfReady()
                        guard !Task.isCancelled, authGeneration == generation, cloudToken == token else { return }
                        start()
                        return
                    }
                case "slow_down":
                    currentInterval = min(30, currentInterval + 5)
                case "expired", "denied":
                    isSigningIn = false
                    deviceAuth = nil
                    errorMessage = poll.error ?? "Sign-in \(poll.status)."
                    return
                default:
                    continue
                }
            } catch {
                guard !Task.isCancelled, authGeneration == generation else { return }
                if case VaporClientError.httpError(let statusCode, _) = error,
                   statusCode == 404 || statusCode == 410 {
                    isSigningIn = false
                    deviceAuth = nil
                    errorMessage = error.localizedDescription
                    return
                }
                recorder.record(level: .warn, event: "ios_auth_poll_error", detail: error.localizedDescription)
            }
        }
        if !Task.isCancelled, authGeneration == generation {
            isSigningIn = false
            deviceAuth = nil
            errorMessage = "Sign-in timed out. Please try again."
        }
    }

    // MARK: - APNs Push Registration

    func handleAPNsDeviceToken(_ hexToken: String) {
        apnsTokenHex = hexToken
        pushError = nil
        recorder.record(level: .info, event: "apns_token_received", detail: String(hexToken.suffix(8)))
        Task { [weak self] in
            await self?.registerPushTokenIfReady()
        }
    }

    func handlePushRegistrationError(_ message: String) {
        pushError = message
        recorder.record(level: .warn, event: "apns_registration_error", detail: message)
    }

    func openWorkspaceURL(_ url: URL) {
        guard !isPreview, isSignedIn, !state.subscriptionRequired, let link = WorkspacePageLink(url) else { return }
        openPageTask?.cancel()
        let target = client
        openPageTask = Task { @MainActor [weak self] in
            guard let self, await target.canOpenWorkspaceLink(link, knownHosts: self.state.hosts),
                  !Task.isCancelled, target.mode == self.client.mode, !self.state.subscriptionRequired else { return }
            if let host = link.hostID { self.selectHost(host) }
            self.workspacePageHandoff = WorkspacePageHandoff(link: link, mode: target.mode)
            self.selectedTab = .forum
        }
    }

    func handlePushRoute(_ route: PushRoute) {
        selectedTab = route.destination == .pool ? .pool : .tasks
        state.selectedHostId = route.hostId
        pushTaskId = route.taskId
        refreshAll()
    }

    func registerPushTokenIfReady() async {
        guard !isPreview else { return }
        guard let token = cloudToken, !token.isEmpty,
              let apnsTokenHex, !apnsTokenHex.isEmpty else {
            return
        }
        do {
            let device = try await client.registerPushToken(
                apnsToken: apnsTokenHex,
                environment: apnsEnvironment,
                token: token
            )
            guard cloudToken == token, !Task.isCancelled else { return }
            registeredDevice = device
            pushError = nil
            recorder.record(level: .info, event: "apns_token_registered", detail: device.id)
        } catch {
            pushError = error.localizedDescription
            recorder.record(level: .warn, event: "apns_register_failed", detail: error.localizedDescription)
        }
    }

    // MARK: - WebSocket & Relay Actions

    private func runWebSocketLoop() async {
        var attempt = 0
        let decoder = JSONDecoder()

        while !Task.isCancelled {
            guard isSignedIn else { return }
            let activeClient = client
            guard let socket = try? activeClient.makeWebSocketTask() else {
                PoolReducer.markDisconnected(state: &state)
                return
            }

            if attempt == 0 {
                PoolReducer.markConnecting(state: &state)
            }

            activeSocket = socket
            let connectStart = Date()
            var receivedMessage = false
            socket.resume()
            let heartbeat = VaporClient.startHeartbeat(on: socket)
            defer { heartbeat.cancel() }

            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    // Action errors stay until the person acts; only one caused by the
                    // relay being unreachable clears once updates flow again.
                    if !receivedMessage, let shown = errorMessage, shown == connectionErrorMessage {
                        errorMessage = nil
                        connectionErrorMessage = nil
                    }
                    receivedMessage = true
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
                        if case .taskUpdated = event { taskMutationGeneration &+= 1 }
                        if case .taskRemoved = event { taskMutationGeneration &+= 1 }
                        var shouldRefresh = false
                        if case .snapshot = event {
                            shouldRefresh = true
                        } else if case .connected = state.connection {
                            // Already connected
                        } else {
                            PoolReducer.markConnected(state: &state)
                            shouldRefresh = true
                        }
                        let now = UInt64(Date().timeIntervalSince1970)
                        let eventHost = PoolEventOrigin.hostId(in: data)
                        guard !state.subscriptionRequired else { continue }
                        _ = PoolReducer.reduce(state: &state, event: event, nowSecs: now, hostId: eventHost)
                        switch event {
                        case .snapshot, .taskUpdated, .taskRemoved: confirmSessions()
                        default: break
                        }
                        if shouldRefresh {
                            refreshAll()
                        }
                    }
                }
            } catch {
                socket.cancel(with: .abnormalClosure, reason: nil)
                if Task.isCancelled { return }
                if activeSocket === socket {
                    activeSocket = nil
                }
                if receivedMessage, Date().timeIntervalSince(connectStart) > 30 {
                    attempt = 0
                }
                attempt += 1
                await refreshBilling()
                guard isSignedIn, !Task.isCancelled else { return }
                let delay = PoolReducer.markReconnecting(state: &state, attempt: attempt)
                recorder.record(level: .warn, event: "ios_ws_disconnected", detail: "attempt=\(attempt)")
                try? await Task.sleep(for: .seconds(delay * Double.random(in: 0.8...1.2)))
            }
        }
    }

    func refreshAll() {
        guard !isPreview else { return }
        guard isSignedIn else { return }
        refreshTask?.cancel()
        let activeClient = client
        let startGeneration = taskMutationGeneration
        refreshTask = Task { [weak self] in
            guard let self else { return }
            async let snapshotRes: Result<PoolSnapshot, Error> = {
                do { return .success(try await activeClient.fetchSnapshot()) } catch { return .failure(error) }
            }()
            async let tasksRes: Result<[TaskRecord], Error> = {
                do { return .success(try await activeClient.fetchTasks()) } catch { return .failure(error) }
            }()
            async let projectsRes: Result<[ProjectInfo], Error> = {
                do { return .success(try await activeClient.fetchProjects()) } catch { return .failure(error) }
            }()
            async let hostsRes: Result<[HostSummary], Error> = {
                do { return .success(try await activeClient.fetchHosts()) } catch { return .failure(error) }
            }()

            let (snap, tasks, projects, hosts) = await (snapshotRes, tasksRes, projectsRes, hostsRes)
            guard !Task.isCancelled else { return }

            guard self.client.mode == activeClient.mode else { return }
            let errors = [snap.failureError, tasks.failureError, projects.failureError, hosts.failureError].compactMap { $0 }
            if errors.contains(where: { if case VaporClientError.unauthorized = $0 { true } else { false } }) {
                self.signOut()
                return
            }
            for err in errors {
                if case VaporClientError.subscriptionRequired(let url, _) = err {
                    self.clearConfirmedViews()
                    PoolReducer.markSubscriptionRequired(state: &self.state, upgradeURL: url)
                    return
                }
            }
            guard !self.state.subscriptionRequired else { return }

            if case .success(let snapshot) = snap {
                let now = UInt64(Date().timeIntervalSince1970)
                _ = PoolReducer.reduce(state: &self.state, event: .snapshot(snapshot), nowSecs: now)
            }
            if case .success(let list) = tasks, self.taskMutationGeneration == startGeneration {
                PoolReducer.setTasks(state: &self.state, tasks: list)
            }
            if case .success(let list) = projects {
                PoolReducer.setProjects(state: &self.state, projects: list)
            }
            if case .success(let list) = hosts {
                PoolReducer.setHosts(state: &self.state, hosts: list)
            }
            if case .success = tasks, self.taskMutationGeneration == startGeneration { self.confirmSessions() }
        }
    }

    func selectHost(_ hostId: String?) {
        PoolReducer.selectHost(state: &state, hostId: hostId)
    }

    func dispatchTask(
        prompt: String,
        project: String?,
        hostId: String?,
        provider: ProviderKind
    ) async -> Bool {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        beginBusy()
        defer { endBusy() }
        do {
            let req = DispatchRequest(
                prompt: trimmed,
                project: project,
                cwd: nil,
                provider: provider,
                hostId: hostId
            )
            let resp = try await client.dispatchTask(req)
            taskMutationGeneration &+= 1
            let now = UInt64(Date().timeIntervalSince1970)
            _ = PoolReducer.reduce(state: &state, event: .taskUpdated(resp.task), nowSecs: now)
            refreshAll()
            return true
        } catch {
            handleActionError(error)
            return false
        }
    }

    func dismissTask(_ task: TaskRecord) async {
        beginBusy()
        defer { endBusy() }
        do {
            let resp = try await client.dismissTask(id: task.id, hostId: task.hostId)
            if resp.dismissed {
                taskMutationGeneration &+= 1
                let now = UInt64(Date().timeIntervalSince1970)
                PoolReducer.removeDismissedTask(state: &state, taskId: task.id, hostId: task.hostId, nowSecs: now)
            }
        } catch {
            handleActionError(error)
        }
    }

    func probeNow() async {
        beginBusy()
        defer { endBusy() }
        // "All Macs" probes every online Mac; the relay would otherwise pick one.
        let targets: [String?] = state.selectedHostId.map { [$0] } ?? {
            let online = state.hosts.filter(\.online).map { Optional($0.hostId) }
            return online.isEmpty ? [nil] : online
        }()
        var firstError: Error?
        for hostId in targets {
            do {
                try await client.probeNow(hostId: hostId)
            } catch {
                firstError = firstError ?? error
                if case VaporClientError.unauthorized = error { break }
                if case VaporClientError.subscriptionRequired = error { break }
            }
        }
        refreshAll()
        if let firstError {
            handleActionError(firstError)
        }
    }

    func holdAccount(id: String, hostId: String? = nil) async {
        beginBusy()
        defer { endBusy() }
        do {
            try await client.holdAccount(id: id, reason: "Held from Vapor iOS", hostId: hostId ?? state.selectedHostId)
            refreshAll()
        } catch {
            handleActionError(error)
        }
    }

    func unholdAccount(id: String, hostId: String? = nil) async {
        beginBusy()
        defer { endBusy() }
        do {
            try await client.unholdAccount(id: id, hostId: hostId ?? state.selectedHostId)
            refreshAll()
        } catch {
            handleActionError(error)
        }
    }

    func claimReset(accountId: String, hostId: String? = nil) async -> URL? {
        beginBusy()
        defer { endBusy() }
        do {
            let resp = try await client.claimReset(accountId: accountId, hostId: hostId ?? state.selectedHostId)
            refreshAll()
            if !["restored", "submitted"].contains(resp.status),
               let raw = resp.claimUrl,
               let url = URL(string: raw) {
                return url
            }
            if let reason = resp.reason, !reason.isEmpty, !["restored", "submitted"].contains(resp.status) {
                errorMessage = reason
            }
            return nil
        } catch {
            handleActionError(error)
            return nil
        }
    }

    func diagnosticsJSON() -> String {
        let connectionSummary: String = switch state.connection {
        case .disconnected: "disconnected"
        case .connecting: "connecting"
        case .connected(let hasSnap): hasSnap ? "connected" : "connected_awaiting_snapshot"
        case .reconnecting(let attempt, _): "reconnecting(attempt: \(attempt))"
        }
        let snapshot = DiagnosticsSnapshot(
            capturedAtSecs: UInt64(Date().timeIntervalSince1970),
            daemonURL: RelayConnectionMode.defaultCloudRelayURL.absoluteString,
            browserURL: "n/a",
            connectionState: connectionSummary,
            accountCount: state.accounts.count,
            readyAccountCount: state.accounts.filter { $0.readiness.isReady }.count,
            activeTaskCount: state.tasks.filter { $0.state.isActive }.count,
            totalTaskCount: state.tasks.count,
            browserSummary: "ios_client",
            errorMessage: errorMessage,
            recentEvents: recorder.recent(limit: FlightRecorder.defaultMaxEvents)
        )
        if let data = try? snapshot.prettyJSONData(),
           let json = String(data: data, encoding: .utf8) {
            return json
        }
        return "{}"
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

    @discardableResult
    func handleReadAccessError(_ error: Error) -> Bool {
        switch error {
        case VaporClientError.subscriptionRequired, VaporClientError.unauthorized:
            handleActionError(error)
            return true
        default: return false
        }
    }

    private func handleActionError(_ error: Error) {
        if case VaporClientError.subscriptionRequired(let upgradeURL, let message) = error {
            clearConfirmedViews()
            PoolReducer.markSubscriptionRequired(state: &state, upgradeURL: upgradeURL)
            errorMessage = message ?? error.localizedDescription
        } else if case VaporClientError.unauthorized = error {
            signOut()
        } else {
            errorMessage = error.localizedDescription
            connectionErrorMessage = error is URLError ? errorMessage : nil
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
}

private extension Result {
    var failureError: Failure? {
        if case .failure(let err) = self { return err }
        return nil
    }
}
