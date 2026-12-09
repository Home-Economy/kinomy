import SwiftUI

/// Every paid sale, newest first, with today's total; filter by kid.
struct SalesSection: View {
  @Environment(AppModel.self) private var app
  @State private var kidId: String?
  @State private var page: SalesPage?
  @State private var hasMore = false
  @State private var open: StoreSale?
  @State private var error: String?
  private let pageSize = 30

  private var kids: [MemberCard] { (app.home?.members ?? []).filter { $0.role == .kid } }

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
      HStack(spacing: Theme.Spacing.m) {
        if let page {
          HStack(spacing: Theme.Spacing.m) {
            IconCircle(systemName: "chart.bar.fill", color: Theme.gain)
            VStack(alignment: .leading, spacing: 0) {
              Text("Sold today").font(Theme.body(13, weight: .medium)).foregroundStyle(Theme.muted)
              Text(Money.format(page.todayCents)).font(Theme.display(22)).tracking(Theme.displayTracking(22))
                .foregroundStyle(Theme.text).monospacedDigit()
            }
          }
        }
        Spacer()
        if kids.count > 1 {
          Picker("Kid", selection: $kidId) {
            Text("Everyone").tag(String?.none)
            ForEach(kids) { Text($0.displayName).tag(Optional($0.membershipId)) }
          }
          .tint(Theme.accentText)
          .padding(.horizontal, Theme.Spacing.xs)
          .background(Theme.surface2, in: Capsule())
        }
      }
      .padding(Theme.Spacing.l)
      .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
      ErrorText(message: error)
      if let page {
        if page.items.isEmpty {
          EmptyCard(title: "No sales yet", text: "Sales from the shop and the register show up here.")
        } else {
          ListCard {
            ForEach(page.items) { sale in
              SaleRow(sale: sale, subtitle: "\(sale.kid.displayName) · \(sale.status == .refunded ? sale.status.label : sale.methodLabel) · \((sale.paidAt ?? sale.createdAt).formatted(.relative(presentation: .named)))")
                .listRow()
                .onTapGesture { open = sale }
                .onAppear { if sale.id == page.items.last?.id, hasMore { Task { await loadMore() } } }
            }
          }
        }
      } else {
        ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 40)
      }
    }
    .task(id: "\(kidId ?? "all")-\(app.storeVersion)") { await load() }
    .sheet(item: $open, onDismiss: { Task { await load() } }) { SaleDetailView(sale: $0) }
  }

  private func load() async {
    guard let familyId = app.selectedFamilyId else { return }
    do {
      let r: SalesPage = try await app.api.call("sales", ["family_id": familyId, "kid_id": kidId, "limit": pageSize])
      page = r
      hasMore = r.items.count == pageSize
      error = nil
    } catch {
      self.error = errorMessage(error)
    }
  }

  private func loadMore() async {
    guard let familyId = app.selectedFamilyId, let current = page, let last = current.items.last else { return }
    hasMore = false
    guard let r: SalesPage = try? await app.api.call("sales", [
      "family_id": familyId, "kid_id": kidId, "before_seq": last.seq, "limit": pageSize,
    ]) else { return }
    page = SalesPage(items: current.items + r.items, todayCents: current.todayCents)
    hasMore = r.items.count == pageSize
  }
}
