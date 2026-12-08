import SwiftUI

/// Order entry: size in dollars, shares or a share of Max (the server sizes
/// those), market / limit / stop, optional auto-sell and loss limit on a buy
/// or short, an estimate, Review, then the trading unlock (one PIN for 15
/// minutes). The idempotency key belongs to the reviewed order, so retrying
/// the same review can't place it twice.
struct OrderTicketView: View {
  @Environment(AppModel.self) private var model
  @Environment(PinCoordinator.self) private var pins
  @Environment(\.dismiss) private var dismiss
  let instrument: InstrumentDetail
  let side: OrderSide
  let portfolio: Portfolio

  enum SizeMode: String, CaseIterable, Identifiable { case dollars, shares; var id: String { rawValue } }

  private static let percents = [25, 50, 100]

  @State private var mode: SizeMode = .dollars
  @State private var type: OrderType = .market
  @State private var amountText = ""
  @State private var qtyText = ""
  @State private var priceText = ""
  @State private var sizePct: Int?
  @State private var tpOn = false
  @State private var slOn = false
  @State private var tpText = ""
  @State private var slText = ""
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
  /// Buys and shorts open a position, so they can carry exits.
  private var isEntry: Bool { side == .buy || side == .short }
  private var entryLong: Bool { side == .buy }

  private var cents: Int { Money.cents(fromKeypad: amountText) }
  private var qty: Decimal? { Market.decimal(from: qtyText, places: wholeOnly ? 0 : 8) }
  private var price: Decimal? { Market.decimal(from: priceText) }
  private var lastPrice: Decimal? { model.realtime.price(for: symbol)?.price ?? instrument.price }
  private var refPrice: Decimal? { type == .market ? lastPrice : price }
  private var maxSize: MaxSize? { instrument.max?[side] }

  private var tp: Decimal? { isEntry && tpOn ? Market.decimal(from: tpText) : nil }
  private var sl: Decimal? { isEntry && slOn ? Market.decimal(from: slText) : nil }

  /// The size a % chip stands for, from the server's Max preview (the server sizes it for real).
  private var pctEstimate: (cents: Int?, qty: Decimal?) {
    guard let sizePct, let maxSize else { return (nil, nil) }
    if let c = maxSize.amountCents { return (c * sizePct / 100, nil) }
    guard let q = maxSize.quantity else { return (nil, nil) }
    var v = q * Decimal(sizePct) / 100
    var out = Decimal()
    NSDecimalRound(&out, &v, wholeOnly ? 0 : 8, .down)
    return (nil, out)
  }

  private var estimate: Int? {
    if sizePct != nil {
      let e = pctEstimate
      if let c = e.cents { return c }
      guard let q = e.qty, let refPrice else { return nil }
      return Market.cents(q, refPrice)
    }
    if effMode == .dollars { return cents > 0 ? cents : nil }
    guard let qty, let refPrice else { return nil }
    return Market.cents(qty, refPrice)
  }

  private var sizeOK: Bool {
    if sizePct != nil { return maxSize != nil }
    if effMode == .dollars { return cents >= 100 }
    guard qty != nil else { return false }
    // Crypto shorts have a $1 minimum, like dollar orders.
    if isCrypto && side == .short, let estimate { return estimate >= 100 }
    return true
  }

  private var sizeHint: String? {
    if sizePct != nil { return nil }
    if effMode == .dollars, cents > 0, cents < 100 { return "Minimum order is $1.00." }
    if isCrypto, side == .short, qty != nil, let estimate, estimate < 100 { return "Crypto shorts have a $1.00 minimum." }
    if let maxSize {
      if effMode == .dollars, let m = maxSize.amountCents, cents > m { return "That's more than you can invest right now." }
      if effMode == .shares, let m = maxSize.quantity, let qty, qty > m {
        return side == .sell || side == .cover ? "That's more than your position." : "That's more than you can invest right now."
      }
    }
    return nil
  }

  private var exitError: String? {
    guard isEntry, let ref = refPrice else { return nil }
    if let tp, entryLong ? tp <= ref : tp >= ref {
      return entryLong ? "Auto-sell has to be above the price." : "Auto-sell has to be below the price for a short."
    }
    if let sl, entryLong ? sl >= ref : sl <= ref {
      return entryLong ? "Loss limit has to be below the price." : "Loss limit has to be above the price for a short."
    }
    return nil
  }

  private var exitsOK: Bool {
    guard isEntry else { return true }
    return (!tpOn || tp != nil) && (!slOn || sl != nil) && exitError == nil
  }

  private var tradingOff: Bool { !portfolio.controls.tradingEnabled && isEntry }

  /// Exits on a new buy or short replace the position's current ones.
  private var replacesExits: PositionExits? {
    guard isEntry, tpOn || slOn, let exits = instrument.position?.exits, !exits.isEmpty else { return nil }
    return exits
  }

  private var valid: Bool {
    instrument.tradable && sizeOK && (type == .market || price != nil) && exitsOK && !tradingOff
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
          HStack(alignment: .firstTextBaseline) {
            Text("\(side.rawValue.capitalized) \(symbol)").screenTitle()
            Spacer()
            UnlockChip()
          }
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
    .task(id: model.tradingVersion) { await refreshPlaced() }
    // Typing a size replaces a % chip.
    .onChange(of: amountText) { _, new in if !new.isEmpty { sizePct = nil } }
    .onChange(of: qtyText) { _, new in if !new.isEmpty { sizePct = nil } }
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
      field("Amount", prefix: "$", text: $amountText, placeholder: pctPlaceholder,
            hint: sizeHint ?? (sizePct == nil ? "At least $1." : nil), hintIsError: sizeHint != nil)
    } else {
      field(isCrypto ? "Coins" : "Shares", text: $qtyText, placeholder: pctPlaceholder,
            hint: sizeHint ?? (wholeOnly && sizePct == nil ? "Whole shares only." : nil), hintIsError: sizeHint != nil)
    }
    percentChips

    Picker("Order type", selection: $type) {
      Text("Market").tag(OrderType.market)
      Text("Limit").tag(OrderType.limit)
      Text("Stop").tag(OrderType.stop)
    }
    .pickerStyle(.segmented)
    .onChange(of: type) { _, new in
      if new != .market, priceText.isEmpty, let lastPrice { priceText = Market.priceText(lastPrice) }
    }

    if type != .market {
      field(type == .limit ? "Limit price" : "Stop price", prefix: "$", text: $priceText, hint: priceHint)
    }

    if isEntry { exitFields }

    VStack(spacing: Theme.Spacing.s) {
      row(side == .sell || side == .short ? "Estimated proceeds" : "Estimated cost", estimate.map(Money.format) ?? "—")
      if side == .short { row("Margin held", estimate.map { Money.format(($0 + 1) / 2) } ?? "—") }
    }

    if let replacesExits {
      Text(replacesText(replacesExits))
        .font(Theme.body(13)).foregroundStyle(Theme.caramel)
        .padding(.horizontal, Theme.Spacing.m).padding(.vertical, Theme.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.caramel.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
    }
    if tradingOff {
      Text("Trading is turned off for you. You can still sell and cover.")
        .font(Theme.body(13)).foregroundStyle(Theme.muted)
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

  /// "Max ≈ $120.00" in the empty size field while a % chip is on.
  private var pctPlaceholder: String {
    guard let sizePct else { return "0" }
    let e = pctEstimate
    let label = sizePct == 100 ? "Max" : "\(sizePct)%"
    if let c = e.cents { return "\(label) ≈ \(String(format: "%.2f", Double(c) / 100))" }
    if let q = e.qty { return "\(label) ≈ \(Market.qty(q))" }
    return label
  }

  private var percentChips: some View {
    HStack(spacing: Theme.Spacing.s) {
      ForEach(Self.percents, id: \.self) { pct in
        let on = sizePct == pct
        Button {
          Haptics.tap()
          amountText = ""
          qtyText = ""
          sizePct = on ? nil : pct
        } label: {
          Text(pct == 100 ? "Max" : "\(pct)%")
            .font(Theme.body(14, weight: .semibold))
            .foregroundStyle(on ? Theme.onAccent : Theme.text)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(on ? Theme.accent : Theme.surface, in: Capsule())
        }
        .buttonStyle(CardPressStyle())
        .disabled(maxSize == nil)
        .opacity(maxSize == nil ? 0.4 : 1)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Size as a share of your max")
  }

  @ViewBuilder private var exitFields: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
      Text("Exits").sectionLabel()
      exitRow("Auto-sell", isOn: $tpOn, text: $tpText,
              hint: entryLong ? "Sells when the price climbs here." : "Buys back when the price drops here.") {
        refPrice.map { Market.priceText($0, movedBy: entryLong ? 0.1 : -0.1) }
      }
      exitRow("Loss limit", isOn: $slOn, text: $slText,
              hint: entryLong ? "Sells if the price falls here." : "Buys back if the price climbs here.") {
        refPrice.map { Market.priceText($0, movedBy: entryLong ? -0.05 : 0.05) }
      }
      if let exitError {
        Text(exitError).font(Theme.body(13)).foregroundStyle(Theme.loss)
      }
    }
  }

  private func exitRow(_ label: String, isOn: Binding<Bool>, text: Binding<String>, hint: String,
                       suggested: @escaping () -> String?) -> some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
      Toggle(isOn: isOn) {
        Text(label).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
      }
      .tint(Theme.accent)
      .onChange(of: isOn.wrappedValue) { _, on in
        if on, text.wrappedValue.isEmpty, let s = suggested() { text.wrappedValue = s }
      }
      if isOn.wrappedValue {
        field(nil, prefix: "$", text: text, hint: hint)
      }
    }
  }

  private func replacesText(_ ex: PositionExits) -> String {
    var parts: [String] = []
    if let s = ex.stopLoss { parts.append("loss limit \(Market.price(s.price))") }
    if let t = ex.takeProfit { parts.append("auto-sell \(Market.price(t.price))") }
    return "This replaces your current \(parts.joined(separator: " and "))."
  }

  private var priceHint: String {
    let buying = side == .buy || side == .cover
    return type == .limit
      ? (buying ? "Fills at this price or lower." : "Fills at this price or higher.")
      : (buying ? "Becomes a market order at or above this price." : "Becomes a market order at or below this price.")
  }

  private func field(_ label: String?, prefix: String? = nil, text: Binding<String>, placeholder: String = "0",
                     hint: String?, hintIsError: Bool = false) -> some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
      if let label { Text(label).sectionLabel() }
      HStack(spacing: 4) {
        if let prefix { Text(prefix).foregroundStyle(Theme.muted) }
        TextField(placeholder, text: text)
          .keyboardType(.decimalPad)
          .font(Theme.body(22, weight: .semibold))
          .monospacedDigit()
      }
      .kinomyField()
      if let hint { Text(hint).font(Theme.body(13)).foregroundStyle(hintIsError ? Theme.loss : Theme.muted) }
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
    let size: String
    if let sizePct {
      size = sizePct == 100 ? "the max" : "\(sizePct)% of the max"
    } else {
      size = effMode == .dollars ? Money.format(cents) : "\(Market.qty(qty)) \(unit)"
    }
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
    if sizePct != nil { parts.append("The exact size is worked out when the order is placed.") }
    if let tp { parts.append("Auto-sell at \(Market.price(tp)).") }
    if let sl { parts.append("Loss limit at \(Market.price(sl)).") }
    if side == .short { parts.append("Half the value is held as margin. If the price climbs too far, it's bought back automatically.") }
    if !isCrypto && type == .market { parts.append("Stock orders fill when the market is open.") }
    return parts.joined(separator: " ")
  }

  private func place() async {
    guard let familyId = model.selectedFamilyId else { return }
    error = nil
    do {
      let order: Order? = try await model.tradeUnlock.withAuth(model: model, pins: pins) { token in
        try await model.api.placeOrder(
          familyId: familyId, symbol: symbol, side: side, type: type,
          amountCents: sizePct == nil && effMode == .dollars ? cents : nil,
          quantity: sizePct == nil && effMode == .shares ? qty.map(Market.apiString) : nil,
          sizePct: sizePct,
          limitPrice: type == .limit ? price.map(Market.apiString) : nil,
          stopPrice: type == .stop ? price.map(Market.apiString) : nil,
          takeProfitPrice: tp.map(Market.apiString),
          stopLossPrice: sl.map(Market.apiString),
          unlockToken: token, idempotencyKey: reviewKey)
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
            if o.takeProfitPrice != nil || o.stopLossPrice != nil {
              HStack(spacing: Theme.Spacing.m) {
                if let t = o.takeProfitPrice { Text("Auto-sell \(Market.price(t))").foregroundStyle(Theme.gain) }
                if let s = o.stopLossPrice { Text("Loss limit \(Market.price(s))").foregroundStyle(Theme.loss) }
              }
              .font(Theme.body(13, weight: .medium))
            }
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
