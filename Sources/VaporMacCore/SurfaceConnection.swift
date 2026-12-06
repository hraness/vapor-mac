import Foundation
#if canImport(VaporCoreBindings)
import VaporCoreBindings
#endif

/// Typed deltas from the shared network session. Decode the resource body in place so
/// 64-bit record clocks and IDs never pass through an untyped floating-point layer.
public struct SurfaceFrame: Decodable, Sendable {
    public enum Change: Sendable {
        case connecting, connected, reconnecting(Int, Double), stopped
        case event(PoolEvent, host: String?)
        case snapshot(PoolSnapshot), tasks([TaskRecord]), projects([ProjectInfo]), hosts([HostSummary]), health(HealthResponse)
        case rejected(VaporClientError), ignored
    }
    public let sequence: UInt64
    public let startedSequence: UInt64
    public let refreshGeneration: UInt64
    public let change: Change

    private enum Keys: String, CodingKey {
        case kind, sequence, body, status, resource, attempt
        case started = "started_sequence", generation = "refresh_generation", delay = "delay_ms"
    }

    public init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        sequence = try box.decode(UInt64.self, forKey: .sequence)
        startedSequence = try box.decodeIfPresent(UInt64.self, forKey: .started) ?? 0
        refreshGeneration = try box.decodeIfPresent(UInt64.self, forKey: .generation) ?? 0
        switch try box.decode(String.self, forKey: .kind) {
        case "connecting": change = .connecting
        case "connected": change = .connected
        case "stopped": change = .stopped
        case "reconnecting":
            change = .reconnecting(try box.decode(Int.self, forKey: .attempt), Double(try box.decode(UInt64.self, forKey: .delay)) / 1000)
        case "event":
            change = .event(try box.decode(PoolEvent.self, forKey: .body), host: try box.decode(PoolEventOrigin.self, forKey: .body).hostId)
        case "http":
            let status = try box.decode(Int.self, forKey: .status)
            guard (200..<300).contains(status) else {
                let errorBody = try box.decodeIfPresent(JSONValue.self, forKey: .body)
                change = status == 0 ? .ignored : .rejected(VaporClient.classifyHTTPError(statusCode: status, data: try JSONEncoder().encode(errorBody)))
                return
            }
            switch try box.decode(String.self, forKey: .resource) {
            case "snapshot": change = .snapshot(try box.decode(PoolSnapshot.self, forKey: .body))
            case "tasks": change = .tasks(try box.decode([TaskRecord].self, forKey: .body))
            case "projects": change = .projects(try box.decode([ProjectInfo].self, forKey: .body))
            case "hosts": change = .hosts(try box.decode([HostSummary].self, forKey: .body))
            case "health": change = .health(try box.decode(HealthResponse.self, forKey: .body))
            default: change = .ignored
            }
        default: change = .ignored
        }
    }
}

public struct SurfaceUpdate: Sendable {
    public var intents: [NotificationIntent] = []
    public var confirmedTasks = false
    public var confirmedCatalog = false
    public var daemonVersion: String?
    public var accessError: VaporClientError?
}

/// One cursor per live connection. A completed older HTTP read cannot undo a socket
/// update or a just-confirmed local command. Replacing the connection resets its clocks.
public struct SurfaceFeed: Sendable {
    private var lastTaskEvent: UInt64 = 0
    private var lastPoolEvent: UInt64 = 0
    private var minimumTaskRefresh: UInt64 = 0
    public init() {}
    public mutating func requireTaskRefresh(_ generation: UInt64) {
        minimumTaskRefresh = max(minimumTaskRefresh, generation)
    }
    public mutating func apply(_ frame: SurfaceFrame, state: inout PoolState, now: UInt64) -> SurfaceUpdate {
        var update = SurfaceUpdate()
        switch frame.change {
        case .connecting: PoolReducer.markConnecting(state: &state)
        case .connected:
            if case .connected = state.connection {} else { PoolReducer.markConnected(state: &state) }
        case .reconnecting(let attempt, let delay): state.connection = .reconnecting(attempt: attempt, nextRetrySecs: delay)
        case .stopped: PoolReducer.markDisconnected(state: &state)
        case .rejected(let error): update.accessError = error
        case .ignored: break
        default:
            guard !state.subscriptionRequired else { return update }
            switch frame.change {
            case .event(let event, let host):
                switch event {
                case .taskUpdated, .taskRemoved: lastTaskEvent = frame.sequence
                case .snapshot, .leaseAcquired, .leaseReleased, .accountUpdated, .usageObserved, .limitHit: lastPoolEvent = frame.sequence
                default: break
                }
                update.intents = PoolReducer.reduce(state: &state, event: event, nowSecs: now, hostId: host)
                switch event {
                case .taskUpdated, .taskRemoved: update.confirmedTasks = true
                default: break
                }
            case .snapshot(let snapshot) where frame.startedSequence >= lastPoolEvent:
                let connection = state.connection
                _ = PoolReducer.reduce(state: &state, event: .snapshot(snapshot), nowSecs: now)
                if case .connected = connection {} else { state.connection = connection }
            case .tasks(let tasks) where frame.startedSequence >= lastTaskEvent && frame.refreshGeneration >= minimumTaskRefresh:
                PoolReducer.setTasks(state: &state, tasks: tasks)
                update.confirmedTasks = true
            case .projects(let rows): PoolReducer.setProjects(state: &state, projects: rows); update.confirmedCatalog = true
            case .hosts(let rows): PoolReducer.setHosts(state: &state, hosts: rows); update.confirmedCatalog = true
            case .health(let health): update.daemonVersion = health.version
            default: break
            }
        }
        return update
    }
}

#if canImport(VaporCoreBindings)
public final class SurfaceConnection: Sendable {
    let session: SurfaceSession
    public let mode: RelayConnectionMode
    public init(mode: RelayConnectionMode) throws {
        self.mode = mode
        session = try SurfaceSession.open(endpoint: mode.surfaceEndpoint(), relay: mode.isCloudRelay, bearer: mode.bearerToken)
    }
    public func next() async throws -> SurfaceFrame? {
        guard let raw = await session.nextMessage() else { return nil }
        return try JSONDecoder().decode(SurfaceFrame.self, from: Data(raw.utf8))
    }
    @discardableResult public func refresh() -> UInt64 { session.refresh() }
    public func stop() { session.stop() }
}

extension RelayConnectionMode {
    func surfaceEndpoint() throws -> String {
        if case .local(let endpoint) = self, endpoint.unixSocketPath != nil { return endpoint.rawString }
        guard let url = httpBaseURL else { throw VaporClientError.invalidURL }
        return url.absoluteString
    }
}
#endif
