import SwiftUI

/// Shows a one-time QR invite. Kid codes last 10 minutes; parent codes 7 days.
struct InviteView: View {
  /// Set to lock the screen to one kind (Kids → + shows a kid invite).
  var fixedKind: String?
  @Environment(AppModel.self) private var app
  @State private var kind = "kid"
  @State private var invite: Invite?
  @State private var error: String?
  @State private var refreshing = false

  var body: some View {
    ScrollView {
      VStack(spacing: Theme.Spacing.xl) {
        if fixedKind == nil {
          Picker("Who", selection: $kind) {
            Text("Kid").tag("kid")
            Text("Parent").tag("parent")
          }
          .pickerStyle(.segmented)
        } else {
          Text("Add a kid").screenTitle().frame(maxWidth: .infinity, alignment: .leading)
        }

        if let invite {
          VStack(spacing: Theme.Spacing.l) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
              let left = invite.expiresAt.timeIntervalSince(ctx.date)
              VStack(spacing: Theme.Spacing.l) {
                QRCodeImage(value: InviteLink.url(token: invite.token))
                  .padding(Theme.Spacing.l)
                  .background(Color.white, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                  .frame(maxWidth: 280)
                  .opacity(left > 0 ? 1 : 0.2)
                  .blur(radius: left > 0 ? 0 : 4)
                Text(left > 0 ? "Expires \(invite.expiresAt.formatted(.relative(presentation: .numeric)))"
                     : refreshing ? "Getting a new code…" : "Expired")
                  .font(Theme.body(15, weight: .medium))
                  .foregroundStyle(left > 0 || refreshing ? Theme.muted : Theme.loss)
              }
            }
            Text(kind == "kid"
                 ? "On your kid's phone: open kinomy, tap “I'm a kid: scan”, and scan this. They pick their name, $handle and PIN. Already have kinomy? They use Join with a code. Works once."
                 : "Send this to the other parent. It works once.")
              .font(Theme.body(15)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            if kind == "parent" {
              ShareLink(item: InviteLink.url(token: invite.token)) { Label("Share link", systemImage: "square.and.arrow.up") }
                .buttonStyle(.pillSecondary)
            }
          }
        } else {
          Mascot(pose: .waving, size: 120)
        }
        AsyncPillButton(title: invite == nil ? "Create code" : "New code") { await create() }
        ErrorText(message: error)
      }
      .padding(Theme.Spacing.xl)
    }
    .screenBackground()
    .navigationTitle("Invite")
    .navigationBarTitleDisplayMode(.inline)
    .onChange(of: kind) { _, _ in invite = nil }
    // Swap an expired code for a fresh one, once per code: if that fails, it stays expired and says so.
    .task(id: invite?.inviteId) {
      guard let current = invite else { return }
      try? await Task.sleep(for: .seconds(max(0, current.expiresAt.timeIntervalSinceNow)))
      guard !Task.isCancelled, invite?.inviteId == current.inviteId else { return }
      refreshing = true
      await create(quiet: true)
      refreshing = false
    }
    .task {
      if let fixedKind {
        kind = fixedKind
        if invite == nil { await create() }
      }
    }
  }

  private func create(quiet: Bool = false) async {
    error = nil
    let requested = kind
    do {
      let fresh = try await app.api.call("create_invite", ["family_id": app.selectedFamilyId, "kind": requested], as: Invite.self)
      // The parent may have switched Kid/Parent while this was in flight.
      guard requested == kind else { return }
      invite = fresh
      if !quiet { Haptics.success() }
    } catch {
      self.error = errorMessage(error)
    }
  }
}

struct FamilySettingsView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var ratePercent = ""
  @State private var error: String?

  var body: some View {
    FormScreen(title: "Family settings", actionTitle: "Save", actionEnabled: !name.trimmed.isEmpty && bps != nil, error: $error) {
      try await app.api.run("update_family", [
        "family_id": app.selectedFamilyId, "name": name.trimmed,
        "timezone": app.home?.family.timezone, "savings_rate_bps": bps,
      ])
      Haptics.success()
      await app.refreshFamilyMetadata()
      dismiss()
    } fields: {
      LabeledField("Family name", text: $name)
      LabeledField("Savings interest (% a year)", text: $ratePercent, prompt: "5", keyboard: .decimalPad)
      Text("Interest is pretend money from the family bank, paid monthly into each kid's Savings.")
        .font(Theme.body(13)).foregroundStyle(Theme.muted)
    }
    .onAppear {
      name = app.home?.family.name ?? ""
      ratePercent = app.home.map { String(format: "%g", Double($0.family.savingsRateBps) / 100) } ?? ""
    }
  }

  /// "5.25" → 525 basis points, without floating point. Max 100%.
  private var bps: Int? {
    let text = ratePercent.trimmed
    guard text.range(of: #"^\d{1,3}(\.\d{0,2})?$"#, options: .regularExpression) != nil else { return nil }
    let value = Money.cents(fromKeypad: text)
    return value <= 10_000 ? value : nil
  }
}
