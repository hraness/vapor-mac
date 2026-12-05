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

    func selectedTask(_ store: PoolStore) -> TaskRecord? {
        guard let selection else { return nil }
        return store.state.filteredTasks.first { $0.id == selection }
    }

    /// Keeps the selection on a listed session as the list changes under it.
    func syncSelection(_ store: PoolStore) {
        let ordered = ordered(store)
        let resolved = SessionBrowser.resolveSelection(
            current: selection,
            previousOrder: lastOrder,
            ordered: ordered
        )
        if resolved != selection {
            selection = resolved
        }
        lastOrder = ordered.map(\.id)
        if let renamingTaskId, !ordered.contains(where: { $0.id == renamingTaskId }) {
            cancelRename()
        }
    }

    func select(_ id: String) {
        if renamingTaskId != nil, renamingTaskId != id {
            cancelRename()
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
        revealsSelection = true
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

    func focusFilter() {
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

    /// Escape backs out of the innermost thing: an edit, then the filter, then a side pane.
    /// Returns false when there was nothing to back out of.
    func handleEscape() -> Bool {
        if renamingTaskId != nil {
            cancelRename()
            return true
        }
        if !filter.isEmpty {
            filter = ""
            return true
        }
        if pane != .sessions {
            pane = .sessions
            return true
        }
        return false
    }
}
