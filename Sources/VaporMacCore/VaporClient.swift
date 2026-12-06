import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Typed errors returned by `VaporClient` for local `vapord` and `vapor.town` Cloud Relay requests.
public enum VaporClientError: Error, Equatable, LocalizedError, Sendable {
    case invalidURL
    case invalidResponse
    case unauthorized
    case subscriptionRequired(upgradeURL: URL?, message: String?)
    case conflict(activeSessions: UInt32)
    case httpError(statusCode: Int, message: String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid Vapor endpoint URL."
        case .invalidResponse:
            return "Invalid response from server."
        case .unauthorized:
            return "Sign-in expired. Please sign in to vapor.town again."
        case .subscriptionRequired(_, let message):
            return message ?? "Vapor Pro ($10/mo) is required for Cloud Relay access."
        case .conflict(let activeSessions):
            return "Account has \(activeSessions) active session\(activeSessions == 1 ? "" : "s")."
        case .httpError(let statusCode, let message):
            return message.isEmpty ? "Server returned HTTP \(statusCode)." : message
        }
    }
}

/// Platform-neutral HTTP & WebSocket client for local `vapord` and `vapor.town` Cloud Relay.
public struct VaporClient: Sendable {
    public let mode: RelayConnectionMode
    public let cloudBaseURL: URL
    #if os(macOS) || os(iOS)
    private let session: URLSession
    #endif

    #if os(macOS) || os(iOS)
    public init(
        mode: RelayConnectionMode,
        cloudBaseURL: URL = RelayConnectionMode.defaultCloudBaseURL,
        session: URLSession? = nil
    ) {
        self.mode = mode
        self.cloudBaseURL = cloudBaseURL
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.waitsForConnectivity = false
            config.timeoutIntervalForRequest = 15
            self.session = URLSession(configuration: config)
        }
    }
    #else
    public init(
        mode: RelayConnectionMode,
        cloudBaseURL: URL = RelayConnectionMode.defaultCloudBaseURL
    ) {
        self.mode = mode
        self.cloudBaseURL = cloudBaseURL
    }
    #endif

    // MARK: - Pure Request Builders (Linux + macOS + iOS)

    /// Joins `path` (e.g. `"/v1/tasks"`) onto `baseURL` without losing base path prefixes like `"/api/relay"`.
    public static func joinURL(baseURL: URL, path: String, queryItems: [URLQueryItem] = []) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let basePath = components.path.hasSuffix("/")
            ? String(components.path.dropLast())
            : components.path
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        components.path = basePath + normalizedPath
        if !queryItems.isEmpty {
            components.queryItems = queryItems
            // Both Axum and URLSearchParams decode a literal plus in a query as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url
    }

    public static func encodePathSegment(_ segment: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    /// Builds a REST URL targeting either the local `vapord` daemon or `vapor.town` Cloud Relay.
    public func buildURL(path: String, queryItems: [URLQueryItem] = []) -> URL? {
        guard let baseURL = mode.httpBaseURL else { return nil }
        return Self.joinURL(baseURL: baseURL, path: path, queryItems: queryItems)
    }

    /// Builds a `URLRequest` with automatic `Authorization: Bearer <token>` injection in Cloud Relay mode.
    public func buildRequest(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil
    ) throws -> URLRequest {
        guard let url = buildURL(path: path, queryItems: queryItems) else {
            throw VaporClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = mode.bearerToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// Builds the WebSocket upgrade `URLRequest` (`/v1/events` or `/api/relay/v1/events`) with Bearer auth when in Cloud Relay mode.
    public func buildWebSocketRequest() throws -> URLRequest {
        guard let wsURL = mode.wsEventsURL else {
            throw VaporClientError.invalidURL
        }
        var request = URLRequest(url: wsURL)
        if let token = mode.bearerToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// Builds a `URLRequest` against `vapor.town` Cloud Auth / Billing / Device APIs.
    public func buildCloudRequest(
        method: String,
        path: String,
        bearerToken: String? = nil,
        body: Data? = nil
    ) throws -> URLRequest {
        guard RelayConnectionMode.isSecureCloudURL(cloudBaseURL),
              let url = Self.joinURL(baseURL: cloudBaseURL, path: path) else {
            throw VaporClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = bearerToken ?? mode.bearerToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// Classifies non-2xx HTTP responses, detecting `401`, `402 Payment Required`, and `409 Conflict`.
    public static func classifyHTTPError(statusCode: Int, data: Data) -> VaporClientError {
        let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let nestedError = payload?["error"] as? [String: Any]
        let message = payload?["message"] as? String
            ?? nestedError?["message"] as? String
            ?? payload?["error"] as? String
        if statusCode == 401 {
            return .unauthorized
        }
        if statusCode == 402 {
            let rawURL = payload?["upgrade_url"] as? String ?? payload?["upgradeUrl"] as? String
            let upgradeURL = rawURL.flatMap(URL.init(string:)) ?? RelayConnectionMode.defaultPricingURL
            return .subscriptionRequired(upgradeURL: upgradeURL, message: message)
        }
        if statusCode == 409,
           let conflict = try? JSONDecoder().decode(DeleteAccountConflict.self, from: data) {
            return .conflict(activeSessions: conflict.activeSessions)
        }
        let rawMsg = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return .httpError(statusCode: statusCode, message: message ?? rawMsg)
    }

    public func buildStartDeviceAuthRequest(deviceName: String, kind: String, hostId: String? = nil) throws -> URLRequest {
        struct Body: Encodable { let deviceName: String; let kind: String; let hostId: String? }
        return try buildCloudRequest(
            method: "POST", path: "/api/device/start", bearerToken: "",
            body: JSONEncoder().encode(Body(deviceName: deviceName, kind: kind, hostId: hostId))
        )
    }

    public func buildPollDeviceAuthRequest(deviceCode: String) throws -> URLRequest {
        struct Body: Encodable { let deviceCode: String }
        return try buildCloudRequest(
            method: "POST", path: "/api/device/poll", bearerToken: "",
            body: JSONEncoder().encode(Body(deviceCode: deviceCode))
        )
    }

    private func hostQuery(_ hostId: String?) -> [URLQueryItem] {
        hostId.map { [URLQueryItem(name: "host_id", value: $0)] } ?? []
    }

    // MARK: - Pure Request Builders for ML, Forum, Blobs & D1/R2 Sync (Linux + macOS + iOS)

    public func buildMLTranscribeRequest(_ payload: MLTranscribeRequest) throws -> URLRequest {
        try buildMLRequest("transcribe", payload)
    }

    public func buildMLEmbedRequest(_ payload: MLEmbedRequest) throws -> URLRequest {
        try buildMLRequest("embed", payload)
    }

    public func buildMLDecideRequest(_ payload: MLDecideRequest) throws -> URLRequest {
        try buildMLRequest("decide", payload)
    }

    public func buildMLCompleteRequest(_ payload: MLCompleteRequest) throws -> URLRequest {
        try buildMLRequest("complete", payload)
    }

    public func buildMLIconRequest(_ payload: MLIconRequest) throws -> URLRequest {
        try buildMLRequest("icon", payload)
    }

    private func buildMLRequest<T: Encodable>(_ operation: String, _ payload: T) throws -> URLRequest {
        var request = try buildRequest(method: "POST", path: "/v1/ml/" + operation, body: JSONEncoder().encode(payload))
        // The first Clef request also compiles its Core ML packages on this device.
        request.timeoutInterval = operation == "decide" || operation == "complete" ? 180 : 60
        return request
    }

    public func buildWorkspacePageRequest(_ page: InstalledWorkspacePage, hostId: String? = nil) throws -> URLRequest {
        _ = try InstalledWorkspacePage.checked([page])
        guard !mode.isCloudRelay || hostId?.isEmpty == false else { throw VaporClientError.invalidURL }
        return try buildRequest(method: "GET", path: "/v1/ui/pages/" + page.id,
            queryItems: hostQuery(hostId) + [URLQueryItem(name: "plugin_id", value: page.pluginId)])
    }

    public func buildSessionHistoryRequest(hostId: String?, query: String, before: SessionHistoryCursor?) throws -> URLRequest {
        guard !mode.isCloudRelay || hostId?.isEmpty == false, query.utf8.count <= 256, before?.isValid != false else {
            throw VaporClientError.invalidURL
        }
        var items = hostQuery(hostId) + [URLQueryItem(name: "limit", value: "25")]
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if let before {
            items.append(URLQueryItem(name: "before_updated_at", value: before.updatedAtSecs))
            items.append(URLQueryItem(name: "before_id", value: before.id))
        }
        return try buildRequest(method: "GET", path: "/v1/history/tasks", queryItems: items)
    }

    public func buildForumSnapshotRequest(project: String? = nil, hostId: String? = nil) throws -> URLRequest {
        var query = hostQuery(hostId)
        if let project, !project.isEmpty {
            query.append(URLQueryItem(name: "project", value: project))
        }
        return try buildRequest(method: "GET", path: "/v1/forum/snapshot", queryItems: query)
    }

    public func buildForumThreadsRequest(project: String? = nil, hostId: String? = nil) throws -> URLRequest {
        var query = hostQuery(hostId)
        if let project, !project.isEmpty {
            query.append(URLQueryItem(name: "project", value: project))
        }
        return try buildRequest(method: "GET", path: "/v1/forum/threads", queryItems: query)
    }

    public func buildForumPostCreateRequest(_ payload: ForumPostRequest, hostId: String? = nil) throws -> URLRequest {
        try buildRequest(
            method: "POST",
            path: "/v1/forum/posts",
            queryItems: hostQuery(hostId),
            body: JSONEncoder().encode(payload)
        )
    }

    public func buildForumAnswerQuestionRequest(
        questionId: String,
        payload: ForumAnswerRequest,
        hostId: String? = nil
    ) throws -> URLRequest {
        let encoded = Self.encodePathSegment(questionId)
        return try buildRequest(
            method: "POST",
            path: "/v1/forum/questions/\(encoded)/answer",
            queryItems: hostQuery(hostId),
            body: JSONEncoder().encode(payload)
        )
    }

    public func buildBlobFetchRequest(sha256: String, hostId: String? = nil) throws -> URLRequest {
        let clean = sha256.hasPrefix("sha256:") ? String(sha256.dropFirst("sha256:".count)) : sha256
        let encoded = Self.encodePathSegment(clean)
        var request = try buildRequest(method: "GET", path: "/v1/blobs/\(encoded)", queryItems: hostQuery(hostId))
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        return request
    }

    public func buildBlobUploadRequest(sha256: String, data: Data, mimeType: String = "image/png") throws -> URLRequest {
        let clean = sha256.hasPrefix("sha256:") ? String(sha256.dropFirst("sha256:".count)) : sha256
        let encoded = Self.encodePathSegment(clean)
        guard let url = buildURL(path: "/v1/blobs/\(encoded)") else {
            throw VaporClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.httpBody = data
        request.setValue(mimeType, forHTTPHeaderField: "Content-Type")
        if let token = mode.bearerToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    public func buildSyncPushRequest(_ payload: SyncPushRequest, token: String? = nil) throws -> URLRequest {
        try buildCloudRequest(
            method: "POST",
            path: "/api/relay/v1/sync/push",
            bearerToken: token,
            body: JSONEncoder().encode(payload)
        )
    }

    public func buildSyncPullRequest(_ payload: SyncPullRequest, token: String? = nil) throws -> URLRequest {
        try buildCloudRequest(
            method: "POST",
            path: "/api/relay/v1/sync/pull",
            bearerToken: token,
            body: JSONEncoder().encode(payload)
        )
    }

    public func buildSyncQuotaRequest(token: String? = nil) throws -> URLRequest {
        try buildCloudRequest(method: "GET", path: "/api/relay/v1/sync/quota", bearerToken: token)
    }

    // MARK: - Async Network Operations (macOS + iOS)

    #if os(macOS) || os(iOS)
    public func makeWebSocketTask() throws -> URLSessionWebSocketTask {
        let request = try buildWebSocketRequest()
        return session.webSocketTask(with: request)
    }

    /// Pings `socket` every `interval` and cancels it when a pong doesn't arrive within
    /// `timeout`, so a half-open connection (sleep, network change) surfaces as a receive
    /// error and reconnects instead of showing stale data as connected.
    public static func startHeartbeat(
        on socket: URLSessionWebSocketTask,
        interval: Duration = .seconds(30),
        timeout: Duration = .seconds(10)
    ) -> Task<Void, Never> {
        Task.detached {
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                if Task.isCancelled { return }
                let pong = PongFlag()
                socket.sendPing { error in if error == nil { pong.set() } }
                try? await Task.sleep(for: timeout)
                if Task.isCancelled { return }
                if !pong.isSet {
                    socket.cancel(with: .goingAway, reason: nil)
                    return
                }
            }
        }
    }

    public func fetchHealth() async throws -> HealthResponse {
        try await sendDecoded(method: "GET", path: "/v1/health")
    }

    public func fetchHosts() async throws -> [HostSummary] {
        try await sendDecoded(method: "GET", path: "/v1/hosts")
    }

    public func fetchSnapshot() async throws -> PoolSnapshot {
        try await sendDecoded(method: "GET", path: "/v1/snapshot")
    }

    public func fetchTasks() async throws -> [TaskRecord] {
        try await sendDecoded(method: "GET", path: "/v1/tasks")
    }

    public func fetchSessionHistory(hostId: String?, query: String, before: SessionHistoryCursor?) async throws -> SessionHistoryPage {
        let request = try buildSessionHistoryRequest(hostId: hostId, query: query, before: before)
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw VaporClientError.invalidResponse }
        let success = (200...299).contains(http.statusCode)
        let cap = success ? 512 * 1024 : 4096
        if success && response.expectedContentLength > cap { throw VaporClientError.invalidResponse }
        var data = Data()
        for try await byte in bytes {
            if data.count == cap {
                if success { throw VaporClientError.invalidResponse }
                break
            }
            data.append(byte)
        }
        guard success else { throw Self.classifyHTTPError(statusCode: http.statusCode, data: data) }
        let page = try JSONDecoder().decode(SessionHistoryPage.self, from: data)
        let ids = Set(page.tasks.map(\.id))
        guard page.tasks.count <= 25, ids.count == page.tasks.count, Set(page.previewIds).isSubset(of: ids),
              page.nextCursor?.isValid != false else { throw VaporClientError.invalidResponse }
        if let next = page.nextCursor, let before, !next.precedes(before) { throw VaporClientError.invalidResponse }
        return page
    }

    public func fetchProjects() async throws -> [ProjectInfo] {
        try await sendDecoded(method: "GET", path: "/v1/projects")
    }

    public func dispatchTask(_ request: DispatchRequest) async throws -> DispatchResponse {
        let body = try JSONEncoder().encode(request)
        return try await sendDecoded(method: "POST", path: "/v1/dispatch", body: body)
    }

    public func focusTask(id: String, hostId: String? = nil) async throws -> FocusTaskResponse {
        let encoded = Self.encodePathSegment(id)
        return try await sendDecoded(method: "POST", path: "/v1/tasks/\(encoded)/focus", queryItems: hostQuery(hostId))
    }

    public func dismissTask(id: String, hostId: String? = nil) async throws -> DismissTaskResponse {
        let encoded = Self.encodePathSegment(id)
        return try await sendDecoded(method: "DELETE", path: "/v1/tasks/\(encoded)", queryItems: hostQuery(hostId))
    }

    /// Names a session, or with `nil` hands its name back to the automatic namer. Needs a
    /// daemon at 0.5 or newer; an older one answers 404 or 405.
    public func renameTask(id: String, title: String?, hostId: String? = nil) async throws -> TaskRecord {
        let encoded = Self.encodePathSegment(id)
        let body = try JSONEncoder().encode(RenameTaskRequest(title: title))
        return try await sendDecoded(
            method: "POST",
            path: "/v1/tasks/\(encoded)/rename",
            queryItems: hostQuery(hostId),
            body: body
        )
    }

    public func fetchPlugins() async throws -> [PluginInfo] {
        try await sendDecoded(method: "GET", path: "/v1/plugins")
    }

    /// Asks the daemon to read its extensions folder again. Needs a daemon at 0.5 or newer.
    public func reloadPlugins() async throws -> [PluginInfo] {
        try await sendDecoded(method: "POST", path: "/v1/plugins/reload")
    }

    public func probeNow(hostId: String? = nil) async throws {
        _ = try await probeSnapshot(hostId: hostId, timeoutInterval: 15)
    }

    /// Some daemons return their refreshed pool directly; others publish it on the event stream.
    public func probeSnapshot(hostId: String? = nil, timeoutInterval: TimeInterval = 45) async throws -> PoolSnapshot? {
        var request = try buildRequest(method: "POST", path: "/v1/probe", queryItems: hostQuery(hostId))
        request.timeoutInterval = timeoutInterval
        let data = try await executeRaw(request)
        return try? JSONDecoder().decode(PoolSnapshot.self, from: data)
    }

    public func claimReset(accountId: String, hostId: String? = nil) async throws -> ClaimResetResponse {
        let encoded = Self.encodePathSegment(accountId)
        return try await sendDecoded(method: "POST", path: "/v1/accounts/\(encoded)/claim-reset", queryItems: hostQuery(hostId))
    }

    public func importLocalAccounts() async throws -> ImportAccountsResponse {
        try await sendDecoded(method: "POST", path: "/v1/accounts/import")
    }

    public func holdAccount(id: String, reason: String? = nil, hostId: String? = nil) async throws {
        let encoded = Self.encodePathSegment(id)
        let body = try JSONEncoder().encode(HoldAccountRequest(reason: reason))
        _ = try await sendRaw(method: "POST", path: "/v1/accounts/\(encoded)/hold", queryItems: hostQuery(hostId), body: body)
    }

    public func unholdAccount(id: String, hostId: String? = nil) async throws {
        let encoded = Self.encodePathSegment(id)
        _ = try await sendRaw(method: "POST", path: "/v1/accounts/\(encoded)/unhold", queryItems: hostQuery(hostId))
    }

    public func removeAccount(id: String, force: Bool = false, hostId: String? = nil) async throws -> DeleteAccountResponse {
        let encoded = Self.encodePathSegment(id)
        let query = hostQuery(hostId) + (force ? [URLQueryItem(name: "force", value: "true")] : [])
        return try await sendDecoded(method: "DELETE", path: "/v1/accounts/\(encoded)", queryItems: query)
    }

    public func addAccount(_ record: AccountRecord) async throws {
        let body = try JSONEncoder().encode(record)
        _ = try await sendRaw(method: "POST", path: "/v1/accounts", body: body)
    }

    // MARK: - vapor.town Cloud Auth, Billing & APNs Push Registration

    public func startDeviceAuth(deviceName: String, kind: String, hostId: String? = nil) async throws -> DeviceAuthStartResponse {
        let request = try buildStartDeviceAuthRequest(deviceName: deviceName, kind: kind, hostId: hostId)
        return try await executeDecoded(request)
    }

    public func pollDeviceAuth(deviceCode: String) async throws -> DeviceAuthPollResponse {
        let request = try buildPollDeviceAuthRequest(deviceCode: deviceCode)
        return try await executeDecoded(request)
    }

    public func revokeCurrentDevice(token: String) async throws {
        let request = try buildCloudRequest(method: "DELETE", path: "/api/device/current", bearerToken: token)
        _ = try await executeRaw(request)
    }

    public func fetchBillingStatus(token: String? = nil) async throws -> CloudBillingStatus {
        let request = try buildCloudRequest(
            method: "GET",
            path: "/api/billing/status",
            bearerToken: token
        )
        return try await executeDecoded(request)
    }

    public func registerPushToken(
        apnsToken: String,
        environment: String,
        token: String? = nil
    ) async throws -> RegisteredDevice {
        let payload = PushTokenRegistrationRequest(
            apnsToken: apnsToken,
            environment: environment
        )
        let body = try JSONEncoder().encode(payload)
        let request = try buildCloudRequest(
            method: "POST",
            path: "/api/devices/push-token",
            bearerToken: token,
            body: body
        )
        return try await executeDecoded(request)
    }

    // MARK: - Local ML, Forum, Content-Addressed Blobs & Per-User D1 Sync

    public func mlTranscribe(_ payload: MLTranscribeRequest) async throws -> MLTranscribeResponse {
        try await executeDecoded(buildMLTranscribeRequest(payload))
    }

    public func mlEmbed(_ payload: MLEmbedRequest) async throws -> MLEmbedResponse {
        try await executeDecoded(buildMLEmbedRequest(payload))
    }

    public func mlDecide(_ payload: MLDecideRequest) async throws -> MLDecideResponse {
        try await executeDecoded(buildMLDecideRequest(payload))
    }

    public func mlComplete(_ payload: MLCompleteRequest) async throws -> MLCompleteResponse {
        try await executeDecoded(buildMLCompleteRequest(payload))
    }

    public func mlGenerateIcon(_ payload: MLIconRequest) async throws -> MLIconResponse {
        try await executeDecoded(buildMLIconRequest(payload))
    }

    public func installedWorkspacePages(hostId: String? = nil) async throws -> [InstalledWorkspacePage] {
        if mode.isCloudRelay && hostId?.isEmpty != false { throw VaporClientError.invalidURL }
        let response: [InstalledWorkspacePage] = try await executeDecoded(buildRequest(method: "GET", path: "/v1/ui/pages", queryItems: hostQuery(hostId)))
        return try InstalledWorkspacePage.checked(response)
    }

    public func workspacePage(_ page: InstalledWorkspacePage, hostId: String? = nil) async throws -> VaporViewNode {
        let wire: JSONValue = try await executeDecoded(buildWorkspacePageRequest(page, hostId: hostId))
        guard let node = VaporAppCoreBridge.nativeSlot(wire, task: nil) else { throw WorkspacePageError.invalid }
        return node
    }

    public func sessionSlots(ids: [String], slots: [VaporSlotId], hostId: String?) async throws -> [String: [String: JSONValue]] {
        if mode.isCloudRelay && hostId?.isEmpty != false { throw VaporClientError.invalidURL }
        let data = try JSONEncoder().encode(["ids": ids, "slots": slots.map(\.rawValue)])
        return try await executeDecoded(buildRequest(method: "POST", path: "/v1/ui/session-slots", queryItems: hostQuery(hostId), body: data))
    }

    public func registry(hostId: String?) async throws -> [RegistryPackage] {
        let index: RegistryIndex = try await executeDecoded(buildRequest(method: "GET", path: "/v1/registry", queryItems: hostQuery(hostId)))
        guard index.schema == 1 else { throw RegistryError.version }
        return index.packages
    }

    public func registryBlob(_ package: RegistryPackage, hostId: String?) async throws -> Data {
        struct Blob: Decodable { let sha256: String; let bytes: Int64; let publisher: String; let encoding: String; let data: String }
        try package.validate()
        if mode.isCloudRelay && hostId == nil { throw RegistryError.mismatchedPackage }
        let response: Blob = try await executeDecoded(buildRequest(method: "GET",
            path: "/v1/registry/blobs/" + package.sha256 + ".vpkg", queryItems: hostQuery(hostId)))
        guard response.sha256 == package.sha256, response.bytes == package.bytes, response.publisher == package.publisher,
              response.encoding == "base64", response.data.utf8.count <= 699_052,
              let bytes = Data(base64Encoded: response.data), bytes.count == package.bytes else { throw RegistryError.mismatchedPackage }
        return bytes
    }

    public func previewPackage(_ package: RegistryPackage, hostId: String?) async throws -> RegistryPreview {
        let payload = ["id": package.id, "version": package.version, "sha256": package.sha256]
        let preview: RegistryPreview = try await executeDecoded(buildRequest(method: "POST", path: "/v1/registry/preview",
            queryItems: hostQuery(hostId), body: JSONEncoder().encode(payload)))
        guard package.matches(preview) else { throw RegistryError.mismatchedPackage }
        _ = try preview.grants()
        return preview
    }

    public func installApprovedPackage(_ preview: RegistryPreview, hostId: String?) async throws {
        _ = try preview.grants()
        let payload: [String: JSONValue] = ["id": .string(preview.id), "version": .string(preview.version),
            "sha256": .string(preview.sha256), "approval_token": .string(preview.approvalToken), "approve_permissions": true]
        let result: RegistryPreview = try await executeDecoded(buildRequest(method: "POST", path: "/v1/registry/install",
            queryItems: hostQuery(hostId), body: JSONEncoder().encode(payload)))
        guard result.sha256 == preview.sha256, result.publisher == preview.publisher, result.id == preview.id,
              result.version == preview.version else { throw RegistryError.mismatchedPackage }
    }

    public func fetchForumSnapshot(project: String? = nil, hostId: String? = nil) async throws -> ForumSnapshot {
        try await executeDecoded(buildForumSnapshotRequest(project: project, hostId: hostId))
    }

    public func fetchForumThreads(project: String? = nil, hostId: String? = nil) async throws -> [ForumThread] {
        try await executeDecoded(buildForumThreadsRequest(project: project, hostId: hostId))
    }

    public func createForumPost(_ payload: ForumPostRequest, hostId: String? = nil) async throws -> ForumPost {
        try await executeDecoded(buildForumPostCreateRequest(payload, hostId: hostId))
    }

    public func answerForumQuestion(
        questionId: String,
        payload: ForumAnswerRequest,
        hostId: String? = nil
    ) async throws -> ForumQuestion {
        try await executeDecoded(
            buildForumAnswerQuestionRequest(questionId: questionId, payload: payload, hostId: hostId)
        )
    }

    public func fetchBlob(sha256: String, hostId: String? = nil) async throws -> Data {
        try await executeRaw(buildBlobFetchRequest(sha256: sha256, hostId: hostId))
    }

    public func uploadBlob(sha256: String, data: Data, mimeType: String = "image/png") async throws {
        _ = try await executeRaw(buildBlobUploadRequest(sha256: sha256, data: data, mimeType: mimeType))
    }

    public func syncPush(_ payload: SyncPushRequest, token: String? = nil) async throws -> SyncPushResponse {
        try await executeDecoded(buildSyncPushRequest(payload, token: token))
    }

    public func syncPull(_ payload: SyncPullRequest, token: String? = nil) async throws -> SyncPullResponse {
        try await executeDecoded(buildSyncPullRequest(payload, token: token))
    }

    public func fetchSyncQuota(token: String? = nil) async throws -> SyncQuotaStatus {
        try await executeDecoded(buildSyncQuotaRequest(token: token))
    }

    // MARK: - Private Execution Helpers

    private func sendRaw(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil
    ) async throws -> Data {
        let request = try buildRequest(method: method, path: path, queryItems: queryItems, body: body)
        return try await executeRaw(request)
    }

    private func sendDecoded<T: Decodable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil
    ) async throws -> T {
        let data = try await sendRaw(method: method, path: path, queryItems: queryItems, body: body)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func executeRaw(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw VaporClientError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw Self.classifyHTTPError(statusCode: http.statusCode, data: data)
        }
        return data
    }

    private func executeDecoded<T: Decodable>(_ request: URLRequest) async throws -> T {
        let data = try await executeRaw(request)
        return try JSONDecoder().decode(T.self, from: data)
    }
    #endif
}

#if os(macOS) || os(iOS)
private final class PongFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
#endif
