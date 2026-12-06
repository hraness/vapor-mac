import SwiftUI
import VaporMacCore
import VaporUI

struct IOSForumPage: View {
    let store: IOSPoolStore
    @State private var snapshot = ForumSnapshot()
    @State private var selection: String?
    @State private var filter = ""
    @State private var failure: String?
    @State private var cachedAt: Date?
    private struct SavedForum: Codable, Sendable { let snapshot: ForumSnapshot; let confirmedAt: Date }
    private func cacheName(_ host: String?) -> String { host.map { "forum:host:" + $0 } ?? "forum:all" }

    var body: some View {
        VStack(spacing: 0) {
            if let cachedAt {
                Text("Last saved " + cachedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(VaporFont.regular(11)).foregroundStyle(VaporTheme.inkMuted)
            }
            if let failure {
                Text(failure).font(VaporFont.regular(12)).foregroundStyle(VaporTheme.warn)
                Button("Retry") { Task { await refresh() } }.buttonStyle(VaporActionButtonStyle(variant: .secondary))
            }
            VaporForumWorkspaceView(snapshot: snapshot, selectedThreadId: $selection, filter: $filter,
                client: store.isPreview ? nil : store.client, hostId: store.state.selectedHostId,
                handoff: Binding(get: { store.workspacePageHandoff }, set: { store.workspacePageHandoff = $0 }),
                onAnswerQuestion: { question, answer, keep in
                    await submit { client, host in
                        _ = try await client.answerForumQuestion(questionId: question.id,
                            payload: ForumAnswerRequest(answer: answer, keepDecision: keep), hostId: host)
                    }
                }, onPostReply: { thread, text in
                    await submit { client, host in
                        _ = try await client.createForumPost(ForumPostRequest(threadId: thread.id, bodyMd: text), hostId: host)
                    }
                })
                .environment(\.vaporBlobSource, store.isPreview ? nil : VaporBlobSource(client: store.client, hostId: store.state.selectedHostId))
                .id(ForumConnection(mode: store.client.mode, hostId: store.state.selectedHostId))
        }.task(id: ForumConnection(mode: store.client.mode, hostId: store.state.selectedHostId)) {
            snapshot = ForumSnapshot()
            selection = nil
            filter = ""
            failure = nil
            cachedAt = nil
            let mode = store.client.mode
            let host = store.state.selectedHostId
            if let cache = store.confirmedCache, let saved = await cache.load(SavedForum.self, name: cacheName(host)),
               !Task.isCancelled, !store.state.subscriptionRequired, mode == store.client.mode, host == store.state.selectedHostId {
                snapshot = saved.snapshot
                cachedAt = saved.confirmedAt
            }
            await refresh()
        }.onChange(of: store.state.subscriptionRequired) { _, required in
            if required {
                snapshot = ForumSnapshot()
                cachedAt = nil
                selection = nil
            } else { Task { await refresh() } }
        }
    }

    private func refresh() async {
        guard !store.isPreview, !store.state.subscriptionRequired else { return }
        let client = store.client
        let host = store.state.selectedHostId
        do {
            let loaded = try await client.fetchForumSnapshot(hostId: host)
            guard !Task.isCancelled, !store.state.subscriptionRequired, client.mode == store.client.mode, host == store.state.selectedHostId else { return }
            snapshot = loaded
            cachedAt = nil
            store.confirmedCache?.save(SavedForum(snapshot: loaded, confirmedAt: Date()), name: cacheName(host))
            failure = nil
        } catch {
            guard !Task.isCancelled, client.mode == store.client.mode, host == store.state.selectedHostId else { return }
            if store.handleReadAccessError(error) { snapshot = ForumSnapshot(); cachedAt = nil }
            failure = error.localizedDescription
        }
    }

    private func submit(_ operation: (VaporClient, String?) async throws -> Void) async -> Bool {
        guard !store.isPreview, !store.state.subscriptionRequired else { return false }
        guard cachedAt == nil else { failure = "Reconnect and refresh the thread before posting."; return false }
        let client = store.client
        let host = store.state.selectedHostId
        do {
            try await operation(client, host)
            guard client.mode == store.client.mode, host == store.state.selectedHostId else { return false }
            await refresh()
            return true
        } catch {
            guard client.mode == store.client.mode, host == store.state.selectedHostId else { return false }
            failure = error.localizedDescription
            return false
        }
    }
}
