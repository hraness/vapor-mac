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
        guard let url = Self.joinURL(baseURL: cloudBaseURL, path: path) else {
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
        if statusCode == 401 {
            return .unauthorized
        }
        if statusCode == 402 {
            struct SubscriptionPayload: Decodable {
                let upgradeUrl: String?
                let upgradeURLCamel: String?
                let error: String?
                let message: String?

                enum CodingKeys: String, CodingKey {
                    case upgradeUrl = "upgrade_url"
                    case upgradeURLCamel = "upgradeUrl"
                    case error
                    case message
                }
            }
            let payload = try? JSONDecoder().decode(SubscriptionPayload.self, from: data)
            let rawURL = payload?.upgradeUrl ?? payload?.upgradeURLCamel
            let upgradeURL = rawURL.flatMap(URL.init(string:)) ?? RelayConnectionMode.defaultPricingURL
            let message = payload?.message ?? payload?.error
            return .subscriptionRequired(upgradeURL: upgradeURL, message: message)
        }
        if statusCode == 409,
           let conflict = try? JSONDecoder().decode(DeleteAccountConflict.self, from: data) {
            return .conflict(activeSessions: conflict.activeSessions)
        }
        let rawMsg = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return .httpError(statusCode: statusCode, message: rawMsg)
    }

    // MARK: - Async Network Operations (macOS + iOS)

    #if os(macOS) || os(iOS)
    public func makeWebSocketTask() throws -> URLSessionWebSocketTask {
        let request = try buildWebSocketRequest()
        return session.webSocketTask(with: request)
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

    public func fetchProjects() async throws -> [ProjectInfo] {
        try await sendDecoded(method: "GET", path: "/v1/projects")
    }

    public func dispatchTask(_ request: DispatchRequest) async throws -> DispatchResponse {
        let body = try JSONEncoder().encode(request)
        return try await sendDecoded(method: "POST", path: "/v1/dispatch", body: body)
    }

    public func focusTask(id: String) async throws -> FocusTaskResponse {
        let encoded = Self.encodePathSegment(id)
        return try await sendDecoded(method: "POST", path: "/v1/tasks/\(encoded)/focus")
    }

    public func dismissTask(id: String) async throws -> DismissTaskResponse {
        let encoded = Self.encodePathSegment(id)
        return try await sendDecoded(method: "DELETE", path: "/v1/tasks/\(encoded)")
    }

    public func probeNow() async throws {
        _ = try await sendRaw(method: "POST", path: "/v1/probe")
    }

    public func claimReset(accountId: String) async throws -> ClaimResetResponse {
        let encoded = Self.encodePathSegment(accountId)
        return try await sendDecoded(method: "POST", path: "/v1/accounts/\(encoded)/claim-reset")
    }

    public func importLocalAccounts() async throws -> ImportAccountsResponse {
        try await sendDecoded(method: "POST", path: "/v1/accounts/import")
    }

    public func holdAccount(id: String, reason: String? = nil) async throws {
        let encoded = Self.encodePathSegment(id)
        let body = try JSONEncoder().encode(HoldAccountRequest(reason: reason))
        _ = try await sendRaw(method: "POST", path: "/v1/accounts/\(encoded)/hold", body: body)
    }

    public func unholdAccount(id: String) async throws {
        let encoded = Self.encodePathSegment(id)
        _ = try await sendRaw(method: "POST", path: "/v1/accounts/\(encoded)/unhold")
    }

    public func removeAccount(id: String, force: Bool = false) async throws -> DeleteAccountResponse {
        let encoded = Self.encodePathSegment(id)
        let query = force ? [URLQueryItem(name: "force", value: "true")] : []
        return try await sendDecoded(method: "DELETE", path: "/v1/accounts/\(encoded)", queryItems: query)
    }

    public func addAccount(_ record: AccountRecord) async throws {
        let body = try JSONEncoder().encode(record)
        _ = try await sendRaw(method: "POST", path: "/v1/accounts", body: body)
    }

    // MARK: - vapor.town Cloud Auth, Billing & APNs Push Registration

    public func startDeviceAuth() async throws -> DeviceAuthStartResponse {
        let request = try buildCloudRequest(method: "POST", path: "/api/auth/device/start", bearerToken: "")
        return try await executeDecoded(request)
    }

    public func pollDeviceAuth(deviceCode: String) async throws -> DeviceAuthPollResponse {
        struct PollBody: Encodable {
            let deviceCode: String
            enum CodingKeys: String, CodingKey {
                case deviceCode = "device_code"
            }
        }
        let body = try JSONEncoder().encode(PollBody(deviceCode: deviceCode))
        let request = try buildCloudRequest(
            method: "POST",
            path: "/api/auth/device/poll",
            bearerToken: "",
            body: body
        )
        return try await executeDecoded(request)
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
