import SwiftUI

/// Order entry: size in dollars or shares, market / limit / stop, an
/// estimate, Review, then the PIN. The idempotency key belongs to the
/// reviewed order, so retrying the same review can't place it twice.
struct OrderTicketView: View {
  @Environment(AppModel.self) private var model
  @Environment(PinCoordinator.self) private var pins
  @Environment(\.dismiss) private var dismiss
  let instrument: InstrumentDetail
  let side: OrderSide
  let portfolio: Portfolio

  enum SizeMode: String, CaseIterable, Identifiable { case dollars, shares; var id: String { rawValue } }

  @State private var mode: SizeMode = .dollars
  @State private var type: OrderType = .market
  @State private var amountText = ""
  @State private var qtyText = ""
  @State private var priceText = ""
  @State private var reviewing = false
  @State private var reviewKey = APIClient.newIdempotencyKey()
  @State private var placed: Order?
  @State private var error: String?

  private var symbol: String { instrument.symbol }
  private var isCrypto: Bool { instrument.kind == .crypto }
  private var dollarsAllowed: Bool { (side == .buy || side == .sell) && instrument.fractionable }
  private var effMode: SizeMode { dollarsAllowed ? mode : .shares }
  // Stock shorts are whole shares; coins short and cover in fractions like buys.
  private var wholeOnly: Bool { (!isCrypto && (side == .short || side == .cover)) || !instrument.fractionable }
  private var unit: String { isCrypto ? "coins" : "shares" }

  private var cents: Int { Money.cents(fromKeypad: amountText) }
  private var qty: Decimal? { Market.decimal(from: qtyText, places: wholeOnly ? 0 : 8) }
  private var price: Decimal? { Market.decimal(from: priceText) }
  private var lastPrice: Decimal? { model.realtime.prices[symbol]?.price ?? instrument.price }
  private var refPrice: Decimal? { type == .market ? lastPrice : price }

  private var estimate: Int? {
    if effMode == .dollars { return cents > 0 ? cents : nil }
    guard let qty, let refPrice else { return nil }
    return Market.cents(qty, refPrice)
  }

  private var valid: Bool {
    let sizeOK = effMode == .dollars ? cents >= 100 : qty != nil
    return sizeOK && (type == .market || price != nil)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
          Text("\(side.rawValue.capitalized) \(symbol)").screenTitle()
          Text("\(Market.price(lastPrice)) · Buying power \(Money.format(portfolio.buyingPowerCents))")
            .font(Theme.body(15)).foregroundStyle(Theme.muted)
          if let pos = instrument.position {
            Text("\(pos.isShort ? "Short" : "You own") \(Market.qty(pos.quantity)) \(unit)")
              .font(Theme.body(15)).foregroundStyle(Theme.muted)
          }
        }

        if let placed {
          result(placed)
        } else if reviewing {
          review
        } else {
          form
        }
      }
      .padding(Theme.Spacing.l)
    }
    .screenBackground()
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Button { dismiss() } label: { Image(systemName: "xmark") }
          .foregroundStyle(Theme.text).accessibilityLabel("Close")
      }
    }
    .pinHost()
    .livePrices([symbol])
    // Fills and cancels arrive as realtime events.
    .task(id: model.version) { await refreshPlaced() }
  }

  // MARK: Form

  @ViewBuilder private var form: some View {
    if dollarsAllowed {
      Picker("Size in", selection: $mode) {
        Text("Dollars").tag(SizeMode.dollars)
        Text(isCrypto ? "Coins" : "Shares").tag(SizeMode.shares)
      }
      .pickerStyle(.segmented)
    }

    if effMode == .dollars {
      field("Amount", prefix: "$", text: $amountText, hint: "At least $1.")
    } else {
      HStack(alignment: .bottom, spacing: Theme.Spacing.s) {
        field(isCrypto ? "Coins" : "Shares", text: $qtyText, hint: wholeOnly ? "Whole shares only." : nil)
        if (side == .sell || side == .cover), let q = instrument.position?.quantity {
          Button("All") { qtyText = Market.apiString(abs(q)) }
            .buttonStyle(.pillSecondary).frame(width: 72)
        }
      }
    }

    Picker("Order type", selection: $type) {
      Text("Market").tag(OrderType.market)
      Text("Limit").tag(OrderType.limit)
      Text("Stop").tag(OrderType.stop)
    }
    .pickerStyle(.segmented)

    if type != .market {
      field(type == .limit ? "Limit price" : "Stop price", prefix: "$", text: $priceText, hint: priceHint)
    }

    VStack(spacing: Theme.Spacing.s) {
      row(side == .sell || side == .short ? "Estimated proceeds" : "Estimated cost", estimate.map(Money.format) ?? "—")
      if side == .short { row("Margin held", estimate.map { Money.format(($0 + 1) / 2) } ?? "—") }
    }

    ErrorText(message: error)
    Button("Review") {
      error = nil
      reviewKey = APIClient.newIdempotencyKey()
      reviewing = true
    }
    .buttonStyle(.pill)
    .disabled(!valid)
  }

  private var priceHint: String {
    let buying = side == .buy || side == .cover
    return type == .limit
      ? (buying ? "Fills at this price or lower." : "Fills at this price or higher.")
      : (buying ? "Becomes a market order at or above this price." : "Becomes a market order at or below this price.")
  }

  private func field(_ label: String, prefix: String? = nil, text: Binding<String>, hint: String?) -> some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
      Text(label).sectionLabel()
      HStack(spacing: 4) {
        if let prefix { Text(prefix).foregroundStyle(Theme.muted) }
        TextField("0", text: text)
          .keyboardType(.decimalPad)
          .font(Theme.body(22, weight: .semibold))
          .monospacedDigit()
      }
      .kinomyField()
      if let hint { Text(hint).font(Theme.body(13)).foregroundStyle(Theme.muted) }
    }
  }

  private func row(_ label: String, _ value: String) -> some View {
    HStack {
      Text(label).font(Theme.body(15)).foregroundStyle(Theme.muted)
      Spacer()
      Text(value).font(Theme.body(15, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text)
    }
  }

  // MARK: Review

  private var review: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
      Card(padding: Theme.Spacing.l) {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
          Text("Review").sectionLabel()
          Text(summary).font(Theme.body(18, weight: .semibold)).foregroundStyle(Theme.text)
          Text(details).font(Theme.body(14)).foregroundStyle(Theme.muted)
        }
      }
      ErrorText(message: error)
      AsyncPillButton(title: "Place order") { await place() }
      Button("Edit") { reviewing = false }.buttonStyle(.pillSecondary)
    }
  }

  private var summary: String {
    let size = effMode == .dollars ? Money.format(cents) : "\(Market.qty(qty)) \(unit)"
    return "\(side.rawValue.capitalized) \(size) of \(symbol)"
  }

  private var details: String {
    var parts: [String] = []
    switch type {
    case .market: parts.append("At the market price.")
    case .limit: parts.append("Limit \(Market.price(price)). Open up to 30 days.")
    case .stop: parts.append("Stop \(Market.price(price)). Open up to 30 days.")
    }
    if let estimate { parts.append("About \(Money.format(estimate)).") }
    if side == .short { parts.append("Half the value is held as margin. If the price climbs too far, it's bought back automatically.") }
    if !isCrypto && type == .market { parts.append("Stock orders fill when the market is open.") }
    return parts.joined(separator: " ")
  }

  private func place() async {
    guard let familyId = model.selectedFamilyId, let me = model.current else { return }
    error = nil
    do {
      let order: Order? = try await pins.withPin(membershipId: me.membershipId, title: summary) { pin in
        try await model.api.placeOrder(
          familyId: familyId, symbol: symbol, side: side, type: type,
          amountCents: effMode == .dollars ? cents : nil,
          quantity: effMode == .shares ? qty.map(Market.apiString) : nil,
          limitPrice: type == .limit ? price.map(Market.apiString) : nil,
          stopPrice: type == .stop ? price.map(Market.apiString) : nil,
          pin: pin, idempotencyKey: reviewKey)
      }
      guard let order else { return }
      Haptics.success()
      placed = order
      await model.refresh()
    } catch {
      Haptics.error()
      self.error = errorMessage(error)
    }
  }

  // MARK: Result

  private func result(_ o: Order) -> some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.l) {
      Card(padding: Theme.Spacing.l) {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
          if o.status == .open {
            ProgressView().tint(Theme.accentText)
          } else {
            Image(systemName: o.status == .filled ? "checkmark.circle.fill" : "xmark.circle.fill")
              .foregroundStyle(o.status == .filled ? Theme.gain : Theme.muted)
          }
          VStack(alignment: .leading, spacing: 4) {
            Text(o.status == .open ? (o.type == .market ? "Filling…" : "Order placed") : OrderText.status(o))
              .font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
            Text("\(o.side.rawValue.capitalized) \(OrderText.size(o)) \(o.symbol) · \(OrderText.terms(o))")
              .font(Theme.body(14)).foregroundStyle(Theme.muted)
          }
        }
      }
      Button("Done") { dismiss() }.buttonStyle(.pill)
    }
  }

  private func refreshPlaced() async {
    guard let placed, placed.status == .open, let familyId = model.selectedFamilyId else { return }
    if let page = try? await model.api.orders(familyId: familyId, limit: 20),
       let latest = page.orders.first(where: { $0.id == placed.id }) {
      self.placed = latest
      if latest.status == .filled { Haptics.success() }
    }
  }
}
