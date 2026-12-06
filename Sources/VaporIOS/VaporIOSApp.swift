import SwiftUI
import UIKit
import VaporMacCore
import VaporUI

@main
struct VaporIOSApp: App {
    @UIApplicationDelegateAdaptor(PushNotificationDelegate.self) private var pushDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var store: IOSPoolStore

    init() {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["VAPOR_IOS_PREVIEW_SCENARIO"] {
            guard let scenario = IOSPreviewScenario(rawValue: raw) else {
                preconditionFailure("Unknown iOS preview scenario")
            }
            _store = State(initialValue: IOSPoolStore(preview: scenario))
        } else {
            _store = State(initialValue: IOSPoolStore())
        }
        #else
        _store = State(initialValue: IOSPoolStore())
        #endif
        VaporFontRegistry.setAvailable(
            regular: UIFont(name: VaporFontRegistry.regularPostScriptName, size: 12) != nil,
            bold: UIFont(name: VaporFontRegistry.boldPostScriptName, size: 12) != nil
        )
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if !store.isSignedIn {
                    OnboardingSignInView(store: store)
                } else {
                    mainTabView
                }
            }
            .preferredColorScheme(.dark)
            .tint(VaporTheme.accent)
            .allowsHitTesting(!store.isPreview)
            .onAppear {
                pushDelegate.store = store
                store.handleSceneBecameActive()
                if store.isSignedIn && !store.isPreview { pushDelegate.requestAuthorizationAndRegister() }
            }
            .onChange(of: store.isSignedIn) { _, signedIn in
                if signedIn && !store.isPreview { pushDelegate.requestAuthorizationAndRegister() }
            }
            .task {
                #if DEBUG
                if store.isPreview {
                    try? await Task.sleep(for: .milliseconds(400))
                    IOSPreview.writeCheckpoint(store)
                }
                #endif
            }
            .onChange(of: scenePhase) { _, newPhase in
                switch newPhase {
                case .active:
                    store.handleSceneBecameActive()
                case .background:
                    store.handleSceneDidEnterBackground()
                default:
                    break
                }
            }
        }
    }

    private var mainTabView: some View {
        let activeCount = store.state.tasks.filter { $0.state.isActive }.count
        return TabView(selection: $store.selectedTab) {
            IOSTasksView(store: store)
                .tabItem {
                    Label("Sessions", systemImage: "terminal")
                }
                .badge(activeCount)
                .tag(IOSTab.tasks)

            IOSPoolView(store: store)
                .tabItem {
                    Label("Pool", systemImage: "gauge.with.dots.needle.67percent")
                }
                .tag(IOSTab.pool)

            IOSHostsView(store: store)
                .tabItem {
                    Label("Hosts", systemImage: "desktopcomputer")
                }
                .tag(IOSTab.hosts)

            IOSForumPage(store: store)
                .id(store.state.selectedHostId)
                .tabItem { Label("Forum", systemImage: "text.bubble") }
                .tag(IOSTab.forum)

            IOSSettingsView(store: store, onRequestPushRegister: {
                pushDelegate.requestAuthorizationAndRegister()
            })
            .tabItem {
                Label("Settings", systemImage: "gearshape")
            }
            .tag(IOSTab.settings)
        }
        .background(VaporTheme.panelBg)
    }
}
