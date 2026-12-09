import SwiftUI

struct MeView: View {
  @Environment(AppModel.self) private var app
  @Environment(PinCoordinator.self) private var pins
  @State private var biometricsOn = false
  @State private var error: String?
  @State private var confirmSignOut = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
        if let me = app.current {
          Text("Me").screenTitle().padding(.top, Theme.Spacing.s)
          ProfileCard(me: me, home: app.home, familyCount: app.memberships.count)
            .staggeredAppear(0)

          if app.isParent {
            SectionCard("Family") {
              link("person.2.fill", Theme.accentText, "Kids", kidsSubtitle) { KidsListView() }
              RowDivider()
              link("qrcode", Theme.violet, "Invite", "Add a kid or another parent") { InviteView() }
              RowDivider()
              link("gearshape.fill", Theme.sky, "Family settings", "Name and savings interest") { FamilySettingsView() }
            }
            .staggeredAppear(1)
          }

          SectionCard("Security") {
            if PinVault.biometryAvailable {
              Toggle(isOn: Binding(get: { biometricsOn }, set: { on in Task { await setBiometrics(on, me) } })) {
                HStack(spacing: Theme.Spacing.m) {
                  IconCircle(systemName: PinVault.biometryName == "Touch ID" ? "touchid" : "faceid", color: Theme.gain)
                  VStack(alignment: .leading, spacing: 2) {
                    Text("Use \(PinVault.biometryName)").font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
                    Text("Instead of typing your PIN").font(Theme.body(13)).foregroundStyle(Theme.muted)
                  }
                }
              }
              .tint(Theme.accent)
              .padding(.vertical, Theme.Spacing.m)
              RowDivider()
            }
            link("lock.fill", Theme.amber, "Change PIN", "Your 4-digit code for money moves") { ChangePinView() }
          }
          .staggeredAppear(2)

          SectionCard("Families") {
            ForEach(app.memberships) { m in
              Button {
                guard m.familyId != app.selectedFamilyId else { return }
                Haptics.tap()
                Task { await app.switchFamily(to: m.familyId) }
              } label: {
                HStack(spacing: Theme.Spacing.m) {
                  Avatar(name: m.familyName, size: Theme.Size.iconCircle)
                  VStack(alignment: .leading, spacing: 2) {
                    Text("\(m.familyName) family").font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
                    Text("\(m.role == .parent ? "Parent" : "Kid") · $\(m.handle)").font(Theme.body(13)).foregroundStyle(Theme.muted)
                  }
                  Spacer()
                  if m.familyId == app.selectedFamilyId {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.accentText)
                  }
                }
                .padding(.vertical, Theme.Spacing.m)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              RowDivider()
            }
            link("person.badge.plus", Theme.accentText, "Join another family", "Scan or type an invite code") { JoinFamilyView() }
          }
          .staggeredAppear(3)

          ErrorText(message: error)

          Button { confirmSignOut = true } label: {
            HStack(spacing: Theme.Spacing.m) {
              IconCircle(systemName: "rectangle.portrait.and.arrow.right", color: Theme.loss)
              Text("Sign out").font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.loss)
              Spacer()
            }
            .padding(.horizontal, Theme.Spacing.l).padding(.vertical, Theme.Spacing.m)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
          }
          .buttonStyle(CardPressStyle())

          VStack(spacing: 4) {
            Wordmark(size: 20, color: Theme.muted.opacity(0.6))
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
              Text("Version \(version)").font(Theme.body(12)).foregroundStyle(Theme.muted.opacity(0.6))
            }
          }
          .frame(maxWidth: .infinity)
          .padding(.top, Theme.Spacing.s)
        }
      }
      .padding(.horizontal, Theme.Spacing.l)
      .padding(.bottom, Theme.Spacing.xxl)
    }
    .screenBackground()
    .toolbar(.hidden, for: .navigationBar)
    .onAppear { if let id = app.current?.membershipId { biometricsOn = PinVault.hasPin(membershipId: id) } }
    .confirmationDialog("Sign out of kinomy?", isPresented: $confirmSignOut, titleVisibility: .visible) {
      Button("Sign out", role: .destructive) { Task { await app.signOut() } }
    }
  }

  private var kidsSubtitle: String {
    let n = (app.home?.members ?? []).filter { $0.role == .kid }.count
    return n == 0 ? "Allowance, limits, accounts" : "\(n) \(n == 1 ? "kid" : "kids") · allowance, limits"
  }

  private func link<Dest: View>(_ icon: String, _ color: Color, _ title: String, _ subtitle: String?, @ViewBuilder _ dest: @escaping () -> Dest) -> some View {
    NavigationLink { dest() } label: {
      NavRow(icon: icon, color: color, title: title, subtitle: subtitle)
    }
    .buttonStyle(.plain)
  }

  /// Turning it on checks the PIN with the server first (change_pin to the
  /// same value), so a wrong PIN is never saved.
  private func setBiometrics(_ on: Bool, _ me: MembershipSummary) async {
    error = nil
    guard on else {
      PinVault.delete(membershipId: me.membershipId)
      biometricsOn = false
      return
    }
    do {
      let pin: String? = try await pins.withPin(membershipId: me.membershipId, title: "Enter your PIN") { pin -> String in
        try await app.api.run("change_pin", ["family_id": me.familyId, "old_pin": pin, "new_pin": pin])
        return pin
      }
      if let pin, PinVault.save(pin, membershipId: me.membershipId) {
        biometricsOn = true
        Haptics.success()
      }
    } catch {
      self.error = errorMessage(error)
    }
  }
}

struct ChangePinView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var step = 0
  @State private var old = ""
  @State private var new = ""
  @State private var error: String?

  var body: some View {
    PinPad(title: ["Current PIN", "New PIN", "Type it again"][step], error: error) { pin in
      Task { await handle(pin) }
    }
    .navigationBarTitleDisplayMode(.inline)
  }

  private func handle(_ pin: String) async {
    error = nil
    switch step {
    case 0: old = pin; step = 1
    case 1: new = pin; step = 2
    default:
      guard pin == new else {
        error = "Those didn't match."
        step = 1
        Haptics.error()
        return
      }
      guard let me = app.current else { return }
      do {
        try await app.api.run("change_pin", ["family_id": me.familyId, "old_pin": old, "new_pin": new])
        if PinVault.hasPin(membershipId: me.membershipId) { _ = PinVault.save(new, membershipId: me.membershipId) }
        Haptics.success()
        dismiss()
      } catch {
        self.error = errorMessage(error)
        step = 0
        Haptics.error()
      }
    }
  }
}

/// The identity card at the top of Me: avatar, name, handle and role, with
/// a money summary for kids and a family summary for parents.
private struct ProfileCard: View {
  let me: MembershipSummary
  let home: Home?
  let familyCount: Int

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.l) {
      HStack(spacing: Theme.Spacing.l) {
        Avatar(name: me.displayName, size: 68)
          .overlay(Circle().strokeBorder(
            LinearGradient(colors: [Theme.accent, Theme.violet], startPoint: .topLeading, endPoint: .bottomTrailing),
            lineWidth: 2.5).padding(-5))
          .padding(5)
        VStack(alignment: .leading, spacing: 6) {
          Text(me.displayName).font(Theme.display(26)).tracking(Theme.displayTracking(26)).foregroundStyle(Theme.text)
            .lineLimit(1).minimumScaleFactor(0.7)
          Text("$\(me.handle)").font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.muted)
          HStack(spacing: 6) {
            Chip(text: me.role == .parent ? "Parent" : "Kid", icon: me.role == .parent ? "shield.fill" : "star.fill",
                 color: me.role == .parent ? Theme.accentText : Theme.caramel)
            if me.frozen { Chip(text: "Frozen", icon: "snowflake", color: Theme.sky) }
          }
        }
        Spacer(minLength: 0)
      }

      if let home {
        HStack(spacing: 0) {
          if me.role == .parent {
            let kids = home.members.filter { $0.role == .kid }.count
            stat("Kids", "\(kids)")
            divider
            stat("Members", "\(home.members.count)")
            divider
            stat("Families", "\(max(familyCount, 1))")
          } else {
            stat("Cash", Money.format(home.balances.cashCents ?? 0))
            divider
            stat("Savings", Money.format(home.balances.savingsCents ?? 0))
            if let investing = home.investing {
              divider
              stat("Investing", Money.format(investing.valueCents))
            }
          }
        }
        .padding(.vertical, Theme.Spacing.m)
        .background(Theme.surface2.opacity(0.6), in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
      }
    }
    .padding(Theme.Spacing.xl)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.surface)
        .overlay(alignment: .topTrailing) {
          Circle().fill(Theme.accent.opacity(0.22)).frame(width: 180).blur(radius: 60).offset(x: 50, y: -70)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
  }

  private var divider: some View {
    Rectangle().fill(Theme.divider).frame(width: 1, height: 32)
  }

  private func stat(_ label: String, _ value: String) -> some View {
    VStack(spacing: 2) {
      Text(value).font(Theme.body(16, weight: .bold)).foregroundStyle(Theme.text).monospacedDigit()
        .lineLimit(1).minimumScaleFactor(0.6)
      Text(label).font(Theme.body(12, weight: .medium)).foregroundStyle(Theme.muted)
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .combine)
  }
}
