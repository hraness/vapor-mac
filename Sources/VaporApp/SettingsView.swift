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
    @FocusState private var isURLFocused: Bool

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
            subpageHeader

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    // Daemon Endpoint Card
                    VStack(alignment: .leading, spacing: 8) {
                        Text("DAEMON ENDPOINT")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .kerning(0.6)
                            .foregroundStyle(VaporTheme.inkSubtle)

                        TextField("http://127.0.0.1:7845", text: $urlDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(VaporTheme.ink)
                            .focused($isURLFocused)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7.5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(VaporTheme.well)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(
                                        isURLFocused ? VaporTheme.accent.opacity(0.65) : VaporTheme.rule,
                                        lineWidth: 0.75
                                    )
                            )

                        HStack(spacing: 8) {
                            Button("Save & Reconnect") {
                                saveURL()
                            }
                            .buttonStyle(VaporActionButtonStyle(variant: .inverted, compact: true))

                            Button("Reset Default") {
                                urlDraft = DaemonEndpoint.defaultLocal.rawString
                                saveURL()
                            }
                            .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                        }
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(VaporTheme.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
                    )

                    // Preferences Card
                    VStack(alignment: .leading, spacing: 10) {
                        Text("PREFERENCES")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .kerning(0.6)
                            .foregroundStyle(VaporTheme.inkSubtle)

                        Toggle(isOn: $launchAtLogin) {
                            Text("Launch at Login")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(VaporTheme.ink)
                        }
                        .toggleStyle(VaporToggleStyle())
                        .disabled(isTranslocated || !NotificationManager.isBundledApp)
                        .onChange(of: launchAtLogin) { _, enabled in
                            updateLaunchAtLogin(enabled)
                        }

                        if isTranslocated {
                            Text("Move Vapor.app to /Applications to enable Launch at Login.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(VaporTheme.inkSubtle)
                        }

                        VaporHairline(subtle: true)

                        Toggle(isOn: $notificationsToggle) {
                            Text("Notifications")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(VaporTheme.ink)
                        }
                        .toggleStyle(VaporToggleStyle())
                        .disabled(!NotificationManager.isBundledApp)
                        .onChange(of: notificationsToggle) { _, enabled in
                            Task { await updateNotifications(enabled) }
                        }
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(VaporTheme.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
                    )

                    // Maintenance & Diagnostics Card
                    VStack(alignment: .leading, spacing: 9) {
                        Text("TOOLS & DIAGNOSTICS")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .kerning(0.6)
                            .foregroundStyle(VaporTheme.inkSubtle)

                        HStack(spacing: 8) {
                            Button("Import Local Accounts") {
                                Task {
                                    await store.importLocalAccounts()
                                    store.page = .pool
                                }
                            }
                            .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                            .disabled(store.isBusy)

                            Button("Copy Diagnostics") {
                                copyDiagnostics()
                            }
                            .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                            .accessibilityIdentifier("vapor.settings.copyDiagnostics")
                        }

                        Button("Check for Updates…") {
                            onCheckForUpdates()
                        }
                        .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                        .disabled(!canCheckForUpdates)

                        if let statusNote {
                            Text(statusNote)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(VaporTheme.inkMuted)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(VaporTheme.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
                    )

                    // App Version & Quit Row
                    HStack {
                        HStack(spacing: 6) {
                            Text("VAPOR")
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .kerning(0.8)
                                .foregroundStyle(VaporTheme.inkMuted)
                            VaporMonoChip(text: "v\(VaporMacVersion.current) (\(VaporMacVersion.buildNumber))")
                        }

                        Spacer()

                        Button("Quit Vapor") {
                            onQuit()
                        }
                        .buttonStyle(VaporActionButtonStyle(variant: .destructive, compact: true))
                    }
                    .padding(.horizontal, 2)
                    .padding(.top, 2)
                }
                .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            VaporMicroFooter(store: store)
        }
        .background(VaporTheme.canvas)
    }

    private var subpageHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    store.page = .pool
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(VaporToolButtonStyle())
                .help("Back")
                .accessibilityIdentifier("vapor.settings.back")

                Text("SETTINGS")
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .kerning(0.9)
                    .foregroundStyle(VaporTheme.ink)

                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: VaporTheme.headerHeight)
            .background(VaporTheme.header)

            VaporHairline()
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
