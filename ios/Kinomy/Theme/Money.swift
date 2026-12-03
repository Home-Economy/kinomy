import SwiftUI
import UIKit

/// Money is integer cents everywhere. This only formats it.
enum Money {
  private static let formatter: NumberFormatter = {
    let f = NumberFormatter()
    f.numberStyle = .currency
    f.currencyCode = "USD"
    f.locale = Locale(identifier: "en_US")
    return f
  }()

  static func format(_ cents: Int) -> String {
    formatter.string(from: NSNumber(value: Double(cents) / 100)) ?? "$0.00"
  }

  /// "+$18.00" / "-$2.00"
  static func signed(_ cents: Int) -> String {
    (cents > 0 ? "+" : cents < 0 ? "-" : "") + format(abs(cents))
  }

  /// "5.00%" from basis points.
  static func rate(_ bps: Int) -> String {
    String(format: "%.2f%%", Double(bps) / 100)
  }

  /// Parses keypad input ("12.5") into cents without floating point.
  static func cents(fromKeypad text: String) -> Int {
    let parts = text.split(separator: ".", omittingEmptySubsequences: false)
    let dollars = Int(parts.first ?? "0") ?? 0
    var fraction = parts.count > 1 ? String(parts[1].prefix(2)) : ""
    while fraction.count < 2 { fraction += "0" }
    return dollars * 100 + (Int(fraction) ?? 0)
  }
}

/// A big balance that rolls digits smoothly when it changes.
struct BalanceText: View {
  let cents: Int
  var size: CGFloat = 50

  var body: some View {
    Text(Money.format(cents))
      .font(Theme.display(size))
      .tracking(Theme.displayTracking(size))
      .foregroundStyle(Theme.text)
      .monospacedDigit()
      .contentTransition(.numericText(value: Double(cents)))
      .animation(.spring(response: 0.5, dampingFraction: 0.85), value: cents)
      .lineLimit(1)
      .minimumScaleFactor(0.5)
  }
}

enum Haptics {
  static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
  static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
  static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
  static func received() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
}
