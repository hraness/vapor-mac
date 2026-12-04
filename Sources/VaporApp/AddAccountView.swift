import AppKit
import SwiftUI
import VaporMacCore

struct AddAccountView: View {
    let store: PoolStore
    @State private var provider: ProviderKind
    @State private var label: String
    @State private var statusMessage: String?
    @State private var copied = false
    @FocusState private var isLabelFocused: Bool

    init(store: PoolStore, initialProvider: ProviderKind = .claude, initialLabel: String = "") {
        self.store = store
        _provider = State(initialValue: initialProvider)
        _label = State(initialValue: initialLabel)
    }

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
            subpageHeader

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("PROVIDER")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .kerning(0.6)
                                .foregroundStyle(VaporTheme.inkSubtle)
                            Spacer()
                            VaporMiniSegmented(
                                selection: $provider,
                                options: [
                                    VaporMiniSegmentedOption(id: .claude, label: "Claude"),
                                    VaporMiniSegmentedOption(id: .codex, label: "Codex"),
                                ]
                            )
                        }

                        VaporHairline(subtle: true)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("ACCOUNT LABEL")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .kerning(0.6)
                                .foregroundStyle(VaporTheme.inkSubtle)

                            TextField("e.g. work or personal@example.com", text: $label)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .foregroundStyle(VaporTheme.ink)
                                .focused($isLabelFocused)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(VaporTheme.well)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(
                                            isLabelFocused ? VaporTheme.accent.opacity(0.65) : VaporTheme.rule,
                                            lineWidth: 0.75
                                        )
                                )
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

                    if let plan = loginPlan {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("ISOLATED PROFILE")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .kerning(0.6)
                                .foregroundStyle(VaporTheme.inkSubtle)

                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text("ID")
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(VaporTheme.inkSubtle)
                                        .frame(width: 28, alignment: .leading)
                                    VaporMonoChip(
                                        text: plan.accountId,
                                        tint: VaporTheme.providerColor(plan.provider)
                                    )
                                }

                                HStack(alignment: .top, spacing: 6) {
                                    Text("DIR")
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(VaporTheme.inkSubtle)
                                        .frame(width: 28, alignment: .leading)
                                    Text(plan.profileDir)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(VaporTheme.inkMuted)
                                        .lineLimit(2)
                                        .truncationMode(.middle)
                                }
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(VaporTheme.well)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(VaporTheme.ruleSubtle, lineWidth: 0.5)
                            )

                            if !store.endpoint.isLocalLoopback {
                                let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
                                let cmd = "vapor pool add --provider \(plan.provider.rawValue) --id \(ProfileLoginPlan.shellSingleQuote(plan.accountId)) --label \(ProfileLoginPlan.shellSingleQuote(trimmed.isEmpty ? plan.slug : trimmed))"
                                Text("Remote daemon detected. Run on the daemon host:")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(VaporTheme.inkMuted)
                                Text(cmd)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(VaporTheme.inkMuted)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(VaporTheme.well)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(VaporTheme.rule, lineWidth: 0.5)
                                    )
                                Button(copied ? "Copied" : "Copy Command") {
                                    copyToClipboard(cmd)
                                }
                                .buttonStyle(VaporActionButtonStyle(variant: .inverted))
                                .disabled(isLabelEmpty)
                            } else {
                                let inlineCmd = "mkdir -p \(ProfileLoginPlan.shellSingleQuote(plan.profileDir)) && \(plan.envVarName)=\(ProfileLoginPlan.shellSingleQuote(plan.profileDir)) \(plan.loginCommand)"

                                HStack(spacing: 8) {
                                    Button("Open Terminal to Sign In") {
                                        do {
                                            try TerminalLauncher.launch(plan: plan)
                                            statusMessage = "Complete sign-in in Terminal, then click Verify & Add."
                                        } catch {
                                            statusMessage = error.localizedDescription
                                        }
                                    }
                                    .buttonStyle(VaporActionButtonStyle(variant: .inverted))
                                    .disabled(isLabelEmpty)

                                    Button(copied ? "Copied" : "Copy Cmd") {
                                        copyToClipboard(inlineCmd)
                                    }
                                    .buttonStyle(VaporActionButtonStyle(variant: .secondary))
                                    .disabled(isLabelEmpty)
                                }

                                Button("Verify & Add to Pool") {
                                    Task { await verifyAndAdd(plan: plan) }
                                }
                                .buttonStyle(VaporActionButtonStyle(variant: .accent))
                                .disabled(store.isBusy || isLabelEmpty)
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
                    }

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.system(size: 11.5))
                            .foregroundStyle(VaporTheme.inkMuted)
                            .padding(.horizontal, 2)
                    }

                    if let error = store.errorMessage {
                        Text(error)
                            .font(.system(size: 11.5))
                            .foregroundStyle(VaporTheme.err)
                            .padding(.horizontal, 2)
                    }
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
                .accessibilityIdentifier("vapor.addAccount.back")

                Text("ADD ACCOUNT")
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
