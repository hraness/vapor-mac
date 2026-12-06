import SwiftUI
import UIKit
import AVFoundation
import VaporML
import VaporMacCore
import VaporUI

struct IOSTasksView: View {
    let store: IOSPoolStore
    @State private var showNewTaskSheet = false
    @State private var inspectedTask: TaskRecord?

    @State private var query = ""

    private var visibleTasks: [TaskRecord] {
        store.state.filteredTasks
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
                    let groups = VaporAppCoreBridge.shared.sessionGroups(visibleTasks, query: query, width: 360)
                    VaporSmoothScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(TaskSection.allCases, id: \.self) { section in
                                let rows = groups.tasks(in: section)
                                if !rows.isEmpty {
                                    VaporSectionHeader(TaskPresentation.header(for: section, count: rows.count))
                                    ForEach(rows, id: \.hostIdentity) { task in taskRow(task) }
                                }
                            }
                            if SessionBrowser.ordered(groups).isEmpty {
                                Text("No matching sessions").font(VaporFont.regular(12))
                                Button("Clear search") { query = "" }.buttonStyle(VaporActionButtonStyle(variant: .secondary))
                            }
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .background(VaporTheme.panelBg)
            .environment(\.vaporBlobSource, store.isPreview ? nil : VaporBlobSource(client: store.client, hostId: store.state.selectedHostId))
            .navigationTitle("Sessions")
            .searchable(text: $query, prompt: "Find sessions")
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
                        Task { await store.dismissTask(task) }
                    }
                )
            }
            .onChange(of: store.state.tasks) { _, _ in openPushedTaskIfReady() }
            .onChange(of: store.pushTaskId) { _, _ in openPushedTaskIfReady() }
            .onAppear { openPushedTaskIfReady() }
        }
    }

    private func openPushedTaskIfReady() {
        guard let id = store.pushTaskId,
              let task = store.state.filteredTasks.first(where: { $0.id == id }) else { return }
        inspectedTask = task
        store.pushTaskId = nil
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
                Task { await store.dismissTask(task) }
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
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - New Task Sheet

private struct IOSNewTaskSheet: View {
    let store: IOSPoolStore
    @Environment(\.dismiss) private var dismiss
    @State private var prompt = ""
    @State private var dictation = RealtimeDictationEngine()
    @State private var speechStatus = ""
    @State private var installingSpeech = false
    @State private var sheetActive = true
    @State private var modelAvailable = ModelArtifactStore.shared.isParakeetInstalled()
    @State private var selectedHostId: String?
    @State private var selectedProject: String?
    @State private var selectedProvider: ProviderKind = .claude
    @State private var menus = VaporOverlayCoordinator()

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
                    if !dictation.uncommittedPreview.isEmpty { Text(dictation.uncommittedPreview).foregroundStyle(VaporTheme.inkMuted) }
                    Button(modelAvailable ? (dictation.isRecording ? "Finish dictation" : "Dictate prompt") : "Download speech model (632 MB)") {
                        Task { await toggleDictation() }
                    }.disabled(installingSpeech || dictation.isFinishing)
                    if !speechStatus.isEmpty { Text(speechStatus).font(VaporFont.regular(11)) }
                }

                Section("Target") {
                    if !store.state.hosts.isEmpty {
                        chooser("Mac host", value: store.state.hostName(for: selectedHostId) ?? "Auto") {
                            [VaporMenuItem(id: "auto", title: "Auto", isSelected: selectedHostId == nil) { selectedHostId = nil }] +
                            store.state.hosts.map { host in
                                VaporMenuItem(id: host.hostId, title: host.name, detail: host.online ? nil : "Offline", isSelected: selectedHostId == host.hostId) {
                                    selectedHostId = host.hostId
                                }
                            }
                        }
                    }
                    chooser("Project", value: selectedProject ?? "Auto") {
                        [VaporMenuItem(id: "auto", title: "Auto", isSelected: selectedProject == nil) { selectedProject = nil }] +
                        availableProjects.map { project in
                            VaporMenuItem(id: project.id, title: project.name, detail: project.activeRexSession ? "Rex" : nil, isSelected: selectedProject == project.name) {
                                selectedProject = project.name
                            }
                        }
                    }
                    chooser("Provider", value: selectedProvider.displayName) {
                        [ProviderKind.claude, .codex].map { provider in
                            VaporMenuItem(id: provider.rawValue, title: provider.displayName, providerIcon: provider, isSelected: selectedProvider == provider) {
                                selectedProvider = provider
                            }
                        }
                    }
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
            .overlay { VaporMenuOverlayHost(coordinator: menus) }
            .coordinateSpace(name: "vaporPanel")
            .onChange(of: selectedHostId) { _, _ in
                if let selectedProject, !availableProjects.contains(where: { $0.name == selectedProject }) { self.selectedProject = nil }
            }
            .onDisappear {
                sheetActive = false
                if dictation.isRecording { Task { await dictation.finishRecording() } }
            }
            .onAppear {
                sheetActive = true
                selectedHostId = store.state.selectedHostId
            }
        }
    }
    private func chooser(_ title: String, value: String, items: @escaping () -> [VaporMenuItem]) -> some View {
        VaporMenuTrigger(id: title, coordinator: menus, items: items) { _, _ in
            HStack {
                Text(title)
                Spacer()
                Text(value).foregroundStyle(VaporTheme.inkMuted)
                VaporGlyphIcon(glyph: .chevronDown, size: 12)
            }.frame(minHeight: 32).contentShape(Rectangle())
        }
    }

    private func toggleDictation() async {
        speechStatus = ""
        do {
            if !modelAvailable {
                installingSpeech = true
                defer { installingSpeech = false }
                speechStatus = "Downloading speech model…"
                try await ModelArtifactStore.shared.installDictationModel()
                modelAvailable = true
                speechStatus = "Dictation is ready."
            } else if dictation.isRecording {
                _ = await dictation.finishRecording()
                speechStatus = dictation.lastError ?? ""
            } else {
                guard await AVAudioApplication.requestRecordPermission(), sheetActive else {
                    speechStatus = "Allow microphone access to dictate a prompt."
                    return
                }
                let prefix = prompt
                dictation.onTranscriptUpdate = { committed, _ in
                    if !committed.isEmpty { prompt = prefix.isEmpty ? committed : prefix + " " + committed }
                }
                try dictation.startMicrophoneCapture()
            }
        } catch { speechStatus = error.localizedDescription }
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

    private var sessionSummary: String {
        var parts = ["Host: \(hostName ?? task.hostId ?? "Mac")", "Session: \(task.rexSession)"]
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
                            Button(copiedSession ? "Copied" : "Copy Session Info") {
                                UIPasteboard.general.string = sessionSummary
                                copiedSession = true
                            }
                            .buttonStyle(VaporActionButtonStyle(variant: .secondary))
                        }
                        Text("In Rex, connect to \(hostName ?? task.hostId ?? "your Mac") and select this session.")
                            .font(VaporFont.regular(12))
                            .foregroundStyle(VaporTheme.inkMuted)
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
