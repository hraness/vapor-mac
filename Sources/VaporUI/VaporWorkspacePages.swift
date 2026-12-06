import SwiftUI
import VaporMacCore

/// The menu is visible when this device has more than the standard Forum page.
struct VaporWorkspacePages<Forum: View>: View {
    let client: VaporClient?
    let hostId: String?
    let snapshot: ForumSnapshot
    @ViewBuilder let forum: () -> Forum

    @State private var menus = VaporOverlayCoordinator()
    @State private var catalog: [InstalledWorkspacePage] = [.forum]
    @State private var selected = "forum"
    @State private var refresh = 0
    @State private var result: (Request, VaporViewNode)?
    @State private var failure: (Request, String)?
    @State private var discovered: Source?
    private struct Source: Equatable {
        let mode: RelayConnectionMode?
        let hostId: String?
        let refresh: Int
    }
    private struct Request: Equatable {
        let source: Source
        let page: InstalledWorkspacePage
        let snapshot: ForumSnapshot
    }

    var body: some View {
        let source = Source(mode: client?.mode, hostId: hostId, refresh: refresh)
        let pages = discovered == source ? catalog : [.forum]
        let page = pages.first { $0.id == selected } ?? .forum
        let request = Request(source: source, page: page, snapshot: snapshot)
        VStack(spacing: 0) {
            if pages.count > 1 {
                HStack {
                    VaporMenuTrigger(id: "workspace-pages", coordinator: menus, accessibilityId: "vapor.workspace.pages", items: {
                        pages.map { entry in
                            VaporMenuItem(id: entry.id, title: entry.title, subtitle: entry.pluginId, isSelected: entry.id == page.id) {
                                selected = entry.id
                            }
                        }
                    }) { _, _ in
                        HStack(spacing: 6) {
                            Text(page.title).font(VaporFont.bold(12)).lineLimit(1)
                            VaporGlyphIcon(glyph: .chevronDown, size: 11)
                        }
                    }
                    Spacer()
                    Button("Refresh") { refresh &+= 1 }
                        .buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                VaporHairline(subtle: true)
            }

            if page == .forum { forum() }
            else if let result, result.0 == request {
                VaporSmoothScrollView {
                    VaporSlotRenderer(node: result.1, onAction: { action in
                        guard action.hasPrefix("workspace.page.") else { return }
                        let next = String(action.dropFirst("workspace.page.".count))
                        if pages.contains(where: { $0.id == next }) { selected = next }
                    }) { Text("This page is empty.").font(VaporFont.regular(12)) }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }
            } else if let failure, failure.0 == request {
                VStack(alignment: .leading, spacing: 8) {
                    Text(failure.1).font(VaporFont.regular(12))
                    Button("Retry") { refresh &+= 1 }.buttonStyle(VaporActionButtonStyle(variant: .secondary, compact: true))
                }.padding(16)
            } else { ProgressView().controlSize(.small).padding(16) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay { VaporMenuOverlayHost(coordinator: menus) }
        .coordinateSpace(name: "vaporPanel")
        .onReceive(NotificationCenter.default.publisher(for: .vaporDeviceExtensionsChanged)) { _ in refresh &+= 1 }
        .task(id: source) {
            guard let client else { return }
            do {
                let pages = try await loadCatalog(client)
                if !Task.isCancelled {
                    catalog = pages
                    if !pages.contains(where: { $0.id == selected }) { selected = "forum" }
                    discovered = source
                }
            } catch {
                if !Task.isCancelled { catalog = [.forum]; discovered = source }
            }
        }
        .task(id: request) {
            guard page != .forum, let client else { return }
            do {
                let node = try await render(page.id, client: client)
                if !Task.isCancelled { result = (request, node); failure = nil }
            } catch {
                if !Task.isCancelled { result = nil; failure = (request, error.localizedDescription) }
            }
        }
    }

    private func loadCatalog(_ client: VaporClient) async throws -> [InstalledWorkspacePage] {
        #if os(macOS)
        if client.mode.isLocalLoopback, let pages = try? await client.installedWorkspacePages(hostId: hostId) { return pages }
        #endif
        return try await Task.detached(priority: .userInitiated) {
            try VaporAppCoreBridge.deviceRuntime(for: client.mode).installedWorkspacePages()
        }.value
    }

    private func render(_ id: String, client: VaporClient) async throws -> VaporViewNode {
        #if os(macOS)
        if client.mode.isLocalLoopback { return try await client.workspacePage(id, hostId: hostId) }
        #endif
        let snapshot = snapshot
        return try await Task.detached(priority: .userInitiated) {
            try VaporAppCoreBridge.deviceRuntime(for: client.mode).renderWorkspacePage(id: id, snapshot: snapshot)
        }.value
    }
}
