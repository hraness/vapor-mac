import Foundation
#if canImport(CVaporAppCore)
import CVaporAppCore
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Owns one Rust app-core handle and all returned strings. The desktop bundle and the
/// iOS framework provide the same C exports as vapor-app-core/include/vapor_app_core.h.
private final class NativeAppCore: @unchecked Sendable {
    typealias New = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> OpaquePointer?
    typealias Free = @convention(c) (OpaquePointer) -> Void
    typealias StringFree = @convention(c) (UnsafeMutablePointer<CChar>) -> Void
    typealias Slot = @convention(c) (OpaquePointer, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
    typealias Page = @convention(c) (OpaquePointer, UnsafePointer<CChar>, UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?

    typealias Project = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, Float) -> UnsafeMutablePointer<CChar>?

    let library: UnsafeMutableRawPointer?
    let project: Project
    let handle: OpaquePointer
    let free: Free
    let stringFree: StringFree
    let slot: Slot
    let page: Page
    let lock = NSLock()

    init?(path: String?) {
        #if canImport(CVaporAppCore)
        if path == nil {
            guard let native = vapor_core_new(nil, "apple") else { return nil }
            library = nil
            handle = native
            free = { vapor_core_free($0) }
            stringFree = { vapor_core_string_free($0) }
            slot = { vapor_core_evaluate_slot_json($0, $1, $2, $3) }
            page = { vapor_core_evaluate_page_json($0, $1, $2) }
            project = { vapor_core_project_sessions_json($0, $1, $2) }
            return
        }
        #endif
        let resolved = path ?? Bundle.main.privateFrameworksURL?.appendingPathComponent("VaporAppCore.framework/VaporAppCore").path
        guard let resolved, let lib = dlopen(resolved, RTLD_NOW | RTLD_LOCAL) else { return nil }
        func symbol<T>(_ name: String, _: T.Type) -> T? {
            dlsym(lib, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let make = symbol("vapor_core_new", New.self),
              let free = symbol("vapor_core_free", Free.self),
              let stringFree = symbol("vapor_core_string_free", StringFree.self),
              let slot = symbol("vapor_core_evaluate_slot_json", Slot.self),
              let page = symbol("vapor_core_evaluate_page_json", Page.self),
              let project = symbol("vapor_core_project_sessions_json", Project.self),
              let handle = make(nil, "apple") else { dlclose(lib); return nil }
        self.library = lib
        self.handle = handle
        self.free = free
        self.stringFree = stringFree
        self.slot = slot
        self.page = page
        self.project = project
    }

    deinit {
        free(handle)
        if let library { dlclose(library) }
    }

    func read(_ operation: () -> UnsafeMutablePointer<CChar>?) -> JSONValue? {
        lock.lock()
        defer { lock.unlock() }
        guard let pointer = operation() else { return nil }
        defer { stringFree(pointer) }
        return try? JSONDecoder().decode(JSONValue.self, from: Data(String(cString: pointer).utf8))
    }
}

// MARK: - Composable Slot Lens Registration (`:around`, `:after`, `:replace`)

/// Context passed into a malleable UI slot presenter.
public struct VaporSlotContext: Codable, Equatable, Sendable {
    public let slot: VaporSlotId
    public let task: VaporTask?
    public let forum: ForumSnapshot?
    public let selectedForumThreadId: String?
    public let forumFilter: String

    public init(
        slot: VaporSlotId,
        task: VaporTask? = nil,
        forum: ForumSnapshot? = nil,
        selectedForumThreadId: String? = nil,
        forumFilter: String = ""
    ) {
        self.slot = slot
        self.task = task
        self.forum = forum
        self.selectedForumThreadId = selectedForumThreadId
        self.forumFilter = forumFilter
    }
}

/// A registered UI slot lens (mirrors QuickJS-NG `.ts` slot presenters in `vapor-app-core`).
public struct VaporSlotLens: Sendable {
    public let id: String
    public let pluginId: String
    public let slot: VaporSlotId
    public let advice: VaporSlotAdviceKind
    public let evaluate: @Sendable (VaporSlotContext, VaporViewNode) -> VaporViewNode

    public init(
        id: String,
        pluginId: String,
        slot: VaporSlotId,
        advice: VaporSlotAdviceKind = .around,
        evaluate: @escaping @Sendable (VaporSlotContext, VaporViewNode) -> VaporViewNode
    ) {
        self.id = id
        self.pluginId = pluginId
        self.slot = slot
        self.advice = advice
        self.evaluate = evaluate
    }
}

// MARK: - Canonical `VaporAppCoreBridge`

/// Unified client brain bridge used by `VaporApp` (macOS) and `VaporIOS` (iOS/iPadOS).
///
/// Automatically routes calls to `libvapor_app_core` over C-ABI / UniFFI when linked or bundled,
/// with an identical pure-Foundation engine so Linux CI (`swift:6.0-jammy`) and offline tests
/// run deterministically in `< 1 ms`.
public final class VaporAppCoreBridge: @unchecked Sendable {
    public static let shared = VaporAppCoreBridge()

    private let lock = NSLock()
    private let nativeSymbols: NativeAppCore?
    private var sessionCache: (tasks: [TaskRecord], query: String, width: Float, groups: TaskGroups)?
    private var customLenses: [VaporSlotLens] = []

    public init(explicitLibraryPath: String? = nil) {
        self.nativeSymbols = NativeAppCore(path: explicitLibraryPath)
    }

    /// True when `libvapor_app_core` C-ABI symbols are linked or dynamically loaded in this process.
    public var isNativeRustCoreLoaded: Bool {
        nativeSymbols != nil
    }

    public func viewportClass(widthPoints: Double) -> VaporViewportClass {
        return VaporViewportClass.resolve(widthPoints: widthPoints)
    }

    /// Keeps relay host identity and forward-compatible task fields when projecting the Rust row order.
    public func sessionGroups(_ tasks: [TaskRecord], query: String, width: Float = 800) -> TaskGroups {
        lock.lock()
        if let cached = sessionCache, cached.query == query, cached.width == width, cached.tasks == tasks {
            lock.unlock()
            return cached.groups
        }
        lock.unlock()
        let groups = projectedGroups(tasks, query: query, width: width)
            ?? TaskPresentation.groups(SessionBrowser.filter(tasks, query: query))
        lock.lock()
        sessionCache = (tasks, query, width, groups)
        lock.unlock()
        return groups
    }

    private func projectedGroups(_ tasks: [TaskRecord], query: String, width: Float) -> TaskGroups? {
        guard let core = nativeSymbols, let encoded = try? JSONEncoder().encode(tasks),
              let json = String(data: encoded, encoding: .utf8),
              let wire = core.read({ core.project(json, query, width) }),
              let sections = wire["sections"]?.arrayValue else { return nil }
        var originals: [String: TaskRecord] = [:]
        for task in tasks { originals[task.hostIdentity] = task }
        var groups = TaskGroups()
        for section in sections {
            guard let rows = section["rows"]?.arrayValue else { return nil }
            var projected: [TaskRecord] = []
            for row in rows {
                guard let task = row["task"], let id = task["id"]?.stringValue,
                      let original = originals[task["host_id"]?.stringValue.map { "\($0):\(id)" } ?? id] else { return nil }
                projected.append(original)
            }
            switch section["bucket"]?.stringValue {
            case "needs_you": groups.needsYou = projected
            case "working": groups.working = projected
            case "ready": groups.ready = projected
            case "recent": groups.done = projected
            default: return nil
            }
        }
        return groups
    }

    // MARK: - Lens Management

    public func registerLens(_ lens: VaporSlotLens) {
        lock.lock()
        defer { lock.unlock() }
        customLenses.removeAll { $0.id == lens.id }
        customLenses.append(lens)
    }

    public func unregisterLenses(pluginId: String) {
        lock.lock()
        defer { lock.unlock() }
        customLenses.removeAll { $0.pluginId == pluginId }
    }

    public func resetCustomLenses() {
        lock.lock()
        defer { lock.unlock() }
        customLenses.removeAll()
    }

    // MARK: - Built-in Lenses (`@vapor/bonsai-namer` & `@vapor/forum`)

    public static let bonsaiRowLeadingLens = VaporSlotLens(
        id: "@vapor/bonsai-namer:session.row.leading_visual",
        pluginId: "@vapor/bonsai-namer",
        slot: .sessionRowLeadingVisual,
        advice: .around
    ) { context, inner in
        guard let task = context.task, let sha = task.sessionArtIconSha256 else {
            return inner
        }
        return .iconTile(
            sha256: sha,
            sizePt: 18.0,
            cornerRadiusPt: 4.5,
            statusMark: TaskPresentation.mark(for: task),
            wrapsDefaultSlot: inner.containsDefaultSlot
        )
    }

    public static let bonsaiHeaderVisualLens = VaporSlotLens(
        id: "@vapor/bonsai-namer:session.detail.header_visual",
        pluginId: "@vapor/bonsai-namer",
        slot: .sessionDetailHeaderVisual,
        advice: .around
    ) { context, inner in
        guard let task = context.task, let sha = task.sessionArtIconSha256 else {
            return inner
        }
        return .iconTile(
            sha256: sha,
            sizePt: 20.0,
            cornerRadiusPt: 5.0,
            statusMark: TaskPresentation.mark(for: task),
            wrapsDefaultSlot: inner.containsDefaultSlot
        )
    }

    public static let bonsaiRowBadgesLens = VaporSlotLens(
        id: "@vapor/bonsai-namer:session.row.badges",
        pluginId: "@vapor/bonsai-namer",
        slot: .sessionRowBadges,
        advice: .after
    ) { context, _ in
        guard let task = context.task,
              let badge = task.facets["session-art"]?["badge"]?.stringValue,
              !badge.isEmpty else {
            return .stack(axis: .horizontal, spacingPt: 4, children: [])
        }
        return .badgePill(text: badge, tone: .neutral)
    }

    private func activeLenses(for slot: VaporSlotId) -> [VaporSlotLens] {
        let builtins: [VaporSlotLens]
        switch slot {
        case .sessionRowLeadingVisual:
            builtins = [Self.bonsaiRowLeadingLens]
        case .sessionDetailHeaderVisual:
            builtins = [Self.bonsaiHeaderVisualLens]
        case .sessionRowBadges:
            builtins = [Self.bonsaiRowBadgesLens]
        default:
            builtins = []
        }
        lock.lock()
        let extras = customLenses.filter { $0.slot == slot }
        lock.unlock()
        return builtins + extras
    }

    // MARK: - Slot Evaluation

    /// Evaluates a semantic UI slot by composing `:replace`, `:around`, and `:after` lenses
    /// around `.defaultSlot` (Emacs `defadvice` / CLIM presentation semantics).
    public func evaluateSlot(_ context: VaporSlotContext) -> VaporViewNode {
        if let core = nativeSymbols, let task = context.task,
           let data = try? JSONEncoder().encode(task), let json = String(data: data, encoding: .utf8),
           let wire = core.read({ core.slot(core.handle, context.slot.rawValue, json, #"{"kind":"default_slot"}"#) }),
           let node = Self.nativeSlot(wire, task: task) {
            return applyCustomLenses(to: node, context: context)
        }

        let base: VaporViewNode
        switch context.slot {
        case .workspacePages:
            if let forum = context.forum {
                base = projectForumPage(
                    snapshot: forum,
                    selectedThreadId: context.selectedForumThreadId,
                    filter: context.forumFilter
                )
            } else {
                base = .defaultSlot
            }
        default:
            base = .defaultSlot
        }
        return applyLenses(activeLenses(for: context.slot), base: base, context: context)
    }

    private static func nativeSlot(_ wire: JSONValue, task: VaporTask) -> VaporViewNode? {
        switch wire["kind"]?.stringValue {
        case "default_slot": return .defaultSlot
        case "icon_tile":
            guard let hash = wire["icon_sha256"]?.stringValue else { return .defaultSlot }
            let wraps = wire["child"]?["kind"]?.stringValue == "default_slot"
            return .iconTile(sha256: hash, sizePt: min(128, max(1, wire["size_pt"]?.doubleValue ?? 18)),
                             statusMark: wraps ? TaskPresentation.mark(for: task) : nil, wrapsDefaultSlot: wraps)
        case "badge_pill": return wire["label"]?.stringValue.map { .badgePill(text: $0) }
        case "status_banner": return wire["message"]?.stringValue.map { .statusBanner(tone: .neutral, title: "", message: $0) }
        case "action_button":
            guard let id = wire["id"]?.stringValue, let label = wire["label"]?.stringValue else { return nil }
            return .actionButton(id: id, label: label)
        case "stack":
            guard let axis = VaporStackAxis(rawValue: wire["axis"]?.stringValue ?? ""), let nodes = wire["children"]?.arrayValue else { return nil }
            return .stack(axis: axis, spacingPt: min(64, max(0, wire["gap_pt"]?.doubleValue ?? 0)),
                          children: nodes.compactMap { nativeSlot($0, task: task) })
        default: return nil
        }
    }

    public func evaluateTaskSlot(_ slot: VaporSlotId, task: VaporTask) -> VaporViewNode {
        evaluateSlot(VaporSlotContext(slot: slot, task: task))
    }

    private func applyCustomLenses(to initial: VaporViewNode, context: VaporSlotContext) -> VaporViewNode {
        lock.lock()
        let extras = customLenses.filter { $0.slot == context.slot }
        lock.unlock()
        guard !extras.isEmpty else { return initial }
        return applyLenses(extras, base: initial, context: context)
    }

    private func applyLenses(
        _ lenses: [VaporSlotLens],
        base: VaporViewNode,
        context: VaporSlotContext
    ) -> VaporViewNode {
        var current = base
        for lens in lenses {
            switch lens.advice {
            case .replace:
                current = lens.evaluate(context, current)
            case .around:
                current = lens.evaluate(context, current)
            case .after:
                let trailing = lens.evaluate(context, current)
                if case .stack(_, _, let children) = trailing, children.isEmpty {
                    continue
                }
                let axis: VaporStackAxis = (context.slot == .sessionDetailBodyCards) ? .vertical : .horizontal
                if case .defaultSlot = current {
                    current = .stack(axis: axis, spacingPt: 6, children: [.defaultSlot, trailing])
                } else if case .stack(let existingAxis, let spacing, var children) = current, existingAxis == axis {
                    children.append(trailing)
                    current = .stack(axis: axis, spacingPt: spacing, children: children)
                } else {
                    current = .stack(axis: axis, spacingPt: 6, children: [current, trailing])
                }
            }
        }
        return current
    }

    // MARK: - `@vapor/forum` Workspace Page Projection

    /// Projects a `ForumSnapshot` into a declarative `VaporViewNode` tree rendered natively on Mac and iOS.
    public func projectForumPage(
        snapshot: ForumSnapshot,
        selectedThreadId: String? = nil,
        filter: String = ""
    ) -> VaporViewNode {
        let words = filter
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)

        let matchingThreads = snapshot.threads.filter { thread in
            guard !words.isEmpty else { return true }
            let threadPosts = snapshot.posts.filter { $0.threadId == thread.id }
            let haystack = ([thread.title, thread.project, thread.authorLabel, thread.status]
                + threadPosts.map(\.bodyMd))
                .joined(separator: "\n")
                .lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
        .sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id < rhs.id
        }

        if let selectedId = selectedThreadId,
           let thread = matchingThreads.first(where: { $0.id == selectedId })
            ?? snapshot.threads.first(where: { $0.id == selectedId })
        {
            let posts = snapshot.posts
                .filter { $0.threadId == thread.id }
                .sorted { $0.createdAt < $1.createdAt }
            let questions = snapshot.questions
                .filter { $0.project == thread.project }
                .sorted { $0.createdAt < $1.createdAt }
            let decisions = snapshot.decisions
                .filter { $0.project == thread.project }
                .sorted { $0.createdAt > $1.createdAt }
            return .threadView(thread: thread, posts: posts, questions: questions, decisions: decisions)
        }

        if let core = nativeSymbols, let data = try? JSONEncoder().encode(snapshot),
           let json = String(data: data, encoding: .utf8),
           let page = core.read({ core.page(core.handle, "forum", json) }),
           let projected = page["sections"]?.arrayValue {
            let matchedIds = Set(matchingThreads.map(\.id))
            var sections: [VaporViewSection] = []
            for section in projected {
                guard let key = section["id"]?.stringValue, let title = section["title"]?.stringValue else { continue }
                var rows: [VaporViewNode] = []
                for item in section["items"]?.arrayValue ?? [] {
                    guard let id = item["id"]?.stringValue, let name = item["title"]?.stringValue else { continue }
                    let subtitle = item["subtitle"]?.stringValue ?? ""
                    let haystack = (name + " " + subtitle).lowercased()
                    if key == "threads" {
                        guard matchedIds.contains(id) else { continue }
                        rows.append(.actionButton(id: "forum.thread." + id, label: name))
                    } else if words.allSatisfy({ haystack.contains($0) }) {
                        if key == "open_questions", snapshot.questions.contains(where: { $0.id == id && $0.isUnansweredOwnerQuestion }) {
                            rows.append(.statusBanner(tone: .warn, title: name, message: subtitle, actionLabel: "Answer", actionId: "forum.question." + id))
                        } else {
                            rows.append(.keyValueCard(title: nil, rows: [VaporKeyValueRow(id: id, label: name, value: subtitle, monospace: false)]))
                        }
                    }
                }
                if !rows.isEmpty { sections.append(VaporViewSection(id: key, title: title, rows: rows)) }
            }
            if !sections.isEmpty { return .sectionList(sections: sections) }
        }

        var sections: [VaporViewSection] = []

        let unanswered = snapshot.unansweredOwnerQuestions.filter { q in words.allSatisfy { (q.question + " " + q.project).lowercased().contains($0) } }
        if !unanswered.isEmpty {
            let questionNodes: [VaporViewNode] = unanswered.map { q in
                .statusBanner(
                    tone: .warn,
                    title: "Question · \(q.project)",
                    message: q.question,
                    actionLabel: "Answer",
                    actionId: "forum.question.\(q.id)"
                )
            }
            sections.append(
                VaporViewSection(
                    id: "forum.needs_you",
                    title: unanswered.count > 1 ? "Needs you · \(unanswered.count)" : "Needs you",
                    dotTone: .warn,
                    rows: questionNodes
                )
            )
        }

        let keptDecisions = snapshot.decisions.filter { d in d.status == .kept && words.allSatisfy { (d.title + " " + d.rationale + " " + d.project).lowercased().contains($0) } }
        if !keptDecisions.isEmpty {
            let rows = keptDecisions.prefix(6).map { d in
                VaporKeyValueRow(id: d.id, label: d.project, value: "\(d.title) — \(d.rationale)", monospace: false)
            }
            sections.append(
                VaporViewSection(
                    id: "forum.decisions",
                    title: keptDecisions.count > 1 ? "Kept decisions · \(keptDecisions.count)" : "Kept decisions",
                    dotTone: .ok,
                    rows: [.keyValueCard(title: nil, rows: Array(rows))]
                )
            )
        }

        if !matchingThreads.isEmpty {
            let threadNodes: [VaporViewNode] = matchingThreads.map { thread in
                let posts = snapshot.posts.filter { $0.threadId == thread.id }
                let questions = snapshot.questions.filter { $0.project == thread.project }
                return .threadView(thread: thread, posts: posts, questions: questions, decisions: [])
            }
            sections.append(
                VaporViewSection(
                    id: "forum.threads",
                    title: matchingThreads.count > 1 ? "Threads · \(matchingThreads.count)" : "Threads",
                    dotTone: nil,
                    rows: threadNodes
                )
            )
        }

        if sections.isEmpty {
            return .statusBanner(
                tone: .neutral,
                title: words.isEmpty ? "No forum threads yet" : "No threads match “\(filter)”",
                message: words.isEmpty
                    ? "Agents post architectural decisions, task claims, and owner questions here via `vf ask` and `vf decide`."
                    : "Try searching by project name, decision title, or session label."
            )
        }

        return .sectionList(sections: sections)
    }

    public func workspacePages(
        forum: ForumSnapshot,
        selectedThreadId: String? = nil,
        filter: String = ""
    ) -> [VaporWorkspacePageDescriptor] {
        let root = evaluateSlot(
            VaporSlotContext(
                slot: .workspacePages,
                forum: forum,
                selectedForumThreadId: selectedThreadId,
                forumFilter: filter
            )
        )
        return [
            VaporWorkspacePageDescriptor(
                id: "forum",
                pluginId: "@vapor/forum",
                title: "Forum",
                glyph: "comment-discussion",
                badgeCount: forum.unansweredOwnerQuestions.count,
                rootNode: root
            )
        ]
    }
}
