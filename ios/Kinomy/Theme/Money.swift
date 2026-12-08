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

  /// Max allowed cents for cents-shifting money entry ($9,999,999.99).
  static let maxCents = 999_999_999

  /// Card-terminal / Cash App cents shifting: 0 -> 5 -> 52 -> 525 ($0.00 -> $0.05 -> $0.52 -> $5.25).
  /// Returns nil when appending would exceed `max`.
  static func appendDigit(_ cents: Int, _ digit: Int, max: Int = maxCents) -> Int? {
    guard digit >= 0, digit <= 9 else { return cents }
    let next = cents * 10 + digit
    return next <= max ? next : nil
  }

  /// Shifts two decimal places left (tapping "00"). Returns nil if capped.
  static func appendDoubleZero(_ cents: Int, max: Int = maxCents) -> Int? {
    guard cents > 0 else { return 0 }
    let next = cents * 100
    return next <= max ? next : nil
  }

  /// Shifts one place right on backspace.
  static func dropDigit(_ cents: Int) -> Int {
    cents / 10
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

/// A number whose digits roll the way it moved, like Coinbase: up when it
/// rises, down when it falls. With pulse, it flashes green or red for a moment.
struct RollingText: View {
  let text: String
  let value: Double
  var font: Font
  var color: Color = Theme.text
  var tracking: CGFloat = 0
  var pulse = false
  @State private var flash: Color?
  @State private var fade: Task<Void, Never>?

  var body: some View {
    Text(text)
      .font(font)
      .tracking(tracking)
      .monospacedDigit()
      .foregroundStyle(flash ?? color)
      .contentTransition(.numericText(value: value))
      .animation(.spring(response: 0.5, dampingFraction: 0.85), value: value)
      .onChange(of: value) { old, new in
        guard pulse, old != new, old.isFinite, new.isFinite else { return }
        flash = new > old ? Theme.gain : Theme.loss
        fade?.cancel()
        fade = Task { @MainActor in
          try? await Task.sleep(for: .milliseconds(700))
          guard !Task.isCancelled else { return }
          withAnimation(.easeOut(duration: 0.6)) { flash = nil }
        }
      }
      .onDisappear { fade?.cancel() }
  }
}

extension Decimal {
  /// For animating and comparing only; money math stays in Decimal or cents.
  var double: Double { NSDecimalNumber(decimal: self).doubleValue }
}

@MainActor
enum Haptics {
  private static let notification = UINotificationFeedbackGenerator()
  private static let light = UIImpactFeedbackGenerator(style: .light)
  private static let medium = UIImpactFeedbackGenerator(style: .medium)
  private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
  private static let selection = UISelectionFeedbackGenerator()

  static func success() { notification.notificationOccurred(.success) }
  static func error() { notification.notificationOccurred(.error) }
  static func tap() { light.impactOccurred() }
  static func tick() { selection.selectionChanged() }
  static func confirm() { heavy.impactOccurred() }
  static func received() { medium.impactOccurred() }
}
