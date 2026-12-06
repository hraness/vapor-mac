import Foundation
import XCTest
@testable import VaporMacCore

final class AccountOnboardingTests: XCTestCase {
    func testInventoryCountsSeatsAndExplainsUnavailablePlacementWithoutDisplayingIds() throws {
        let data = Data(#"{"imported":[],"skipped":[],"inventory":[{"provider":"codex","source":"managed","status":"existing","account_id":"private-id"},{"provider":"codex","source":"managed","status":"unavailable","reason":"other_machine","account_id":"private-other"},{"provider":"codex","source":"local","status":"alias","reason":"duplicate"},{"provider":"antigravity","source":"local","status":"imported"}]}"#.utf8)
        let result = try JSONDecoder().decode(ImportAccountsResponse.self, from: data)
        XCTAssertEqual(result.inventory?.count, 4)
        XCTAssertTrue(result.summary.contains("1 added"))
        XCTAssertTrue(result.summary.contains("1 duplicate"))
        XCTAssertTrue(result.recoveryNotes.joined().contains("assigned Mac"))
        XCTAssertFalse((result.summary + result.recoveryNotes.joined()).contains("private"))
        let old = try JSONDecoder().decode(ImportAccountsResponse.self, from: Data(#"{"imported":[],"skipped":[]}"#.utf8))
        XCTAssertNil(old.inventory)
    }

    func testOnlyCanonicalFreshAntigravityMeterGetsItsLocalNativeIdentity() throws {
        let raw = #"{"accounts":[{"id":"antigravity:local","provider":"antigravity","label":"Antigravity (local)","readiness":"ready","supports_images":false,"active_sessions":0,"active_frontier_sessions":0,"usage":{"observed_at_secs":100,"groups":[],"earned_reset_available":false},"facets":{"vapor-native-login":{"email":"fixture@example.test","plan":"Google AI Ultra"}}}]}"#
        let projection = try JSONDecoder().decode(TrailRunways.self, from: Data(raw.utf8))
        let meter = UsageSnapshot(observedAtSecs: 100)
        let account = AccountRecord(id: "antigravity:local", label: "Antigravity (local)", provider: .antigravity,
                                    readiness: .ready, usage: meter)
        XCTAssertTrue(TrailRunways.meters(in: [account]).count == 1)
        XCTAssertEqual(projection.nativeLogin(for: account, at: 101)?.plan, "Google AI Ultra")
        XCTAssertNil(projection.nativeLogin(for: account, at: 1_001))
        var other = account
        other.hostId = "other-host"
        XCTAssertNil(projection.nativeLogin(for: other, at: 101))
        other = account
        other.usage = UsageSnapshot(observedAtSecs: 105)
        XCTAssertNil(projection.nativeLogin(for: other, at: 106))
    }

    func testExhaustionUsesCurrentOrdinaryProviderMetersAndInstallerNeverRestartsActiveService() {
        let exhausted = UsageSnapshot(observedAtSecs: 100, weekly: QuotaWindow(used: 10_000, resetsAtSecs: 4_000, windowSecs: 604_800))
        func seat(_ provider: ProviderKind) -> AccountRecord {
            AccountRecord(id: "seat", label: "Fixture", provider: provider, readiness: .ready, usage: exhausted)
        }
        XCTAssertTrue(AccountAvailability.ordinaryQuotaExhausted(seat(.claude), now: 101))
        XCTAssertFalse(AccountAvailability.ordinaryQuotaExhausted(seat(.claude), now: 1_100))
        XCTAssertFalse(AccountAvailability.ordinaryQuotaExhausted(seat(.antigravity), now: 101))
        XCTAssertTrue(LocalDaemonDiscovery.needsAccountDiscoveryUpdate("0.6.4"))
        XCTAssertFalse(LocalDaemonDiscovery.needsAccountDiscoveryUpdate("0.6.12"))
        let script = LocalDaemonDiscovery.installScript()
        XCTAssertTrue(script.contains("launchctl print"))
        XCTAssertFalse(script.contains("daemon restart"))
    }
}
