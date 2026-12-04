import SwiftUI
import VaporMacCore

struct ActivityView: View {
    @Bindable var store: PoolStore

    private var entries: [ActivityEntry] {
        PoolReducer.filteredActivity(state: store.state, category: store.activityFilter)
    }

    private var filterOptions: [VaporMiniSegmentedOption<ActivityCategory>] {
        ActivityCategory.allCases.map { category in
            VaporMiniSegmentedOption(
                id: category,
                label: category.displayName,
                accessibilityId: "vapor.activity.filter.\(category.rawValue)"
            )
        }
    }

    var body: some View {
        let filtered = entries
        let lastId = filtered.last?.id

        VStack(spacing: 0) {
            filterBar
            VaporHairline(subtle: true)

            if filtered.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { entry in
                            activityRow(entry)
                            if entry.id != lastId {
                                VaporHairline(subtle: true)
                                    .padding(.leading, 26)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            VaporMiniSegmented(
                selection: $store.activityFilter,
                options: filterOptions
            )

            Spacer()

            if !store.state.recentActivity.isEmpty {
                Button("Clear") {
                    store.clearActivity()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(VaporTheme.inkSubtle)
                .accessibilityIdentifier("vapor.activity.clear")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func activityRow(_ entry: ActivityEntry) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(dotColor(for: entry))
                .frame(width: 6, height: 6)

            Text(entry.summary)
                .font(.system(size: 11.5))
                .foregroundStyle(VaporTheme.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)

            Spacer(minLength: 4)

            if let detail = entry.detail, !detail.isEmpty {
                VaporMonoChip(text: detail)
                    .frame(maxWidth: 112, alignment: .trailing)
            }

            Text(DurationFormatter.formatElapsed(since: entry.timestampSecs, nowSecs: store.nowSecs))
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(VaporTheme.inkSubtle)
                .frame(minWidth: 26, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(emptyTitle.uppercased())
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .kerning(0.6)
                .foregroundStyle(VaporTheme.inkSubtle)
            Text("Task transitions, limit hits, and account rotations appear here in real time.")
                .font(.system(size: 12))
                .foregroundStyle(VaporTheme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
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
            return VaporTheme.err
        case "reset_eligible", "task_waiting":
            return VaporTheme.warn
        case "handoff_committed":
            return VaporTheme.accent
        case "task_working", "task_launched", "session_started":
            return VaporTheme.ok
        case "task_exited", "task_removed", "session_ended":
            return VaporTheme.inkSubtle
        default:
            return entry.category == .tasks ? VaporTheme.antigravity : VaporTheme.codex
        }
    }
}
