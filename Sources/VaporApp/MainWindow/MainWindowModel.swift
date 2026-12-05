import AppKit
import Observation
import SwiftUI
import VaporMacCore
import VaporUI

/// What the right-hand side of the main window shows.
enum MainPane: Equatable {
    case sessions
    case newSession
    case settings
}

enum MainSettingsSection: String, CaseIterable, Identifiable {
    case accounts
    case browser
    case extensions
    case activity
    case general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accounts: return "Accounts"
        case .browser: return "Browser"
        case .extensions: return "Extensions"
        case .activity: return "Activity"
        case .general: return "General"
        }
    }
}

enum MainWindowMetrics {
    static let defaultSize = CGSize(width: 960, height: 620)
    static let minimumSize = CGSize(width: 700, height: 440)
    static let sidebarWidth: CGFloat = 296
    /// Text columns stop growing here so lines stay readable in a wide window.
    static let readableWidth: CGFloat = 640
    static let detailPadding: CGFloat = 24
}

/// The main window's own state: what is selected, what is being typed into the filter, and
/// what the right side shows. Session data stays in `PoolStore`.
@MainActor
@Observable
final class MainWindowModel {
    var pane: MainPane = .sessions
    var settingsSection: MainSettingsSection = .accounts
    var selection: String?
    var filter = ""
    var filterFocusRequest = 0
    var isFilterFocused = false
    var showsAllRecent = false

    /// The session whose name is being edited in place, and the text so far.
    var renamingTaskId: String?
    var renameDraft = ""

    /// Height of the strip that shares the title bar, and the room the window buttons
    /// take at its leading edge. Measured from the real window.
    var titlebarHeight: CGFloat = 38
    var windowButtonsInset: CGFloat = 78

    @ObservationIgnored private var lastOrder: [String] = []
    @ObservationIgnored private var lastFilter = ""
    /// Set by a keyboard move so the list scrolls the new selection into view once.
    @ObservationIgnored var revealsSelection = false

    /// Sessions in list order, after the filter.
    func visibleGroups(_ store: PoolStore) -> TaskGroups {
        let filtered = SessionBrowser.filter(store.state.filteredTasks, query: filter)
        return TaskPresentation.groups(filtered)
    }

    func ordered(_ store: PoolStore) -> [TaskRecord] {
        SessionBrowser.ordered(visibleGroups(store))
    }

    /// The listed sessions that have a row on screen. Recent folds to its first few
    /// unless it was opened or a filter is narrowing the list.
    func drawn(_ store: PoolStore) -> [TaskRecord] {
        let groups = visibleGroups(store)
        let folds = filter.isEmpty && !showsAllRecent && groups.done.count > TaskPresentation.recentLimit
        guard folds else { return SessionBrowser.ordered(groups) }
        let hidden = Set(groups.done.dropFirst(TaskPresentation.recentLimit).map(\.id))
        return SessionBrowser.ordered(groups).filter { !hidden.contains($0.id) }
    }

    func selectedTask(_ store: PoolStore) -> TaskRecord? {
        guard let selection else { return nil }
        return store.state.filteredTasks.first { $0.id == selection }
    }

    /// Keeps the selection on a listed session as the list changes under it.
    func syncSelection(_ store: PoolStore) {
        // Only rows that are drawn can be selected: the folded part of Recent is not.
        let ordered = drawn(store)
        let resolved = SessionBrowser.resolveSelection(
            current: selection,
            previousOrder: lastOrder,
            ordered: ordered,
            queryChanged: filter != lastFilter
        )
        if resolved != selection {
            selection = resolved
        }
        lastFilter = filter
        lastOrder = ordered.map(\.id)
        if let renamingTaskId, !ordered.contains(where: { $0.id == renamingTaskId }) {
            cancelRename()
        }
    }

    func select(_ id: String, store: PoolStore? = nil, reveal: Bool = false) {
        if renamingTaskId != nil, renamingTaskId != id {
            cancelRename()
        }
        if let store, !showsAllRecent,
           let index = visibleGroups(store).done.firstIndex(where: { $0.id == id }),
           index >= TaskPresentation.recentLimit
        {
            showsAllRecent = true
        }
        if reveal {
            revealsSelection = true
        }
        selection = id
        pane = .sessions
    }

    func moveSelection(by delta: Int, store: PoolStore) {
        let ordered = ordered(store)
        guard let next = SessionBrowser.move(selection: selection, by: delta, in: ordered) else { return }
        // Arrowing past the folded part of Recent opens it rather than selecting a row
        // that is not drawn.
        if !showsAllRecent,
           let index = visibleGroups(store).done.firstIndex(where: { $0.id == next }),
           index >= TaskPresentation.recentLimit
        {
            showsAllRecent = true
        }
        // Only a move scrolls the list: at either end there is nothing new to bring in.
        revealsSelection = next != selection
        select(next)
    }

    func showNewSession(store: PoolStore) {
        cancelRename()
        pane = .newSession
        store.promptFocusRequest &+= 1
    }

    func showSettings(_ section: MainSettingsSection? = nil) {
        cancelRename()
        if let section {
            settingsSection = section
        }
        pane = .settings
    }

    /// The filter belongs to the session list, so asking for it from another pane goes
    /// back to the list, where its arrows and Return work.
    func focusFilter() {
        cancelRename()
        pane = .sessions
        filterFocusRequest &+= 1
    }

    func beginRename(_ task: TaskRecord) {
        pane = .sessions
        selection = task.id
        renameDraft = TaskPresentation.title(task)
        renamingTaskId = task.id
    }

    func cancelRename() {
        renamingTaskId = nil
        renameDraft = ""
    }

    func commitRename(store: PoolStore) {
        guard let id = renamingTaskId,
              let task = store.state.tasks.first(where: { $0.id == id })
        else {
            cancelRename()
            return
        }
        let draft = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        cancelRename()
        // An unchanged or emptied name is not a rename.
        guard !draft.isEmpty, draft != TaskPresentation.title(task) else { return }
        Task { await store.renameTask(task, to: draft) }
    }

    /// Escape backs out of the innermost thing: an edit, then a side pane, then the filter.
    /// A side pane goes first: leaving New session or Settings should not also clear a
    /// filter typed earlier.
    /// Returns false when there was nothing to back out of.
    func handleEscape() -> Bool {
        if renamingTaskId != nil {
            cancelRename()
            return true
        }
        if pane != .sessions {
            pane = .sessions
            return true
        }
        if !filter.isEmpty {
            filter = ""
            return true
        }
        return false
    }
}
