import SwiftUI

struct NotificationsView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var items: [AppNotification] = []
  @State private var loaded = false
  @State private var hasMore = true

  var body: some View {
    NavigationStack {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: Theme.Spacing.xl) {
          if loaded && items.isEmpty {
            EmptyState(pose: .sleeping, title: "All caught up",
                       text: "Payments, chores and requests show up here.", mascotSize: 120)
              .padding(.top, 60)
          } else if !loaded {
            ProgressView().tint(Theme.muted).frame(maxWidth: .infinity).padding(.top, 80)
          }
          ForEach(groups, id: \.title) { group in
            SectionCard(group.title) {
              ForEach(group.items) { n in
                NotificationRow(notification: n, style: style(n.kind))
                  .onAppear { if n.id == items.last?.id { Task { await load(more: true) } } }
                if n.id != group.items.last?.id { RowDivider() }
              }
            }
          }
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.s)
        .padding(.bottom, Theme.Spacing.xxl)
      }
      .screenBackground()
      .navigationTitle("Notifications")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text)
        }
      }
    }
    .presentationBackground(Theme.background)
    .task {
      await load(more: false)
      let hasUnread = items.contains { !$0.read } || (app.home?.unreadNotifications ?? 0) > 0
      if hasUnread, let familyId = app.selectedFamilyId {
        try? await app.api.run("mark_notifications_read", ["family_id": familyId])
        await app.refresh()
      }
    }
  }

  private func load(more: Bool) async {
    guard let familyId = app.selectedFamilyId, !more || hasMore else { return }
    let page: NotificationsPage? = try? await app.api.call("notifications", [
      "family_id": familyId, "before_seq": more ? items.last?.seq : nil, "limit": 40,
    ])
    let new = page?.items ?? []
    items = more ? items + new : new
    hasMore = new.count == 40
    loaded = true
  }

  /// Notifications bucketed by day: Today, Yesterday, This week, Earlier.
  private var groups: [(title: String, items: [AppNotification])] {
    let cal = Calendar.current
    let weekAgo = cal.date(byAdding: .day, value: -7, to: cal.startOfDay(for: .now)) ?? .distantPast
    func bucket(_ d: Date) -> String {
      if cal.isDateInToday(d) { return "Today" }
      if cal.isDateInYesterday(d) { return "Yesterday" }
      return d >= weekAgo ? "This week" : "Earlier"
    }
    var out: [(title: String, items: [AppNotification])] = []
    for n in items {
      let b = bucket(n.createdAt)
      if out.last?.title == b { out[out.count - 1].items.append(n) } else { out.append((b, [n])) }
    }
    return out
  }

  private func style(_ kind: String) -> (icon: String, color: Color) {
    switch kind {
    case "payment_received": ("arrow.down.left", Theme.gain)
    case "money_requested", "request_declined", "request_paid": ("arrow.left.arrow.right", Theme.accentText)
    case "chore_assigned", "chore_submitted", "chore_sent_back": ("checklist", Theme.violet)
    case "chore_approved": ("checkmark.seal.fill", Theme.gain)
    case "allowance_paid": ("calendar", Theme.sky)
    case "interest_paid": ("sparkles", Theme.amber)
    case "pin_locked", "pin_reset": ("lock.fill", Theme.loss)
    case "member_joined": ("person.badge.plus", Theme.pink)
    case "charged": ("minus.circle.fill", Theme.loss)
    case "order_filled": ("chart.line.uptrend.xyaxis", Theme.gain)
    case "order_canceled", "order_expired": ("xmark.circle.fill", Theme.muted)
    case "store_receipt", "store_handed_over": ("bag.fill", Theme.pink)
    default: ("bell.fill", Theme.accentText)
    }
  }
}

private struct NotificationRow: View {
  let notification: AppNotification
  let style: (icon: String, color: Color)

  var body: some View {
    let n = notification
    HStack(alignment: .top, spacing: Theme.Spacing.m) {
      IconCircle(systemName: style.icon, color: style.color)
      VStack(alignment: .leading, spacing: 3) {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
          Text(n.title).font(Theme.body(15, weight: n.read ? .medium : .semibold)).foregroundStyle(Theme.text)
          Spacer(minLength: 0)
          Text(n.createdAt.formatted(Calendar.current.isDateInToday(n.createdAt)
                                     ? .dateTime.hour().minute()
                                     : .dateTime.month(.abbreviated).day()))
            .font(Theme.body(12, weight: .medium)).foregroundStyle(Theme.muted).monospacedDigit()
        }
        Text(n.body).font(Theme.body(14)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
      }
      if !n.read {
        Circle().fill(Theme.accent).frame(width: 8, height: 8).padding(.top, 6)
          .accessibilityLabel("Unread")
      }
    }
    .padding(.vertical, Theme.Spacing.m)
    .accessibilityElement(children: .combine)
  }
}
