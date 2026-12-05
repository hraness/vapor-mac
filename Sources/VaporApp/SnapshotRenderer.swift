import AppKit
import Foundation
import SwiftUI
import VaporMacCore
import VaporUI

/// Headless 2× Retina (`840×1080px`) visual verification snapshot renderer for `--render-snapshots <dir>`.
@MainActor
enum SnapshotRenderer {
    static func renderAll(to outputDir: String) throws -> [String] {
        VaporFonts.register()
        guard VaporFontRegistry.isRegularAvailable, VaporFontRegistry.isBoldAvailable else {
            throw NSError(domain: "VaporSnapshotRenderer", code: 3,
                userInfo: [NSLocalizedDescriptionKey: "The native journey requires both bundled OpenMono fonts."])
        }
        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let baseNow: UInt64 = 1_765_000_600
        let specs: [(filename: String, makeView: () -> AnyView)] = [
            ("01-home-accounts-first.png", {
                let store = makeStore(
                    nowSecs: baseNow,
                    page: .pool,
                    tab: .home,
                    tasks: [],
                    selectedProject: "0thernet-oh-pin-20261119",
                    browserTabs: []
                )
                return AnyView(makeRoot(store: store))
            }),
            ("02-home-with-active-tasks.png", {
                let store = makeStore(
                    nowSecs: baseNow,
                    page: .pool,
                    tab: .home,
                    tasks: sampleActiveTasks(nowSecs: baseNow),
                    dispatchPrompt: "audit rate-limit backoff in vapord",
                    selectedProject: nil
                )
                return AnyView(makeRoot(store: store))
            }),
            ("03-activity.png", {
                let store = makeStore(
                    nowSecs: baseNow,
                    page: .pool,
                    tab: .activity,
                    tasks: sampleActiveTasks(nowSecs: baseNow)
                )
                return AnyView(makeRoot(store: store))
            }),
            ("04-add-account.png", {
                let store = makeStore(
                    nowSecs: baseNow,
                    page: .addAccount,
                    tab: .home,
                    tasks: sampleActiveTasks(nowSecs: baseNow)
                )
                return AnyView(makeRoot(store: store, addAccountInitialLabel: "work@vapor.town"))
            }),
            ("05-settings.png", {
                let store = makeStore(
                    nowSecs: baseNow,
                    page: .settings,
                    tab: .home,
                    tasks: sampleActiveTasks(nowSecs: baseNow)
                )
                return AnyView(makeRoot(store: store, canCheckForUpdates: true))
            }),
            ("06-home-completed-tasks.png", {
                let tasks = sampleActiveTasks(nowSecs: baseNow).map { task in
                    TaskRecord(
                        id: task.id,
                        prompt: task.prompt,
                        title: task.title,
                        provider: task.provider,
                        cwd: task.cwd,
                        project: task.project,
                        rexSession: task.rexSession,
                        rexWindow: task.rexWindow,
                        rexBlock: task.rexBlock,
                        state: .exited,
                        headline: "Finished",
                        createdAtSecs: task.createdAtSecs,
                        updatedAtSecs: task.updatedAtSecs,
                        tier: task.tier,
                        model: task.model
                    )
                }
                let store = makeStore(nowSecs: baseNow, page: .pool, tab: .home, tasks: tasks)
                return AnyView(makeRoot(store: store))
            }),
            ("07-home-offline.png", {
                let store = makeStore(nowSecs: baseNow, page: .pool, tab: .home, tasks: [])
                store.state.connection = .disconnected
                return AnyView(makeRoot(store: store))
            }),
            ("08-cloud-host-control.png", {
                let store = makeCloudStore(nowSecs: baseNow)
                precondition(store.state.filteredAccounts.allSatisfy { $0.hostId == "studio" })
                precondition(store.state.filteredTasks.allSatisfy { $0.hostId == "studio" })
                return AnyView(makeRoot(store: store))
            }),
            ("09-cloud-subscription.png", {
                let store = makeCloudStore(nowSecs: baseNow)
                PoolReducer.markSubscriptionRequired(state: &store.state, upgradeURL: nil)
                return AnyView(makeRoot(store: store))
            }),
            ("10-cloud-sign-in-recovery.png", {
                let store = makeStore(nowSecs: baseNow, page: .settings, tab: .home, tasks: [])
                store.cloudToken = nil
                store.errorMessage = "Your sign-in expired. Sign in again to reconnect."
                precondition(!store.isSignedInToCloud)
                return AnyView(makeRoot(store: store))
            }),
            ("11-cloud-device-approval.png", {
                let store = makeStore(nowSecs: baseNow, page: .settings, tab: .home, tasks: [])
                store.cloudToken = nil
                store.isSigningInToCloud = true
                store.cloudAuthSession = DeviceAuthStartResponse(
                    deviceCode: "fixture", userCode: "VAPR-1234", verificationUrl: "https://vapor.town/device",
                    expiresAtMs: (baseNow + 600) * 1_000, interval: 3
                )
                return AnyView(makeRoot(store: store))
            }),
            ("12-browser-existing-tabs.png", {
                let store = makeBrowserStore(nowSecs: baseNow)
                return AnyView(makeRoot(store: store))
            }),
            ("13-browser-empty.png", {
                let store = makeBrowserStore(nowSecs: baseNow)
                store.browserStatus = .running(version: "0.3.0", tabs: [], profiles: [])
                return AnyView(makeRoot(store: store))
            }),
            ("14-browser-stopped.png", {
                let store = makeBrowserStore(nowSecs: baseNow)
                store.browserStatus = .stopped(binaryPath: "/fixture/vapor-browser")
                return AnyView(makeRoot(store: store))
            }),
            ("15-browser-missing.png", {
                let store = makeBrowserStore(nowSecs: baseNow)
                store.browserStatus = .notInstalled
                return AnyView(makeRoot(store: store))
            }),
            ("16-browser-open-error.png", {
                let store = makeBrowserStore(nowSecs: baseNow)
                store.errorMessage = "This browser tab has closed. Refresh and choose another tab."
                return AnyView(makeRoot(store: store))
            }),
            ("17-cloud-offline-recovery.png", {
                let store = makeCloudStore(nowSecs: baseNow)
                store.state.connection = .disconnected
                precondition(store.connectionMode.isCloudRelay)
                precondition(store.endpoint.isLocalLoopback)
                return AnyView(makeRoot(store: store))
            }),
            ("18-cloud-account-setup.png", {
                let store = makeCloudStore(nowSecs: baseNow)
                store.isInlineAddExpanded = true
                precondition(store.connectionMode.isCloudRelay && store.endpoint.isLocalLoopback)
                return AnyView(makeRoot(store: store))
            }),
            ("08-home-busy-multiline.png", {
                let sample = sampleActiveTasks(nowSecs: baseNow)
                let tasks = (0..<8).map { index in
                    let task = sample[index % 2]
                    return TaskRecord(
                        id: "busy-\(index)",
                        prompt: task.prompt,
                        title: "\(task.title)-\(index)",
                        provider: task.provider,
                        cwd: task.cwd,
                        project: task.project,
                        rexSession: task.rexSession,
                        rexWindow: task.rexWindow,
                        rexBlock: task.rexBlock,
                        state: task.state,
                        headline: task.headline,
                        createdAtSecs: task.createdAtSecs,
                        updatedAtSecs: task.updatedAtSecs,
                        tier: task.tier,
                        model: task.model
                    )
                }
                let store = makeStore(
                    nowSecs: baseNow,
                    page: .pool,
                    tab: .home,
                    tasks: tasks,
                    dispatchPrompt: "Inspect the router\nCheck the recovery path\nSummarize the findings",
                    selectedProject: "0thernet-oh-pin-20261119"
                )
                precondition(tasks.filter { $0.state == .waiting || $0.state == .failed }.count == 4)
                precondition(tasks.filter { $0.state == .working || $0.state == .launching }.count == 4)
                return AnyView(makeRoot(store: store))
            }),
            ("09-custom-provider-menu-open.png", {
                let store = makeStore(
                    nowSecs: baseNow,
                    page: .pool,
                    tab: .home,
                    tasks: [],
                    selectedProject: nil,
                    browserTabs: []
                )
                let coordinator = VaporOverlayCoordinator()
                coordinator.open(
                    id: "dispatch.provider",
                    anchorRect: CGRect(x: 84, y: 48, width: 78, height: 22),
                    minWidth: 132,
                    maxWidth: 170,
                    alignment: .leading,
                    items: [ProviderKind.claude, .codex].map { provider in
                        VaporMenuItem(
                            id: "provider.\(provider.rawValue)",
                            title: provider.displayName,
                            providerIcon: provider,
                            isSelected: store.selectedProvider == provider,
                            action: {}
                        )
                    }
                )
                return AnyView(makeRoot(store: store, overlayCoordinator: coordinator))
            }),
            ("10-onboarding-no-daemon.png", {
                let store = makeStore(nowSecs: baseNow, page: .pool, tab: .home, tasks: [])
                store.state.connection = .disconnected
                store.localDaemonPath = nil
                return AnyView(makeRoot(store: store))
            }),
            ("11-onboarding-empty-pool.png", {
                let store = makeStore(nowSecs: baseNow, page: .pool, tab: .home, tasks: [], browserTabs: [])
                store.state.accounts = []
                return AnyView(makeRoot(store: store))
            }),
            ("12-recovery-claim-reset-signin.png", {
                let store = makeStore(nowSecs: baseNow, page: .pool, tab: .home, tasks: [], browserTabs: [])
                store.showNotice(
                    VaporNotice(
                        tone: .warning,
                        message: "Sign in to Claude in the Vapor Reset window, then retry.",
                        primaryAction: VaporNoticeAction(label: "Open Sign-In") {},
                        secondaryAction: VaporNoticeAction(label: "Retry") {}
                    )
                )
                return AnyView(makeRoot(store: store))
            }),
            ("13-recovery-remote-offline.png", {
                let store = makeStore(nowSecs: baseNow, page: .pool, tab: .home, tasks: [])
                store.daemonURLString = "https://mac-studio.tailnet.ts.net:7845"
                store.state.connection = .disconnected
                return AnyView(makeRoot(store: store))
            }),
            ("14-account-menu-open.png", {
                let store = makeStore(nowSecs: baseNow, page: .pool, tab: .home, tasks: [], browserTabs: [])
                let coordinator = VaporOverlayCoordinator()
                coordinator.open(
                    id: "account.claude:work",
                    anchorRect: CGRect(x: 358, y: 112, width: 26, height: 26),
                    minWidth: 184,
                    maxWidth: 280,
                    alignment: .trailing,
                    items: [
                        VaporMenuItem(
                            id: "signin-reset.claude:work",
                            title: "Connect Reset Browser",
                            glyph: .key,
                            action: {}
                        ),
                        VaporMenuItem(
                            id: "hold.claude:work",
                            title: "Pause Routing",
                            glyph: .pause,
                            action: {}
                        ),
                        VaporMenuItem(
                            id: "remove.claude:work",
                            title: "Remove Account",
                            glyph: .trash,
                            isDestructive: true,
                            isDividerBefore: true,
                            action: {}
                        ),
                    ]
                )
                return AnyView(makeRoot(store: store, overlayCoordinator: coordinator))
            }),
            ("15-inline-add-account-open.png", {
                let store = makeStore(nowSecs: baseNow, page: .pool, tab: .home, tasks: [], browserTabs: [])
                store.isInlineAddExpanded = true
                return AnyView(makeRoot(store: store))
            }),
            ("16-active-tasks-model-tiers.png", {
                let tierTasks = [
                    TaskRecord(
                        id: "tier-heavy-claude",
                        prompt: "Design lock-free ring buffer in vapor-core",
                        title: "lockfree-ring-buffer",
                        provider: .claude,
                        cwd: "/home/dev/src/vapor",
                        project: "vapor",
                        rexSession: "vapor",
                        rexWindow: "core",
                        accountId: "claude:work",
                        sessionId: "sess-t1",
                        state: .working,
                        headline: "",
                        createdAtSecs: baseNow - 240,
                        updatedAtSecs: baseNow - 8,
                        tier: .frontier,
                        model: "claude-opus-4-6"
                    ),
                    TaskRecord(
                        id: "tier-heavy-codex",
                        prompt: "Prove fencing token monotonicity in state machine",
                        title: "fencing-token-proof",
                        provider: .codex,
                        cwd: "/home/dev/src/vapor",
                        project: "vapor",
                        rexSession: "vapor",
                        rexWindow: "sim",
                        accountId: "codex:team",
                        sessionId: "sess-t2",
                        state: .working,
                        headline: "",
                        createdAtSecs: baseNow - 190,
                        updatedAtSecs: baseNow - 19,
                        tier: .frontier,
                        model: "o3"
                    ),
                    TaskRecord(
                        id: "tier-std-claude",
                        prompt: "Update Sparkle appcast release workflow",
                        title: "sparkle-appcast-ci",
                        provider: .claude,
                        cwd: "/home/dev/src/vapor-mac",
                        project: "vapor-mac",
                        rexSession: "vapor-mac",
                        rexWindow: "ci",
                        accountId: "claude:work",
                        sessionId: "sess-t3",
                        state: .working,
                        headline: "",
                        createdAtSecs: baseNow - 95,
                        updatedAtSecs: baseNow - 32,
                        tier: .standard,
                        model: "claude-sonnet-4-6"
                    ),
                    TaskRecord(
                        id: "tier-light-agy",
                        prompt: "Sync CLI changelog and docs examples",
                        title: "sync-cli-docs",
                        provider: .antigravity,
                        cwd: "/home/dev/src/vapor",
                        project: "vapor",
                        rexSession: "vapor",
                        rexWindow: "docs",
                        accountId: "antigravity:local",
                        sessionId: "sess-t4",
                        state: .working,
                        headline: "",
                        createdAtSecs: baseNow - 50,
                        updatedAtSecs: baseNow - 12,
                        tier: .hydrogen,
                        model: "gemini-2.5-flash"
                    ),
                ]
                let store = makeStore(
                    nowSecs: baseNow,
                    page: .pool,
                    tab: .home,
                    tasks: tierTasks,
                    browserTabs: []
                )
                store.state.accounts = Array(store.state.accounts.prefix(1))
                return AnyView(makeRoot(store: store))
            }),
        ]

        var writtenPaths: [String] = []
        for spec in specs {
            let fileURL = dirURL.appendingPathComponent(spec.filename)
            try renderPNG(view: spec.makeView(), to: fileURL)
            writtenPaths.append(fileURL.path)
        }
        return writtenPaths
    }

    private static func makeRoot(
        store: PoolStore,
        overlayCoordinator: VaporOverlayCoordinator = VaporOverlayCoordinator(),
        canCheckForUpdates: Bool = false,
        addAccountInitialLabel: String = ""
    ) -> some View {
        RootPopoverView(
            store: store,
            overlayCoordinator: overlayCoordinator,
            canCheckForUpdates: canCheckForUpdates,
            addAccountInitialLabel: addAccountInitialLabel,
            onCheckForUpdates: {},
            onQuit: {}
        )
    }

    private static func renderPNG<V: View>(view: V, to url: URL) throws {
        let width = VaporTheme.panelWidth
        let height = VaporTheme.panelHeight
        let frame = NSRect(x: 0, y: 0, width: width, height: height)

        let hostingView = NSHostingView(rootView: view)
        hostingView.frame = frame
        hostingView.appearance = NSAppearance(named: .darkAqua)
        hostingView.wantsLayer = true

        // Attach to a non-ordered offscreen window so AppKit-backed SwiftUI views
        // (TextField, Menu, ScrollView) perform full layout & drawing without ever showing a window.
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hostingView
        hostingView.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        hostingView.layoutSubtreeIfNeeded()

        let scale = 2
        let pixelWidth = Int(width) * scale
        let pixelHeight = Int(height) * scale
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(
                domain: "VaporSnapshotRenderer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to allocate 2x bitmap for \(url.lastPathComponent)"]
            )
        }
        rep.size = NSSize(width: width, height: height)
        hostingView.cacheDisplay(in: hostingView.bounds, to: rep)

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(
                domain: "VaporSnapshotRenderer",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG for \(url.lastPathComponent)"]
            )
        }
        try pngData.write(to: url, options: .atomic)
    }

    // MARK: - Realistic Synthetic State

    private static func makeBrowserStore(nowSecs: UInt64) -> PoolStore {
        let store = makeStore(nowSecs: nowSecs, page: .pool, tab: .home, tasks: [])
        store.state.accounts = [sampleAccounts(nowSecs: nowSecs)[0]]
        return store
    }

    private static func makeCloudStore(nowSecs: UInt64) -> PoolStore {
        let store = makeStore(nowSecs: nowSecs, page: .pool, tab: .home, tasks: [],
            mode: .cloudRelay(baseURL: RelayConnectionMode.defaultCloudRelayURL, token: "fixture"))
        store.useCloudRelay = true
        store.cloudToken = "fixture"
        store.cloudBilling = CloudBillingStatus(plan: "pro", active: true)
        store.state.hosts = [
            HostSummary(hostId: "studio", name: "Mac Studio", online: true, lastSeenSecs: nowSecs, projectCount: 1, activeTasks: 1),
            HostSummary(hostId: "laptop", name: "MacBook", online: false, lastSeenSecs: nowSecs - 60, projectCount: 1, activeTasks: 0),
        ]
        store.state.selectedHostId = "studio"
        let account = sampleAccounts(nowSecs: nowSecs)[0]
        store.state.accounts = ["studio", "laptop"].map { host in
            AccountRecord(id: account.id, label: account.label, provider: account.provider, hostId: host,
                          readiness: account.readiness, usage: account.usage)
        }
        let task = sampleActiveTasks(nowSecs: nowSecs)[0]
        store.state.tasks = [TaskRecord(id: task.id, prompt: task.prompt, title: task.title, provider: task.provider,
            cwd: task.cwd, project: task.project, rexSession: task.rexSession, state: task.state,
            headline: task.headline, createdAtSecs: task.createdAtSecs, updatedAtSecs: task.updatedAtSecs, hostId: "studio")]
        store.state.projects = [ProjectInfo(name: "vapor", path: "/home/dev/src/vapor", activeRexSession: true, hostId: "studio")]
        return store
    }

    private static func makeStore(
        nowSecs: UInt64,
        page: PopoverPage,
        tab: MainTab,
        tasks: [TaskRecord],
        dispatchPrompt: String = "",
        selectedProject: String? = nil,
        browserTabs: [BrowserTab]? = nil,
        mode: RelayConnectionMode? = nil
    ) -> PoolStore {
        // A replay must not load a real account or start lifecycle networking.
        var environment = ProcessInfo.processInfo.environment
        environment["VAPOR_DAEMON_URL"] = "http://127.0.0.1:7845"
        let store = PoolStore(environment: environment, allowConnections: false,
            storeCloudToken: { _ in }, linkCloudHost: { _, _ in }, clearCloudToken: {}, unlinkCloudHost: { _, _ in },
            findBrowserExecutable: { nil }, startBrowserService: { _ in }, installBrowser: {}, connectionModeOverride: mode)
        store.nowSecs = nowSecs
        store.page = page
        store.selectedTab = tab
        store.dispatchPrompt = dispatchPrompt
        store.selectedProject = selectedProject
        store.localDaemonPath = "/usr/local/bin/vapord"
        store.selectedProvider = .claude
        store.daemonVersion = "0.1.0"
        store.state = PoolState(
            connection: .connected(hasInitialSnapshot: true),
            accounts: sampleAccounts(nowSecs: nowSecs),
            leases: [],
            tasks: tasks,
            projects: sampleProjects(),
            metadata: ["daemon": "vapord", "version": "0.1.0"],
            lastSnapshotAtSecs: nowSecs - 8,
            recentActivity: sampleActivity(nowSecs: nowSecs),
            nextActivitySeq: 12
        )
        let resolvedTabs = browserTabs ?? sampleBrowserTabs()
        store.browserStatus = .running(
            version: "0.3.0",
            tabs: resolvedTabs,
            profiles: [
                BrowserProfileSummary(profile: "default", storeId: "store-1", openTabs: 1, persisted: true),
                BrowserProfileSummary(profile: "work", storeId: "store-2", openTabs: 2, persisted: true),
            ]
        )
        return store
    }

    private static func sampleBrowserTabs() -> [BrowserTab] {
        [
            BrowserTab(
                tabId: "tab-1",
                profile: "work",
                url: "https://github.com/hraness/vapor-mac/pulls",
                title: "Pull requests · hraness/vapor-mac",
                epoch: 4
            ),
            BrowserTab(
                tabId: "tab-2",
                profile: "default",
                url: "https://vapor.town/docs/cli",
                title: "Vapor CLI Reference",
                epoch: 2
            ),
        ]
    }

    private static func sampleProjects() -> [ProjectInfo] {
        [
            ProjectInfo(name: "0thernet-oh-pin-20261119", path: "/home/dev/src/0thernet-oh-pin-20261119", activeRexSession: true),
            ProjectInfo(name: "vapor", path: "/home/dev/src/vapor", activeRexSession: true),
            ProjectInfo(name: "vapor-mac", path: "/home/dev/src/vapor-mac", activeRexSession: true),
            ProjectInfo(name: "vapor-browser", path: "/home/dev/src/vapor-browser", activeRexSession: false),
            ProjectInfo(name: "rex", path: "/home/dev/src/rex", activeRexSession: true),
        ]
    }

    private static func sampleAccounts(nowSecs: UInt64) -> [AccountRecord] {
        [
            AccountRecord(
                id: "claude:work",
                label: "work@vapor.town",
                provider: .claude,
                configDir: "/home/dev/.config/vapor/profiles/claude/work",
                readiness: .ready,
                usage: UsageSnapshot(
                    observedAtSecs: nowSecs - 15,
                    fiveHour: QuotaWindow(used: 3400, resetsAtSecs: nowSecs + 9_420, windowSecs: 18_000),
                    weekly: QuotaWindow(used: 5800, resetsAtSecs: nowSecs + 291_600, windowSecs: 604_800),
                    earnedResetAvailable: true
                ),
                activeSessions: 2,
                activeFrontierSessions: 1
            ),
            AccountRecord(
                id: "codex:team",
                label: "team@vapor.town",
                provider: .codex,
                configDir: "/home/dev/.config/vapor/profiles/codex/team",
                readiness: .limited(resetsAtSecs: nowSecs + 2_640, reason: "5h rate limit reached"),
                usage: UsageSnapshot(
                    observedAtSecs: nowSecs - 42,
                    fiveHour: QuotaWindow(used: 10_000, resetsAtSecs: nowSecs + 2_640, windowSecs: 18_000),
                    weekly: QuotaWindow(used: 7600, resetsAtSecs: nowSecs + 180_000, windowSecs: 604_800),
                    earnedResetAvailable: false
                ),
                activeSessions: 0,
                activeFrontierSessions: 0
            ),
            AccountRecord(
                id: "antigravity:local",
                label: "Antigravity (local)",
                provider: .antigravity,
                pinnedHost: "HRANESS1",
                configDir: "/home/dev/.gemini/antigravity-cli",
                readiness: .ready,
                usage: UsageSnapshot(
                    observedAtSecs: nowSecs - 60,
                    fiveHour: QuotaWindow(used: 1800, resetsAtSecs: nowSecs + 14_100, windowSecs: 18_000),
                    weekly: nil,
                    earnedResetAvailable: false
                ),
                activeSessions: 1,
                activeFrontierSessions: 0
            ),
        ]
    }

    private static func sampleActiveTasks(nowSecs: UInt64) -> [TaskRecord] {
        [
            TaskRecord(
                id: "task-02",
                prompt: "Verify WebSocket reconnect backoff under packet loss",
                title: "ws-reconnect-fuzz",
                provider: .codex,
                cwd: "/home/dev/src/vapor",
                project: "vapor",
                rexSession: "vapor",
                rexWindow: "daemon",
                rexBlock: "blk-07",
                accountId: "codex:team",
                sessionId: "sess-102",
                pid: 4903,
                state: .waiting,
                headline: "Waiting for confirmation before updating lockfile",
                createdAtSecs: nowSecs - 480,
                updatedAtSecs: nowSecs - 30,
                tier: .frontier,
                model: "o3"
            ),
            TaskRecord(
                id: "task-01",
                prompt: "Rebuild Vapor.app with unified Home view and 14pt symmetry",
                title: "unified-home-layout",
                provider: .claude,
                cwd: "/home/dev/src/vapor-mac",
                project: "vapor-mac",
                rexSession: "vapor-mac",
                rexWindow: "ui",
                rexBlock: "blk-11",
                accountId: "claude:work",
                sessionId: "sess-101",
                pid: 4821,
                state: .working,
                headline: "Aligning accounts & tasks to 14pt grid",
                createdAtSecs: nowSecs - 135,
                updatedAtSecs: nowSecs - 4,
                tier: .frontier,
                model: "claude-opus-4-6"
            ),
            TaskRecord(
                id: "task-03",
                prompt: "Refresh CLI usage flags documentation",
                title: "docs-cli-flags",
                provider: .antigravity,
                cwd: "/home/dev/src/vapor",
                project: "vapor",
                rexSession: "vapor",
                rexWindow: "docs",
                rexBlock: "blk-14",
                accountId: "antigravity:local",
                sessionId: "sess-103",
                pid: 4950,
                state: .working,
                headline: "",
                createdAtSecs: nowSecs - 65,
                updatedAtSecs: nowSecs - 12,
                tier: .hydrogen,
                model: "gemini-2.5-flash"
            ),
        ]
    }

    private static func sampleActivity(nowSecs: UInt64) -> [ActivityEntry] {
        [
            ActivityEntry(
                id: "act-1",
                timestampSecs: nowSecs - 14,
                kind: "task_working",
                category: .tasks,
                summary: "unified-home-layout running",
                detail: "vapor-mac/ui"
            ),
            ActivityEntry(
                id: "act-2",
                timestampSecs: nowSecs - 48,
                kind: "handoff_committed",
                category: .pool,
                summary: "Rotated sess-101 to claude:work",
                detail: "codex → claude"
            ),
            ActivityEntry(
                id: "act-3",
                timestampSecs: nowSecs - 95,
                kind: "limit_hit",
                category: .pool,
                summary: "team@vapor.town hit 5h rate limit",
                detail: "codex:team"
            ),
            ActivityEntry(
                id: "act-4",
                timestampSecs: nowSecs - 210,
                kind: "task_waiting",
                category: .tasks,
                summary: "ws-reconnect-fuzz awaiting input",
                detail: "vapor/daemon"
            ),
            ActivityEntry(
                id: "act-5",
                timestampSecs: nowSecs - 340,
                kind: "reset_eligible",
                category: .pool,
                summary: "work@vapor.town earned reset available",
                detail: "claude:work"
            ),
            ActivityEntry(
                id: "act-6",
                timestampSecs: nowSecs - 620,
                kind: "session_started",
                category: .pool,
                summary: "Started session in vapor-mac",
                detail: "claude:work"
            ),
            ActivityEntry(
                id: "act-7",
                timestampSecs: nowSecs - 1_140,
                kind: "session_ended",
                category: .pool,
                summary: "Session exited cleanly (0)",
                detail: "18m"
            ),
        ]
    }
}
