import SwiftUI

/// Formatting and display-only math for trading. Prices and quantities are
/// Decimal; values shown from live prices are estimates (the server's
/// numbers are the record).
enum Market {
  private static let posix = Locale(identifier: "en_US_POSIX")

  private static let usd: NumberFormatter = {
    let f = NumberFormatter()
    f.numberStyle = .currency
    f.currencyCode = "USD"
    f.locale = Locale(identifier: "en_US")
    f.minimumFractionDigits = 2
    f.maximumFractionDigits = 2
    return f
  }()

  private static let smallUsd: NumberFormatter = {
    let f = NumberFormatter()
    f.numberStyle = .currency
    f.currencyCode = "USD"
    f.locale = Locale(identifier: "en_US")
    f.usesSignificantDigits = true
    f.maximumSignificantDigits = 4
    return f
  }()

  private static let qtyFormatter: NumberFormatter = {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.locale = Locale(identifier: "en_US")
    f.maximumFractionDigits = 8
    return f
  }()

  /// "$231.40"; coins under a dollar keep 4 significant digits ("$0.05703").
  static func price(_ d: Decimal?) -> String {
    guard let d else { return "—" }
    let n = NSDecimalNumber(decimal: d)
    return (abs(d) >= 1 ? usd : smallUsd).string(from: n) ?? "—"
  }

  /// "$43.7B" for big dollar amounts.
  static func compactUsd(_ d: Decimal?) -> String {
    guard let d else { return "—" }
    let n = d.double
    let (div, suffix): (Double, String) = n >= 1e12 ? (1e12, "T") : n >= 1e9 ? (1e9, "B") : n >= 1e6 ? (1e6, "M") : n >= 1e3 ? (1e3, "K") : (1, "")
    let text = String(format: "%.2f", n / div).replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
    return "$\(text)\(suffix)"
  }

  /// "0.0216076", "4", "1,250".
  static func qty(_ d: Decimal?) -> String {
    guard let d else { return "0" }
    return qtyFormatter.string(from: NSDecimalNumber(decimal: abs(d))) ?? "0"
  }

  /// A decimal string the API accepts ("12.5"), never with grouping or exponents.
  static func apiString(_ d: Decimal) -> String {
    NSDecimalNumber(decimal: d).description(withLocale: posix)
  }

  /// Parses what the member typed ("12.50") into a Decimal, with at most `places` decimals.
  static func decimal(from text: String, places: Int = 8) -> Decimal? {
    let t = text.trimmingCharacters(in: .whitespaces)
    guard t.range(of: "^\\d{1,12}(\\.\\d{0,\(places)})?$", options: .regularExpression) != nil else { return nil }
    guard let d = Decimal(string: t, locale: posix), d > 0 else { return nil }
    return d
  }

  static func changePct(_ price: Decimal?, _ prev: Decimal?) -> Double? {
    guard let price, let prev, prev > 0 else { return nil }
    return NSDecimalNumber(decimal: (price - prev) / prev * 100).doubleValue
  }

  static func pct(_ p: Double?) -> String {
    guard let p else { return "" }
    return String(format: "%@%.2f%%", p > 0 ? "+" : "", p)
  }

  /// "+3.25%" from basis points.
  static func bps(_ bps: Int?) -> String {
    guard let bps else { return "—" }
    return String(format: "%@%.2f%%", bps > 0 ? "+" : "", Double(bps) / 100)
  }

  static func tone(_ n: Double?) -> Color {
    guard let n else { return Theme.muted }
    return n > 0 ? Theme.gain : n < 0 ? Theme.loss : Theme.muted
  }

  static func tone(_ n: Int) -> Color { tone(Double(n)) }

  /// Cents for quantity × price (rounded to the nearest cent; display only).
  static func cents(_ qty: Decimal, _ price: Decimal) -> Int {
    var v = qty * price * 100
    var out = Decimal()
    NSDecimalRound(&out, &v, 0, .plain)
    return NSDecimalNumber(decimal: out).intValue
  }

  /// A price as text for a price field: to the cent, or 6 places under $1 ("12.34", "0.057031").
  static func priceText(_ d: Decimal) -> String {
    var v = d
    var out = Decimal()
    NSDecimalRound(&out, &v, abs(d) < 1 ? 6 : 2, .plain)
    return apiString(out)
  }

  /// `d` moved by a fraction (0.1 = 10% higher), as price-field text.
  static func priceText(_ d: Decimal, movedBy fraction: Decimal) -> String {
    priceText(d * (1 + fraction))
  }

  /// A position's change today at a live price. Shares held since before today
  /// move from the previous close; shares opened today move from their fill.
  static func dayChange(_ p: Position, price px: Decimal) -> Int {
    guard let qty = p.quantity, let base = p.dayBaseQuantity, let fresh = p.dayNewQuantity, let paid = p.dayNewCents
    else { return p.dayChangeCents }
    // No previous close yet (a coin's first day) is no change, not a move from 0.
    let move = p.prevClose.map { $0 > 0 ? cents(base, px - $0) : 0 } ?? 0
    return qty > 0 ? move + cents(fresh, px) - paid : -move + paid - cents(fresh, px)
  }

  /// A position's value and gain at a live price.
  static func live(_ p: Position, price: Decimal?) -> (value: Int, gain: Int, day: Int) {
    guard let px = price ?? p.price, let qty = p.quantity else { return (p.valueCents, p.gainCents, p.dayChangeCents) }
    let day = dayChange(p, price: px)
    if qty > 0 {
      let value = cents(qty, px)
      return (value, value - p.costBasisCents, day)
    }
    let gain = p.entryValueCents - cents(abs(qty), px)
    return (max(p.marginCents + gain, 0), gain, day)
  }
}

/// Subscribes to live prices for these symbols while the view is on screen.
struct LivePrices: ViewModifier {
  @Environment(AppModel.self) private var model
  let symbols: [String]

  func body(content: Content) -> some View {
    content.task(id: symbols.sorted().joined(separator: ",")) {
      guard let familyId = model.selectedFamilyId, !symbols.isEmpty else { return }
      model.realtime.subscribe(familyId: familyId, symbols: symbols)
      // Hold the subscription until the view goes away or the list changes.
      while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
      model.realtime.unsubscribe(familyId: familyId, symbols: symbols)
    }
  }
}

extension View {
  func livePrices(_ symbols: [String]) -> some View { modifier(LivePrices(symbols: symbols)) }
}

/// A row for a symbol: name, live price and day change.
struct QuoteRowView: View {
  @Environment(AppModel.self) private var model
  let symbol: String
  let name: String
  let price: Decimal?
  let prevClose: Decimal?
  var trailingCaption: String? = nil

  var body: some View {
    let live = model.realtime.price(for: symbol)
    let px = live?.price ?? price
    let pct = Market.changePct(px, live?.prevClose ?? prevClose)
    HStack(spacing: Theme.Spacing.m) {
      SymbolBadge(symbol: symbol)
      VStack(alignment: .leading, spacing: 2) {
        Text(symbol).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
        Text(trailingCaption ?? name).font(Theme.body(13)).foregroundStyle(Theme.muted).lineLimit(1)
      }
      Spacer(minLength: Theme.Spacing.s)
      VStack(alignment: .trailing, spacing: 2) {
        RollingText(text: Market.price(px), value: px?.double ?? 0, font: Theme.body(16, weight: .semibold), pulse: true)
        Text(Market.pct(pct)).font(Theme.body(13, weight: .semibold)).monospacedDigit().foregroundStyle(Market.tone(pct))
          .padding(.horizontal, 7).padding(.vertical, 2)
          .background(Market.tone(pct).opacity(0.14), in: Capsule())
      }
    }
    .padding(.vertical, Theme.Spacing.s)
    .frame(minHeight: Theme.Size.minTouch)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}
