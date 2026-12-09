import SwiftUI

/// Open orders (tap × to cancel) and finished ones, newest first.
struct OrdersView: View {
  @Environment(AppModel.self) private var model
  @State private var open: [Order] = []
  @State private var done: [Order] = []
  @State private var nextBefore: Int?
  @State private var error: String?
  @State private var loaded = false
  @State private var tab: Tab = .open
  enum Tab: Hashable { case open, history }

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: Theme.Spacing.l) {
        PillSegments(options: [(Tab.open, open.isEmpty ? "Open" : "Open (\(open.count))"), (Tab.history, "History")], selection: $tab)
        ErrorText(message: error)
        if !loaded {
          ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 60)
        } else if tab == .open {
          if open.isEmpty {
            Card { EmptyState(pose: .thinking, title: "No open orders", text: "Limit and stop orders wait here until they fill.") }
          } else {
            SectionCard(nil) {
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
                .contextMenu {
                  Button("Cancel order", systemImage: "xmark.circle", role: .destructive) { Task { await cancel(o) } }
                }
                if o.id != open.last?.id { RowDivider() }
              }
            }
          }
        } else if done.isEmpty {
          Card { EmptyState(pose: .shrug, title: "No trades yet", text: "Buy your first share and it shows up here.") }
        } else {
          SectionCard(nil) {
            ForEach(done) { o in
              OrderRow(order: o)
                .onAppear { if o.id == done.last?.id { Task { await more() } } }
              if o.id != done.last?.id { RowDivider() }
            }
          }
        }
      }
      .padding(Theme.Spacing.l)
    }
    .screenBackground()
    .navigationTitle("Orders")
    .task(id: model.tradingVersion) { await load() }
    .refreshable { await load() }
  }

  private func load() async {
    guard let familyId = model.selectedFamilyId else { return }
    do {
      async let o = model.api.orders(familyId: familyId, status: "open", limit: 100)
      async let d = model.api.orders(familyId: familyId, status: "done")
      let (op, dp) = try await (o, d)
      open = op.orders
      done = dp.orders
      nextBefore = dp.nextBeforeSeq
      error = nil
      loaded = true
      if open.isEmpty && !done.isEmpty && tab == .open { tab = .history }
    } catch {
      self.error = errorMessage(error)
      loaded = true
    }
  }

  private func more() async {
    guard let familyId = model.selectedFamilyId, let before = nextBefore else { return }
    nextBefore = nil
    if let page = try? await model.api.orders(familyId: familyId, status: "done", beforeSeq: before) {
      done += page.orders
      nextBefore = page.nextBeforeSeq
    }
  }

  private func cancel(_ o: Order) async {
    guard let familyId = model.selectedFamilyId else { return }
    do {
      try await model.api.cancelOrder(familyId: familyId, orderId: o.id)
      Haptics.tap()
      await load()
    } catch {
      self.error = errorMessage(error)
    }
  }
}

/// One order: side, size, symbol, price terms and status.
struct OrderRow: View {
  let order: Order
  var name: String? = nil

  var body: some View {
    let buying = order.side == .buy || order.side == .cover
    HStack(spacing: Theme.Spacing.m) {
      IconCircle(systemName: buying ? "arrow.down.left" : "arrow.up.right", color: buying ? Theme.gain : Theme.loss)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text("\(order.side.rawValue.capitalized) \(order.symbol) · \(OrderText.size(order))").font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.text)
          if let role = order.exitRole {
            let tp = role == "take_profit"
            Text(tp ? "Auto-sell" : "Loss limit")
              .font(Theme.body(11, weight: .semibold))
              .foregroundStyle(tp ? Theme.gain : Theme.loss)
              .padding(.horizontal, 7).padding(.vertical, 2)
              .background((tp ? Theme.gain : Theme.loss).opacity(0.15), in: Capsule())
          }
        }
        Text([name, OrderText.terms(order), (order.filledAt ?? order.placedAt).formatted(date: .abbreviated, time: .shortened)]
          .compactMap { $0 }.joined(separator: " · "))
          .font(Theme.body(13)).foregroundStyle(Theme.muted).lineLimit(1)
      }
      Spacer(minLength: Theme.Spacing.s)
      Chip(text: OrderText.status(order),
           color: order.status == .filled ? Theme.gain : order.status == .open ? Theme.accentText : Theme.muted)
    }
    .padding(.vertical, Theme.Spacing.m)
    .frame(minHeight: Theme.Size.minTouch)
    .accessibilityElement(children: .combine)
  }
}

enum OrderText {
  static func size(_ o: Order) -> String {
    if let c = o.amountCents { return Money.format(c) }
    return "\(Market.qty(o.quantity)) \(o.kind == .crypto ? "coins" : "sh")"
  }

  static func terms(_ o: Order) -> String {
    if o.status == .filled { return "at \(Market.price(o.fillPrice))" + (o.fillCents.map { " · \(Money.format($0))" } ?? "") }
    switch o.type {
    case .limit: return "limit \(Market.price(o.limitPrice))"
    case .stop: return "stop \(Market.price(o.stopPrice))"
    case .market: return "market"
    }
  }

  static func status(_ o: Order) -> String {
    switch o.status {
    case .open: o.type == .market ? "Filling…" : "Open"
    case .filled: "Filled"
    case .canceled: o.cancelReason == "margin_call" ? "Margin call" : "Canceled"
    case .expired: "Expired"
    }
  }
}
