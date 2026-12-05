import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import VaporMacCore

final class CloudRelayAndMultiHostTests: XCTestCase {
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    func testMultiHostTaskProjectDispatchAndHostSummaryDecoding() throws {
        let taskJSON = """
        {
          "id": "task-99",
          "prompt": "run test suite on studio",
          "title": "studio-tests",
          "provider": "claude",
          "cwd": "/home/dev/src/vapor",
          "project": "vapor",
          "rex_session": "vapor",
          "rex_window": "tests",
          "rex_block": "blk-9",
          "account_id": "claude:work",
          "session_id": "sess-99",
          "pid": 9001,
          "state": "working",
          "headline": "Running cargo test",
          "created_at_secs": 1765000000,
          "updated_at_secs": 1765000050,
          "host_id": "mac-studio"
        }
        """
        let task = try decoder.decode(TaskRecord.self, from: Data(taskJSON.utf8))
        XCTAssertEqual(task.hostId, "mac-studio")
        XCTAssertEqual(task.id, "task-99")

        // Backward compatibility: host_id omitted decodes as nil
        let legacyTaskJSON = taskJSON.replacingOccurrences(of: ",\n  \"host_id\": \"mac-studio\"", with: "")
        let legacyTask = try decoder.decode(TaskRecord.self, from: Data(legacyTaskJSON.utf8))
        XCTAssertNil(legacyTask.hostId)

        let projectJSON = """
        {
          "name": "vapor",
          "path": "/home/dev/src/vapor",
          "active_rex_session": true,
          "host_id": "mac-studio"
        }
        """
        let project = try decoder.decode(ProjectInfo.self, from: Data(projectJSON.utf8))
        XCTAssertEqual(project.hostId, "mac-studio")
        XCTAssertEqual(project.id, "mac-studio:/home/dev/src/vapor")

        let dispatchReq = DispatchRequest(
            prompt: "deploy relay",
            project: "vapor",
            cwd: nil,
            provider: .codex,
            hostId: "mac-studio"
        )
        let encodedDispatch = try encoder.encode(dispatchReq)
        let decodedDispatch = try decoder.decode(DispatchRequest.self, from: encodedDispatch)
        XCTAssertEqual(decodedDispatch, dispatchReq)
        let rawJSON = try XCTUnwrap(String(data: encodedDispatch, encoding: .utf8))
        XCTAssertTrue(rawJSON.contains("\"host_id\":\"mac-studio\""))

        let hostJSON = """
        {
          "host_id": "mac-studio",
          "name": "Mac Studio",
          "online": true,
          "last_seen_secs": 1765000100,
          "project_count": 4,
          "active_tasks": 2
        }
        """
        let host = try decoder.decode(HostSummary.self, from: Data(hostJSON.utf8))
        XCTAssertEqual(host.id, "mac-studio")
        XCTAssertEqual(host.name, "Mac Studio")
        XCTAssertTrue(host.online)
        XCTAssertEqual(host.projectCount, 4)
        XCTAssertEqual(host.activeTasks, 2)
    }

    func testCloudAuthBillingAndPushModelsDecoding() throws {
        let startJSON = """
        {
          "device_code": "dev-123",
          "user_code": "VAPR-9876",
          "verification_url": "https://vapor.town/device",
          "verification_url_complete": "https://vapor.town/device?code=VAPR-9876",
          "expires_in": 600,
          "interval": 5
        }
        """
        let start = try decoder.decode(DeviceAuthStartResponse.self, from: Data(startJSON.utf8))
        XCTAssertEqual(start.userCode, "VAPR-9876")
        XCTAssertEqual(start.preferredVerificationURL?.absoluteString, "https://vapor.town/device?code=VAPR-9876")

        let pollJSON = """
        {
          "status": "approved",
          "access_token": "vpr_live_secret",
          "email": "dev@vapor.town",
          "plan": "pro"
        }
        """
        let poll = try decoder.decode(DeviceAuthPollResponse.self, from: Data(pollJSON.utf8))
        XCTAssertEqual(poll.status, "approved")
        XCTAssertEqual(poll.accessToken, "vpr_live_secret")
        XCTAssertEqual(poll.email, "dev@vapor.town")

        let billingJSON = """
        {
          "email": "dev@vapor.town",
          "plan": "pro",
          "active": true,
          "subscription_required": false,
          "upgrade_url": "https://vapor.town/pricing",
          "manage_url": "https://vapor.town/billing"
        }
        """
        let billing = try decoder.decode(CloudBillingStatus.self, from: Data(billingJSON.utf8))
        XCTAssertTrue(billing.isPro)
        XCTAssertEqual(billing.email, "dev@vapor.town")

        let deviceJSON = """
        {
          "id": "dev-ios-1",
          "platform": "ios",
          "environment": "sandbox",
          "token_tail": "a1b2c3d4",
          "registered_at_secs": 1765000200
        }
        """
        let device = try decoder.decode(RegisteredDevice.self, from: Data(deviceJSON.utf8))
        XCTAssertEqual(device.id, "dev-ios-1")
        XCTAssertEqual(device.environment, "sandbox")
        XCTAssertEqual(device.tokenTail, "a1b2c3d4")
    }

    func testPoolReducerHostFilteringAndSubscriptionGating() {
        var state = PoolState()
        let hosts = [
            HostSummary(hostId: "mbp", name: "MacBook Pro", online: false, lastSeenSecs: 100, projectCount: 2, activeTasks: 0),
            HostSummary(hostId: "studio", name: "Mac Studio", online: true, lastSeenSecs: 200, projectCount: 5, activeTasks: 1),
            HostSummary(hostId: "mini", name: "Mac mini", online: true, lastSeenSecs: 190, projectCount: 3, activeTasks: 2),
        ]
        PoolReducer.setHosts(state: &state, hosts: hosts)
        // Online hosts first, sorted alphabetically
        XCTAssertEqual(state.hosts.map(\.hostId), ["mini", "studio", "mbp"])

        let t1 = TaskRecord(
            id: "t1", prompt: "a", title: "a", provider: .claude,
            cwd: "/a", project: "a", rexSession: "a",
            state: .working, headline: "", createdAtSecs: 10, updatedAtSecs: 20, hostId: "studio"
        )
        let t2 = TaskRecord(
            id: "t2", prompt: "b", title: "b", provider: .codex,
            cwd: "/b", project: "b", rexSession: "b",
            state: .working, headline: "", createdAtSecs: 10, updatedAtSecs: 30, hostId: "mini"
        )
        PoolReducer.setTasks(state: &state, tasks: [t1, t2])
        XCTAssertEqual(state.filteredTasks.count, 2)

        PoolReducer.selectHost(state: &state, hostId: "studio")
        XCTAssertEqual(state.filteredTasks.map(\.id), ["t1"])
        XCTAssertEqual(state.hostName(for: "studio"), "Mac Studio")

        // Removing selected host from host list resets selectedHostId to nil
        PoolReducer.setHosts(state: &state, hosts: [hosts[2]])
        XCTAssertNil(state.selectedHostId)

        // 402 subscription gating
        let upgrade = URL(string: "https://vapor.town/pricing?plan=pro")!
        PoolReducer.markSubscriptionRequired(state: &state, upgradeURL: upgrade)
        XCTAssertTrue(state.subscriptionRequired)
        XCTAssertEqual(state.upgradeURL, upgrade)

        PoolReducer.clearSubscriptionRequired(state: &state)
        XCTAssertFalse(state.subscriptionRequired)
        XCTAssertNil(state.upgradeURL)
    }

    func testVaporClientCloudRelayURLsBearerAuthAndErrorClassification() throws {
        let relayURL = URL(string: "https://vapor.town/api/relay")!
        let cloudClient = VaporClient(mode: .cloudRelay(baseURL: relayURL, token: "vpr_tok_123"))

        let tasksReq = try cloudClient.buildRequest(method: "GET", path: "/v1/tasks")
        XCTAssertEqual(tasksReq.url?.absoluteString, "https://vapor.town/api/relay/v1/tasks")
        XCTAssertEqual(tasksReq.value(forHTTPHeaderField: "Authorization"), "Bearer vpr_tok_123")

        let wsReq = try cloudClient.buildWebSocketRequest()
        XCTAssertEqual(wsReq.url?.absoluteString, "wss://vapor.town/api/relay/v1/events")
        XCTAssertEqual(wsReq.value(forHTTPHeaderField: "Authorization"), "Bearer vpr_tok_123")

        let pushReq = try cloudClient.buildCloudRequest(method: "POST", path: "/api/devices/push-token")
        XCTAssertEqual(pushReq.url?.absoluteString, "https://vapor.town/api/devices/push-token")
        XCTAssertEqual(pushReq.value(forHTTPHeaderField: "Authorization"), "Bearer vpr_tok_123")

        // Local daemon mode has no Bearer header and maps directly to /v1/...
        let localClient = VaporClient(mode: .local(.defaultLocal))
        let localReq = try localClient.buildRequest(method: "GET", path: "/v1/health")
        XCTAssertEqual(localReq.url?.absoluteString, "http://127.0.0.1:7845/v1/health")
        XCTAssertNil(localReq.value(forHTTPHeaderField: "Authorization"))

        let localWS = try localClient.buildWebSocketRequest()
        XCTAssertEqual(localWS.url?.absoluteString, "ws://127.0.0.1:7845/v1/events")
        XCTAssertNil(localWS.value(forHTTPHeaderField: "Authorization"))

        // 402 Payment Required classification
        let body402 = Data(#"{"error":"Upgrade to Pro","upgrade_url":"https://vapor.town/pricing"}"#.utf8)
        let err402 = VaporClient.classifyHTTPError(statusCode: 402, data: body402)
        XCTAssertEqual(
            err402,
            .subscriptionRequired(
                upgradeURL: URL(string: "https://vapor.town/pricing"),
                message: "Upgrade to Pro"
            )
        )

        // 401 Unauthorized classification
        XCTAssertEqual(VaporClient.classifyHTTPError(statusCode: 401, data: Data()), .unauthorized)

        // 409 Conflict classification
        let body409 = Data(#"{"error":"active leases","active_sessions":3}"#.utf8)
        XCTAssertEqual(VaporClient.classifyHTTPError(statusCode: 409, data: body409), .conflict(activeSessions: 3))
    }
}
