import AppKit
import Darwin
import Sparkle
import SwiftUI
import VaporMacCore
import VaporML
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
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let store = PoolStore()
    private let overlayCoordinator = VaporOverlayCoordinator()
    private var statusItem: NSStatusItem?
    private var panel: FloatingPanel?
    private var previousFrontmostApp: NSRunningApplication?
    /// The last other app that was in front, so closing the main window can hand the
    /// screen back to it instead of leaving this app in front with nothing to show.
    private var lastOtherFrontmostApp: NSRunningApplication?
    private var appActivationObserver: NSObjectProtocol?
    private var inAppClickMonitor: Any?
    private var lastNotificationClick = Date.distantPast
    private var pendingReopen: DispatchWorkItem?
    /// Read from the bundle once; the badge changes far more often than the icon.
    private lazy var menuBarIcon: NSImage? = loadMenuBarIcon()
    private var shownBadge: PoolBadgeState?
    private var dogfoodWindow: NSWindow?
    private var sigusr1Source: DispatchSourceSignal?
    private var updaterController: SPUStandardUpdaterController?
    private var globalHotkey: GlobalHotkey?
    private var escapeKeyMonitor: Any?
    private var clickOutsideMonitor: Any?
    /// Decides which clicks outside the panel close it (see `OutsidePressTracker`).
    private var outsidePress = OutsidePressTracker()
    /// One physical click on the menu bar icon toggles the panel once.
    private var toggleGate = PanelToggleGate()
    private var isClosingPanel = false
    private var mainWindowController: MainWindowController?
    private var mainWindowDriver: MainWindowDriver?
    private var readyForPageLinks = false
    private var pendingPageLink: WorkspacePageLink?
    private var openPageTask: Task<Void, Never>?

    private static var isWindowMode: Bool {
        ProcessInfo.processInfo.environment["VAPOR_MAC_WINDOW_MODE"] == "1"
    }

    /// Opens the main window at launch, for the UI harness.
    private static var opensMainWindowAtLaunch: Bool {
        ProcessInfo.processInfo.environment["VAPOR_MAC_MAIN_WINDOW"] == "1"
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
        if CommandLine.arguments.dropFirst().elementsEqual(["--dictate-prompt"]) {
            Task { @MainActor in Foundation.exit(await TerminalDictation.run()) }
            dispatchMain()
        }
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

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let link = urls.last.flatMap(WorkspacePageLink.init) else { return }
        if readyForPageLinks { openPage(link) } else { pendingPageLink = link }
    }

    private func openPage(_ link: WorkspacePageLink) {
        openPageTask?.cancel()
        let client = store.client
        openPageTask = Task { @MainActor [weak self] in
            guard let self, self.store.allowConnections, !self.store.state.subscriptionRequired,
                  await client.canOpenWorkspaceLink(link, knownHosts: self.store.state.hosts),
                  !Task.isCancelled, client.mode == self.store.client.mode, !self.store.state.subscriptionRequired else { return }
            if let host = link.hostID { self.store.selectHost(host) }
            self.store.workspacePageHandoff = WorkspacePageHandoff(link: link, mode: client.mode)
            self.showMainWindow(pane: .forum)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defer {
            readyForPageLinks = true
            if let link = pendingPageLink { pendingPageLink = nil; openPage(link) }
        }
        if NotificationManager.isBundledApp {
            updaterController = SPUStandardUpdaterController(
                startingUpdater: true,
                updaterDelegate: nil,
                userDriverDelegate: nil
            )
            NotificationManager.shared.registerDelegateIfBundled()
        }

        // Pasted images and long pasted text are kept as files so agents can read them;
        // week-old ones are no longer needed.
        Task.detached(priority: .utility) {
            ComposerAttachmentStore.pruneOldFiles()
        }

        NotificationManager.shared.onNotificationClick = { [weak self] in
            guard let self else { return }
            // The click also reaches the app as a "reopen"; the panel is the answer to
            // a notification, not the main window as well.
            self.lastNotificationClick = Date()
            self.pendingReopen?.cancel()
            self.pendingReopen = nil
            self.showPanel(focusPrompt: false)
        }

        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier
        {
            lastOtherFrontmostApp = front
        }

        appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app,
                      app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                self.lastOtherFrontmostApp = app
            }
        }

        // The panel closes on a click anywhere else. Clicks in other apps come through
        // the global monitor; a click in this app's own main window never does.
        inAppClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            if let self, let panel = self.panel, panel.isVisible,
               let window = event.window, window === self.mainWindowController?.window {
                self.closePanel(reason: "click_main_window", restoreFocus: false)
            }
            return event
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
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
        store.onOpenMainWindow = { [weak self] pane, taskId in
            self?.showMainWindow(pane: pane, selecting: taskId)
        }
        store.start()

        installDiagnosticsSignalHandler()

        if Self.isWindowMode {
            openDogfoodWindow()
        }
        if Self.opensMainWindowAtLaunch {
            showMainWindow()
            let environment = ProcessInfo.processInfo.environment
            if let shot = environment["VAPOR_MAC_MAIN_WINDOW_SHOT"], !shot.isEmpty {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(2.5))
                    self?.mainWindowController?.writeEvidence(to: shot)
                    // An unattended run may also drive the window with its own events.
                    if let script = MainWindowDriver.scriptPath(in: environment),
                       let self, let controller = self.mainWindowController {
                        let driver = MainWindowDriver(
                            controller: controller,
                            store: self.store,
                            outputDirectory: URL(fileURLWithPath: shot).deletingLastPathComponent()
                        )
                        self.mainWindowDriver = driver
                        await driver.run(scriptAt: script)
                    }
                }
            }
        }

        globalHotkey = GlobalHotkey { [weak self] in
            self?.handleGlobalHotkey()
        }

        // A menu's search field takes the keyboard; when the menu closes, the prompt gets
        // it back, so typing and Command-Return keep working.
        overlayCoordinator.onSearchMenuDismiss = { [weak self] in
            guard let self, !self.isClosingPanel, self.store.page == .pool else { return }
            self.store.promptFocusRequest &+= 1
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
            // While an input method is composing, Return, Escape and the arrows belong to
            // it: they confirm, cancel or move through its candidates.
            if (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true {
                return event
            }
            if self.overlayCoordinator.handleKeyDown(event) {
                return nil
            }
            // Command-Return dispatches from anywhere in the panel. With the keyboard in
            // the prompt the prompt handles it itself; this covers focus being elsewhere
            // (after Tab, after a menu) so the footer's "Dispatch ⌘↩" is always true.
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if modifiers == [.command], event.charactersIgnoringModifiers?.lowercased() == "o" {
                self.showMainWindow()
                return nil
            }
            if (event.keyCode == 36 || event.keyCode == 76), modifiers == [.command],
               self.store.page == .pool,
               !(event.window?.firstResponder is VaporComposerTextView)
            {
                if case .connected = self.store.state.connection {
                    Task { await self.store.dispatchTask() }
                }
                return nil
            }
            guard event.keyCode == 53 else {
                return event
            }
            if self.store.page != .pool {
                self.store.page = .pool
            } else if isPanelEvent {
                self.closePanel(reason: "escape")
            }
            return nil
        }
    }

    /// Opening the app again while it runs (Finder, Spotlight, the Dock) shows the main
    /// window: the menu bar icon is already there for the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // A click on one of this app's notifications is delivered as a reopen too, before
        // or after the click itself. Wait a moment so the two can be told apart.
        guard Date().timeIntervalSince(lastNotificationClick) > 1 else { return false }
        pendingReopen?.cancel()
        let reopen = DispatchWorkItem { [weak self] in
            self?.pendingReopen = nil
            self?.showMainWindow()
        }
        pendingReopen = reopen
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: reopen)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Main window

    private func showMainWindow(pane: MainPane? = nil, selecting taskId: String? = nil) {
        if !NSApp.isActive,
           let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier
        {
            lastOtherFrontmostApp = front
        }
        // The panel gives way without handing focus back to the app behind it.
        if panel?.isVisible == true {
            closePanel(reason: "open_app", restoreFocus: false)
        }
        let controller = mainWindowController ?? MainWindowController(
            store: store,
            managesActivationPolicy: !Self.isWindowMode,
            canCheckForUpdates: { [weak self] in self?.updaterController != nil },
            onCheckForUpdates: { [weak self] in
                NSApplication.shared.activate(ignoringOtherApps: true)
                self?.updaterController?.checkForUpdates(nil)
            },
            onQuit: { NSApplication.shared.terminate(nil) }
        )
        controller.onClosed = { [weak self] in
            self?.mainWindowDidClose()
        }
        mainWindowController = controller
        controller.show(pane: pane, selecting: taskId)
    }

    /// With its window closed the app is a menu bar app again and has nothing in front.
    /// Hand the screen back to the app the person was last in, as closing the panel does.
    private func mainWindowDidClose() {
        let statusWindow = statusItem?.button?.window
        let otherWindowVisible = NSApp.windows.contains { win in
            win.isVisible
                && win !== panel
                && win !== mainWindowController?.window
                && win !== statusWindow
                && (win.canBecomeKey || win.canBecomeMain)
        }
        guard NSApp.isActive, panel?.isVisible != true, !otherWindowVisible,
              let app = lastOtherFrontmostApp, !app.isTerminated, !app.isHidden else { return }
        NSApp.yieldActivation(to: app)
        app.activate()
    }

    @objc func menuShowSettings(_ sender: Any?) { showMainWindow(pane: .settings) }
    @objc func menuNewSession(_ sender: Any?) { showMainWindow(pane: .newSession) }
    @objc func menuShowSessions(_ sender: Any?) { showMainWindow(pane: .sessions) }

    @objc func menuFocusFilter(_ sender: Any?) {
        showMainWindow()
        mainWindowController?.model.focusFilter()
    }

    @objc func menuOpenBrowser(_ sender: Any?) {
        Task { await store.openVaporBrowser() }
    }

    @objc func menuCheckForUpdates(_ sender: Any?) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        updaterController?.checkForUpdates(nil)
    }

    /// Command-W closes whichever of the app's windows has the keyboard; the panel has no
    /// close button of its own for the system to press.
    @objc func menuCloseWindow(_ sender: Any?) {
        if let panel, panel.isVisible, panel.isKeyWindow {
            closePanel(reason: "close_key")
        } else {
            NSApp.keyWindow?.performClose(sender)
        }
    }

    /// Menu items are asked before their key equivalents fire, so this is also what
    /// keeps Command-Delete and Command-R for a text field that is being typed in.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(menuOpenSelected(_:)):
            return mainWindowController?.canPerform(.open) == true
        case #selector(menuRenameSelected(_:)):
            return mainWindowController?.canPerform(.rename) == true
        case #selector(menuDismissSelected(_:)):
            return mainWindowController?.canPerform(.dismiss) == true
        case #selector(menuFocusFilter(_:)):
            // From the panel this would close it and raise the window behind it.
            return mainWindowController?.isKey == true
        case #selector(menuCheckForUpdates(_:)):
            return updaterController != nil
        default:
            return true
        }
    }

    private var selectedSessionInMainWindow: TaskRecord? {
        guard let controller = mainWindowController, controller.isKey, controller.model.pane == .sessions else {
            return nil
        }
        return controller.model.selectedTask(store)
    }

    @objc func menuOpenSelected(_ sender: Any?) {
        guard let task = selectedSessionInMainWindow, SessionActions.canOpenInRex(task) else { return }
        Task { await store.focusTask(task) }
    }

    @objc func menuRenameSelected(_ sender: Any?) {
        guard let task = selectedSessionInMainWindow else { return }
        mainWindowController?.model.beginRename(task)
    }

    @objc func menuDismissSelected(_ sender: Any?) {
        guard let task = selectedSessionInMainWindow else { return }
        Task { await store.dismissTask(task) }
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
        // The file chooser belongs to the open panel; closing the panel under it would
        // strand it.
        guard let panel, !store.isChoosingFiles else { return }
        if panel.isVisible && (panel.isKeyWindow || NSApplication.shared.isActive) {
            closePanel(reason: "hotkey")
            return
        }
        store.page = .pool
        showPanel(focusPrompt: true)
    }

    @objc private func togglePanel(_ sender: AnyObject?) {
        guard let panel, !store.isChoosingFiles else { return }
        guard toggleGate.allow(at: ProcessInfo.processInfo.systemUptime) else { return }
        // Option-click goes straight to the main window.
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            showMainWindow()
            return
        }
        if panel.isVisible {
            closePanel(reason: "icon")
        } else {
            showPanel(focusPrompt: false)
        }
    }

    /// The menu bar icon's frame on screen, a little generous, so a click that lands on its
    /// edge still counts as a click on the icon.
    private var statusItemScreenFrame: CGRect? {
        guard let button = statusItem?.button, let window = button.window else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard frame.width > 0, frame.height > 0 else { return nil }
        return frame.insetBy(dx: -4, dy: -6)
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
        store.recordPanelEvent("panel_opened", detail: focusPrompt ? "hotkey" : "icon")
        store.setPopoverOpen(true)
        installClickOutsideMonitor()
        if focusPrompt {
            store.shouldFocusPrompt = true
        }
    }

    private func closePanel(reason: String = "request", restoreFocus: Bool = true) {
        if panel?.isVisible == true {
            store.recordPanelEvent("panel_closed", detail: reason)
        }
        isClosingPanel = true
        overlayCoordinator.dismiss()
        isClosingPanel = false
        panel?.orderOut(nil)
        removeClickOutsideMonitor()
        store.setPopoverOpen(false)
        // The panel never activates Vapor, so the app the person was using is still
        // active, or they just clicked into another one. Hand focus back only if Vapor
        // took it (a file chooser, an alert) and the main window is not up in front.
        let mainWindowIsUp = mainWindowController?.isVisible == true && NSApp.isActive
        if restoreFocus, NSApp.isActive, !mainWindowIsUp,
           let prev = previousFrontmostApp, !prev.isTerminated
        {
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
        outsidePress = OutsidePressTracker()
        // A click in another app closes the panel when the button comes up, so a file can
        // be dragged in. The release of the click that opened the panel, and any click on
        // the menu bar icon, are not ours: on current macOS the icon lives in a system
        // process, so those clicks are reported here as clicks in another app.
        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown]
        ) { [weak self] event in
            let type = event.type
            let location = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, panel.isVisible else { return }
                let pressEvent: OutsidePressTracker.Event
                switch type {
                case .leftMouseDown: pressEvent = .leftDown(location)
                case .leftMouseDragged: pressEvent = .leftDragged
                case .leftMouseUp: pressEvent = .leftUp(location)
                default: pressEvent = .rightDown(location)
                }
                let decision = self.outsidePress.handle(
                    pressEvent,
                    panel: panel.frame,
                    anchor: self.statusItemScreenFrame
                )
                // A file chooser opened from the panel is this app's own window in
                // another process; a click in it is not a click away from the panel.
                guard decision == .close, !self.store.isChoosingFiles else { return }
                self.closePanel(reason: "click_outside")
            }
        }
    }

    private func removeClickOutsideMonitor() {
        if let clickOutsideMonitor {
            NSEvent.removeMonitor(clickOutsideMonitor)
            self.clickOutsideMonitor = nil
        }
    }

    private func loadMenuBarIcon() -> NSImage? {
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
                img.isTemplate = true
                return img
            }
        }
        return nil
    }

    /// The menu bar item shows the plain icon, dimmed when the daemon is unreachable, and a
    /// count badge only while sessions are waiting on the person.
    private func updateStatusIcon(for badge: PoolBadgeState) {
        guard let button = statusItem?.button, badge != shownBadge else { return }
        shownBadge = badge
        let description = TaskPresentation.badgeDescription(badge)

        if let custom = menuBarIcon {
            button.image = custom
        } else {
            let fallback = NSImage(
                systemSymbolName: badge == .offline ? "cloud.slash" : "cloud.fill",
                accessibilityDescription: description
            )
            fallback?.isTemplate = true
            button.image = fallback
        }
        button.image?.accessibilityDescription = description
        button.appearsDisabled = (badge == .offline)
        button.toolTip = description
        button.setAccessibilityLabel(description)

        // The Dock icon, shown while the main window is open, carries the same count.
        if case .needsYou(let count) = badge, count > 0 {
            NSApp.dockTile.badgeLabel = TaskPresentation.badgeText(count: count)
        } else {
            NSApp.dockTile.badgeLabel = nil
        }

        if case .needsYou(let count) = badge {
            button.imagePosition = .imageLeading
            button.attributedTitle = StatusItemBadge.title(count: count)
        } else {
            button.imagePosition = .imageOnly
            button.attributedTitle = NSAttributedString(string: "")
        }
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
        .vaporSessionSlots(tasks: store.state.filteredTasks, client: store.allowConnections ? store.client : nil, hostId: store.state.selectedHostId)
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
