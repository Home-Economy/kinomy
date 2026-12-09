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
      VStack(spacing: Theme.Spacing.l) {
        if fixedKind == nil {
          PillSegments(options: [("kid", "Kid"), ("parent", "Parent")], selection: $kind)
        } else {
          Text("Add a kid").screenTitle().frame(maxWidth: .infinity, alignment: .leading)
        }

        if let invite {
          VStack(spacing: Theme.Spacing.l) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
              let left = invite.expiresAt.timeIntervalSince(ctx.date)
              let total = kind == "kid" ? 600.0 : 7 * 86_400.0
              VStack(spacing: Theme.Spacing.l) {
                QRCodeImage(value: InviteLink.url(token: invite.token))
                  .padding(Theme.Spacing.l)
                  .background(Color.white, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                  .frame(maxWidth: 260)
                  .opacity(left > 0 ? 1 : 0.2)
                  .blur(radius: left > 0 ? 0 : 4)
                VStack(spacing: Theme.Spacing.s) {
                  if left > 0 {
                    GeometryReader { geo in
                      ZStack(alignment: .leading) {
                        Capsule().fill(Theme.surface2)
                        Capsule().fill(Theme.accent).frame(width: geo.size.width * min(1, max(0, left / total)))
                      }
                    }
                    .frame(width: 180, height: 6)
                  }
                  Text(left > 0 ? "Expires \(invite.expiresAt.formatted(.relative(presentation: .numeric)))"
                       : refreshing ? "Getting a new code…" : "Expired")
                    .font(Theme.body(14, weight: .medium))
                    .foregroundStyle(left > 0 || refreshing ? Theme.muted : Theme.loss)
                    .monospacedDigit()
                }
              }
            }
            Chip(text: "Works once", icon: "lock.fill", color: Theme.accentText)
          }
          .padding(Theme.Spacing.xl)
          .frame(maxWidth: .infinity)
          .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))

          if kind == "kid" {
            SectionCard("On your kid's phone") {
              step(1, "Open kinomy", "Tap “I'm a kid: scan”. Already have kinomy? Use Join with a code.")
              RowDivider(inset: 44)
              step(2, "Scan this code", "Hold their phone up to this screen.")
              RowDivider(inset: 44)
              step(3, "Make it theirs", "They pick a name, a $handle and a PIN.")
            }
          } else {
            NoticeBanner(icon: "paperplane.fill", text: "Send this to the other parent. It works once and lasts 7 days.", color: Theme.accentText)
            ShareLink(item: InviteLink.url(token: invite.token)) { Label("Share link", systemImage: "square.and.arrow.up") }
              .buttonStyle(.pill)
          }
          AsyncPillButton(title: "New code", style: .pillSecondary) { await create() }
        } else {
          VStack(spacing: Theme.Spacing.m) {
            Mascot(pose: .waving, size: 120)
            Text(kind == "kid" ? "Add a kid" : "Add a parent").font(Theme.body(18, weight: .semibold)).foregroundStyle(Theme.text)
            Text(kind == "kid" ? "Make a code they scan on their phone. No email or password needed."
                 : "Make a link the other parent opens to join your family.")
              .font(Theme.body(14)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
          }
          .padding(Theme.Spacing.xl)
          .frame(maxWidth: .infinity)
          .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
          AsyncPillButton(title: "Create code") { await create() }
        }
        ErrorText(message: error)
      }
      .padding(Theme.Spacing.l)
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

  private func step(_ n: Int, _ title: String, _ text: String) -> some View {
    HStack(alignment: .top, spacing: Theme.Spacing.m) {
      Text("\(n)").font(Theme.body(14, weight: .bold)).foregroundStyle(Theme.accentText)
        .frame(width: 30, height: 30).background(Theme.accentTint, in: Circle())
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.text)
        Text(text).font(Theme.body(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
    .padding(.vertical, Theme.Spacing.m)
    .accessibilityElement(children: .combine)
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
