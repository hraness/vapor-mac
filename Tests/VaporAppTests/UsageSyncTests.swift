import Foundation
import XCTest
import VaporMacCore
@testable import VaporApp

private final class UsageSyncProtocol: URLProtocol, @unchecked Sendable {
    final class Fixture: @unchecked Sendable {
        private let lock = NSLock()
        private var requests: [URLRequest] = []
        private var status = 200
        private var body = Data()
        private var held: UsageSyncProtocol?
        private var shouldHold = false

        func reset(status: Int = 200, body: Data = Data(), hold: Bool = false) {
            lock.withLock { requests = []; self.status = status; self.body = body; held = nil; shouldHold = hold }
        }
        func recorded() -> [URLRequest] { lock.withLock { requests } }
        func receive(_ handler: UsageSyncProtocol) {
            let response: (Int, Data)? = lock.withLock {
                requests.append(handler.request)
                if shouldHold { held = handler; return nil }
                return (status, body)
            }
            if let response { handler.deliver(status: response.0, body: response.1) }
        }
        func release() {
            let response: (UsageSyncProtocol, Int, Data)? = lock.withLock {
                guard let handler = held else { return nil }
                held = nil; shouldHold = false
                return (handler, status, body)
            }
            if let response { response.0.deliver(status: response.1, body: response.2) }
        }
    }
    static let fixture = Fixture()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.fixture.receive(self) }
    override func stopLoading() {}
    private func deliver(status: Int, body: Data) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class UsageSyncTests: XCTestCase {
    @MainActor
    func testTrailReadsOneCachedLoopbackSnapshotAndSkipsRelay() async throws {
        UsageSyncProtocol.fixture.reset(body: Data(#"{"accounts":[]}"#.utf8))
        let (remote, relaySession) = makeStore()
        let (local, localSession) = makeStore(mode: .local(.defaultLocal))
        defer { relaySession.invalidateAndCancel(); localSession.invalidateAndCancel() }
        _ = try await remote.client.fetchLocalTrailRunways()
        XCTAssertTrue(UsageSyncProtocol.fixture.recorded().isEmpty)
        _ = try await local.client.fetchLocalTrailRunways()
        let requests = UsageSyncProtocol.fixture.recorded()
        XCTAssertEqual(requests.map(\.httpMethod), ["GET"])
        XCTAssertEqual(requests.map { $0.url?.path }, ["/v1/snapshot"])
    }

    @MainActor
    func testCloudSyncTargetsExplicitHostWithoutReplacingAggregatedAccounts() async throws {
        let localReply = PoolSnapshot(generatedAtSecs: 1, accounts: [account("reply", host: nil)])
        UsageSyncProtocol.fixture.reset(body: try JSONEncoder().encode(localReply))
        let (store, session) = makeStore()
        defer { session.invalidateAndCancel() }
        store.state.accounts = [account("original-a", host: "a"), account("original-b", host: "b")]
        store.state.selectedHostId = "a"
        await store.syncUsage(userInitiated: true, hostId: "b")
        let request = try XCTUnwrap(UsageSyncProtocol.fixture.recorded().first)
        XCTAssertEqual(request.url?.path, "/api/relay/v1/probe")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-token")
        XCTAssertEqual(host(request), "b")
        XCTAssertEqual(request.timeoutInterval, 45)
        XCTAssertEqual(store.state.accounts.map(\.label), ["original-a", "original-b"])
        XCTAssertFalse(store.isSyncingUsage)
    }

    @MainActor
    func testAllHostsSyncUsesExplicitOnlineTargets() async {
        UsageSyncProtocol.fixture.reset(body: Data("{}".utf8))
        let (store, session) = makeStore()
        defer { session.invalidateAndCancel() }
        store.state.hosts = [hostSummary("a"), hostSummary("b"), hostSummary("offline", online: false)]
        await store.syncUsage()
        XCTAssertEqual(UsageSyncProtocol.fixture.recorded().map(host), ["a", "b"])
    }

    @MainActor
    func testSubscriptionFailureUsesCloudRecoveryState() async {
        UsageSyncProtocol.fixture.reset(status: 402, body: Data("{\"error\":\"subscription_required\",\"upgrade_url\":\"https://vapor.town/pricing\"}".utf8))
        let (store, session) = makeStore()
        defer { session.invalidateAndCancel() }
        store.state.accounts = [account("private", host: "a")]
        await store.syncUsage(userInitiated: true, hostId: "a")
        XCTAssertTrue(store.state.subscriptionRequired)
        XCTAssertTrue(store.state.accounts.isEmpty)
        XCTAssertFalse(store.isSyncingUsage)
    }

    @MainActor
    func testReconnectDiscardsLateLocalSnapshot() async throws {
        let reply = PoolSnapshot(generatedAtSecs: 2, accounts: [account("late", host: nil)])
        UsageSyncProtocol.fixture.reset(body: try JSONEncoder().encode(reply), hold: true)
        let (store, session) = makeStore(mode: .local(.defaultLocal))
        defer { session.invalidateAndCancel() }
        store.state.accounts = [account("current", host: nil)]
        let task = Task { await store.syncUsage(userInitiated: true) }
        try await waitForRequests(1)
        store.reconnect()
        UsageSyncProtocol.fixture.release()
        await task.value
        XCTAssertEqual(store.state.accounts.map(\.label), ["current"])
        XCTAssertFalse(store.isSyncingUsage)
    }

    @MainActor
    func testRetryKeepsOriginalHostAfterSelectionChanges() async throws {
        UsageSyncProtocol.fixture.reset(status: 503, body: Data("{}".utf8))
        let (store, session) = makeStore()
        defer { session.invalidateAndCancel() }
        store.state.selectedHostId = "a"
        await store.syncUsage(userInitiated: true)
        let retry = try XCTUnwrap(store.notice?.primaryAction)
        store.state.selectedHostId = "b"
        retry.perform()
        try await waitForRequests(2)
        XCTAssertEqual(UsageSyncProtocol.fixture.recorded().map(host), ["a", "a"])
    }

    @MainActor
    private func makeStore(mode: RelayConnectionMode? = nil) -> (PoolStore, URLSession) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UsageSyncProtocol.self]
        let session = URLSession(configuration: configuration)
        let mode = mode ?? .cloudRelay(baseURL: URL(string: "https://vapor.town/api/relay")!, token: "fixture-token")
        let store = PoolStore(session: session, environment: ["VAPOR_DAEMON_URL": "http://127.0.0.1:7845", "VAPOR_MAC_LOG_PATH": "/dev/null"],
            allowConnections: false, connectionModeOverride: mode)
        return (store, session)
    }

    private func host(_ request: URLRequest) -> String? {
        URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "host_id" })?.value
    }
    private func account(_ label: String, host: String?) -> AccountRecord {
        AccountRecord(id: "claude:shared", label: label, provider: .claude, hostId: host, readiness: .ready)
    }
    private func hostSummary(_ id: String, online: Bool = true) -> HostSummary {
        HostSummary(hostId: id, name: id, online: online, lastSeenSecs: 1, projectCount: 0, activeTasks: 0)
    }
    @MainActor
    private func waitForRequests(_ count: Int) async throws {
        let deadline = Date().addingTimeInterval(2)
        while UsageSyncProtocol.fixture.recorded().count < count, Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(UsageSyncProtocol.fixture.recorded().count, count)
    }
}
