#if canImport(VaporCoreBindings)
import CryptoKit
import Foundation
import VaporCoreBindings
import XCTest
@testable import VaporMacCore

final class DevicePackageConsentTests: XCTestCase {
    func testPairedDeviceRequiresOwnApprovalAndKeepsItAfterRestart() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        func device(_ id: String) throws -> VaporAppCoreBridge {
            try VaporAppCoreBridge(surface: SurfaceCore.open(deviceId: id, path: dir.appendingPathComponent(id + ".db").path))
        }
        let key = Curve25519.Signing.PrivateKey()
        let publisher = key.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined()
        let permissions = #"{"storage":false,"facets_read":[],"facets_write":[],"ml":[],"network":[],"ui_slots":["workspace.pages"]}"#
        let source = #"export default definePlugin({id:"example/page",pages:{sample:{title:"Sample page",render(state){return {kind:"badge_pill",label:Object.keys(state).sort().join(",")+":"+state.page_id,accent_hex:'#ffffff'};}}}});"#
        let coder = JSONEncoder()
        coder.outputFormatting = [.withoutEscapingSlashes]
        let quoted = String(decoding: try coder.encode(source), as: UTF8.self)
        let message = "[\"vapor-vpkg-v1\",\"example/page\",\"1.0.0\"," + permissions + "," + quoted + "]"
        let sig = try key.signature(for: Data(message.utf8)).map { String(format: "%02x", $0) }.joined()
        let raw = Data(("{\"id\":\"example/page\",\"version\":\"1.0.0\",\"permissions\":" + permissions + ",\"source\":" + quoted + ",\"signature\":\"" + sig + "\"}").utf8)
        let digest = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
        let record = RegistryPackage(id: "example/page", version: "1.0.0", publisher: publisher, sha256: digest, bytes: Int64(raw.count))
        let first = try device("mac")
        let phone = try device("phone")
        try first.stagePackage(raw, package: record)
        try phone.stagePackage(raw, package: record)
        XCTAssertEqual(try phone.localSignedPackages(), [record])
        XCTAssertFalse(try phone.installedWorkspacePages().contains { $0.id == "sample" })
        let approved = try first.previewLocalPackage(record)
        XCTAssertEqual(try approved.grants().filter(\.added).map(\.scope), ["workspace.pages"])
        XCTAssertThrowsError(try phone.installReviewedLocalPackage(approved))
        try first.installReviewedLocalPackage(approved)
        let reopened = try device("mac")
        XCTAssertTrue(try reopened.previewLocalPackage(record).grants().allSatisfy { !$0.added })
        let catalog = try WorkspacePageCatalog(pages: reopened.installedWorkspacePages(), origin: .device)
        let link = try XCTUnwrap(URL(string: "vapor://workspace/page?id=sample&plugin_id=example%2Fpage").flatMap(WorkspacePageLink.init))
        let page = try XCTUnwrap(link.resolve(in: catalog))
        XCTAssertNil(link.resolve(in: try WorkspacePageCatalog(pages: phone.installedWorkspacePages(), origin: .device)))
        XCTAssertEqual(page.title, "Sample page")
        let other = InstalledWorkspacePage(id: page.id, title: page.title, pluginId: "other/notes")
        XCTAssertThrowsError(try reopened.renderWorkspacePage(other))
        XCTAssertEqual(try reopened.renderWorkspacePage(page), .badgePill(text: "page_id:sample"))
        XCTAssertThrowsError(try phone.renderWorkspacePage(page))
        let own = try phone.previewLocalPackage(record)
        XCTAssertTrue(try own.grants().contains { $0.added })
        try phone.installReviewedLocalPackage(own)
    }
}
#endif
