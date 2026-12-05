import SwiftUI
import UIKit
import VaporMacCore
import VaporUI

struct IOSTasksView: View {
    let store: IOSPoolStore
    @State private var showNewTaskSheet = false
    @State private var inspectedTask: TaskRecord?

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

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if store.state.subscriptionRequired {
                    VaporUpgradeBanner(
                        upgradeURL: store.state.upgradeURL ?? RelayConnectionMode.defaultPricingURL
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }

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
                    List {
                        if !blockedTasks.isEmpty {
                            Section {
                                ForEach(blockedTasks) { task in
                                    taskRow(task)
                                }
                            } header: {
                                Text("Blocked")
                                    .font(VaporFont.bold(12))
                                    .foregroundStyle(VaporTheme.err)
                            }
                            .listRowBackground(VaporTheme.panelBg)
                        }

                        if !workingTasks.isEmpty {
                            Section {
                                ForEach(workingTasks) { task in
                                    taskRow(task)
                                }
                            } header: {
                                Text("Working")
                                    .font(VaporFont.bold(12))
                                    .foregroundStyle(VaporTheme.inkMuted)
                            }
                            .listRowBackground(VaporTheme.panelBg)
                        }

                        if !doneTasks.isEmpty {
                            Section {
                                ForEach(doneTasks) { task in
                                    taskRow(task)
                                }
                            } header: {
                                Text("Done")
                                    .font(VaporFont.bold(12))
                                    .foregroundStyle(VaporTheme.inkMuted)
                            }
                            .listRowBackground(VaporTheme.panelBg)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(VaporTheme.panelBg)
                    .refreshable {
                        store.refreshAll()
                    }
                }
            }
            .background(VaporTheme.panelBg)
            .navigationTitle("Tasks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    connectionPill
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showNewTaskSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                    }
                }
            }
            .sheet(isPresented: $showNewTaskSheet) {
                IOSNewTaskSheet(store: store)
            }
            .sheet(item: $inspectedTask) { task in
                IOSTaskDetailSheet(
                    task: task,
                    hostName: store.state.hostName(for: task.hostId),
                    nowSecs: store.nowSecs,
                    onDismissTask: {
                        Task { await store.dismissTask(id: task.id) }
                    }
                )
            }
        }
    }

    private func taskRow(_ task: TaskRecord) -> some View {
        Button {
            inspectedTask = task
        } label: {
            VaporTaskRowContent(
                task: task,
                nowSecs: store.nowSecs,
                hostName: store.state.hostName(for: task.hostId)
            )
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                Task { await store.dismissTask(id: task.id) }
            } label: {
                Label("Dismiss", systemImage: "xmark")
            }
        }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 16) {
                VaporStatusCard(
                    title: "No active tasks",
                    message: "Dispatch a prompt to any online Mac running vapord and Rex.",
                    dotColor: VaporTheme.inkSubtle
                ) {
                    Button("New Task") {
                        showNewTaskSheet = true
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .accent))
                }
            }
            .padding(16)
        }
        .refreshable {
            store.refreshAll()
        }
    }

    private var connectionPill: some View {
        let color: Color
        let label: String
        switch store.state.connection {
        case .connected:
            color = VaporTheme.ok
            label = "Live"
        case .connecting, .reconnecting:
            color = VaporTheme.warn
            label = "Syncing"
        case .disconnected:
            color = VaporTheme.err
            label = "Offline"
        }
        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(VaporFont.regular(11.5))
                .foregroundStyle(VaporTheme.inkMuted)
        }
    }
}

// MARK: - New Task Sheet

private struct IOSNewTaskSheet: View {
    let store: IOSPoolStore
    @Environment(\.dismiss) private var dismiss
    @State private var prompt = ""
    @State private var selectedHostId: String?
    @State private var selectedProject: String?
    @State private var selectedProvider: ProviderKind = .claude

    private var availableProjects: [ProjectInfo] {
        guard let selectedHostId else { return store.state.projects }
        return store.state.projects.filter { $0.hostId == selectedHostId }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Prompt") {
                    TextEditor(text: $prompt)
                        .font(VaporFont.regular(14))
                        .frame(minHeight: 110)
                }

                Section("Target") {
                    if !store.state.hosts.isEmpty {
                        Picker("Mac Host", selection: $selectedHostId) {
                            Text("Auto").tag(String?.none)
                            ForEach(store.state.hosts) { host in
                                Text(host.online ? host.name : "\(host.name) (offline)")
                                    .tag(Optional(host.hostId))
                            }
                        }
                    }

                    Picker("Project", selection: $selectedProject) {
                        Text("Auto").tag(String?.none)
                        ForEach(availableProjects) { project in
                            Text(project.activeRexSession ? "\(project.name) (Rex)" : project.name)
                                .tag(Optional(project.name))
                        }
                    }

                    Picker("Provider", selection: $selectedProvider) {
                        Text("Claude").tag(ProviderKind.claude)
                        Text("Codex").tag(ProviderKind.codex)
                    }
                    .pickerStyle(.segmented)
                }
            }
            .scrollContentBackground(.hidden)
            .background(VaporTheme.panelBg)
            .navigationTitle("New Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Dispatch") {
                        Task {
                            let ok = await store.dispatchTask(
                                prompt: prompt,
                                project: selectedProject,
                                hostId: selectedHostId,
                                provider: selectedProvider
                            )
                            if ok { dismiss() }
                        }
                    }
                    .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isBusy)
                }
            }
            .onAppear {
                selectedHostId = store.state.selectedHostId
            }
        }
    }
}

// MARK: - Task Detail & Rex Handoff Sheet

private struct IOSTaskDetailSheet: View {
    let task: TaskRecord
    let hostName: String?
    let nowSecs: UInt64
    let onDismissTask: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var copiedSession = false

    private var rexURL: URL? {
        var components = URLComponents()
        components.scheme = "rex"
        components.host = "focus"
        var items = [URLQueryItem(name: "session", value: task.rexSession)]
        if let window = task.rexWindow, !window.isEmpty {
            items.append(URLQueryItem(name: "window", value: window))
        }
        if let block = task.rexBlock, !block.isEmpty {
            items.append(URLQueryItem(name: "block", value: block))
        }
        components.queryItems = items
        return components.url
    }

    private var canOpenInRex: Bool {
        guard let rexURL else { return false }
        return UIApplication.shared.canOpenURL(rexURL)
    }

    private var sessionSummary: String {
        var parts = [task.rexSession]
        if let window = task.rexWindow, !window.isEmpty { parts.append(window) }
        if let block = task.rexBlock, !block.isEmpty { parts.append(block) }
        return parts.joined(separator: " / ")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        VaporProviderBadge(provider: task.provider)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(task.title)
                                .font(VaporFont.bold(16))
                                .foregroundStyle(VaporTheme.ink)
                            HStack(spacing: 6) {
                                VaporMonoChip(text: task.state.displayLabel)
                                if let hostName {
                                    VaporHostBadge(name: hostName)
                                }
                            }
                        }
                    }

                    if !task.headline.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Status")
                                .font(VaporFont.bold(12))
                                .foregroundStyle(VaporTheme.inkMuted)
                            Text(task.headline)
                                .font(VaporFont.regular(13.5))
                                .foregroundStyle(VaporTheme.ink)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(VaporTheme.calloutBg)
                        )
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Prompt")
                            .font(VaporFont.bold(12))
                            .foregroundStyle(VaporTheme.inkMuted)
                        Text(task.prompt)
                            .font(VaporFont.regular(13))
                            .foregroundStyle(VaporTheme.ink)
                            .textSelection(.enabled)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Rex Session")
                            .font(VaporFont.bold(12))
                            .foregroundStyle(VaporTheme.inkMuted)

                        Text(sessionSummary)
                            .font(VaporFont.regular(13))
                            .foregroundStyle(VaporTheme.ink)
                            .textSelection(.enabled)

                        HStack(spacing: 10) {
                            if canOpenInRex, let rexURL {
                                Button("Open in Rex") {
                                    UIApplication.shared.open(rexURL)
                                }
                                .buttonStyle(VaporActionButtonStyle(variant: .accent))
                            }

                            Button(copiedSession ? "Copied" : "Copy Session Info") {
                                UIPasteboard.general.string = sessionSummary
                                copiedSession = true
                            }
                            .buttonStyle(VaporActionButtonStyle(variant: .secondary))
                        }
                    }

                    VaporHairline()

                    Button("Dismiss Task") {
                        onDismissTask()
                        dismiss()
                    }
                    .buttonStyle(VaporActionButtonStyle(variant: .destructive))
                }
                .padding(16)
            }
            .background(VaporTheme.panelBg)
            .navigationTitle("Task Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
