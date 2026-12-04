import SwiftUI

@MainActor
@Observable
final class KidsModel {
  private(set) var kids: [KidSummary] = []
  var error: String?

  func load(_ app: AppModel) async {
    guard let familyId = app.selectedFamilyId else { return }
    do {
      let r: KidsResponse = try await app.api.call("kids", ["family_id": familyId])
      kids = r.kids
    } catch {
      self.error = errorMessage(error)
    }
  }
}

struct KidsListView: View {
  @Environment(AppModel.self) private var app
  @State private var model = KidsModel()
  @State private var adding = false

  var body: some View {
    ScrollView {
      VStack(spacing: Theme.Spacing.m) {
        if model.kids.isEmpty {
          Card {
            VStack(spacing: Theme.Spacing.m) {
              Mascot(pose: .waving, size: 90)
              Text("No kids yet").font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
              Text("Show your kid a code; they scan it on their phone and pick their own name and PIN. No email or password.")
                .font(Theme.body(14)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
              Button("Add a kid") { adding = true }.buttonStyle(.pill)
            }
            .frame(maxWidth: .infinity)
          }
        }
        ForEach(model.kids) { kid in
          NavigationLink { KidDetailView(kid: kid, model: model) } label: {
            HStack(spacing: Theme.Spacing.m) {
              Avatar(name: kid.displayName, size: 48)
              VStack(alignment: .leading, spacing: 2) {
                Text(kid.displayName).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
                Text("$\(kid.handle)\(kid.frozen ? " · Frozen" : "")").font(Theme.body(14))
                  .foregroundStyle(kid.frozen ? Theme.loss : Theme.muted)
              }
              Spacer()
              VStack(alignment: .trailing, spacing: 2) {
                Text(Money.format(kid.cashCents)).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text).monospacedDigit()
                Text("\(Money.format(kid.savingsCents)) saved").font(Theme.body(13)).foregroundStyle(Theme.muted).monospacedDigit()
              }
            }
            .padding(Theme.Spacing.l)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
          }
          .buttonStyle(.plain)
        }
        ErrorText(message: model.error)
      }
      .padding(Theme.Spacing.l)
    }
    .refreshable { await model.load(app) }
    .task { await model.load(app) }
    .screenBackground()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button { adding = true } label: { Image(systemName: "plus") }
          .foregroundStyle(Theme.accentText).accessibilityLabel("Add a kid")
      }
    }
    .sheet(isPresented: $adding, onDismiss: { Task { await model.load(app) } }) { AddKidView() }
    .navigationTitle("Kids")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct KidDetailView: View {
  let kid: KidSummary
  let model: KidsModel
  @Environment(AppModel.self) private var app
  @Environment(PinCoordinator.self) private var pins
  @Environment(\.dismiss) private var dismiss
  @State private var editingAllowance = false
  @State private var editingLimit = false
  @State private var settingPassword = false
  @State private var showingLoginCode = false
  @State private var confirmRemove = false
  @State private var message: String?
  @State private var error: String?

  /// Latest copy after reloads.
  private var current: KidSummary { model.kids.first { $0.id == kid.id } ?? kid }

  var body: some View {
    let k = current
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        HStack(spacing: Theme.Spacing.m) {
          Tile(icon: "banknote.fill", title: "Cash", value: Money.format(k.cashCents), caption: "Sent today \(Money.format(k.sentTodayCents))")
          Tile(icon: "building.columns.fill", title: "Savings", value: Money.format(k.savingsCents), caption: "Earning interest")
        }

        section("Allowance") {
          Button { editingAllowance = true } label: {
            ListRow(icon: "calendar", title: k.allowance.map { "\(Money.format($0.amountCents)) \(frequencyText($0))" } ?? "No allowance",
                    subtitle: k.allowance.map { "Next on \($0.nextRunOn)" } ?? "Set one up") {
              Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
            }
          }
          .buttonStyle(.plain)
        }

        section("Controls") {
          Toggle(isOn: Binding(get: { k.frozen }, set: { v in Task { await setFrozen(v) } })) {
            ListRow(icon: "snowflake", title: "Freeze wallet", subtitle: "Blocks sending; saving still works")
          }
          .tint(Theme.accent)
          Button { editingLimit = true } label: {
            ListRow(icon: "gauge.with.dots.needle.33percent", title: "Daily sending limit",
                    subtitle: k.dailySendLimitCents.map { Money.format($0) } ?? "No limit") {
              Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
            }
          }
          .buttonStyle(.plain)
        }

        section("Investing") {
          NavigationLink { KidInvestingView(kidId: k.membershipId, name: k.displayName) } label: {
            ListRow(icon: "chart.line.uptrend.xyaxis", title: "Portfolio and trading", subtitle: "Controls, holdings and orders") {
              Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
            }
          }
          .buttonStyle(.plain)
        }

        section("Account") {
          Button { showingLoginCode = true } label: {
            ListRow(icon: "qrcode", title: "Sign-in code", subtitle: "Show a code \(k.displayName) scans to sign in") {
              Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
            }
          }
          .buttonStyle(.plain)
          actionRow("lock.rotation", "Reset PIN", k.pinLockedUntil.map { _ in "Locked right now" } ?? "They'll pick a new one") {
            try await app.api.run("reset_member_pin", ["family_id": app.selectedFamilyId, "membership_id": k.membershipId])
            message = "\(k.displayName) will set a new PIN next time."
          }
          Button { settingPassword = true } label: {
            ListRow(icon: "key.fill", title: "Reset password", subtitle: "Only if they made their own account")
          }
          .buttonStyle(.plain)
          actionRow("rectangle.portrait.and.arrow.right", "Sign out everywhere", "Ends every session on every device") {
            try await app.api.signOutKidEverywhere(familyId: app.selectedFamilyId ?? "", kidId: k.membershipId)
            message = "\(k.displayName) is signed out everywhere."
          }
        }

        if let message { Text(message).font(Theme.body(14, weight: .medium)).foregroundStyle(Theme.gain) }
        ErrorText(message: error)

        Button("Remove from family") { confirmRemove = true }
          .buttonStyle(.pillDestructive)
          .padding(.top, Theme.Spacing.l)
        Text("Their money returns to the family bank and their account is deleted. Past activity stays, without their name.")
          .font(Theme.body(13)).foregroundStyle(Theme.muted)
      }
      .padding(Theme.Spacing.l)
    }
    .screenBackground()
    .navigationTitle(k.displayName)
    .navigationBarTitleDisplayMode(.inline)
    .sheet(isPresented: $editingAllowance, onDismiss: reload) { AllowanceEditor(kid: k) }
    .sheet(isPresented: $editingLimit, onDismiss: reload) { SendLimitEditor(kid: k) }
    .sheet(isPresented: $settingPassword) { KidPasswordSheet(kid: k) }
    .sheet(isPresented: $showingLoginCode) { KidLoginCodeSheet(kidId: k.membershipId, kidName: k.displayName, initial: nil) }
    .confirmationDialog("Remove \(k.displayName)?", isPresented: $confirmRemove, titleVisibility: .visible) {
      Button("Remove", role: .destructive) { Task { await remove() } }
    } message: {
      Text("This can't be undone.")
    }
  }

  private func reload() { Task { await model.load(app) } }

  private func frequencyText(_ a: KidSummary.Allowance) -> String {
    switch a.frequency {
    case "weekly": "every \(Calendar.current.weekdaySymbols[a.weekday ?? 0])"
    case "biweekly": "every other \(Calendar.current.weekdaySymbols[a.weekday ?? 0])"
    default: "monthly on day \(a.dayOfMonth ?? 1)"
    }
  }

  private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
      Text(title).sectionLabel().padding(.leading, Theme.Spacing.s)
      VStack(spacing: Theme.Spacing.s) { content() }
        .padding(Theme.Spacing.l)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
  }

  private func actionRow(_ icon: String, _ title: String, _ subtitle: String, action: @escaping () async throws -> Void) -> some View {
    Button {
      Task {
        error = nil; message = nil
        do { try await action(); Haptics.success(); reload() } catch { self.error = errorMessage(error) }
      }
    } label: {
      ListRow(icon: icon, title: title, subtitle: subtitle)
    }
    .buttonStyle(.plain)
  }

  private func setFrozen(_ frozen: Bool) async {
    do {
      try await app.api.run("set_frozen", ["family_id": app.selectedFamilyId, "membership_id": kid.membershipId, "frozen": frozen])
      Haptics.tap()
      await model.load(app)
    } catch {
      self.error = errorMessage(error)
    }
  }

  private func remove() async {
    guard let familyId = app.selectedFamilyId, let me = app.current else { return }
    let key = APIClient.newIdempotencyKey()
    do {
      let done: Bool? = try await pins.withPin(membershipId: me.membershipId, title: "Remove \(kid.displayName)") { pin -> Bool in
        try await app.api.removeKid(familyId: familyId, kidId: kid.membershipId, pin: pin, idempotencyKey: key)
        return true
      }
      guard done != nil else { return }
      await model.load(app)
      await app.refresh()
      dismiss()
    } catch {
      self.error = errorMessage(error)
    }
  }
}

private struct AllowanceEditor: View {
  let kid: KidSummary
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var cents: Int
  @State private var frequency: String
  @State private var weekday: Int
  @State private var dayOfMonth: Int
  @State private var error: String?

  init(kid: KidSummary) {
    self.kid = kid
    _cents = State(initialValue: kid.allowance?.amountCents ?? 0)
    _frequency = State(initialValue: kid.allowance?.frequency ?? "weekly")
    _weekday = State(initialValue: kid.allowance?.weekday ?? 5)
    _dayOfMonth = State(initialValue: kid.allowance?.dayOfMonth ?? 1)
  }

  var body: some View {
    NavigationStack {
      FormScreen(title: "Allowance", subtitle: "Paid automatically from the family bank.",
                 actionTitle: "Save", actionEnabled: cents > 0, error: $error) {
        try await app.api.run("set_allowance", [
          "family_id": app.selectedFamilyId, "kid_id": kid.membershipId, "amount_cents": cents,
          "frequency": frequency,
          "weekday": frequency == "monthly" ? nil : weekday,
          "day_of_month": frequency == "monthly" ? dayOfMonth : nil,
        ])
        Haptics.success()
        dismiss()
      } fields: {
        MoneyField(label: "Amount", cents: $cents)
        Picker("How often", selection: $frequency) {
          Text("Weekly").tag("weekly")
          Text("Every 2 weeks").tag("biweekly")
          Text("Monthly").tag("monthly")
        }
        .pickerStyle(.segmented)
        if frequency == "monthly" {
          Picker("Day of month", selection: $dayOfMonth) {
            ForEach(1...31, id: \.self) { Text("Day \($0)").tag($0) }
          }
          .tint(Theme.text).kinomyField()
          Text("Short months pay on their last day.").font(Theme.body(13)).foregroundStyle(Theme.muted)
        } else {
          Picker("Day", selection: $weekday) {
            ForEach(0..<7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0]).tag($0) }
          }
          .tint(Theme.text).kinomyField()
        }
        if kid.allowance != nil {
          AsyncPillButton(title: "Stop allowance", style: .pillDestructive) {
            do {
              try await app.api.run("stop_allowance", ["family_id": app.selectedFamilyId, "kid_id": kid.membershipId])
              dismiss()
            } catch { self.error = errorMessage(error) }
          }
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text)
        }
      }
    }
    .presentationBackground(Theme.background)
  }
}

private struct SendLimitEditor: View {
  let kid: KidSummary
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var cents: Int
  @State private var error: String?

  init(kid: KidSummary) {
    self.kid = kid
    _cents = State(initialValue: kid.dailySendLimitCents ?? 0)
  }

  var body: some View {
    NavigationStack {
      FormScreen(title: "Daily limit", subtitle: "Most \(kid.displayName) can pay others per day. Leave at $0 for no limit.",
                 actionTitle: "Save", error: $error) {
        try await app.api.run("set_send_limit", [
          "family_id": app.selectedFamilyId, "membership_id": kid.membershipId, "limit_cents": cents > 0 ? cents : nil,
        ])
        Haptics.success()
        dismiss()
      } fields: {
        MoneyField(label: "Limit", cents: $cents)
      }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text)
        }
      }
    }
    .presentationDetents([.medium])
    .presentationBackground(Theme.background)
  }
}

private struct KidPasswordSheet: View {
  let kid: KidSummary
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var password = ""
  @State private var error: String?

  var body: some View {
    NavigationStack {
      FormScreen(title: "New password", subtitle: "\(kid.displayName) will be signed out everywhere and use this to sign in.",
                 actionTitle: "Set password", actionEnabled: password.count >= 8, error: $error) {
        try await app.api.resetKidPassword(familyId: app.selectedFamilyId ?? "", kidId: kid.membershipId, password: password)
        Haptics.success()
        dismiss()
      } fields: {
        SecureField("", text: $password, prompt: Text("At least 8 characters").foregroundStyle(Theme.muted))
          .textContentType(.newPassword).kinomyField()
      }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text)
        }
      }
    }
    .presentationDetents([.medium])
    .presentationBackground(Theme.background)
  }
}
