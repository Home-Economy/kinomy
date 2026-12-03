import UIKit
import UserNotifications

/// Asks for notification permission and sends the APNs token to the API.
@MainActor
final class PushRegistration: NSObject {
  static let shared = PushRegistration()
  private var token: String?

  func requestAuthorization() {
    Task {
      let granted = (try? await UNUserNotificationCenter.current()
        .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
      if granted { UIApplication.shared.registerForRemoteNotifications() }
    }
  }

  func didRegister(deviceToken: Data) {
    let token = deviceToken.map { String(format: "%02x", $0) }.joined()
    self.token = token
    Task { try? await APIClient.shared.run("register_device", ["platform": "ios", "push_token": token]) }
  }

  func unregister() async {
    guard let token else { return }
    try? await APIClient.shared.run("unregister_device", ["push_token": token])
    self.token = nil
  }
}

/// UIKit hooks SwiftUI doesn't expose (APNs token, foreground banners).
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    return true
  }

  func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    Task { @MainActor in PushRegistration.shared.didRegister(deviceToken: deviceToken) }
  }

  func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {}

  // Show banners while the app is open; the realtime socket refreshes the UI.
  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
    -> UNNotificationPresentationOptions {
    [.banner, .sound]
  }
}
