import SwiftUI

/// A parent's view of one kid's investing: trading and shorting switches, the
/// investing limit, the portfolio, and open orders (swipe to cancel).
struct KidInvestingView: View {
  @Environment(AppModel.self) private var app
  let kidId: String
  let name: String
  @State private var portfolio: Portfolio?
  @State private var cap: Double = 0
  @State private var error: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        if let p = portfolio {
          VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Investing").sectionLabel()
            Text(Money.format(p.valueCents))
              .font(Theme.display(40)).tracking(Theme.displayTracking(40)).monospacedDigit().foregroundStyle(Theme.text)
            Text("\(Money.signed(p.dayChangeCents)) today").font(Theme.body(15, weight: .semibold)).foregroundStyle(Market.tone(p.dayChangeCents))
          }
          PortfolioChart(kidId: kidId)
          controls(p)
          ErrorText(message: error)
          positions(p)
          orders(p)
        } else if let error {
          ErrorText(message: error)
        } else {
          ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 80)
        }
      }
      .padding(Theme.Spacing.l)
    }
    .screenBackground()
    .navigationTitle(name)
    .navigationBarTitleDisplayMode(.inline)
    .livePrices(portfolio?.positions.map(\.symbol) ?? [])
    .task(id: app.tradingVersion) { await load() }
  }

  private func controls(_ p: Portfolio) -> some View {
    investSection("Controls") {
      Toggle(isOn: Binding(get: { p.controls.tradingEnabled }, set: { v in Task { await save(trading: v) } })) {
        ListRow(icon: "chart.line.uptrend.xyaxis", title: "Trading", subtitle: "Off cancels open buys; they can still sell")
      }
      .tint(Theme.accent)
      Toggle(isOn: Binding(get: { p.controls.shortingEnabled }, set: { v in Task { await save(shorting: v) } })) {
        ListRow(icon: "arrow.down.right", title: "Shorting", subtitle: "Betting a stock goes down")
      }
      .tint(Theme.accent)
      VStack(alignment: .leading, spacing: Theme.Spacing.s) {
        HStack {
          Text("Investing limit").font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
          Spacer()
          Text("\(Int(cap))%").font(Theme.body(16, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.accentText)
        }
        Slider(value: $cap, in: 0...100, step: 5) { editing in
          if !editing, Int(cap) != p.controls.investingCapPct { Task { await save(cap: Int(cap)) } }
        }
        .tint(Theme.accent)
        .accessibilityLabel("Investing limit percent")
        Text("Of all their money. Now \(Money.format(p.investedCents)) of \(Money.format(p.capCents)).")
          .font(Theme.body(13)).foregroundStyle(Theme.muted)
      }
    }
  }

  @ViewBuilder private func positions(_ p: Portfolio) -> some View {
    investSection("Holdings") {
      if p.positions.isEmpty { Text("No positions yet.").font(Theme.body(15)).foregroundStyle(Theme.muted) }
      ForEach(p.positions) { pos in
        let live = Market.live(pos, price: app.realtime.price(for: pos.symbol)?.price)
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
      }
    }
  }

  @ViewBuilder private func orders(_ p: Portfolio) -> some View {
    let all = p.orders ?? []
    let open = all.filter { $0.status == .open }
    if !open.isEmpty {
      investSection("Open orders") {
        ForEach(open) { o in
          HStack {
            OrderRow(order: o)
            Button { Task { await cancel(o) } } label: { Image(systemName: "xmark.circle.fill") }
              .foregroundStyle(Theme.muted).accessibilityLabel("Cancel \(o.symbol) order")
          }
        }
      }
    }
    let recent = all.filter { $0.status != .open }.prefix(10)
    if !recent.isEmpty {
      investSection("Recent trades") {
        ForEach(Array(recent)) { OrderRow(order: $0) }
      }
    }
  }

  private func load() async {
    guard let familyId = app.selectedFamilyId else { return }
    do {
      let p = try await app.api.kidPortfolio(familyId: familyId, kidId: kidId)
      if portfolio == nil { cap = Double(p.controls.investingCapPct) }
      portfolio = p
      error = nil
    } catch {
      self.error = errorMessage(error)
    }
  }

  private func save(trading: Bool? = nil, shorting: Bool? = nil, cap: Int? = nil) async {
    guard let familyId = app.selectedFamilyId else { return }
    do {
      _ = try await app.api.setTradingControls(familyId: familyId, kidId: kidId, tradingEnabled: trading,
                                               shortingEnabled: shorting, investingCapPct: cap)
      Haptics.tap()
      error = nil
      await load()
    } catch {
      self.error = errorMessage(error)
      if let p = portfolio { self.cap = Double(p.controls.investingCapPct) }
    }
  }

  private func cancel(_ o: Order) async {
    guard let familyId = app.selectedFamilyId else { return }
    do {
      try await app.api.cancelOrder(familyId: familyId, orderId: o.id)
      Haptics.tap()
      await load()
    } catch {
      self.error = errorMessage(error)
    }
  }
}
