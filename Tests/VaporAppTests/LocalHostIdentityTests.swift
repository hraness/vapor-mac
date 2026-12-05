import Foundation
import XCTest
import VaporMacCore
@testable import VaporApp

/// Serves a local vapord that knows only `/v1/hosts`; every other path fails.
private final class LocalHostsProtocol: URLProtocol, @unchecked Sendable {
    static let body = Data(#"[{"host_id":"host_this_mac","name":"Fixture Mac","online":true,"last_seen_secs":1,"project_count":0,"active_tasks":0}]"#.utf8)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let found = request.url?.path == "/v1/hosts"
        let response = HTTPURLResponse(url: request.url!, statusCode: found ? 200 : 404, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: found ? Self.body : Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class LocalHostIdentityTests: XCTestCase {
    @MainActor
    func testLocalModeRecognizesAccountsPinnedToThisMac() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LocalHostsProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let actions = PoolStore.LocalResetActions(configure: { _ in false }, restart: { 1 }, signIn: { _ in })
        let store = PoolStore(session: session, environment: ["VAPOR_DAEMON_URL": "http://127.0.0.1:7845",
            "VAPOR_MAC_LOG_PATH": "/dev/null"], allowConnections: false,
            connectionModeOverride: .local(.defaultLocal), localResetActions: actions)

        XCTAssertFalse(store.canManageLocalAccount(hostId: "host_this_mac"), "No host is verified before vapord answers.")
        store.refreshTasksAndProjects()
        let deadline = Date().addingTimeInterval(2)
        while store.state.hosts.isEmpty, Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(store.state.hosts.map(\.hostId), ["host_this_mac"])
        XCTAssertTrue(store.canManageLocalAccount(hostId: "host_this_mac"),
                      "Accounts added with `vapor accounts add --host` keep reset sign-in on their own Mac.")
        XCTAssertFalse(store.canManageLocalAccount(hostId: "another-mac"))
        XCTAssertNil(store.state.selectedHostId, "One local host never turns on the Mac picker.")
    }
}
