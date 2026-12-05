import SwiftUI
import VaporMacCore
import VaporUI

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

            if filtered.isEmpty {
                emptyState
            } else {
                VaporSmoothScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { entry in
                            activityRow(entry)
                            if entry.id != lastId {
                                VaporHairline(subtle: true)
                                    .padding(.leading, 32)
                                    .padding(.trailing, 14)
                            }
                        }
                    }
                    .padding(.bottom, 10)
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
                .font(VaporFont.regular(12))
                .foregroundStyle(VaporTheme.inkMuted)
                .accessibilityIdentifier("vapor.activity.clear")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func activityRow(_ entry: ActivityEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(dotColor(for: entry))
                .frame(width: 6, height: 6)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.summary)
                    .font(VaporFont.regular(12.5))
                    .foregroundStyle(VaporTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let detail = entry.detail, !detail.isEmpty {
                    Text(detail)
                        .font(VaporFont.regular(12))
                        .foregroundStyle(VaporTheme.inkMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            LiveClock(store: store) { now in
                Text(VaporTheme.relativeTime(since: entry.timestampSecs, nowSecs: now))
                    .font(VaporFont.regular(12))
                    .monospacedDigit()
                    .foregroundStyle(VaporTheme.inkMuted)
                    .padding(.top, 1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            VaporSectionHeader(emptyTitle)
            Text("Task transitions, limit hits, and account rotations appear here in real time.")
                .font(VaporFont.regular(12.5))
                .foregroundStyle(VaporTheme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, VaporTheme.horizontalMargin)
        .padding(.top, 4)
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
