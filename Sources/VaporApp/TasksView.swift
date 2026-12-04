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
                .padding(.vertical, 8)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "bolt.circle")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("No active tasks")
                .font(.subheadline.weight(.semibold))
            Text("Press ⌘⇧V anywhere to quick-dispatch a task into Rex, or type a prompt above.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
    }
}

private struct TaskRowView: View {
    let task: TaskRecord
    let store: PoolStore
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            Button {
                Task { await store.focusTask(task) }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(stateColor)
                            .frame(width: 7, height: 7)

                        Text(task.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text(rexLocationLabel)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Text(DurationFormatter.formatElapsed(since: task.createdAtSecs, nowSecs: store.nowSecs))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    HStack(spacing: 6) {
                        Text(task.headline.isEmpty ? task.prompt : task.headline)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 4)

                        if let accountId = task.accountId, !accountId.isEmpty {
                            Text(accountId)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("vapor.task.\(task.id)")

            if isHovering {
                Button {
                    Task { await store.dismissTask(id: task.id) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.borderless)
                .help("Dismiss task")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? Color.primary.opacity(0.08) : Color.secondary.opacity(0.08))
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
            return "\(task.rexSession) / \(window)"
        }
        return task.rexSession
    }

    private var stateColor: Color {
        switch task.state {
        case .launching: return .blue
        case .working: return .green
        case .waiting: return .orange
        case .idle: return .teal
        case .exited: return .secondary
        case .failed: return .red
        case .unknown: return .secondary
        }
    }
}
