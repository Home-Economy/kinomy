import SwiftUI

/// The parent's store: what to hand over, the items, sales and cards, and the register.
struct ParentStoreView: View {
  @Environment(AppModel.self) private var app
  let model: StoreModel
  @State private var section: Section = .handOver
  @State private var editing: EditTarget?
  @State private var openSale: StoreSale?
  @State private var register = false
  @State private var error: String?

  enum Section: String, CaseIterable { case handOver = "Hand over", items = "Items", sales = "Sales", cards = "Cards" }
  enum EditTarget: Identifiable {
    case new, item(StoreItem)
    var id: String { if case .item(let i) = self { i.itemId } else { "new" } }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        HStack {
          Text("Store").screenTitle()
          Spacer()
          Button { register = true } label: {
            Label("Register", systemImage: "storefront.fill").font(Theme.body(15, weight: .semibold))
              .foregroundStyle(Theme.onAccent).padding(.horizontal, Theme.Spacing.l)
              .frame(minHeight: Theme.Size.minTouch).background(Theme.accent, in: Capsule())
          }
          .accessibilityLabel("Open register")
        }
        .padding(.top, Theme.Spacing.s)

        Picker("Section", selection: $section) {
          ForEach(Section.allCases, id: \.self) { s in
            Text(s == .handOver && (model.data?.toHandOver.count ?? 0) > 0 ? "\(s.rawValue) (\(model.data!.toHandOver.count))" : s.rawValue).tag(s)
          }
        }
        .pickerStyle(.segmented)

        ErrorText(message: error ?? model.error)
        if let data = model.data {
          switch section {
          case .handOver: handOver(data.toHandOver)
          case .items: items(data.items)
          case .sales: SalesSection()
          case .cards: CardsSection(cards: data.cards) { await model.load(app) }
          }
        } else if model.error == nil {
          ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 80)
        }
      }
      .padding(.horizontal, Theme.Spacing.l)
      .padding(.bottom, Theme.Spacing.xxl)
    }
    .refreshable { await model.load(app) }
    .screenBackground()
    .toolbar(.hidden, for: .navigationBar)
    .sheet(item: $editing, onDismiss: { Task { await model.load(app) } }) { target in
      switch target {
      case .new: ItemEditorView(item: nil)
      case .item(let item): ItemEditorView(item: item)
      }
    }
    .sheet(item: $openSale, onDismiss: { Task { await model.load(app) } }) { SaleDetailView(sale: $0) }
    .fullScreenCover(isPresented: $register, onDismiss: { Task { await model.load(app) } }) { RegisterView() }
  }

  @ViewBuilder private func handOver(_ sales: [StoreSale]) -> some View {
    if sales.isEmpty {
      EmptyCard(title: "All handed over", text: "When a kid buys something on their phone, it waits here until you give it to them.")
    } else {
      ListCard {
        ForEach(sales) { sale in
          SaleRow(sale: sale, subtitle: "\(sale.kid.displayName) · \(Money.format(sale.totalCents)) · \((sale.paidAt ?? sale.createdAt).formatted(.relative(presentation: .named)))") {
            AsyncPillButton(title: "Handed over") { await markHandedOver(sale) }.frame(width: 140)
          }
          .listRow()
          .onTapGesture { openSale = sale }
        }
      }
    }
  }

  @ViewBuilder private func items(_ items: [StoreItem]) -> some View {
    Button { editing = .new } label: { Label("Add an item", systemImage: "plus") }.buttonStyle(.pillSecondary)
    if items.isEmpty {
      EmptyCard(title: "Nothing for sale yet", text: "Add treats, screen time or privileges, and price them in kinomy dollars.")
    } else {
      ListCard {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
          HStack(spacing: Theme.Spacing.m) {
            Button { editing = .item(item) } label: {
              HStack(spacing: Theme.Spacing.m) {
                ItemArt(item: item, emojiSize: 26).frame(width: 48, height: 48)
                  .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                  Text(item.name).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                  Text([Money.format(item.priceCents),
                        item.stock.map { $0 == 0 ? "Sold out" : "\($0) left" } ?? "Unlimited",
                        item.kidCanBuy ? nil : "Register only"].compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.body(13)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
              Button("Move up", systemImage: "arrow.up") { Task { await move(items, index, -1) } }.disabled(index == 0)
              Button("Move down", systemImage: "arrow.down") { Task { await move(items, index, 1) } }.disabled(index == items.count - 1)
            } label: {
              Image(systemName: "arrow.up.arrow.down").foregroundStyle(Theme.muted)
                .frame(width: Theme.Size.minTouch, height: Theme.Size.minTouch)
            }
            .accessibilityLabel("Reorder \(item.name)")
          }
          .listRow()
        }
      }
    }
  }

  private func markHandedOver(_ sale: StoreSale) async {
    guard let familyId = app.selectedFamilyId else { return }
    do {
      try await app.api.run("mark_handed_over", ["family_id": familyId, "sale_id": sale.saleId])
      Haptics.success()
      await model.load(app)
      await app.refresh()
    } catch {
      self.error = errorMessage(error)
    }
  }

  private func move(_ items: [StoreItem], _ index: Int, _ delta: Int) async {
    guard let familyId = app.selectedFamilyId else { return }
    var ids = items.map(\.itemId)
    ids.swapAt(index, index + delta)
    do {
      try await app.api.run("reorder_store_items", ["family_id": familyId, "item_ids": ids])
      await model.load(app)
    } catch {
      self.error = errorMessage(error)
    }
  }
}

/// Rows in one rounded card. Each row pads itself (see .listRow()).
struct ListCard<Content: View>: View {
  @ViewBuilder var content: Content
  var body: some View {
    VStack(spacing: 0) { content }
      .padding(.vertical, Theme.Spacing.s)
      .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
  }
}

extension View {
  /// A row inside a ListCard: padded, with a hairline under it.
  func listRow() -> some View {
    padding(.horizontal, Theme.Spacing.l)
      .padding(.vertical, Theme.Spacing.s)
      .overlay(alignment: .bottom) { Rectangle().fill(Theme.divider).frame(height: 1).padding(.leading, 68) }
  }
}

struct EmptyCard: View {
  let title: String
  let text: String
  var body: some View {
    Card {
      VStack(spacing: Theme.Spacing.m) {
        Mascot(pose: .sleeping, size: 80)
        Text(title).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
        Text(text).font(Theme.body(14)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
      }
      .frame(maxWidth: .infinity)
    }
  }
}

/// One sale for a parent: lines, how it was paid; hand it over or refund it.
struct SaleDetailView: View {
  @Environment(AppModel.self) private var app
  @Environment(PinCoordinator.self) private var pins
  @Environment(\.dismiss) private var dismiss
  @State var sale: StoreSale
  @State private var error: String?
  @State private var refundKey = APIClient.newIdempotencyKey()

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
          BalanceText(cents: sale.totalCents, size: 44)
          Text("\(sale.status.label) · \(sale.methodLabel)").font(Theme.body(15)).foregroundStyle(Theme.muted)
          VStack(spacing: 0) {
            ForEach(Array(sale.lines.enumerated()), id: \.offset) { _, line in
              HStack {
                LineArt(icon: line.icon, emoji: line.emoji).frame(width: 28)
                Text(line.quantity > 1 ? "\(line.name) ×\(line.quantity)" : line.name)
                  .font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
                Spacer()
                Text(Money.format(line.unitPriceCents * line.quantity)).font(Theme.body(16)).monospacedDigit().foregroundStyle(Theme.text)
              }
              .padding(.vertical, Theme.Spacing.m)
            }
          }
          .padding(.horizontal, Theme.Spacing.l)
          .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
          if let paid = sale.paidAt {
            Text("Paid \(paid.formatted(date: .abbreviated, time: .shortened))").font(Theme.body(14)).foregroundStyle(Theme.muted)
          }
          ErrorText(message: error)
          if sale.status == .toHandOver {
            AsyncPillButton(title: "Handed over") { await handOver() }
          }
          if sale.status == .toHandOver || sale.status == .handedOver {
            AsyncPillButton(title: "Refund \(Money.format(sale.totalCents))", style: .pillDestructive) { await refund() }
          }
        }
        .padding(Theme.Spacing.xl)
      }
      .screenBackground()
      .navigationTitle(sale.kid.displayName)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text).accessibilityLabel("Close")
        }
      }
    }
    .pinHost()
    .presentationBackground(Theme.background)
  }

  private func handOver() async {
    guard let familyId = app.selectedFamilyId else { return }
    error = nil
    do {
      let r: SaleResult = try await app.api.call("mark_handed_over", ["family_id": familyId, "sale_id": sale.saleId])
      withAnimation(.snappy) { sale = r.sale }
      Haptics.success()
      await app.refresh()
    } catch {
      self.error = errorMessage(error)
    }
  }

  private func refund() async {
    guard let familyId = app.selectedFamilyId, let me = app.current else { return }
    error = nil
    do {
      let r: SaleResult? = try await pins.withPin(membershipId: me.membershipId,
                                                  title: "Refund \(Money.format(sale.totalCents)) to \(sale.kid.displayName)") { pin in
        try await app.api.call("refund_sale", ["family_id": familyId, "sale_id": sale.saleId, "pin": pin, "idempotency_key": refundKey])
      }
      guard let r else { return }
      withAnimation(.snappy) { sale = r.sale }
      Haptics.success()
      await app.refresh()
    } catch {
      self.error = errorMessage(error)
    }
  }
}
