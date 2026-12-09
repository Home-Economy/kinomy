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
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
              Text("\(name)'s portfolio").sectionLabel()
              Text(Money.format(p.valueCents))
                .font(Theme.display(40)).tracking(Theme.displayTracking(40)).monospacedDigit().foregroundStyle(Theme.text)
              Text("\(Money.signed(p.dayChangeCents)) today").font(Theme.body(15, weight: .semibold)).foregroundStyle(Market.tone(p.dayChangeCents))
            }
            Spacer()
            Chip(text: p.controls.tradingEnabled ? "Trading on" : "Trading off",
                 icon: p.controls.tradingEnabled ? "checkmark" : "pause.fill",
                 color: p.controls.tradingEnabled ? Theme.gain : Theme.muted)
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
    SectionCard("Controls") {
      Toggle(isOn: Binding(get: { p.controls.tradingEnabled }, set: { v in Task { await save(trading: v) } })) {
        toggleLabel("chart.line.uptrend.xyaxis", Theme.gain, "Trading", "Off cancels open buys; they can still sell")
      }
      .tint(Theme.accent)
      .padding(.vertical, Theme.Spacing.m)
      RowDivider()
      Toggle(isOn: Binding(get: { p.controls.shortingEnabled }, set: { v in Task { await save(shorting: v) } })) {
        toggleLabel("arrow.down.right", Theme.loss, "Shorting", "Betting a stock goes down")
      }
      .tint(Theme.accent)
      .padding(.vertical, Theme.Spacing.m)
      RowDivider()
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
      .padding(.vertical, Theme.Spacing.m)
    }
  }

  private func toggleLabel(_ icon: String, _ color: Color, _ title: String, _ subtitle: String) -> some View {
    HStack(spacing: Theme.Spacing.m) {
      IconCircle(systemName: icon, color: color)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
        Text(subtitle).font(Theme.body(13)).foregroundStyle(Theme.muted)
      }
    }
  }

  @ViewBuilder private func positions(_ p: Portfolio) -> some View {
    SectionCard("Holdings") {
      if p.positions.isEmpty {
        EmptyState(pose: .thinking, title: "No positions yet", text: "\(name) hasn't bought anything.", mascotSize: 72)
      }
      ForEach(p.positions) { pos in
        HoldingRow(position: pos)
        if pos.id != p.positions.last?.id { RowDivider() }
      }
    }
  }

  @ViewBuilder private func orders(_ p: Portfolio) -> some View {
    let all = p.orders ?? []
    let open = all.filter { $0.status == .open }
    if !open.isEmpty {
      SectionCard("Open orders") {
        ForEach(open) { o in
          HStack(spacing: Theme.Spacing.s) {
            OrderRow(order: o)
            Button { Task { await cancel(o) } } label: {
              Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.loss)
                .frame(width: 30, height: 30).background(Theme.loss.opacity(0.14), in: Circle())
                .frame(width: Theme.Size.minTouch, height: Theme.Size.minTouch)
            }
            .accessibilityLabel("Cancel \(o.symbol) order")
          }
          if o.id != open.last?.id { RowDivider() }
        }
      }
    }
    let recent = Array(all.filter { $0.status != .open }.prefix(10))
    if !recent.isEmpty {
      SectionCard("Recent trades") {
        ForEach(recent) { o in
          OrderRow(order: o)
          if o.id != recent.last?.id { RowDivider() }
        }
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
