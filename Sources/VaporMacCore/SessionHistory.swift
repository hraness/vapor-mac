import Foundation

public struct SessionHistoryCursor: Codable, Equatable, Hashable, Sendable {
    public let updatedAtSecs: String
    public let id: String
    enum CodingKeys: String, CodingKey { case updatedAtSecs = "updated_at_secs", id }

    public var isValid: Bool {
        guard let seconds = Int64(updatedAtSecs), seconds >= 0, String(seconds) == updatedAtSecs else { return false }
        return !id.isEmpty && id.utf8.count <= 2048 && !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    public func precedes(_ prior: Self) -> Bool {
        guard let time = Int64(updatedAtSecs), let previous = Int64(prior.updatedAtSecs) else { return false }
        return time < previous || (time == previous && id.utf8.lexicographicallyPrecedes(prior.id.utf8))
    }
}

/// The archive can project large records without opening unbounded prompt or facet data.
public struct SessionHistoryRow: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let updatedAtSecs: UInt64
    public let title: String
    public let project: String
    public let prompt: String
    public let headline: String?
    public let state: TaskState?
    enum CodingKeys: String, CodingKey { case id, title, project, prompt, headline, state, updatedAtSecs = "updated_at_secs" }

    public init(_ record: TaskRecord) {
        id = record.id
        title = record.title
        project = record.project
        prompt = record.prompt
        headline = record.headline
        state = record.state
        updatedAtSecs = record.updatedAtSecs
    }
}

public struct SessionHistoryPage: Codable, Equatable, Sendable {
    public let tasks: [SessionHistoryRow]
    public let nextCursor: SessionHistoryCursor?
    public let previewIds: [String]
    enum CodingKeys: String, CodingKey { case tasks, nextCursor = "next_cursor", previewIds = "preview_ids" }

    public init(tasks: [SessionHistoryRow], nextCursor: SessionHistoryCursor? = nil, previewIds: [String] = []) {
        self.tasks = tasks
        self.nextCursor = nextCursor
        self.previewIds = previewIds
    }
}

/// Changing account, endpoint or selected host disposes the in-memory historical page.
public struct SessionHistoryScope: Hashable {
    private let connection: RelayConnectionMode
    private let endpoint: URL
    private let hostID: String?
    private let hosts: [String]

    public init(client: VaporClient, hostID: String?, hosts: [HostSummary]) {
        connection = client.mode
        endpoint = client.cloudBaseURL
        self.hostID = hostID
        self.hosts = hosts.map(\.hostId).sorted()
    }
}
