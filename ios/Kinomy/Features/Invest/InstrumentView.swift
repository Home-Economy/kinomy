import SwiftUI

/// One stock or coin: big live price, chart, stats, the kid's position and
/// the trade buttons (Buy / Sell / Short / Cover as they apply).
struct InstrumentView: View {
  @Environment(AppModel.self) private var model
  let symbol: String
  @State private var detail: InstrumentDetail?
  @State private var marketStats: MarketStats?
  @State private var explaining: String?
  @State private var portfolio: Portfolio?
  @State private var watchingOverride: Bool?
  @State private var scrub: (Decimal, Date)?
  @State private var ticket: OrderSide?
  @State private var editingExits: Position?
  @State private var error: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        if let d = detail {
          header(d)
        } else if let error {
          ErrorText(message: error)
        } else {
          VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(symbol).font(Theme.body(15)).foregroundStyle(Theme.muted)
            ProgressView().tint(Theme.muted).frame(height: 54)
          }
        }
        // Start loading chart bars immediately in parallel with instrument detail.
        if error == nil || detail != nil {
          PriceChart(symbol: symbol, onScrub: { scrub = $0 })
        }
        if let d = detail {
          stats(d)
          if let pos = d.position { positionCard(pos) }
          if !d.openOrders.isEmpty {
            SectionCard("Open orders") {
              ForEach(d.openOrders) { o in
                OrderRow(order: o)
                if o.id != d.openOrders.last?.id { RowDivider() }
              }
            }
          }
        }
      }
      .padding(Theme.Spacing.l)
    }
    .safeAreaInset(edge: .bottom) {
      if let d = detail, !model.isParent {
        VStack(spacing: Theme.Spacing.s) { tradeButtons(d) }
          .padding(.horizontal, Theme.Spacing.l)
          .padding(.top, Theme.Spacing.m)
          .padding(.bottom, Theme.Spacing.s)
          .background(Theme.background.opacity(0.96).ignoresSafeArea(edges: .bottom))
          .overlay(alignment: .top) { Rectangle().fill(Theme.divider).frame(height: 1) }
      }
    }
    .screenBackground()
    .navigationTitle(symbol)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let d = detail, !model.isParent {
        let isWatching = watchingOverride ?? d.watching
        ToolbarItem(placement: .topBarTrailing) {
          Button { Task { await toggleWatch(isWatching) } } label: {
            Image(systemName: isWatching ? "star.fill" : "star")
          }
          .foregroundStyle(isWatching ? Theme.caramel : Theme.text)
          .accessibilityLabel(isWatching ? "Stop watching" : "Watch")
        }
      }
    }
    .livePrices([symbol])
    .task(id: model.tradingVersion) { await load() }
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
    let live = model.realtime.price(for: symbol)
    let px = scrub?.0 ?? live?.price ?? d.price
    let prev = live?.prevClose ?? d.prevClose
    let pct = Market.changePct(px, prev)
    let moveCents: Int? = {
      guard let px, let prev else { return nil }
      return Market.cents(1, px) - Market.cents(1, prev)
    }()
    return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
      HStack(spacing: Theme.Spacing.m) {
        SymbolBadge(symbol: symbol, size: 44)
        VStack(alignment: .leading, spacing: 2) {
          Text(d.name).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
          HStack(spacing: 6) {
            Text(symbol).font(Theme.body(13, weight: .medium)).foregroundStyle(Theme.muted)
            Chip(text: d.kind == .crypto ? "Crypto" : d.kind == .etf ? "ETF" : "Stock",
                 color: d.kind == .crypto ? Theme.amber : d.kind == .etf ? Theme.violet : Theme.sky)
          }
        }
      }
      .padding(.bottom, Theme.Spacing.s)
      RollingText(text: Market.price(px), value: px?.double ?? 0, font: Theme.display(44),
                  tracking: Theme.displayTracking(44), pulse: scrub == nil)
      HStack(spacing: 4) {
        if let pct {
          Image(systemName: pct >= 0 ? "arrow.up.right" : "arrow.down.right").font(.system(size: 13, weight: .bold))
          if let moveCents {
            RollingText(text: Money.format(abs(moveCents)), value: Double(abs(moveCents)),
                        font: Theme.body(15, weight: .semibold), color: Market.tone(pct))
          }
          RollingText(text: String(format: "(%.2f%%)", abs(pct)), value: abs(pct),
                      font: Theme.body(15, weight: .semibold), color: Market.tone(pct))
        }
        if let scrub {
          Text(scrub.1.formatted(date: .abbreviated, time: .shortened)).font(Theme.body(14)).foregroundStyle(Theme.muted)
        } else if pct != nil {
          Text("today").font(Theme.body(15)).foregroundStyle(Theme.muted)
        }
      }
      .foregroundStyle(Market.tone(pct))
    }
  }

  /// Coinbase-style stats: a two-column grid whose dotted labels explain themselves on tap.
  private func stats(_ d: InstrumentDetail) -> some View {
    let s = marketStats
    let crypto = d.kind == .crypto
    var rows: [(String, String, String)] = [
      crypto
        ? ("24h volume", "How many dollars of it people traded in the last 24 hours.", Market.compactUsd(s?.volumeUsd))
        : ("Open", "The price when the market opened today.", Market.price(s?.open)),
      crypto
        ? ("30-day volume", "How many dollars of it people traded in the last 30 days.", Market.compactUsd(s?.volume30dUsd))
        : ("Previous close", "The price when the market closed last trading day.", Market.price(d.prevClose)),
      (crypto ? "24h high" : "Day high", crypto ? "The highest price in the last 24 hours." : "The highest price today.", Market.price(s?.high)),
      (crypto ? "24h low" : "Day low", crypto ? "The lowest price in the last 24 hours." : "The lowest price today.", Market.price(s?.low)),
      ("52-week high", "The highest price in the past year.", Market.price(s?.high52w)),
      ("52-week low", "The lowest price in the past year.", Market.price(s?.low52w)),
    ]
    if crypto, let ath = s?.allTimeHigh {
      rows.append(("All-time high", "The highest price it has ever traded at on Coinbase.", Market.price(ath)))
    }
    let kind = d.kind == .crypto ? "Crypto" : d.kind == .etf ? "ETF" : "Stock"
    var about: [(String, String?, String)] = [("Type", nil, kind)]
    if let ex = d.exchange { about.append(("Traded on", nil, crypto ? "Coinbase" : ex)) }
    about.append(("Fractional", "Whether you can buy part of one instead of a whole one.", d.fractionable ? "Yes" : "Whole shares only"))
    if !crypto { about.append(("Can short", "Whether you can bet on the price going down.", d.shortable ? "Yes" : "No")) }
    return VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
      statGrid("Stats", rows.map { ($0.0, Optional($0.1), $0.2) })
      statGrid("About \(d.name)", about)
    }
  }

  private func statGrid(_ title: String, _ items: [(String, String?, String)]) -> some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
      Text(title).font(Theme.body(20, weight: .semibold)).foregroundStyle(Theme.text)
      LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)],
                alignment: .leading, spacing: Theme.Spacing.l) {
        ForEach(items, id: \.0) { item in
          let (label, help, value) = item
          VStack(alignment: .leading, spacing: 4) {
            if let help {
              Button { withAnimation(.snappy) { explaining = explaining == label ? nil : label } } label: {
                Text(label).font(Theme.body(14)).underline(pattern: .dot, color: Theme.muted)
                  .foregroundStyle(Theme.muted)
              }
              .buttonStyle(.plain)
              .accessibilityHint(help)
            } else {
              Text(label).font(Theme.body(14)).foregroundStyle(Theme.muted)
            }
            Text(value).font(Theme.body(17, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text)
              .lineLimit(1).minimumScaleFactor(0.7)
            if let help, explaining == label {
              Text(help).font(Theme.body(13)).foregroundStyle(Theme.text)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 12))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
          }
        }
      }
    }
  }

  private func positionCard(_ pos: Position) -> some View {
    let live = Market.live(pos, price: model.realtime.price(for: symbol)?.price)
    return SectionCard(pos.isShort ? "Your short" : "Your position") {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 2) {
          Text(Money.format(live.value)).font(Theme.display(28)).tracking(Theme.displayTracking(28))
            .foregroundStyle(Theme.text).monospacedDigit()
          Text("\(Market.qty(pos.quantity)) \(pos.kind == .crypto ? "coins" : "shares")")
            .font(Theme.body(13)).foregroundStyle(Theme.muted)
        }
        Spacer()
        Text(Money.signed(live.gain)).font(Theme.body(15, weight: .bold)).monospacedDigit()
          .foregroundStyle(Market.tone(live.gain))
          .padding(.horizontal, 10).padding(.vertical, 5)
          .background(Market.tone(live.gain).opacity(0.14), in: Capsule())
      }
      .padding(.vertical, Theme.Spacing.m)
      RowDivider(inset: 0)
      VStack(spacing: 0) {
        stat(pos.isShort ? "Sold at" : "Average cost", Market.price(pos.avgCost))
        if pos.isShort {
          stat("Margin held", Money.format(pos.marginCents))
          if let c = pos.coverage { stat("Coverage", "\(Int((NSDecimalNumber(decimal: c).doubleValue * 100).rounded()))% (bought back under 120%)") }
        }
        if let tp = pos.exits?.takeProfit { stat("Auto-sell", Market.price(tp.price), tone: Theme.gain) }
        if let sl = pos.exits?.stopLoss { stat("Loss limit", Market.price(sl.price), tone: Theme.loss) }
      }
      .padding(.vertical, Theme.Spacing.s)
      if !model.isParent {
        RowDivider(inset: 0)
        Button { editingExits = pos } label: {
          Label(pos.exits?.isEmpty == false ? "Edit exits" : "Add auto-sell or loss limit", systemImage: "slider.horizontal.3")
            .font(Theme.body(15, weight: .semibold))
            .foregroundStyle(Theme.accentText)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouch)
        }
        .padding(.vertical, Theme.Spacing.xs)
      }
    }
  }

  private func stat(_ label: String, _ value: String, tone: Color = Theme.text) -> some View {
    HStack {
      Text(label).font(Theme.body(15)).foregroundStyle(Theme.muted)
      Spacer()
      Text(value).font(Theme.body(15, weight: .semibold)).monospacedDigit().foregroundStyle(tone)
    }
    .frame(minHeight: 34)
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
      if model.isParent {
        detail = try await model.api.instrument(familyId: familyId, symbol: symbol)
        marketStats = try? await model.api.marketStats(familyId: familyId, symbol: symbol)
      } else {
        async let instTask = model.api.instrument(familyId: familyId, symbol: symbol)
        async let portTask: Portfolio? = try? model.api.portfolio(familyId: familyId)
        async let statsTask: MarketStats? = try? model.api.marketStats(familyId: familyId, symbol: symbol)
        let (inst, port) = try await (instTask, portTask)
        detail = inst
        if let port { portfolio = port }
        if let st = await statsTask { marketStats = st }
      }
      watchingOverride = nil
      error = nil
    } catch {
      self.error = errorMessage(error)
    }
  }

  private func toggleWatch(_ currentlyWatching: Bool) async {
    guard let familyId = model.selectedFamilyId else { return }
    let target = !currentlyWatching
    watchingOverride = target
    Haptics.tap()
    do {
      let current = try await model.api.watchlist(familyId: familyId).map(\.symbol)
      let next = target ? (current.contains(symbol) ? current : current + [symbol]) : current.filter { $0 != symbol }
      _ = try await model.api.setWatchlist(familyId: familyId, symbols: next)
    } catch {
      watchingOverride = currentlyWatching
      self.error = errorMessage(error)
    }
  }
}
