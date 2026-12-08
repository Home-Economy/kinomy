import SwiftUI

/// Open orders (swipe to cancel) and finished ones, newest first.
struct OrdersView: View {
  @Environment(AppModel.self) private var model
  @State private var open: [Order] = []
  @State private var done: [Order] = []
  @State private var nextBefore: Int?
  @State private var error: String?

  var body: some View {
    List {
      if let error { ErrorText(message: error).listRowBackground(Theme.background) }
      Section("Open") {
        if open.isEmpty { Text("No open orders.").foregroundStyle(Theme.muted) }
        ForEach(open) { o in
          OrderRow(order: o)
            .swipeActions {
              Button("Cancel", role: .destructive) { Task { await cancel(o) } }
            }
        }
      }
      .listRowBackground(Theme.surface)
      Section("History") {
        if done.isEmpty { Text("No trades yet.").foregroundStyle(Theme.muted) }
        ForEach(done) { o in
          OrderRow(order: o)
            .onAppear { if o.id == done.last?.id { Task { await more() } } }
        }
      }
      .listRowBackground(Theme.surface)
    }
    .scrollContentBackground(.hidden)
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
    } catch {
      self.error = errorMessage(error)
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
    HStack(spacing: Theme.Spacing.m) {
      Text(order.side.rawValue.capitalized)
        .font(Theme.body(14, weight: .semibold))
        .foregroundStyle(order.side == .buy || order.side == .cover ? Theme.gain : Theme.loss)
        .frame(width: 48, alignment: .leading)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text("\(order.symbol) · \(OrderText.size(order))").font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.text)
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
      Text(OrderText.status(order)).font(Theme.body(13, weight: .semibold))
        .foregroundStyle(order.status == .filled ? Theme.gain : order.status == .open ? Theme.accentText : Theme.muted)
    }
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
