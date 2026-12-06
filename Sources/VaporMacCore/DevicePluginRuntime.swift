import Foundation
#if canImport(VaporCoreBindings)
import CryptoKit
import Security
import VaporCoreBindings
#endif

public enum DevicePluginRuntimeError: LocalizedError {
    case unavailable, invalidScope
    public var errorDescription: String? {
        switch self {
        case .unavailable: return "Device extension storage is unavailable."
        case .invalidScope: return "Sign in to review extensions for this device."
        }
    }
}

#if canImport(VaporCoreBindings)
private final class DevicePluginRuntimes: @unchecked Sendable {
    static let shared = DevicePluginRuntimes()
    private let lock = NSLock()
    private var last: (scope: String, runtime: VaporAppCoreBridge)?
    private var deviceKey: SymmetricKey?

    /// Keychain's insert-only operation resolves concurrent first launches without replacing a device identity.
    private func identity() throws -> SymmetricKey {
        if let deviceKey { return deviceKey }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "town.vapor.plugins",
            kSecAttrAccount as String: "local-workspace-key", kSecAttrSynchronizable as String: false
        ]
        func read() throws -> Data {
            var result: CFTypeRef?
            let request = query.merging([kSecReturnData as String: true]) { _, value in value }
            let status = SecItemCopyMatching(request as CFDictionary, &result)
            if status == errSecItemNotFound {
                var bytes = Data(count: 32)
                let generated = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
                guard generated == errSecSuccess else { throw DevicePluginRuntimeError.unavailable }
                let record = query.merging([kSecValueData as String: bytes,
                                            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { _, value in value }
                let added = SecItemAdd(record as CFDictionary, nil)
                if added == errSecSuccess { return bytes }
                guard added == errSecDuplicateItem,
                      SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { throw DevicePluginRuntimeError.unavailable }
            } else if status != errSecSuccess { throw DevicePluginRuntimeError.unavailable }
            guard let bytes = result as? Data, bytes.count == 32 else { throw DevicePluginRuntimeError.unavailable }
            return bytes
        }
        let key = try SymmetricKey(data: read())
        deviceKey = key
        return key
    }

    func open(for mode: RelayConnectionMode) throws -> VaporAppCoreBridge {
        try lock.withLock {
            let scopeData: [String]
            switch mode {
            case .local(let endpoint): scopeData = ["local", endpoint.rawString]
            case .cloudRelay(let origin, let token):
                guard !token.isEmpty else { throw DevicePluginRuntimeError.invalidScope }
                scopeData = ["relay", origin.absoluteString, token]
            }
            let key = try identity()
            let scope = HMAC<SHA256>.authenticationCode(for: try JSONEncoder().encode(scopeData), using: key)
                .map { String(format: "%02x", $0) }.joined()
            if let last, last.scope == scope { return last.runtime }
            let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            var directory = root.appendingPathComponent("Vapor/DeviceExtensions/" + scope, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try directory.setResourceValues(attributes)
            let core = try SurfaceCore.open(deviceId: "apple-" + scope, path: directory.appendingPathComponent("surface.sqlite3").path)
            let runtime = VaporAppCoreBridge(surface: core)
            last = (scope, runtime)
            return runtime
        }
    }
}
#endif

public extension VaporAppCoreBridge {
    static func deviceRuntime(for mode: RelayConnectionMode) throws -> VaporAppCoreBridge {
        #if canImport(VaporCoreBindings)
        return try DevicePluginRuntimes.shared.open(for: mode)
        #else
        throw DevicePluginRuntimeError.unavailable
        #endif
    }
}

public extension Notification.Name {
    static let vaporDeviceExtensionsChanged = Self("town.vapor.device-extensions-changed")
}

public extension VaporAppCoreBridge {
    func localSignedPackages() throws -> [RegistryPackage] {
        #if canImport(VaporCoreBindings)
        guard let surface else { throw DevicePluginRuntimeError.unavailable }
        let index = try JSONDecoder().decode(RegistryIndex.self, from: Data(surface.pendingSignedPackages().utf8))
        guard index.schema == 1 else { throw RegistryError.version }
        return index.packages
        #else
        throw DevicePluginRuntimeError.unavailable
        #endif
    }

    func stagePackage(_ bytes: Data, package: RegistryPackage) throws {
        #if canImport(VaporCoreBindings)
        guard let surface else { throw DevicePluginRuntimeError.unavailable }
        try package.validate()
        try OfficialPluginCatalog.verify(bytes, against: package)
        struct Identity: Decodable { let id: String; let version: String }
        let identity = try JSONDecoder().decode(Identity.self, from: bytes)
        guard identity.id == package.id, identity.version == package.version else { throw RegistryError.mismatchedPackage }
        let admitted = try surface.stageSignedPackage(bytes: bytes, publisher: package.publisher)
        let entry = try JSONDecoder().decode(RegistryPackage.self, from: Data(admitted.utf8))
        guard entry == package else { throw RegistryError.mismatchedPackage }
        #else
        throw DevicePluginRuntimeError.unavailable
        #endif
    }

    func previewLocalPackage(_ package: RegistryPackage) throws -> RegistryPreview {
        #if canImport(VaporCoreBindings)
        guard let surface else { throw DevicePluginRuntimeError.unavailable }
        let json = try surface.previewSignedPackage(id: package.id, sha256: package.sha256)
        let preview = try JSONDecoder().decode(RegistryPreview.self, from: Data(json.utf8))
        guard package.matches(preview) else { throw RegistryError.mismatchedPackage }
        _ = try preview.grants()
        return preview
        #else
        throw DevicePluginRuntimeError.unavailable
        #endif
    }

    func installReviewedLocalPackage(_ approved: RegistryPreview) throws {
        #if canImport(VaporCoreBindings)
        guard let surface else { throw DevicePluginRuntimeError.unavailable }
        _ = try approved.grants()
        let json = try surfaceLock.withLock {
            try surface.installSignedPackage(id: approved.id, sha256: approved.sha256, approvalToken: approved.approvalToken)
        }
        let installed = try JSONDecoder().decode(RegistryPreview.self, from: Data(json.utf8))
        guard installed.sha256 == approved.sha256, installed.id == approved.id,
              installed.publisher == approved.publisher, installed.version == approved.version else { throw RegistryError.mismatchedPackage }
        NotificationCenter.default.post(name: .vaporDeviceExtensionsChanged, object: nil)
        #else
        throw DevicePluginRuntimeError.unavailable
        #endif
    }
}
