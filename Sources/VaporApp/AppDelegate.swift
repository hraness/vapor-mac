import AppKit
import Darwin
import Sparkle
import SwiftUI
import VaporMacCore

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store = PoolStore()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var dogfoodWindow: NSWindow?
    private var sigusr1Source: DispatchSourceSignal?
    private var updaterController: SPUStandardUpdaterController?
    private var globalHotkey: GlobalHotkey?
    private var escapeKeyMonitor: Any?

    private static var isWindowMode: Bool {
        ProcessInfo.processInfo.environment["VAPOR_MAC_WINDOW_MODE"] == "1"
    }

    static func main() {
        let app = NSApplication.shared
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
            self?.showPopover()
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        statusItem = item
        updateStatusIcon(for: store.state.statusBadge)

        let pop = NSPopover()
        pop.contentSize = NSSize(width: 370, height: 480)
        pop.behavior = .transient
        pop.delegate = self
        pop.contentViewController = NSHostingController(
            rootView: PopoverRootView(
                store: store,
                canCheckForUpdates: updaterController != nil,
                onCheckForUpdates: { [weak self] in
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    self?.updaterController?.checkForUpdates(nil)
                },
                onQuit: {
                    NSApplication.shared.terminate(nil)
                }
            )
        )
        popover = pop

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
            guard let self,
                  event.keyCode == 53,
                  let popover = self.popover,
                  popover.isShown,
                  let popoverWindow = popover.contentViewController?.view.window,
                  event.window === popoverWindow else {
                return event
            }
            if (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true {
                return event
            }
            if self.store.page != .pool {
                self.store.page = .pool
            } else {
                popover.performClose(nil)
            }
            return nil
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        sigusr1Source?.cancel()
        sigusr1Source = nil
        globalHotkey?.unregister()
        globalHotkey = nil
        if let escapeKeyMonitor {
            NSEvent.removeMonitor(escapeKeyMonitor)
            self.escapeKeyMonitor = nil
        }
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
        let rootView = PopoverRootView(
            store: store,
            canCheckForUpdates: updaterController != nil,
            onCheckForUpdates: { [weak self] in
                NSApplication.shared.activate(ignoringOtherApps: true)
                self?.updaterController?.checkForUpdates(nil)
            },
            onQuit: {
                NSApplication.shared.terminate(nil)
            }
        )
        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 370, height: 520),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Vapor Dogfood"
        window.contentViewController = hostingController
        window.setContentSize(NSSize(width: 370, height: 520))
        window.center()
        window.makeKeyAndOrderFront(nil)
        dogfoodWindow = window
        store.setPopoverOpen(true)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func handleGlobalHotkey() {
        guard let popover else { return }
        if popover.isShown && NSApplication.shared.isActive {
            popover.performClose(nil)
            return
        }
        store.page = .pool
        showPopover(focusPrompt: true)
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let popover else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover(focusPrompt: false)
        }
    }

    private func showPopover(focusPrompt: Bool = false) {
        guard let popover, let button = statusItem?.button else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        if !popover.isShown {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
        if focusPrompt {
            store.shouldFocusPrompt = true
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

    func popoverWillShow(_ notification: Notification) {
        store.isPopoverOpen = true
    }

    func popoverDidClose(_ notification: Notification) {
        store.isPopoverOpen = false
    }
}

private struct PopoverRootView: View {
    let store: PoolStore
    let canCheckForUpdates: Bool
    let onCheckForUpdates: () -> Void
    let onQuit: () -> Void

    var body: some View {
        Group {
            switch store.page {
            case .pool:
                PoolView(store: store)
            case .addAccount:
                AddAccountView(store: store)
            case .settings:
                SettingsView(
                    store: store,
                    canCheckForUpdates: canCheckForUpdates,
                    onCheckForUpdates: onCheckForUpdates,
                    onQuit: onQuit
                )
            }
        }
        .frame(width: 370)
        .frame(maxHeight: 520)
    }
}
