import SwiftUI
import VaporMacCore
import VaporUI

struct IOSForumPage: View {
    let store: IOSPoolStore
    @State private var snapshot = ForumSnapshot()
    @State private var selection: String?
    @State private var filter = ""
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            if let failure {
                Text(failure).font(VaporFont.regular(12)).foregroundStyle(VaporTheme.warn)
                Button("Retry") { Task { await refresh() } }.buttonStyle(VaporActionButtonStyle(variant: .secondary))
            }
            VaporForumWorkspaceView(snapshot: snapshot, selectedThreadId: $selection, filter: $filter,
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
                .id(ForumConnection(mode: store.client.mode, hostId: store.state.selectedHostId))
        }.task(id: ForumConnection(mode: store.client.mode, hostId: store.state.selectedHostId)) {
            snapshot = ForumSnapshot()
            selection = nil
            filter = ""
            failure = nil
            await refresh()
        }
    }

    private func refresh() async {
        guard !store.isPreview else { return }
        let client = store.client
        let host = store.state.selectedHostId
        do {
            let loaded = try await client.fetchForumSnapshot(hostId: host)
            guard !Task.isCancelled, client.mode == store.client.mode, host == store.state.selectedHostId else { return }
            snapshot = loaded
            failure = nil
        } catch {
            guard !Task.isCancelled, client.mode == store.client.mode, host == store.state.selectedHostId else { return }
            failure = error.localizedDescription
        }
    }

    private func submit(_ operation: (VaporClient, String?) async throws -> Void) async -> Bool {
        guard !store.isPreview else { return false }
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
