import SwiftUI
import VaporMacCore

struct TasksView: View {
    let store: PoolStore

    var body: some View {
        if store.state.tasks.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(store.state.tasks) { task in
                        TaskRowView(task: task, store: store)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("NO ACTIVE TASKS")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .kerning(0.6)
                    .foregroundStyle(VaporTheme.inkSubtle)
                Text("Type a prompt above to launch an isolated agent session in Rex.")
                    .font(.system(size: 12))
                    .foregroundStyle(VaporTheme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !store.state.projects.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("RECENT PROJECTS")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .kerning(0.6)
                        .foregroundStyle(VaporTheme.inkSubtle)

                    ProjectChipGrid(
                        projects: Array(store.state.projects.prefix(8)),
                        selectedProject: store.selectedProject
                    ) { project in
                        store.selectedProject = project.name
                        store.shouldFocusPrompt = true
                    }
                }
            }

            VaporHairline(subtle: true)

            HStack(spacing: 0) {
                Text("⌘⇧V toggle · ⌘↵ dispatch · ↵ newline · esc close")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(VaporTheme.inkSubtle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(VaporTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
        )
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct ProjectChipGrid: View {
    let projects: [ProjectInfo]
    let selectedProject: String?
    let onSelect: (ProjectInfo) -> Void

    private let columns = [
        GridItem(.adaptive(minimum: 140), spacing: 6, alignment: .leading),
    ]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(projects) { project in
                ProjectChipButton(
                    project: project,
                    isSelected: selectedProject == project.name,
                    onSelect: { onSelect(project) }
                )
            }
        }
    }

    private struct ProjectChipButton: View {
        let project: ProjectInfo
        let isSelected: Bool
        let onSelect: () -> Void
        @State private var isHovered = false

        var body: some View {
            Button(action: onSelect) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(project.activeRexSession ? VaporTheme.ok : VaporTheme.inkSubtle)
                        .frame(width: 5.5, height: 5.5)
                    Text(project.name)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(isSelected ? VaporTheme.ink : VaporTheme.inkMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(fillColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isHovered = hovering
            }
        }

        private var fillColor: Color {
            if isSelected { return VaporTheme.accent.opacity(0.14) }
            if isHovered { return VaporTheme.hoverFill }
            return VaporTheme.well
        }

        private var borderColor: Color {
            if isSelected { return VaporTheme.accent.opacity(0.45) }
            if isHovered { return VaporTheme.ink.opacity(0.22) }
            return VaporTheme.rule
        }
    }
}

private struct TaskRowView: View {
    let task: TaskRecord
    let store: PoolStore
    @State private var isHovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                Task { await store.focusTask(task) }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(stateColor)
                            .frame(width: 7, height: 7)

                        Text(task.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(VaporTheme.ink)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 4)

                        VaporMonoChip(text: rexLocationLabel)

                        Text(DurationFormatter.formatElapsed(since: task.createdAtSecs, nowSecs: store.nowSecs))
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(VaporTheme.inkSubtle)
                    }

                    HStack(spacing: 6) {
                        Text(task.headline.isEmpty ? task.prompt : task.headline)
                            .font(.system(size: 11.5))
                            .foregroundStyle(VaporTheme.inkMuted)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 4)

                        VaporMonoChip(
                            text: providerBadgeText,
                            tint: VaporTheme.providerColor(task.provider)
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("vapor.task.\(task.id)")

            Button {
                Task { await store.dismissTask(id: task.id) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(VaporTheme.inkMuted)
                    .frame(width: 18, height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(VaporTheme.surfaceElevated)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
                    )
            }
            .buttonStyle(.plain)
            .help("Dismiss task")
            .padding(6)
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(VaporTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovering ? VaporTheme.hoverFill : Color.clear)
                .allowsHitTesting(false)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isHovering ? VaporTheme.ink.opacity(0.22) : VaporTheme.rule, lineWidth: 0.5)
                .allowsHitTesting(false)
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

    private var rexLocationLabel: String {
        if let window = task.rexWindow, !window.isEmpty {
            return "\(task.rexSession)/\(window)"
        }
        return task.rexSession
    }

    private var providerBadgeText: String {
        if let accountId = task.accountId, !accountId.isEmpty {
            return accountId
        }
        return task.provider.displayName.lowercased()
    }

    private var stateColor: Color {
        switch task.state {
        case .launching: return VaporTheme.antigravity
        case .working: return VaporTheme.ok
        case .waiting: return VaporTheme.warn
        case .idle: return VaporTheme.codex
        case .exited: return VaporTheme.inkSubtle
        case .failed: return VaporTheme.err
        case .unknown: return VaporTheme.inkSubtle
        }
    }
}
