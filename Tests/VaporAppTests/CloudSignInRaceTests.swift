import Foundation
import XCTest
@testable import VaporApp

private final class DeferredAuthProtocol: URLProtocol, @unchecked Sendable {
    final class Requests: @unchecked Sendable {
        let lock = NSLock()
        var items: [DeferredAuthProtocol] = []
        var count: Int { lock.withLock { items.count } }
        func append(_ item: DeferredAuthProtocol) { lock.withLock { items.append(item) } }
        func reset() { lock.withLock { items = [] } }
        func at(_ index: Int) -> DeferredAuthProtocol { lock.withLock { items[index] } }
    }
    static let requests = Requests()
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "vapor.town" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.requests.append(self) }
    override func stopLoading() { }

    func reply(code: String, status: Int = 200) throws {
        let body: [String: Any] = ["deviceCode": code, "userCode": code,
            "verificationUrl": "https://vapor.town/device?code=\(code)",
            "expiresAtMs": UInt64(Date().timeIntervalSince1970 * 1000) + 600_000, "intervalSecs": 30]
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class CloudSignInRaceTests: XCTestCase {
    @MainActor
    func testLateSuccessCannotReplaceANewerSignIn() async throws { try await race(oldStatus: 200) }

    @MainActor
    func testLateFailureCannotCancelANewerSignIn() async throws { try await race(oldStatus: 500) }

    @MainActor
    private func race(oldStatus: Int) async throws {
        DeferredAuthProtocol.requests.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DeferredAuthProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var opened: [URL] = []
        let store = PoolStore(session: session, environment: ["VAPOR_DAEMON_URL": "https://daemon.example"], openVerificationURL: { opened.append($0) })
        defer { store.cancelCloudSignIn() }
        let first = Task { await store.startCloudSignIn() }
        try await waitForRequests(1)
        let second = Task { await store.startCloudSignIn() }
        try await waitForRequests(2)
        try DeferredAuthProtocol.requests.at(1).reply(code: "NEW-CODE")
        await second.value
        try DeferredAuthProtocol.requests.at(0).reply(code: "OLD-CODE", status: oldStatus)
        await first.value
        XCTAssertEqual(store.cloudAuthSession?.userCode, "NEW-CODE")
        XCTAssertTrue(store.isSigningInToCloud)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(opened.count, 1)
        XCTAssertTrue(opened[0].absoluteString.contains("NEW-CODE"))
    }

    @MainActor
    private func waitForRequests(_ count: Int) async throws {
        let deadline = Date().addingTimeInterval(2)
        while DeferredAuthProtocol.requests.count < count && Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(DeferredAuthProtocol.requests.count, count)
        if DeferredAuthProtocol.requests.count < count { throw URLError(.timedOut) }
    }
}
