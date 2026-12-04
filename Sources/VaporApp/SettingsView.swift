import AppKit
import ServiceManagement
import SwiftUI
import VaporMacCore

struct SettingsView: View {
    let store: PoolStore
    let canCheckForUpdates: Bool
    let onCheckForUpdates: () -> Void
    let onQuit: () -> Void

    @State private var urlDraft: String
    @State private var launchAtLogin: Bool
    @State private var notificationsToggle: Bool
    @State private var statusNote: String?

    private var isTranslocated: Bool {
        LocalDaemonDiscovery.isTranslocatedOrDMG(bundlePath: Bundle.main.bundlePath)
    }

    init(
        store: PoolStore,
        canCheckForUpdates: Bool,
        onCheckForUpdates: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.store = store
        self.canCheckForUpdates = canCheckForUpdates
        self.onCheckForUpdates = onCheckForUpdates
        self.onQuit = onQuit
        _urlDraft = State(initialValue: store.daemonURLString)
        _launchAtLogin = State(initialValue: SMAppService.mainApp.status == .enabled)
        _notificationsToggle = State(initialValue: store.notificationsEnabled)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    store.page = .pool
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("vapor.settings.back")
                Spacer()
                Text("Settings")
                    .font(.headline)
                Spacer()
                Spacer().frame(width: 44)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Daemon URL")
                        .font(.caption.weight(.medium))
                    TextField("http://127.0.0.1:7845", text: $urlDraft)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Button("Save & Reconnect") {
                            saveURL()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("Reset to Default") {
                            urlDraft = DaemonEndpoint.defaultLocal.rawString
                            saveURL()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Launch at Login", isOn: $launchAtLogin)
                        .disabled(isTranslocated || !NotificationManager.isBundledApp)
                        .onChange(of: launchAtLogin) { _, enabled in
                            updateLaunchAtLogin(enabled)
                        }
                    if isTranslocated {
                        Text("Move Vapor.app to /Applications to enable Launch at Login.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Toggle("Notifications", isOn: $notificationsToggle)
                        .disabled(!NotificationManager.isBundledApp)
                        .onChange(of: notificationsToggle) { _, enabled in
                            Task { await updateNotifications(enabled) }
                        }
                }

                Divider()

                HStack {
                    Button("Check for Updates…") {
                        onCheckForUpdates()
                    }
                    .disabled(!canCheckForUpdates)

                    Spacer()

                    Button("Import Local Accounts") {
                        Task {
                            await store.importLocalAccounts()
                            store.page = .pool
                        }
                    }
                    .disabled(store.isBusy)
                }

                HStack {
                    Button("Copy Diagnostics") {
                        copyDiagnostics()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("vapor.settings.copyDiagnostics")

                    Spacer()
                }

                if let statusNote {
                    Text(statusNote)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Divider()

                HStack {
                    Text("Vapor v\(VaporMacVersion.current)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Quit Vapor", role: .destructive) {
                        onQuit()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(14)
        }
    }

    private func copyDiagnostics() {
        let writtenURL = store.writeDiagnosticsSnapshot(to: nil)
        let snapshot = store.makeDiagnosticsSnapshot()
        if let data = try? snapshot.prettyJSONData(),
           let json = String(data: data, encoding: .utf8) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(json, forType: .string)
            if let path = writtenURL?.path {
                statusNote = "Diagnostics copied & saved to \(path)."
            } else {
                statusNote = "Diagnostics copied to clipboard."
            }
        } else {
            statusNote = "Failed to encode diagnostics snapshot."
        }
    }

    private func saveURL() {
        guard let parsed = DaemonEndpoint.parse(urlDraft), parsed.wsEventsURL != nil else {
            statusNote = "Enter a valid http://, https://, ws://, or wss:// URL."
            return
        }
        statusNote = nil
        store.daemonURLString = parsed.rawString
        store.reconnect()
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        guard enabled != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            statusNote = nil
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            statusNote = error.localizedDescription
        }
    }

    private func updateNotifications(_ enabled: Bool) async {
        guard enabled != store.notificationsEnabled else { return }
        if enabled {
            let granted = await NotificationManager.shared.requestAuthorization()
            store.notificationsEnabled = granted
            notificationsToggle = granted
            statusNote = granted ? nil : "Notifications were denied in System Settings."
        } else {
            store.notificationsEnabled = false
            statusNote = nil
        }
    }
}
