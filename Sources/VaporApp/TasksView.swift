import SwiftUI
import VaporMacCore

struct TasksView: View {
    let store: PoolStore

    private var blockedTasks: [TaskRecord] {
        store.state.tasks.filter { $0.state == .waiting || $0.state == .failed }
    }

    private var workingTasks: [TaskRecord] {
        store.state.tasks.filter { $0.state == .working || $0.state == .launching }
    }

    private var doneTasks: [TaskRecord] {
        store.state.tasks.filter {
            $0.state != .waiting && $0.state != .failed && $0.state != .working && $0.state != .launching
        }
    }

    var body: some View {
        if store.state.tasks.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !blockedTasks.isEmpty {
                        VaporSectionHeader("Blocked", dotColor: VaporTheme.err)
                        ForEach(blockedTasks) { task in
                            TaskRowView(task: task, store: store)
                        }
                    }

                    if !workingTasks.isEmpty {
                        VaporSectionHeader("Working")
                        ForEach(workingTasks) { task in
                            TaskRowView(task: task, store: store)
                        }
                    }

                    if !doneTasks.isEmpty {
                        VaporSectionHeader("Done")
                        ForEach(doneTasks) { task in
                            TaskRowView(task: task, store: store)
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

    // MARK: - Calm Flat Projects Empty State

    private var emptyState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if !store.state.projects.isEmpty {
                    VaporSectionHeader("Projects")

                    VStack(spacing: 2) {
                        ForEach(store.state.projects.prefix(10)) { project in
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
    @State private var isHovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                Task { await store.focusTask(task) }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 10) {
                        VaporProviderBadge(provider: task.provider)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.title)
                                .font(VaporFont.bold(13.5))
                                .foregroundStyle(VaporTheme.ink)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            Text(rexLocationSubtitle)
                                .font(VaporFont.regular(12))
                                .foregroundStyle(VaporTheme.inkMuted)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Text(VaporTheme.relativeTime(since: task.updatedAtSecs, nowSecs: store.nowSecs))
                            .font(VaporFont.regular(12))
                            .monospacedDigit()
                            .foregroundStyle(VaporTheme.inkMuted)
                            .opacity(isHovering ? 0 : 1)
                    }

                    if shouldShowCallout {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(calloutStatusLabel)
                                .font(VaporFont.bold(12))
                                .foregroundStyle(calloutStatusColor)

                            Text(calloutBodyText)
                                .font(VaporFont.regular(12))
                                .foregroundStyle(VaporTheme.ink.opacity(0.88))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(VaporTheme.calloutBg)
                        )
                    }
                }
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

    private var rexLocationSubtitle: String {
        if let window = task.rexWindow, !window.isEmpty {
            return "\(task.rexSession) / \(window)"
        }
        return task.rexSession
    }

    private var trimmedHeadline: String {
        task.headline.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var shouldShowCallout: Bool {
        switch task.state {
        case .waiting, .failed:
            return true
        case .working, .launching:
            return !trimmedHeadline.isEmpty
        case .idle, .exited, .unknown:
            return false
        }
    }

    private var calloutStatusLabel: String {
        switch task.state {
        case .waiting: return "Waiting for input"
        case .failed: return "Task failed"
        case .working: return "Working"
        case .launching: return "Launching"
        case .idle, .exited, .unknown: return "Status"
        }
    }

    private var calloutStatusColor: Color {
        switch task.state {
        case .waiting: return VaporTheme.warn
        case .failed: return VaporTheme.err
        case .working, .launching: return VaporTheme.rexBlue
        case .idle, .exited, .unknown: return VaporTheme.inkMuted
        }
    }

    private var calloutBodyText: String {
        trimmedHeadline.isEmpty ? task.prompt : trimmedHeadline
    }
}
