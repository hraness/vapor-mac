import SwiftUI
import VaporMacCore
import VaporUI

/// Attention-needed work precedes accounts; completed history follows them.
struct TasksView: View {
    let store: PoolStore
    let overlayCoordinator: VaporOverlayCoordinator
    let completedOnly: Bool

    private var visibleTasks: [TaskRecord] {
        store.state.filteredTasks
    }

    private var blockedTasks: [TaskRecord] {
        visibleTasks.filter { $0.state == .waiting || $0.state == .failed }
    }

    private var workingTasks: [TaskRecord] {
        visibleTasks.filter { $0.state == .working || $0.state == .launching }
    }

    private var doneTasks: [TaskRecord] {
        visibleTasks.filter {
            $0.state != .waiting && $0.state != .failed && $0.state != .working && $0.state != .launching
        }
    }

    private var showHostBadges: Bool {
        store.state.hosts.count > 1 || visibleTasks.contains(where: { $0.hostId != nil })
    }

    var body: some View {
        if !visibleTasks.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                if !completedOnly && !blockedTasks.isEmpty {
                    VaporSectionHeader("Blocked", dotColor: VaporTheme.err)
                        .padding(.horizontal, VaporTheme.horizontalMargin)
                    VStack(spacing: 2) {
                        ForEach(blockedTasks) { task in
                            TaskRowView(task: task, store: store, showHostBadge: showHostBadges, overlayCoordinator: overlayCoordinator)
                        }
                    }
                    .padding(.horizontal, 6)
                }

                if !completedOnly && !workingTasks.isEmpty {
                    VaporSectionHeader("Working")
                        .padding(.horizontal, VaporTheme.horizontalMargin)
                    VStack(spacing: 2) {
                        ForEach(workingTasks) { task in
                            TaskRowView(task: task, store: store, showHostBadge: showHostBadges, overlayCoordinator: overlayCoordinator)
                        }
                    }
                    .padding(.horizontal, 6)
                }

                if completedOnly && !doneTasks.isEmpty {
                    VaporSectionHeader("Done")
                        .padding(.horizontal, VaporTheme.horizontalMargin)
                    VStack(spacing: 2) {
                        ForEach(doneTasks) { task in
                            TaskRowView(task: task, store: store, showHostBadge: showHostBadges, overlayCoordinator: overlayCoordinator)
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Flat Rex-Style Task Row

private struct TaskRowView: View {
    let task: TaskRecord
    let store: PoolStore
    let showHostBadge: Bool
    let overlayCoordinator: VaporOverlayCoordinator
    @State private var isHovering = false

    var body: some View {
        let modelDescriptor = TaskModelResolver.resolve(
            task: task,
            leases: store.state.leases,
            accounts: store.state.accounts
        )

        ZStack(alignment: .topTrailing) {
            Button {
                Task { await store.focusTask(task) }
            } label: {
                VaporTaskRowContent(
                    task: task,
                    nowSecs: store.nowSecs,
                    hostName: showHostBadge ? store.state.hostName(for: task.hostId) : nil,
                    hideTimestamp: isHovering,
                    compact: true,
                    modelDescriptor: modelDescriptor
                )
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("vapor.task.\(task.id)")

            // Sibling hover-revealed dismiss button (never nested inside focus Button)
            Button {
                Task { await store.dismissTask(id: task.id) }
            } label: {
                VaporGlyphIcon(glyph: .close, size: 13)
                    .foregroundStyle(VaporTheme.inkMuted)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(VaporTheme.fieldBg)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Dismiss task")
            .padding(.top, 10)
            .padding(.trailing, 8)
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovering ? VaporTheme.rowHover : Color.clear)
        )
        .onHover { hovering in
            isHovering = hovering
        }
        .vaporContextMenu(id: "task.\(task.id)", coordinator: overlayCoordinator) {
            [
                VaporMenuItem(
                    id: "focus.\(task.id)",
                    title: "Focus in Rex",
                    glyph: .external,
                    action: { Task { await store.focusTask(task) } }
                ),
                VaporMenuItem(
                    id: "dismiss.\(task.id)",
                    title: "Dismiss",
                    glyph: .close,
                    isDestructive: true,
                    isDividerBefore: true,
                    action: { Task { await store.dismissTask(id: task.id) } }
                ),
            ]
        }
    }
}
