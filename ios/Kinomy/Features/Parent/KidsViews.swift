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
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        if model.kids.isEmpty {
          Card {
            VStack(spacing: Theme.Spacing.m) {
              EmptyState(pose: .waving, title: "No kids yet",
                         text: "Show your kid a code; they scan it on their phone and pick their own name and PIN. No email or password.")
              Button { adding = true } label: { Label("Add a kid", systemImage: "plus") }.buttonStyle(.pill)
            }
          }
        } else {
          HStack(spacing: Theme.Spacing.m) {
            StatTile(label: "Cash", value: Money.format(model.kids.reduce(0) { $0 + $1.cashCents }),
                     icon: "banknote.fill", iconColor: Theme.accentText)
            StatTile(label: "Saved", value: Money.format(model.kids.reduce(0) { $0 + $1.savingsCents }),
                     icon: "building.columns.fill", iconColor: Theme.gain)
          }
          .staggeredAppear(0)
          SectionCard("\(model.kids.count) \(model.kids.count == 1 ? "kid" : "kids")") {
            ForEach(model.kids) { kid in
              NavigationLink { KidDetailView(kid: kid, model: model) } label: { KidRow(kid: kid) }
                .buttonStyle(.plain)
              if kid.id != model.kids.last?.id { RowDivider(inset: 64) }
            }
          }
          .staggeredAppear(1)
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

/// One kid in the Kids list: avatar, handle and status, cash and savings.
private struct KidRow: View {
  let kid: KidSummary

  var body: some View {
    HStack(spacing: Theme.Spacing.m) {
      Avatar(name: kid.displayName, size: 48)
      VStack(alignment: .leading, spacing: 3) {
        Text(kid.displayName).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
        HStack(spacing: 6) {
          Text("$\(kid.handle)").font(Theme.body(13)).foregroundStyle(Theme.muted)
          if kid.frozen { Chip(text: "Frozen", icon: "snowflake", color: Theme.sky) }
        }
      }
      Spacer()
      VStack(alignment: .trailing, spacing: 2) {
        Text(Money.format(kid.cashCents)).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text).monospacedDigit()
        Text("\(Money.format(kid.savingsCents)) saved").font(Theme.body(13)).foregroundStyle(Theme.gain).monospacedDigit()
      }
      Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted.opacity(0.7))
    }
    .padding(.vertical, Theme.Spacing.m)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// How much of today's sending limit a kid has used.
private struct SendMeter: View {
  let sent: Int
  let limit: Int?

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
      HStack {
        Text("Sent today").font(Theme.body(14, weight: .medium)).foregroundStyle(Theme.muted)
        Spacer()
        Text(limit.map { "\(Money.format(sent)) of \(Money.format($0))" } ?? Money.format(sent))
          .font(Theme.body(14, weight: .semibold)).foregroundStyle(Theme.text).monospacedDigit()
      }
      if let limit, limit > 0 {
        let ratio = min(1, Double(sent) / Double(limit))
        GeometryReader { geo in
          ZStack(alignment: .leading) {
            Capsule().fill(Theme.surface2)
            Capsule().fill(ratio >= 1 ? Theme.loss : ratio > 0.75 ? Theme.amber : Theme.accent)
              .frame(width: max(8, geo.size.width * ratio))
          }
        }
        .frame(height: 8)
      }
    }
    .padding(Theme.Spacing.l)
    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
    .accessibilityElement(children: .combine)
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
        VStack(spacing: Theme.Spacing.s) {
          Avatar(name: k.displayName, size: 76)
            .overlay(Circle().strokeBorder(k.frozen ? Theme.sky : Theme.caramel, lineWidth: 2.5).padding(-5))
            .padding(5)
          Text(k.displayName).font(Theme.display(28)).tracking(Theme.displayTracking(28)).foregroundStyle(Theme.text)
          HStack(spacing: 6) {
            Text("$\(k.handle)").font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.muted)
            if k.frozen { Chip(text: "Frozen", icon: "snowflake", color: Theme.sky) }
            if k.pinLockedUntil != nil { Chip(text: "PIN locked", icon: "lock.fill", color: Theme.loss) }
          }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.Spacing.s)

        HStack(spacing: Theme.Spacing.m) {
          StatTile(label: "Cash", value: Money.format(k.cashCents), icon: "banknote.fill", iconColor: Theme.accentText)
          StatTile(label: "Savings", value: Money.format(k.savingsCents), icon: "building.columns.fill", iconColor: Theme.gain)
        }
        if k.sentTodayCents > 0 || k.dailySendLimitCents != nil {
          SendMeter(sent: k.sentTodayCents, limit: k.dailySendLimitCents)
        }

        SectionCard("Allowance") {
          Button { editingAllowance = true } label: {
            NavRow(icon: "calendar", color: Theme.sky,
                   title: k.allowance.map { "\(Money.format($0.amountCents)) \(frequencyText($0))" } ?? "No allowance",
                   subtitle: k.allowance.map { "Next on \($0.nextRunOn)" } ?? "Set one up")
          }
          .buttonStyle(.plain)
        }

        SectionCard("Controls") {
          Toggle(isOn: Binding(get: { k.frozen }, set: { v in Task { await setFrozen(v) } })) {
            toggleLabel("snowflake", Theme.sky, "Freeze wallet", "Blocks sending; saving still works")
          }
          .tint(Theme.accent)
          .padding(.vertical, Theme.Spacing.m)
          RowDivider()
          Button { editingLimit = true } label: {
            NavRow(icon: "gauge.with.dots.needle.33percent", color: Theme.amber, title: "Daily sending limit",
                   value: k.dailySendLimitCents.map { Money.format($0) } ?? "None")
          }
          .buttonStyle(.plain)
        }

        SectionCard("Investing") {
          NavigationLink { KidInvestingView(kidId: k.membershipId, name: k.displayName) } label: {
            NavRow(icon: "chart.line.uptrend.xyaxis", color: Theme.gain, title: "Portfolio and trading", subtitle: "Controls, holdings and orders")
          }
          .buttonStyle(.plain)
        }

        SectionCard("Account") {
          Button { showingLoginCode = true } label: {
            NavRow(icon: "qrcode", color: Theme.violet, title: "Sign-in code", subtitle: "Show a code \(k.displayName) scans to sign in")
          }
          .buttonStyle(.plain)
          RowDivider()
          actionRow("lock.rotation", Theme.amber, "Reset PIN", k.pinLockedUntil.map { _ in "Locked right now" } ?? "They'll pick a new one") {
            try await app.api.run("reset_member_pin", ["family_id": app.selectedFamilyId, "membership_id": k.membershipId])
            message = "\(k.displayName) will set a new PIN next time."
          }
          RowDivider()
          Button { settingPassword = true } label: {
            NavRow(icon: "key.fill", color: Theme.pink, title: "Reset password", subtitle: "Only if they made their own account")
          }
          .buttonStyle(.plain)
          RowDivider()
          actionRow("rectangle.portrait.and.arrow.right", Theme.loss, "Sign out everywhere", "Ends every session on every device") {
            try await app.api.signOutKidEverywhere(familyId: app.selectedFamilyId ?? "", kidId: k.membershipId)
            message = "\(k.displayName) is signed out everywhere."
          }
        }

        if let message { NoticeBanner(icon: "checkmark.circle.fill", text: message, color: Theme.gain) }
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
    .navigationTitle("")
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

  private func toggleLabel(_ icon: String, _ color: Color, _ title: String, _ subtitle: String) -> some View {
    HStack(spacing: Theme.Spacing.m) {
      IconCircle(systemName: icon, color: color)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
        Text(subtitle).font(Theme.body(13)).foregroundStyle(Theme.muted)
      }
    }
  }

  private func actionRow(_ icon: String, _ color: Color, _ title: String, _ subtitle: String, action: @escaping () async throws -> Void) -> some View {
    Button {
      Task {
        error = nil; message = nil
        do { try await action(); Haptics.success(); reload() } catch { self.error = errorMessage(error) }
      }
    } label: {
      HStack(spacing: Theme.Spacing.m) {
        IconCircle(systemName: icon, color: color)
        VStack(alignment: .leading, spacing: 2) {
          Text(title).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
          Text(subtitle).font(Theme.body(13)).foregroundStyle(Theme.muted)
        }
        Spacer()
      }
      .padding(.vertical, Theme.Spacing.m)
      .contentShape(Rectangle())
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
