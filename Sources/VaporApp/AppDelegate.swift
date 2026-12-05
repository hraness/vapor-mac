import AppKit
import Darwin
import Sparkle
import SwiftUI
import VaporMacCore
import VaporUI

/// Borderless Raycast/Linear-style floating panel anchored below the menu bar status item.
final class FloatingPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = PoolStore()
    private let overlayCoordinator = VaporOverlayCoordinator()
    private var statusItem: NSStatusItem?
    private var panel: FloatingPanel?
    private var previousFrontmostApp: NSRunningApplication?
    private var dogfoodWindow: NSWindow?
    private var sigusr1Source: DispatchSourceSignal?
    private var updaterController: SPUStandardUpdaterController?
    private var globalHotkey: GlobalHotkey?
    private var escapeKeyMonitor: Any?
    private var clickOutsideMonitor: Any?

    private static var isWindowMode: Bool {
        ProcessInfo.processInfo.environment["VAPOR_MAC_WINDOW_MODE"] == "1"
    }

    private static func snapshotOutputDirectory(from arguments: [String]) -> String? {
        guard let idx = arguments.firstIndex(of: "--render-snapshots"),
              arguments.indices.contains(idx + 1) else {
            return nil
        }
        return arguments[idx + 1]
    }

    private static func marketingOutputDirectory(from arguments: [String]) -> String? {
        guard let idx = arguments.firstIndex(of: "--render-marketing"),
              arguments.indices.contains(idx + 1) else {
            return nil
        }
        return arguments[idx + 1]
    }

    static func main() {
        VaporFonts.register()
        let app = NSApplication.shared

        if let outputDir = marketingOutputDirectory(from: CommandLine.arguments) {
            setenv("VAPOR_DAEMON_URL", "http://127.0.0.1:7845", 1)
            setenv("VAPOR_BROWSER_URL", "http://127.0.0.1:7846", 1)
            app.setActivationPolicy(.prohibited)
            do {
                for path in try MarketingRenderer.renderAll(to: outputDir) {
                    print(path)
                }
                Foundation.exit(0)
            } catch {
                fputs("error: \(error.localizedDescription)\n", stderr)
                Foundation.exit(1)
            }
        }

        if let outputDir = snapshotOutputDirectory(from: CommandLine.arguments) {
            setenv("VAPOR_DAEMON_URL", "http://127.0.0.1:7845", 1)
            setenv("VAPOR_BROWSER_URL", "http://127.0.0.1:7846", 1)
            app.setActivationPolicy(.prohibited)
            do {
                let paths = try SnapshotRenderer.renderAll(to: outputDir)
                for path in paths {
                    print(path)
                }
                Foundation.exit(0)
            } catch {
                fputs("error: \(error.localizedDescription)\n", stderr)
                Foundation.exit(1)
            }
        }

        app.setActivationPolicy(isWindowMode ? .regular : .accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if NotificationManager.isBundledApp {
            updaterController = SPUStandardUpdaterController(
                startingUpdater: true,
                updaterDelegate: nil,
                userDriverDelegate: nil
            )
            NotificationManager.shared.registerDelegateIfBundled()
        }

        NotificationManager.shared.onNotificationClick = { [weak self] in
            self?.showPanel(focusPrompt: false)
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePanel(_:))
        }
        statusItem = item
        updateStatusIcon(for: store.state.statusBadge)

        let panelRect = NSRect(x: 0, y: 0, width: VaporTheme.panelWidth, height: VaporTheme.panelHeight)
        let floatingPanel = FloatingPanel(contentRect: panelRect)
        let hostingView = NSHostingView(rootView: makeRootView())
        hostingView.frame = panelRect
        hostingView.wantsLayer = true
        hostingView.layerContentsRedrawPolicy = .onSetNeedsDisplay
        floatingPanel.contentView = hostingView
        panel = floatingPanel

        store.onBadgeChange = { [weak self] badge in
            self?.updateStatusIcon(for: badge)
        }
        store.start()

        installDiagnosticsSignalHandler()

        if Self.isWindowMode {
            openDogfoodWindow()
        }

        globalHotkey = GlobalHotkey { [weak self] in
            self?.handleGlobalHotkey()
        }

        escapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else {
                return event
            }
            let isPanelEvent = self.panel?.isVisible == true && event.window === self.panel
            let isDogfoodEvent = self.dogfoodWindow?.isVisible == true && event.window === self.dogfoodWindow
            guard isPanelEvent || isDogfoodEvent else {
                return event
            }
            if self.overlayCoordinator.handleKeyDown(event) {
                return nil
            }
            guard event.keyCode == 53 else {
                return event
            }
            if (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true {
                return event
            }
            if self.store.page != .pool {
                self.store.page = .pool
            } else if isPanelEvent {
                self.closePanel()
            }
            return nil
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        sigusr1Source?.cancel()
        sigusr1Source = nil
        globalHotkey?.unregister()
        globalHotkey = nil
        removeClickOutsideMonitor()
        if let escapeKeyMonitor {
            NSEvent.removeMonitor(escapeKeyMonitor)
            self.escapeKeyMonitor = nil
        }
    }

    private func makeRootView() -> some View {
        RootPopoverView(
            store: store,
            overlayCoordinator: overlayCoordinator,
            canCheckForUpdates: updaterController != nil,
            onCheckForUpdates: { [weak self] in
                NSApplication.shared.activate(ignoringOtherApps: true)
                self?.updaterController?.checkForUpdates(nil)
            },
            onQuit: {
                NSApplication.shared.terminate(nil)
            }
        )
    }

    private func installDiagnosticsSignalHandler() {
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.store.writeDiagnosticsSnapshot(to: nil)
            }
        }
        source.resume()
        sigusr1Source = source
    }

    private func openDogfoodWindow() {
        let hostingController = NSHostingController(rootView: makeRootView())
        let size = NSSize(width: VaporTheme.panelWidth, height: VaporTheme.panelHeight)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Vapor Dogfood"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.118, green: 0.122, blue: 0.133, alpha: 1.0)
        window.contentViewController = hostingController
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        dogfoodWindow = window
        store.setPopoverOpen(true)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func handleGlobalHotkey() {
        guard let panel else { return }
        if panel.isVisible && (panel.isKeyWindow || NSApplication.shared.isActive) {
            closePanel()
            return
        }
        store.page = .pool
        showPanel(focusPrompt: true)
    }

    @objc private func togglePanel(_ sender: AnyObject?) {
        guard let panel else { return }
        if panel.isVisible {
            closePanel()
        } else {
            showPanel(focusPrompt: false)
        }
    }

    private func showPanel(focusPrompt: Bool = false) {
        guard let panel else { return }
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        }
        positionPanel(panel)
        // Use non-activating key panel ordering (Raycast/Spotlight style) so underlying
        // terminals/editors never lose active-application appearance or dim/fade on screen.
        panel.orderFrontRegardless()
        panel.makeKey()
        store.setPopoverOpen(true)
        installClickOutsideMonitor()
        if focusPrompt {
            store.shouldFocusPrompt = true
        }
    }

    private func closePanel() {
        overlayCoordinator.dismiss()
        panel?.orderOut(nil)
        removeClickOutsideMonitor()
        store.setPopoverOpen(false)
        if let prev = previousFrontmostApp, !prev.isTerminated {
            prev.activate()
        }
        previousFrontmostApp = nil
    }

    private func positionPanel(_ panel: FloatingPanel) {
        let panelWidth = VaporTheme.panelWidth
        let panelHeight = VaporTheme.panelHeight
        let screenMargin: CGFloat = 10
        let menuBarGap: CGFloat = 6

        if let button = statusItem?.button,
           let buttonWindow = button.window {
            let buttonRectInWindow = button.convert(button.bounds, to: nil)
            let buttonScreenRect = buttonWindow.convertToScreen(buttonRectInWindow)
            let targetScreen = buttonWindow.screen ?? NSScreen.main
            let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

            var originX = buttonScreenRect.midX - (panelWidth / 2.0)
            originX = min(originX, visible.maxX - panelWidth - screenMargin)
            originX = max(originX, visible.minX + screenMargin)

            var originY = buttonScreenRect.minY - menuBarGap - panelHeight
            originY = max(originY, visible.minY + screenMargin)

            panel.setFrame(
                NSRect(x: originX.rounded(), y: originY.rounded(), width: panelWidth, height: panelHeight),
                display: true
            )
        } else if let visible = NSScreen.main?.visibleFrame {
            let originX = visible.midX - (panelWidth / 2.0)
            let originY = visible.maxY - panelHeight - 40
            panel.setFrame(
                NSRect(x: originX.rounded(), y: originY.rounded(), width: panelWidth, height: panelHeight),
                display: true
            )
        }
    }

    private func installClickOutsideMonitor() {
        removeClickOutsideMonitor()
        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.closePanel()
            }
        }
    }

    private func removeClickOutsideMonitor() {
        if let clickOutsideMonitor {
            NSEvent.removeMonitor(clickOutsideMonitor)
            self.clickOutsideMonitor = nil
        }
    }

    private func loadMenuBarIcon(attention: Bool) -> NSImage? {
        let baseImage: NSImage? = {
            let candidateBundles: [Bundle] = {
                var bundles: [Bundle] = [Bundle.main]
                if let resURL = Bundle.main.resourceURL?.appendingPathComponent("VaporMac_VaporApp.bundle"),
                   let resBundle = Bundle(url: resURL)
                {
                    bundles.append(resBundle)
                }
                if let execDir = Bundle.main.executableURL?.deletingLastPathComponent(),
                   let devBundle = Bundle(url: execDir.appendingPathComponent("VaporMac_VaporApp.bundle"))
                {
                    bundles.append(devBundle)
                }
                return bundles
            }()
            for bundle in candidateBundles {
                if let url = bundle.url(forResource: "MenuBarIcon@2x", withExtension: "png")
                    ?? bundle.url(forResource: "MenuBarIcon", withExtension: "png"),
                   let img = NSImage(contentsOf: url)
                {
                    img.size = NSSize(width: 18, height: 18)
                    return img
                }
            }
            return nil
        }()

        guard let baseImage else { return nil }

        if !attention {
            baseImage.isTemplate = true
            return baseImage
        }

        let size = NSSize(width: 18, height: 18)
        let badged = NSImage(size: size, flipped: false) { rect in
            baseImage.draw(in: rect)
            let dotRect = NSRect(x: rect.width - 5.2, y: rect.height - 5.2, width: 4.4, height: 4.4)
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        badged.isTemplate = true
        return badged
    }

    private func updateStatusIcon(for badge: PoolBadgeState) {
        guard let button = statusItem?.button else { return }
        let description: String
        let fallbackSymbol: String
        switch badge {
        case .offline:
            description = "Vapor (Offline)"
            fallbackSymbol = "cloud.slash"
        case .healthy:
            description = "Vapor (Connected)"
            fallbackSymbol = "cloud.fill"
        case .attention:
            description = "Vapor (Needs Attention)"
            fallbackSymbol = "exclamationmark.icloud.fill"
        }

        if let custom = loadMenuBarIcon(attention: badge == .attention) {
            button.image = custom
        } else {
            let fallback = NSImage(systemSymbolName: fallbackSymbol, accessibilityDescription: description)
            fallback?.isTemplate = true
            button.image = fallback
        }
        button.image?.accessibilityDescription = description
        button.appearsDisabled = (badge == .offline)
        button.toolTip = description
    }
}

struct RootPopoverView: View {
    let store: PoolStore
    let overlayCoordinator: VaporOverlayCoordinator
    let canCheckForUpdates: Bool
    var addAccountInitialLabel: String = ""
    let onCheckForUpdates: () -> Void
    let onQuit: () -> Void

    init(
        store: PoolStore,
        overlayCoordinator: VaporOverlayCoordinator = VaporOverlayCoordinator(),
        canCheckForUpdates: Bool,
        addAccountInitialLabel: String = "",
        onCheckForUpdates: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.store = store
        self.overlayCoordinator = overlayCoordinator
        self.canCheckForUpdates = canCheckForUpdates
        self.addAccountInitialLabel = addAccountInitialLabel
        self.onCheckForUpdates = onCheckForUpdates
        self.onQuit = onQuit
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: VaporTheme.panelCornerRadius, style: .continuous)

        ZStack(alignment: .topLeading) {
            Group {
                switch store.page {
                case .pool:
                    PoolView(store: store, overlayCoordinator: overlayCoordinator)
                case .addAccount:
                    AddAccountView(store: store, initialLabel: addAccountInitialLabel)
                case .settings:
                    SettingsView(
                        store: store,
                        canCheckForUpdates: canCheckForUpdates,
                        onCheckForUpdates: onCheckForUpdates,
                        onQuit: onQuit
                    )
                }
            }
            .frame(width: VaporTheme.panelWidth, height: VaporTheme.panelHeight, alignment: .top)

            VaporMenuOverlayHost(coordinator: overlayCoordinator)
                .frame(width: VaporTheme.panelWidth, height: VaporTheme.panelHeight, alignment: .topLeading)
        }
        .coordinateSpace(name: "vaporPanel")
        .frame(width: VaporTheme.panelWidth, height: VaporTheme.panelHeight, alignment: .top)
        .clipped()
        .background(VaporTheme.panelBg)
        .clipShape(shape)
        .overlay(
            shape
                .strokeBorder(VaporTheme.panelRim, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .onChange(of: store.page) { _, _ in
            overlayCoordinator.dismiss()
        }
        .onChange(of: store.selectedTab) { _, _ in
            overlayCoordinator.dismiss()
        }
        .preferredColorScheme(.dark)
    }
}
