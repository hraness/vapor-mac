import SwiftUI
import UIKit
import VaporMacCore
import VaporUI

@main
struct VaporIOSApp: App {
    @UIApplicationDelegateAdaptor(PushNotificationDelegate.self) private var pushDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = IOSPoolStore()

    init() {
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
            .onAppear {
                pushDelegate.store = store
                store.handleSceneBecameActive()
                if store.isSignedIn { pushDelegate.requestAuthorizationAndRegister() }
            }
            .onChange(of: store.isSignedIn) { _, signedIn in
                if signedIn { pushDelegate.requestAuthorizationAndRegister() }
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
                    Label("Tasks", systemImage: "terminal")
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
