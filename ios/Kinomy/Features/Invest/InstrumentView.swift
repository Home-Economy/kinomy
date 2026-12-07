import SwiftUI

/// One stock or coin: big live price, chart, stats, the kid's position and
/// the trade buttons (Buy / Sell / Short / Cover as they apply).
struct InstrumentView: View {
  @Environment(AppModel.self) private var model
  let symbol: String
  @State private var detail: InstrumentDetail?
  @State private var portfolio: Portfolio?
  @State private var scrub: (Decimal, Date)?
  @State private var ticket: OrderSide?
  @State private var editingExits: Position?
  @State private var error: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        if let d = detail {
          header(d)
          PriceChart(symbol: symbol, onScrub: { scrub = $0 })
          stats(d)
          if let pos = d.position { positionCard(pos) }
          if !d.openOrders.isEmpty {
            investSection("Open orders") {
              ForEach(d.openOrders) { OrderRow(order: $0) }
            }
          }
          if !model.isParent { tradeButtons(d) }
        } else if let error {
          ErrorText(message: error)
        } else {
          ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 80)
        }
      }
      .padding(Theme.Spacing.l)
    }
    .screenBackground()
    .navigationTitle(symbol)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let d = detail, !model.isParent {
        ToolbarItem(placement: .topBarTrailing) {
          Button { Task { await toggleWatch(d) } } label: {
            Image(systemName: d.watching ? "star.fill" : "star")
          }
          .foregroundStyle(d.watching ? Theme.caramel : Theme.text)
          .accessibilityLabel(d.watching ? "Stop watching" : "Watch")
        }
      }
    }
    .livePrices([symbol])
    .task(id: model.version) { await load() }
    .sheet(item: $editingExits) { pos in
      NavigationStack { PositionExitsView(position: pos) { Task { await load() } } }
        .presentationBackground(Theme.background)
    }
    .sheet(item: $ticket) { side in
      if let d = detail, let portfolio {
        NavigationStack { OrderTicketView(instrument: d, side: side, portfolio: portfolio) }
          .presentationBackground(Theme.background)
      }
    }
  }

  private func header(_ d: InstrumentDetail) -> some View {
    let live = model.realtime.prices[symbol]
    let px = scrub?.0 ?? live?.price ?? d.price
    let pct = Market.changePct(live?.price ?? d.price, live?.prevClose ?? d.prevClose)
    return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
      Text(d.name).font(Theme.body(15)).foregroundStyle(Theme.muted).lineLimit(1)
      Text(Market.price(px))
        .font(Theme.display(44)).tracking(Theme.displayTracking(44)).monospacedDigit().foregroundStyle(Theme.text)
      if let scrub {
        Text(scrub.1.formatted(date: .abbreviated, time: .shortened)).font(Theme.body(14)).foregroundStyle(Theme.muted)
      } else {
        Text("\(Market.pct(pct)) today").font(Theme.body(15, weight: .semibold)).foregroundStyle(Market.tone(pct))
      }
    }
  }

  private func stats(_ d: InstrumentDetail) -> some View {
    investSection("About") {
      stat("Previous close", Market.price(d.prevClose))
      stat("Type", d.kind == .crypto ? "Crypto" : d.kind == .etf ? "ETF" : "Stock")
      if let ex = d.exchange { stat("Exchange", ex) }
      stat("Fractional", d.fractionable ? "Yes" : "Whole shares only")
      stat("Can short", d.shortable ? "Yes" : "No")
    }
  }

  private func positionCard(_ pos: Position) -> some View {
    let live = Market.live(pos, price: model.realtime.prices[symbol]?.price)
    return investSection(pos.isShort ? "Your short" : "Your position") {
      stat(pos.kind == .crypto ? "Coins" : "Shares", Market.qty(pos.quantity))
      stat("Value", Money.format(live.value))
      stat(pos.isShort ? "Sold at" : "Average cost", Market.price(pos.avgCost))
      stat("Gain", Money.signed(live.gain), tone: Market.tone(live.gain))
      if pos.isShort {
        stat("Margin held", Money.format(pos.marginCents))
        if let c = pos.coverage { stat("Coverage", "\(Int((NSDecimalNumber(decimal: c).doubleValue * 100).rounded()))% (bought back under 120%)") }
      }
      if let tp = pos.exits?.takeProfit { stat("Auto-sell", Market.price(tp.price), tone: Theme.gain) }
      if let sl = pos.exits?.stopLoss { stat("Loss limit", Market.price(sl.price), tone: Theme.loss) }
      if !model.isParent {
        Button(pos.exits?.isEmpty == false ? "Edit exits" : "Add auto-sell or loss limit") { editingExits = pos }
          .font(Theme.body(15, weight: .semibold))
          .foregroundStyle(Theme.accentText)
          .frame(minHeight: Theme.Size.minTouch)
      }
    }
  }

  private func stat(_ label: String, _ value: String, tone: Color = Theme.text) -> some View {
    HStack {
      Text(label).font(Theme.body(15)).foregroundStyle(Theme.muted)
      Spacer()
      Text(value).font(Theme.body(15, weight: .semibold)).monospacedDigit().foregroundStyle(tone)
    }
    .frame(minHeight: 32)
  }

  @ViewBuilder private func tradeButtons(_ d: InstrumentDetail) -> some View {
    let sides = availableSides(d)
    HStack(spacing: Theme.Spacing.m) {
      ForEach(sides) { side in
        Button(side.rawValue.capitalized) { ticket = side }
          .buttonStyle(PillButtonStyle(kind: side == .buy || side == .cover ? .primary : .secondary))
      }
    }
    .disabled(!d.tradable || portfolio == nil)
    if !d.tradable {
      Text("This can't be traded right now.").font(Theme.body(14)).foregroundStyle(Theme.muted)
    }
  }

  private func availableSides(_ d: InstrumentDetail) -> [OrderSide] {
    let pos = d.position
    let shorting = portfolio?.controls.shortingEnabled == true && d.shortable
    return OrderSide.allCases.filter { side in
      switch side {
      case .buy: pos?.isShort != true
      case .sell: pos.map { !$0.isShort } == true
      case .short: shorting && (pos.map { $0.isShort } ?? true)
      case .cover: pos?.isShort == true
      }
    }
  }

  private func load() async {
    guard let familyId = model.selectedFamilyId else { return }
    do {
      detail = try await model.api.instrument(familyId: familyId, symbol: symbol)
      if !model.isParent { portfolio = try await model.api.portfolio(familyId: familyId) }
      error = nil
    } catch {
      self.error = errorMessage(error)
    }
  }

  private func toggleWatch(_ d: InstrumentDetail) async {
    guard let familyId = model.selectedFamilyId else { return }
    do {
      let current = try await model.api.watchlist(familyId: familyId).map(\.symbol)
      let next = d.watching ? current.filter { $0 != symbol } : current + [symbol]
      _ = try await model.api.setWatchlist(familyId: familyId, symbols: next)
      Haptics.tap()
      await load()
    } catch {
      self.error = errorMessage(error)
    }
  }
}
