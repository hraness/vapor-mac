import SwiftUI
import VaporMacCore

struct ActivityView: View {
    @Bindable var store: PoolStore

    private var entries: [ActivityEntry] {
        PoolReducer.filteredActivity(state: store.state, category: store.activityFilter)
    }

    var body: some View {
        let filtered = entries
        let lastId = filtered.last?.id

        VStack(spacing: 0) {
            filterBar
            Divider()

            if filtered.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { entry in
                            activityRow(entry)
                            if entry.id != lastId {
                                Divider()
                                    .padding(.leading, 26)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            ForEach(ActivityCategory.allCases, id: \.self) { category in
                let isSelected = store.activityFilter == category
                Button {
                    store.activityFilter = category
                } label: {
                    Text(category.displayName)
                        .font(.caption2.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            isSelected ? Color.primary.opacity(0.12) : Color.clear,
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("vapor.activity.filter.\(category.rawValue)")
            }

            Spacer()

            if !store.state.recentActivity.isEmpty {
                Button("Clear") {
                    store.clearActivity()
                }
                .buttonStyle(.borderless)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("vapor.activity.clear")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func activityRow(_ entry: ActivityEntry) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(dotColor(for: entry))
                .frame(width: 6, height: 6)

            Text(entry.summary)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)

            Spacer(minLength: 4)

            if let detail = entry.detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                    .frame(maxWidth: 110, alignment: .trailing)
            }

            Text(DurationFormatter.formatElapsed(since: entry.timestampSecs, nowSecs: store.nowSecs))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(minWidth: 24, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.title3)
                .foregroundStyle(.tertiary)
            Text(emptyTitle)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text("Task transitions, limit hits, and account rotations appear here in real time.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
    }

    private var emptyTitle: String {
        switch store.activityFilter {
        case .all: return "No recent activity"
        case .tasks: return "No task activity"
        case .pool: return "No pool activity"
        }
    }

    private func dotColor(for entry: ActivityEntry) -> Color {
        switch entry.kind {
        case "limit_hit", "task_failed":
            return .red
        case "reset_eligible", "task_waiting":
            return .orange
        case "handoff_committed":
            return .purple
        case "task_working", "task_launched", "session_started":
            return .green
        case "task_exited", "task_removed", "session_ended":
            return .secondary
        default:
            return entry.category == .tasks ? .blue : .teal
        }
    }
}
