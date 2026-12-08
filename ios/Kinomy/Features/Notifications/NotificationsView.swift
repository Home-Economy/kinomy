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
        LazyVStack(alignment: .leading, spacing: 0) {
          if loaded && items.isEmpty {
            VStack(spacing: Theme.Spacing.m) {
              Mascot(pose: .sleeping, size: 100)
              Text("All caught up").font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
            }
            .frame(maxWidth: .infinity).padding(.top, 80)
          }
          ForEach(items) { n in
            HStack(alignment: .top, spacing: Theme.Spacing.m) {
              IconCircle(systemName: icon(n.kind))
              VStack(alignment: .leading, spacing: 2) {
                Text(n.title).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                Text(n.body).font(Theme.body(14)).foregroundStyle(Theme.muted)
                Text(n.createdAt.formatted(.relative(presentation: .named)))
                  .font(Theme.body(12)).foregroundStyle(Theme.muted)
              }
              Spacer()
              if !n.read { Circle().fill(Theme.accent).frame(width: 8, height: 8).padding(.top, 6) }
            }
            .padding(.vertical, Theme.Spacing.m)
            .onAppear { if n.id == items.last?.id { Task { await load(more: true) } } }
          }
        }
        .padding(.horizontal, Theme.Spacing.l)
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

  private func icon(_ kind: String) -> String {
    switch kind {
    case "payment_received": "arrow.down.left"
    case "money_requested", "request_declined", "request_paid": "arrow.left.arrow.right"
    case "chore_assigned", "chore_submitted", "chore_approved", "chore_sent_back": "checklist"
    case "allowance_paid": "calendar"
    case "interest_paid": "percent"
    case "pin_locked", "pin_reset": "lock.fill"
    case "member_joined": "person.badge.plus"
    case "charged": "minus.circle.fill"
    default: "bell.fill"
    }
  }
}
