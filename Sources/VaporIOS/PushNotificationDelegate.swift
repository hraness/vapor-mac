import Foundation
import UIKit
import UserNotifications

/// Handles APNs device token registration and push notification deep-links on iOS.
@MainActor
final class PushNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    weak var store: IOSPoolStore?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        requestAuthorizationAndRegister()
        return true
    }

    func requestAuthorizationAndRegister() {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .badge, .sound]) { [weak self] granted, error in
            Task { @MainActor [weak self] in
                if let error {
                    self?.store?.handlePushRegistrationError(error.localizedDescription)
                    return
                }
                if granted {
                    UIApplication.shared.registerForRemoteNotifications()
                } else {
                    self?.store?.handlePushRegistrationError("Push notifications are disabled in iOS Settings.")
                }
            }
        }
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let hexToken = deviceToken.map { String(format: "%02x", $0) }.joined()
        store?.handleAPNsDeviceToken(hexToken)
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        store?.handlePushRegistrationError(error.localizedDescription)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .badge]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        let category = response.notification.request.content.categoryIdentifier
        let targetTab: IOSTab
        if let route = userInfo["tab"] as? String, route.lowercased() == "pool" {
            targetTab = .pool
        } else if category == "limit_hit" || category == "reset_eligible" || category == "handoff_committed" {
            targetTab = .pool
        } else {
            targetTab = .tasks
        }
        await MainActor.run { [weak self] in
            self?.store?.selectedTab = targetTab
        }
    }
}
