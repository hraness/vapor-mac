import Foundation

public struct InstalledWorkspacePage: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let pluginId: String

    enum CodingKeys: String, CodingKey {
        case id, title
        case pluginId = "plugin_id"
    }

    public static let forum = Self(id: "forum", title: "Forum", pluginId: "@vapor/forum")

    public static func validID(_ id: String) -> Bool {
        !id.isEmpty && id != "." && id != ".." && id.utf8.count <= 128 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
        }
    }

    public static func checked(_ list: [Self]) throws -> [Self] {
        guard list.count <= 256 else { throw WorkspacePageError.invalid }
        var seen = Set<String>()
        for page in list {
            guard validID(page.id), !page.title.isEmpty, page.title.utf16.count <= 128,
                  !page.pluginId.isEmpty, page.pluginId.utf8.count <= 256, seen.insert(page.id).inserted else {
                throw WorkspacePageError.invalid
            }
        }
        return list
    }
}

public enum WorkspacePageError: LocalizedError {
    case invalid, unavailable
    public var errorDescription: String? {
        switch self {
        case .invalid: return "The extension returned an unsupported workspace page."
        case .unavailable: return "This workspace page is no longer available."
        }
    }
}

public extension VaporAppCoreBridge {
    func installedWorkspacePages() throws -> [InstalledWorkspacePage] {
        #if canImport(VaporCoreBindings)
        guard let surface else { throw WorkspacePageError.unavailable }
        let json = try surface.workspacePages()
        guard json.utf8.count <= 256 * 1024 else { throw WorkspacePageError.invalid }
        return try InstalledWorkspacePage.checked(JSONDecoder().decode([InstalledWorkspacePage].self, from: Data(json.utf8)))
        #else
        return [.forum]
        #endif
    }

    func renderWorkspacePage(id: String, snapshot: ForumSnapshot) throws -> VaporViewNode {
        let state = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
        guard let wire = workspacePageWire(id, state: state) else { throw WorkspacePageError.unavailable }
        guard let node = Self.nativeSlot(wire, task: nil) else { throw WorkspacePageError.invalid }
        return node
    }
}
