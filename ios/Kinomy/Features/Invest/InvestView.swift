import SwiftUI

/// The Invest tab. Kids: portfolio value with a scrubbable chart, buying
/// power, holdings, watchlist and search. Parents: the leaderboard, with each
/// kid's portfolio and trading controls one tap away.
struct InvestView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    if model.isParent { ParentInvestView() } else { KidInvestView() }
  }
}

private struct KidInvestView: View {
  @Environment(AppModel.self) private var model
  @State private var portfolio: Portfolio?
  @State private var status: MarketStatus?
  @State private var watchlist: [QuoteRow] = []
  @State private var scrub: PortfolioHistory.Point?
  @State private var error: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        if let portfolio {
          header(portfolio)
          PortfolioChart(onScrub: { scrub = $0 })
          badges(portfolio)
          HStack(spacing: Theme.Spacing.m) {
            StatTile(label: "Buying power", value: Money.format(portfolio.buyingPowerCents),
                     icon: "bolt.fill", iconColor: Theme.amber)
            StatTile(label: "Invested", value: Money.format(portfolio.investedCents),
                     icon: "chart.pie.fill", iconColor: Theme.violet)
          }
          holdings(portfolio)
          watchlistSection
          links
        } else if let error {
          ErrorText(message: error)
        } else {
          ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 80)
        }
      }
      .padding(Theme.Spacing.l)
    }
    .screenBackground()
    .navigationTitle("Invest")
    .toolbar {
      ToolbarItem(placement: .topBarLeading) { UnlockChip() }
      ToolbarItem(placement: .topBarTrailing) {
        NavigationLink { SearchView() } label: { Image(systemName: "magnifyingglass") }
          .foregroundStyle(Theme.text).accessibilityLabel("Search")
      }
    }
    .livePrices((portfolio?.positions.map(\.symbol) ?? []) + watchlist.map(\.symbol))
    .task(id: model.tradingVersion) { await load() }
    .refreshable { await load() }
  }

  private func header(_ p: Portfolio) -> some View {
    let live = p.positions.map { Market.live($0, price: model.realtime.price(for: $0.symbol)?.price) }
    let value = scrub?.valueCents ?? live.reduce(0) { $0 + $1.value }
    let day = live.reduce(0) { $0 + $1.day }
    return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
      Text("Investing").sectionLabel()
      RollingText(text: Money.format(value), value: Double(value), font: Theme.display(44),
                  tracking: Theme.displayTracking(44), pulse: scrub == nil)
      if let scrub {
        Text(scrub.at.formatted(date: .abbreviated, time: .shortened)).font(Theme.body(14)).foregroundStyle(Theme.muted)
      } else {
        HStack(spacing: 4) {
          RollingText(text: Money.signed(day), value: Double(day), font: Theme.body(15, weight: .semibold), color: Market.tone(day))
          Text("today").font(Theme.body(15, weight: .semibold)).foregroundStyle(Market.tone(day))
        }
      }
    }
  }

  @ViewBuilder private func badges(_ p: Portfolio) -> some View {
    let notes: [String] = [
      !p.controls.tradingEnabled ? "Trading is turned off by a parent." : nil,
      status.map { $0.stocksEnabled && !$0.marketOpen } == true ? "The stock market is closed. Crypto trades all the time." : nil,
      status.map { $0.stockFeedStale || $0.cryptoFeedStale } == true ? "Prices are delayed right now." : nil,
    ].compactMap { $0 }
    ForEach(notes, id: \.self) { note in
      NoticeBanner(icon: "info.circle.fill", text: note)
    }
  }

  @ViewBuilder private func holdings(_ p: Portfolio) -> some View {
    if !p.positions.isEmpty {
      SectionCard("Holdings") {
        ForEach(p.positions) { pos in
          NavigationLink { InstrumentView(symbol: pos.symbol) } label: {
            HoldingRow(position: pos)
          }
          .buttonStyle(.plain)
          if pos.id != p.positions.last?.id { RowDivider() }
        }
      }
    }
  }

  private var watchlistSection: some View {
    SectionCard("Watchlist") {
      if watchlist.isEmpty {
        NavigationLink { SearchView() } label: {
          NavRow(icon: "star.fill", color: Theme.amber, title: "Find stocks and crypto", subtitle: "Tap the star on one to watch it")
        }
        .buttonStyle(.plain)
      }
      ForEach(watchlist) { q in
        NavigationLink { InstrumentView(symbol: q.symbol) } label: {
          QuoteRowView(symbol: q.symbol, name: q.name, price: q.price, prevClose: q.prevClose)
        }
        .buttonStyle(.plain)
        if q.id != watchlist.last?.id { RowDivider() }
      }
    }
  }

  private var links: some View {
    HStack(spacing: Theme.Spacing.m) {
      NavigationLink { OrdersView() } label: { linkTile("list.bullet.rectangle.fill", Theme.sky, "Orders", "Open and past") }
        .buttonStyle(CardPressStyle())
      NavigationLink { LeaderboardView() } label: { linkTile("trophy.fill", Theme.amber, "Leaderboard", "How you rank") }
        .buttonStyle(CardPressStyle())
    }
  }

  private func linkTile(_ icon: String, _ color: Color, _ title: String, _ caption: String) -> some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
      HStack {
        IconCircle(systemName: icon, color: color)
        Spacer()
        Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.muted)
      }
      Text(title).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
      Text(caption).font(Theme.body(13)).foregroundStyle(Theme.muted)
    }
    .padding(Theme.Spacing.l)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
  }

  private func load() async {
    guard let familyId = model.selectedFamilyId else { return }
    do {
      async let p = model.api.portfolio(familyId: familyId)
      async let s = model.api.marketStatus(familyId: familyId)
      async let w = model.api.watchlist(familyId: familyId)
      let (pv, sv, wv) = try await (p, s, w)
      portfolio = pv
      status = sv
      watchlist = wv
      error = nil
    } catch {
      self.error = errorMessage(error)
    }
  }
}

/// One position: badge, symbol and size, live value and gain.
struct HoldingRow: View {
  @Environment(AppModel.self) private var model
  let position: Position

  var body: some View {
    let pos = position
    let live = Market.live(pos, price: model.realtime.price(for: pos.symbol)?.price)
    HStack(spacing: Theme.Spacing.m) {
      SymbolBadge(symbol: pos.symbol)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(pos.symbol).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
          if pos.isShort { Chip(text: "Short", color: Theme.loss) }
        }
        Text("\(Market.qty(pos.quantity)) \(pos.kind == .crypto ? "coins" : "shares")").font(Theme.body(13)).foregroundStyle(Theme.muted)
      }
      Spacer()
      VStack(alignment: .trailing, spacing: 2) {
        Text(Money.format(live.value)).font(Theme.body(16, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text)
        Text(Money.signed(live.gain)).font(Theme.body(13, weight: .semibold)).monospacedDigit().foregroundStyle(Market.tone(live.gain))
      }
    }
    .padding(.vertical, Theme.Spacing.m)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// A titled card of rows, like the parent screens use.
func investSection<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
  VStack(alignment: .leading, spacing: Theme.Spacing.m) {
    Text(title).sectionLabel().padding(.leading, Theme.Spacing.s)
    VStack(spacing: Theme.Spacing.s) { content() }
      .padding(Theme.Spacing.l)
      .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
  }
}

private struct ParentInvestView: View {
  var body: some View {
    LeaderboardView(linksToKids: true)
  }
}
