import Foundation

public struct WorkspacePageLink: Hashable, Sendable {
    public let pageID: String
    public let pluginID: String
    public let hostID: String?

    public init?(_ url: URL) {
        guard url.absoluteString.utf8.count <= 1024, let address = URLComponents(url: url, resolvingAgainstBaseURL: false),
              address.scheme == "vapor", address.percentEncodedHost == "workspace", address.percentEncodedPath == "/page",
              address.user == nil, address.password == nil, address.port == nil, address.fragment == nil else { return nil }
        var fields: [String: String] = [:]
        for item in address.queryItems ?? [] {
            guard ["id", "plugin_id", "host_id"].contains(item.name), let value = item.value, !value.isEmpty,
                  fields.updateValue(value, forKey: item.name) == nil else { return nil }
        }
        guard let id = fields["id"], InstalledWorkspacePage.validID(id), let plugin = fields["plugin_id"],
              plugin.utf8.count <= 160, plugin.utf8.allSatisfy({ Self.isIdentifierByte($0) || [47, 58, 64].contains($0) }) else { return nil }
        if let host = fields["host_id"], !(host.utf8.count <= 128 && host.utf8.allSatisfy(Self.isIdentifierByte)) { return nil }
        pageID = id
        pluginID = plugin
        hostID = fields["host_id"]
    }

    private static func isIdentifierByte(_ value: UInt8) -> Bool {
        (48...57).contains(value) || (65...90).contains(value) || (97...122).contains(value) || [45, 46, 95].contains(value)
    }

    public func permits(_ mode: RelayConnectionMode, knownHosts: [HostSummary]) -> Bool {
        switch mode {
        case .local: return mode.isLocalLoopback && hostID == nil
        case .cloudRelay(_, let token):
            guard !token.isEmpty, let hostID else { return false }
            return knownHosts.contains { $0.hostId == hostID }
        }
    }

    public func resolve(in catalog: WorkspacePageCatalog) -> InstalledWorkspacePage? {
        catalog.pages.first { $0.id == pageID && $0.pluginId == pluginID }
    }
}

/// The account mode and request identity prevent a deferred URL callback crossing accounts or repeating on refresh.
public struct WorkspacePageHandoff: Equatable, Sendable {
    public let id = UUID()
    public let link: WorkspacePageLink
    public let mode: RelayConnectionMode

    public init(link: WorkspacePageLink, mode: RelayConnectionMode) { self.link = link; self.mode = mode }
}

#if os(macOS) || os(iOS)
public extension VaporClient {
    func canOpenWorkspaceLink(_ link: WorkspacePageLink, knownHosts: [HostSummary]) async -> Bool {
        if link.permits(mode, knownHosts: knownHosts) { return true }
        guard case .cloudRelay(_, let token) = mode, !token.isEmpty, link.hostID != nil, knownHosts.isEmpty else { return false }
        guard let confirmed = try? await fetchHosts() else { return false }
        return link.permits(mode, knownHosts: confirmed)
    }
}
#endif
