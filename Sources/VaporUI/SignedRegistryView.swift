import SwiftUI
import VaporMacCore

public struct SignedRegistryView: View {
    public let client: VaporClient
    public let hostId: String?
    public let hostName: String
    private let enabled: Bool
    @State private var packages: [RegistryPackage]?
    @State private var preview: RegistryPreview?
    @State private var grants: [RegistryPreview.Grant] = []
    @State private var busy = false
    @State private var status: String?

    public init(client: VaporClient, hostId: String?, hostName: String?, enabled: Bool) {
        self.client = client
        self.hostId = hostId
        self.hostName = hostName ?? (client.mode.isCloudRelay ? "the selected Mac" : "this Mac")
        self.enabled = enabled
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            VaporSectionHeader("Signed extensions")
            if client.mode.isCloudRelay && hostId == nil {
                Text("Select a Mac to review its extensions.")
            } else {
                if let preview {
                    Text(preview.id + " " + preview.version).font(VaporFont.bold(13))
                    Text("Install on " + hostName)
                    Text("Publisher key").foregroundStyle(VaporTheme.inkMuted)
                    Text(preview.publisher).font(VaporFont.regular(10)).textSelection(.enabled)
                    Text("Package SHA-256").foregroundStyle(VaporTheme.inkMuted)
                    Text(preview.sha256).font(VaporFont.regular(10)).textSelection(.enabled)
                    if grants.isEmpty { Text("This package requests no additional access.") }
                    ForEach(grants) { grant in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(grant.label)
                            if !grant.scope.isEmpty { Text(grant.scope).textSelection(.enabled) }
                            if grant.added { Text("New").foregroundStyle(VaporTheme.warn) }
                        }
                    }
                    HStack {
                        Button("Approve and install") { Task { await install(preview) } }
                            .buttonStyle(VaporActionButtonStyle(variant: .accent, compact: true))
                        Button("Cancel") { self.preview = nil }
                            .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                    }
                } else {
                    ForEach(packages ?? [], id: \.self) { package in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(package.id)
                                Text(package.version).foregroundStyle(VaporTheme.inkMuted)
                            }
                            Spacer()
                            Button("Review") { Task { await review(package) } }
                                .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                        }
                    }
                    if packages?.isEmpty == true { Text("The registry has no published packages.") }
                    Button(packages == nil ? "Browse extensions" : "Reload registry") { Task { await load() } }
                        .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                }
            }
            if busy { ProgressView().controlSize(.small) }
            if let status { Text(status).foregroundStyle(VaporTheme.inkMuted) }
        }
        .disabled(busy || !enabled)
        .font(VaporFont.regular(12))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        status = nil
        defer { busy = false }
        do { packages = try await client.registry(hostId: hostId) }
        catch { status = error.localizedDescription }
    }

    private func review(_ package: RegistryPackage) async {
        guard !busy else { return }
        busy = true
        status = nil
        defer { busy = false }
        do {
            let candidate = try await client.previewPackage(package, hostId: hostId)
            grants = try candidate.grants()
            preview = candidate
        } catch { status = error.localizedDescription }
    }

    private func install(_ candidate: RegistryPreview) async {
        guard !busy, preview?.approvalToken == candidate.approvalToken else { return }
        busy = true
        defer { busy = false; preview = nil }
        do {
            try await client.installApprovedPackage(candidate, hostId: hostId)
            status = candidate.id + " " + candidate.version + " installed on " + hostName + "."
        } catch { status = error.localizedDescription + " Review the package again before installing." }
    }
}
