import SwiftUI

/// The kid's shop: what they can buy from their phone, and their orders.
struct ShopView: View {
  @Environment(AppModel.self) private var app
  let model: StoreModel
  @State private var buying: StoreItem?

  private let columns = [GridItem(.flexible(), spacing: Theme.Spacing.m), GridItem(.flexible(), spacing: Theme.Spacing.m)]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        HStack(alignment: .center) {
          Text("Store").screenTitle()
          Spacer()
          if let cash = app.home?.balances.cashCents {
            HStack(spacing: 6) {
              Image(systemName: "banknote.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.gain)
              Text(Money.format(cash)).font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.text).monospacedDigit()
            }
            .padding(.horizontal, Theme.Spacing.m).padding(.vertical, 7)
            .background(Theme.surface, in: Capsule())
            .accessibilityLabel("Cash \(Money.format(cash))")
          }
        }
        .padding(.top, Theme.Spacing.s)

        if let data = model.data {
          if data.items.isEmpty {
            Card { EmptyState(pose: .shrug, title: "The store is empty", text: "Ask a parent to add something to buy.") }
          } else {
            LazyVGrid(columns: columns, spacing: Theme.Spacing.m) {
              ForEach(data.items) { item in
                ItemTile(item: item) { buying = item }
              }
            }
          }
          if !data.myOrders.isEmpty {
            Text("Your orders").sectionLabel().padding(.leading, Theme.Spacing.s).padding(.top, Theme.Spacing.m)
            ListCard {
              ForEach(data.myOrders) { sale in SaleRow(sale: sale).listRow() }
            }
          }
        } else if model.error == nil {
          ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 80)
        }
        ErrorText(message: model.error)
      }
      .padding(.horizontal, Theme.Spacing.l)
      .padding(.bottom, Theme.Spacing.xxl)
    }
    .refreshable { await model.load(app) }
    .screenBackground()
    .toolbar(.hidden, for: .navigationBar)
    .sheet(item: $buying, onDismiss: { Task { await model.load(app) } }) { item in
      BuySheet(item: item)
    }
  }
}

/// Buy one item: charged now, a parent hands it over.
struct BuySheet: View {
  @State var item: StoreItem
  @Environment(AppModel.self) private var app
  @Environment(PinCoordinator.self) private var pins
  @Environment(\.dismiss) private var dismiss
  @State private var quantity = 1
  @State private var sale: StoreSale?
  @State private var error: String?
  /// One key per intent; a new quantity is a new intent.
  @State private var key = APIClient.newIdempotencyKey()

  private var total: Int { item.priceCents * quantity }
  private var maxQuantity: Int { min(10, item.stock ?? 10) }
  private var cash: Int { app.home?.balances.cashCents ?? 0 }
  private var frozen: Bool { app.home?.me.frozen ?? false }

  var body: some View {
    NavigationStack {
      ScrollView {
        if let sale {
          StoreReceipt(sale: sale, title: "You paid", note: "Ask a parent for it. It's on their hand-over list.")
            .padding(.top, Theme.Spacing.xxl)
            .padding(Theme.Spacing.xl)
        } else {
          VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            Color.clear.aspectRatio(4 / 3, contentMode: .fit)
              .overlay { ItemArt(item: item, emojiSize: 96) }
              .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            Text(item.name).screenTitle()
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text("\(Money.format(item.priceCents)) each").font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
                if let stock = item.stock { Text("\(stock) left").font(Theme.body(14)).foregroundStyle(Theme.muted) }
              }
              Spacer()
              Stepper("Quantity \(quantity)", value: $quantity, in: 1...max(1, maxQuantity))
                .labelsHidden()
              Text("\(quantity)").font(Theme.body(20, weight: .semibold)).monospacedDigit().frame(minWidth: 28)
                .foregroundStyle(Theme.text)
            }
            ErrorText(message: error)
            if total > cash {
              Text("You have \(Money.format(cash)).").font(Theme.body(14)).foregroundStyle(Theme.muted)
            } else if frozen {
              Text("Your wallet is frozen.").font(Theme.body(14)).foregroundStyle(Theme.muted)
            }
          }
          .padding(Theme.Spacing.xl)
        }
      }
      .safeAreaInset(edge: .bottom) {
        Group {
          if sale != nil {
            Button("Done") { dismiss() }.buttonStyle(.pill)
          } else {
            AsyncPillButton(title: "Buy for \(Money.format(total))") { await buy() }
              .disabled(total > cash || frozen)
          }
        }
        .padding(.horizontal, Theme.Spacing.xl).padding(.bottom, Theme.Spacing.l)
        .background(Theme.background)
      }
      .screenBackground()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text).accessibilityLabel("Close")
        }
      }
    }
    .onChange(of: quantity) { _, _ in key = APIClient.newIdempotencyKey(); Haptics.tap() }
    .pinHost()
    .presentationBackground(Theme.background)
  }

  private func buy() async {
    guard let familyId = app.selectedFamilyId, let me = app.current else { return }
    error = nil
    do {
      let result: SaleResult? = try await pins.withPin(
        membershipId: me.membershipId,
        title: "Buy \(item.name)\(quantity > 1 ? " ×\(quantity)" : "") for \(Money.format(total))"
      ) { pin in
        try await app.api.call("buy_item", [
          "family_id": familyId, "item_id": item.itemId, "quantity": quantity,
          "expected_price_cents": item.priceCents, "pin": pin, "idempotency_key": key,
        ])
      }
      guard let result else { return }
      withAnimation(.snappy) { sale = result.sale }
      await app.refresh()
    } catch {
      self.error = errorMessage(error)
      Haptics.error()
      // The item changed since the sheet opened: show it as it is now.
      if let code = (error as? APIError)?.code, ["price_changed", "out_of_stock"].contains(code),
         let snapshot: StoreSnapshot = try? await app.api.call("store", ["family_id": familyId]),
         let fresh = snapshot.items.first(where: { $0.itemId == item.itemId }) {
        item = fresh
        quantity = min(quantity, max(1, min(10, fresh.stock ?? 10)))
      }
    }
  }
}
