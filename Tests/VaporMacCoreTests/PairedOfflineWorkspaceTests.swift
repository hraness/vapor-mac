import XCTest
@testable import VaporMacCore

final class PairedOfflineWorkspaceTests: XCTestCase {
    func testOfflineProjectionOnlyExtendsDiscussionsConfirmedBySelectedHost() {
        func thread(_ id: String) -> ForumThread {
            .init(id: id, project: "shared", title: id, status: "open", authorLabel: "owner", createdAt: 1, updatedAt: 1)
        }
        func post(_ id: String, _ thread: String) -> ForumPost {
            .init(id: id, threadId: thread, project: "shared", authorLabel: "owner", bodyMd: id, createdAt: 1)
        }
        func question(_ id: String, answer: String? = nil, decision: String? = nil) -> ForumQuestion {
            .init(id: id, project: "shared", responder: "owner", question: id, author: "owner",
                  answer: answer, answeredBy: answer.map { _ in "owner" }, keptDecisionId: decision,
                  createdAt: 1, updatedAt: answer == nil ? 1 : 2)
        }
        func decision(_ id: String) -> ForumDecision {
            .init(id: id, project: "shared", title: id, rationale: "", status: .kept, author: "owner", createdAt: 2, updatedAt: 2)
        }

        let selected = ForumSnapshot(threads: [thread("selected")], posts: [post("original", "selected")], questions: [question("q")])
        let replica = ForumSnapshot(threads: [thread("other")],
            posts: [post("original", "selected"), post("reply", "selected"), post("private", "other")],
            questions: [question("q", answer: "yes", decision: "keep"), question("other", answer: "private", decision: "secret")],
            decisions: [decision("keep"), decision("secret")])
        let view = selected.mergingPairedForum(replica)
        XCTAssertEqual(view.threads.map(\.id), ["selected"])
        XCTAssertEqual(view.posts.map(\.id), ["original", "reply"])
        XCTAssertEqual(view.questions.map(\.answer), ["yes"])
        XCTAssertEqual(view.decisions.map(\.id), ["keep"])
        XCTAssertEqual(view.mergingPairedForum(replica), view)
    }
}
