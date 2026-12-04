import AppKit
import SwiftUI
import VaporMacCore

struct AddAccountView: View {
    let store: PoolStore
    @State private var provider: ProviderKind = .claude
    @State private var label = ""
    @State private var statusMessage: String?
    @State private var copied = false

    private var existingIds: Set<String> {
        Set(store.state.accounts.map(\.id))
    }

    private var isLabelEmpty: Bool {
        label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var loginPlan: ProfileLoginPlan? {
        try? ProfileLoginPlan.build(
            provider: provider,
            label: label.isEmpty ? "account" : label,
            homeDirectory: NSHomeDirectory(),
            existingIds: existingIds
        )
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
                .accessibilityIdentifier("vapor.addAccount.back")
                Spacer()
                Text("Add Account")
                    .font(.headline)
                Spacer()
                Spacer().frame(width: 44)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                Picker("Provider", selection: $provider) {
                    Text("Claude").tag(ProviderKind.claude)
                    Text("Codex").tag(ProviderKind.codex)
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Label")
                        .font(.caption.weight(.medium))
                    TextField("e.g. work or personal@example.com", text: $label)
                        .textFieldStyle(.roundedBorder)
                }

                if let plan = loginPlan {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Account ID: \(plan.accountId)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                        Text("Profile Dir: \(plan.profileDir)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    if !store.endpoint.isLocalLoopback {
                        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cmd = "vapor pool add --provider \(plan.provider.rawValue) --id \(ProfileLoginPlan.shellSingleQuote(plan.accountId)) --label \(ProfileLoginPlan.shellSingleQuote(trimmed.isEmpty ? plan.slug : trimmed))"
                        Text("Remote daemon detected. Run on the daemon host:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(cmd)
                            .font(.system(.caption2, design: .monospaced))
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                        Button(copied ? "Copied" : "Copy Command") {
                            copyToClipboard(cmd)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isLabelEmpty)
                    } else {
                        let inlineCmd = "mkdir -p \(ProfileLoginPlan.shellSingleQuote(plan.profileDir)) && \(plan.envVarName)=\(ProfileLoginPlan.shellSingleQuote(plan.profileDir)) \(plan.loginCommand)"

                        HStack {
                            Button("Open Terminal to Sign In") {
                                do {
                                    try TerminalLauncher.launch(plan: plan)
                                    statusMessage = "Complete sign-in in Terminal, then click Verify & Add."
                                } catch {
                                    statusMessage = error.localizedDescription
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isLabelEmpty)

                            Button(copied ? "Copied" : "Copy Command") {
                                copyToClipboard(inlineCmd)
                            }
                            .buttonStyle(.bordered)
                            .disabled(isLabelEmpty)
                        }

                        Button("Verify & Add") {
                            Task { await verifyAndAdd(plan: plan) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(store.isBusy || isLabelEmpty)
                    }
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let error = store.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(14)
        }
    }

    private func verifyAndAdd(plan: ProfileLoginPlan) async {
        let fm = FileManager.default
        let dirExists = fm.fileExists(atPath: plan.profileDir)
        let contents = (try? fm.contentsOfDirectory(atPath: plan.profileDir)) ?? []
        if !dirExists || contents.isEmpty {
            statusMessage = "Profile directory is empty. Finish signing in via Terminal first."
            return
        }

        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = AccountRecord(
            id: plan.accountId,
            label: trimmedLabel.isEmpty ? plan.slug : trimmedLabel,
            provider: plan.provider,
            configDir: plan.profileDir,
            readiness: .ready
        )
        if await store.addAccount(record: record) {
            store.page = .pool
        }
    }

    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
    }
}
