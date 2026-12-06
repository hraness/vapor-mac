import SwiftUI
import VaporMacCore

public struct VaporSessionHistoryView: View {
    public typealias Loader = @Sendable (String?, String, SessionHistoryCursor?) async throws -> SessionHistoryPage
    private let hosts: [HostSummary]
    private let requiresHost: Bool
    private let load: Loader
    private let close: () -> Void
    @State private var hostID: String?
    @State private var query = ""
    @State private var submitted = ""
    @State private var cursors: [SessionHistoryCursor] = []
    @State private var page: SessionHistoryPage?
    @State private var displayed: SessionHistoryRow?
    @State private var error: String?
    @State private var request = UUID()

    public init(hosts: [HostSummary], hostID: String?, requiresHost: Bool, load: @escaping Loader, close: @escaping () -> Void) {
        self.hosts = hosts
        self.requiresHost = requiresHost
        self.load = load
        self.close = close
        _hostID = State(initialValue: hostID ?? (hosts.count == 1 ? hosts.first?.hostId : nil))
    }

    public init(client: VaporClient, hosts: [HostSummary], hostID: String?, close: @escaping () -> Void) {
        self.init(hosts: hosts, hostID: hostID, requiresHost: client.mode.isCloudRelay, load: { hostID, query, before in
            try await client.fetchSessionHistory(hostId: hostID, query: query, before: before)
        }, close: close)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button(displayed == nil ? "Back to sessions" : "Back to results") {
                    if displayed == nil { close() } else { displayed = nil }
                }.buttonStyle(VaporActionButtonStyle(variant: .secondary))
                Spacer()
                Text("Session history").font(VaporFont.bold(15))
            }
            if let displayed {
                VaporSmoothScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(displayed.title).font(VaporFont.bold(16))
                        if let state = displayed.state { Text(state.displayLabel).font(VaporFont.regular(12)).foregroundStyle(VaporTheme.inkMuted) }
                        if page?.previewIds.contains(displayed.id) == true { Text("Large record · abbreviated preview").font(VaporFont.regular(11)) }
                        Text(displayed.prompt).font(VaporFont.regular(14)).textSelection(.enabled)
                        if let headline = displayed.headline, !headline.isEmpty { Text(headline).font(VaporFont.regular(12)) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                if requiresHost && hosts.count > 1 {
                    VaporHostFilterBar(hosts: hosts, selectedHostId: hostID) { id in
                        hostID = id
                        startSearch()
                    }
                }
                HStack {
                    TextField("Search session history", text: $query).textFieldStyle(.plain).onSubmit(startSearch)
                    Button("Search", action: startSearch).buttonStyle(VaporActionButtonStyle(variant: .secondary))
                        .disabled(query.utf8.count > 256)
                }.padding(8).background(VaporTheme.fieldBg, in: RoundedRectangle(cornerRadius: 5))
                if requiresHost && hostID == nil {
                    Text("Choose a Mac to browse its session history.")
                } else if let error {
                    Text(error).foregroundStyle(VaporTheme.warn)
                    Button("Retry") { reload() }.buttonStyle(VaporActionButtonStyle(variant: .secondary))
                } else if let page {
                    if page.tasks.isEmpty {
                        Text(page.nextCursor == nil ? "No sessions matched." : "No matches on this page. Continue to search older sessions.")
                    }
                    VaporSmoothScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(page.tasks, id: \.id) { row in
                                Button { displayed = row } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(row.title.isEmpty ? row.prompt : row.title).lineLimit(2).font(VaporFont.bold(13))
                                        Text([row.project, row.state?.displayLabel].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1).font(VaporFont.regular(11)).foregroundStyle(VaporTheme.inkMuted)
                                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                VaporHairline(subtle: true)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack {
                        if !cursors.isEmpty { Button("Previous page") { cursors.removeLast(); reload() }.buttonStyle(VaporActionButtonStyle(variant: .secondary)) }
                        Spacer()
                        if let next = page.nextCursor { Button("Older sessions") { cursors.append(next); reload() }.buttonStyle(VaporActionButtonStyle(variant: .secondary)) }
                    }
                } else { ProgressView("Loading sessions…") }
            }
            Spacer(minLength: 0)
        }
        .font(VaporFont.regular(13)).foregroundStyle(VaporTheme.ink)
        .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(VaporTheme.panelBg)
        .task(id: request) {
            guard !requiresHost || hostID != nil else { return }
            do {
                var before = cursors.last
                // Sparse searches may cross empty, bounded server scan windows. Keep one gesture bounded locally too.
                for attempt in 0..<4 {
                    let result = try await load(hostID, submitted, before)
                    try Task.checkCancellation()
                    guard attempt < 3, result.tasks.isEmpty, let next = result.nextCursor else { page = result; break }
                    before = next
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        }
    }

    private func startSearch() {
        guard query.utf8.count <= 256 else { return }
        submitted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        cursors = []
        reload()
    }
    private func reload() {
        error = nil
        page = nil
        request = UUID()
    }
}
