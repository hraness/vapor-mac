import AppKit
import SwiftUI
import VaporMacCore
import VaporUI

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

            VaporSmoothScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("PROVIDER")
                                .font(VaporFont.regular(10))
                                .tracking(0.8)
                                .foregroundStyle(VaporTheme.inkSubtle)
                            Spacer()
                            VaporMiniSegmented(
                                selection: $provider,
                                options: [
                                    VaporMiniSegmentedOption(id: .claude, label: "Claude", provider: .claude),
                                    VaporMiniSegmentedOption(id: .codex, label: "Codex", provider: .codex),
                                ]
                            )
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("ACCOUNT LABEL")
                                .font(VaporFont.regular(10))
                                .tracking(0.8)
                                .foregroundStyle(VaporTheme.inkSubtle)

                            TextField("work or personal@example.com", text: $label)
                                .textFieldStyle(.plain)
                                .font(VaporFont.regular(13.5))
                                .foregroundStyle(VaporTheme.ink)
                                .focused($isLabelFocused)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(VaporTheme.fieldBg)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(
                                            isLabelFocused ? VaporTheme.focusRing : Color.white.opacity(0.06),
                                            lineWidth: isLabelFocused ? 1 : 0.5
                                        )
                                )
                        }
                    }

                    if let plan = loginPlan {
                        VaporHairline()

                        VStack(alignment: .leading, spacing: 10) {
                            Text("ISOLATED PROFILE")
                                .font(VaporFont.regular(10))
                                .tracking(0.8)
                                .foregroundStyle(VaporTheme.inkSubtle)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Text("ID")
                                        .font(VaporFont.bold(12))
                                        .foregroundStyle(VaporTheme.inkMuted)
                                        .frame(width: 30, alignment: .leading)
                                    VaporMonoChip(
                                        text: plan.accountId,
                                        tint: VaporTheme.providerColor(plan.provider)
                                    )
                                }

                                HStack(alignment: .top, spacing: 8) {
                                    Text("Dir")
                                        .font(VaporFont.bold(12))
                                        .foregroundStyle(VaporTheme.inkMuted)
                                        .frame(width: 30, alignment: .leading)
                                    Text(plan.profileDir)
                                        .font(VaporFont.regular(12))
                                        .foregroundStyle(VaporTheme.inkMuted)
                                        .lineLimit(2)
                                        .truncationMode(.middle)
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(VaporTheme.calloutBg)
                            )

                            if !store.connectionMode.isLocalLoopback {
                                let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
                                let cmd = "vapor pool add --provider \(plan.provider.rawValue) --id \(ProfileLoginPlan.shellSingleQuote(plan.accountId)) --label \(ProfileLoginPlan.shellSingleQuote(trimmed.isEmpty ? plan.slug : trimmed))"
                                Text("Remote daemon detected. Run on the daemon host:")
                                    .font(VaporFont.regular(12))
                                    .foregroundStyle(VaporTheme.inkMuted)
                                Text(cmd)
                                    .font(VaporFont.regular(11.5))
                                    .foregroundStyle(VaporTheme.inkMuted)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(VaporTheme.calloutBg)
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
                                        guard store.connectionMode.isLocalLoopback else { return }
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
                    }

                    if let statusMessage {
                        Text(statusMessage)
                            .font(VaporFont.regular(12))
                            .foregroundStyle(VaporTheme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let error = store.errorMessage {
                        Text(error)
                            .font(VaporFont.regular(12))
                            .foregroundStyle(VaporTheme.err)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            VaporSubpageBottomBar(leftLabel: "Add Account") {
                store.page = .pool
            }
        }
        .background(VaporTheme.panelBg)
    }

    private var subpageHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    store.page = .pool
                } label: {
                    VaporGlyphIcon(glyph: .chevronLeft, size: 13)
                }
                .buttonStyle(VaporToolButtonStyle())
                .help("Back")
                .accessibilityIdentifier("vapor.addAccount.back")

                Text("Add Account")
                    .font(VaporFont.regular(12.5))
                    .foregroundStyle(VaporTheme.ink)

                Spacer()
            }
            .padding(.horizontal, VaporTheme.horizontalMargin)
            .padding(.vertical, 10)

            VaporHairline()
        }
    }

    private func verifyAndAdd(plan: ProfileLoginPlan) async {
        guard store.connectionMode.isLocalLoopback else {
            statusMessage = "Complete account setup on the Mac that owns it."
            return
        }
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
