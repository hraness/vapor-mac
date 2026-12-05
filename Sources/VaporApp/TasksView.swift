import SwiftUI
import VaporMacCore
import VaporUI

struct TasksView: View {
    let store: PoolStore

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
        VStack(spacing: 0) {
            if store.state.hosts.count > 1 {
                VaporHostFilterBar(
                    hosts: store.state.hosts,
                    selectedHostId: store.state.selectedHostId
                ) { hostId in
                    store.selectHost(hostId)
                }
                VaporHairline(subtle: true)
            }

            if visibleTasks.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if !blockedTasks.isEmpty {
                            VaporSectionHeader("Blocked", dotColor: VaporTheme.err)
                            ForEach(blockedTasks) { task in
                                TaskRowView(task: task, store: store, showHostBadge: showHostBadges)
                            }
                        }

                        if !workingTasks.isEmpty {
                            VaporSectionHeader("Working")
                            ForEach(workingTasks) { task in
                                TaskRowView(task: task, store: store, showHostBadge: showHostBadges)
                            }
                        }

                        if !doneTasks.isEmpty {
                            VaporSectionHeader("Done")
                            ForEach(doneTasks) { task in
                                TaskRowView(task: task, store: store, showHostBadge: showHostBadges)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 2)
                    .padding(.bottom, 10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    // MARK: - Calm Flat Projects Empty State

    private var emptyState: some View {
        let visibleProjects = store.state.filteredProjects
        return ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if !visibleProjects.isEmpty {
                    VaporSectionHeader("Projects")

                    VStack(spacing: 2) {
                        ForEach(visibleProjects.prefix(10)) { project in
                            ProjectRowButton(
                                project: project,
                                isSelected: store.selectedProject == project.name
                            ) {
                                store.selectedProject = project.name
                                store.shouldFocusPrompt = true
                            }
                        }
                    }
                } else {
                    VaporSectionHeader("Tasks")

                    Text("Type a prompt above to dispatch an isolated agent session in Rex.")
                        .font(VaporFont.regular(12.5))
                        .foregroundStyle(VaporTheme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 2)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct ProjectRowButton: View {
    let project: ProjectInfo
    let isSelected: Bool
    let onSelect: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                Image(systemName: "folder")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(isSelected ? VaporTheme.ink : VaporTheme.inkMuted)
                    .frame(width: 22, alignment: .center)

                Text(project.name)
                    .font(isSelected ? VaporFont.bold(13) : VaporFont.regular(13))
                    .foregroundStyle(isSelected ? VaporTheme.ink : VaporTheme.ink.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                if project.activeRexSession {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(VaporTheme.ok)
                            .frame(width: 6, height: 6)
                        Text("active")
                            .font(VaporFont.regular(12))
                            .foregroundStyle(VaporTheme.inkMuted)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? VaporTheme.tabActiveBg : (isHovered ? VaporTheme.rowHover : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - Flat Rex-Style Task Row

private struct TaskRowView: View {
    let task: TaskRecord
    let store: PoolStore
    let showHostBadge: Bool
    @State private var isHovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                Task { await store.focusTask(task) }
            } label: {
                VaporTaskRowContent(
                    task: task,
                    nowSecs: store.nowSecs,
                    hostName: showHostBadge ? store.state.hostName(for: task.hostId) : nil,
                    hideTimestamp: isHovering
                )
                .padding(.horizontal, 10)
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
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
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
            .padding(.trailing, 10)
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
        .contextMenu {
            Button("Focus in Rex") {
                Task { await store.focusTask(task) }
            }
            Divider()
            Button("Dismiss", role: .destructive) {
                Task { await store.dismissTask(id: task.id) }
            }
        }
    }
}
