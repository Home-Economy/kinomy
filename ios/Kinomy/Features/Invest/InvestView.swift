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
          Card(padding: Theme.Spacing.l) {
            HStack {
              Text("Buying power").font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
              Spacer()
              Text(Money.format(portfolio.buyingPowerCents)).font(Theme.body(16, weight: .semibold)).monospacedDigit()
            }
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
      Label(note, systemImage: "info.circle")
        .font(Theme.body(14, weight: .medium)).foregroundStyle(Theme.caramel)
    }
  }

  @ViewBuilder private func holdings(_ p: Portfolio) -> some View {
    if !p.positions.isEmpty {
      investSection("Holdings") {
        ForEach(p.positions) { pos in
          let live = Market.live(pos, price: model.realtime.price(for: pos.symbol)?.price)
          NavigationLink { InstrumentView(symbol: pos.symbol) } label: {
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(pos.symbol + (pos.isShort ? " · Short" : "")).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                Text("\(Market.qty(pos.quantity)) \(pos.kind == .crypto ? "coins" : "shares")").font(Theme.body(13)).foregroundStyle(Theme.muted)
              }
              Spacer()
              VStack(alignment: .trailing, spacing: 2) {
                Text(Money.format(live.value)).font(Theme.body(16, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text)
                Text(Money.signed(live.gain)).font(Theme.body(13, weight: .medium)).monospacedDigit().foregroundStyle(Market.tone(live.gain))
              }
            }
            .frame(minHeight: Theme.Size.minTouch)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  private var watchlistSection: some View {
    investSection("Watchlist") {
      if watchlist.isEmpty {
        NavigationLink { SearchView() } label: {
          ListRow(icon: "star", title: "Find stocks and crypto", subtitle: "Tap the star on one to watch it")
        }
        .buttonStyle(.plain)
      }
      ForEach(watchlist) { q in
        NavigationLink { InstrumentView(symbol: q.symbol) } label: {
          QuoteRowView(symbol: q.symbol, name: q.name, price: q.price, prevClose: q.prevClose)
        }
        .buttonStyle(.plain)
      }
    }
  }

  private var links: some View {
    investSection("More") {
      NavigationLink { OrdersView() } label: {
        ListRow(icon: "list.bullet.rectangle", title: "Orders") { Image(systemName: "chevron.right").foregroundStyle(Theme.muted) }
      }
      .buttonStyle(.plain)
      NavigationLink { LeaderboardView() } label: {
        ListRow(icon: "trophy", title: "Leaderboard") { Image(systemName: "chevron.right").foregroundStyle(Theme.muted) }
      }
      .buttonStyle(.plain)
    }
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
