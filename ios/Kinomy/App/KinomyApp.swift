import ClerkKit
import SwiftUI

@main
struct KinomyApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @State private var model = AppModel()
  @State private var pins = PinCoordinator()

  init() {
    Clerk.configure(publishableKey: AppConfig.clerkPublishableKey)
    Appearance.apply()
  }

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(Clerk.shared)
        .environment(model)
        .environment(pins)
        .preferredColorScheme(.dark)
        .onOpenURL { url in
          // kinomy://join?token=...
          if let token = InviteLink.token(from: url) { model.pendingInviteToken = token }
        }
    }
  }
}

/// UIKit appearance for bars that SwiftUI styles only partly.
enum Appearance {
  static func apply() {
    let nav = UINavigationBarAppearance()
    nav.configureWithOpaqueBackground()
    nav.backgroundColor = UIColor(Theme.background)
    nav.shadowColor = .clear
    nav.titleTextAttributes = [.foregroundColor: UIColor(Theme.text), .font: UIFont(name: "Inter-SemiBold", size: 17) ?? .systemFont(ofSize: 17, weight: .semibold)]
    nav.largeTitleTextAttributes = [.foregroundColor: UIColor(Theme.text), .font: UIFont(name: "BricolageGrotesque-ExtraBold", size: 32) ?? .systemFont(ofSize: 32, weight: .heavy)]
    UINavigationBar.appearance().standardAppearance = nav
    UINavigationBar.appearance().scrollEdgeAppearance = nav

    let tab = UITabBarAppearance()
    tab.configureWithOpaqueBackground()
    tab.backgroundColor = UIColor(Theme.background)
    tab.shadowColor = UIColor(Theme.divider)
    UITabBar.appearance().standardAppearance = tab
    UITabBar.appearance().scrollEdgeAppearance = tab
  }
}

enum InviteLink {
  static func url(token: String) -> String { "kinomy://join?token=\(token)" }

  /// Accepts the full link or a bare token typed by hand.
  static func token(from url: URL) -> String? {
    guard url.scheme == "kinomy", url.host == "join" else { return nil }
    return URLComponents(url: url, resolvingAgainstBaseURL: false)?
      .queryItems?.first { $0.name == "token" }?.value
  }

  static func token(from text: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if let url = URL(string: trimmed), let token = token(from: url) { return token }
    return trimmed.range(of: "^[A-Za-z0-9_-]{16,64}$", options: .regularExpression) != nil ? trimmed : nil
  }
}
