import Foundation

/// Build-time settings from the xcconfig files (via Info.plist).
enum AppConfig {
  static let clerkPublishableKey: String = string("ClerkPublishableKey")
  static let apiURL: URL = URL(string: string("KinomyAPIURL")) ?? URL(string: "http://localhost:8787")!

  static var realtimeURL: URL {
    var c = URLComponents(url: apiURL, resolvingAgainstBaseURL: false)!
    c.scheme = c.scheme == "https" ? "wss" : "ws"
    c.path = "/realtime"
    return c.url!
  }

  private static func string(_ key: String) -> String {
    (Bundle.main.object(forInfoDictionaryKey: key) as? String) ?? ""
  }
}
