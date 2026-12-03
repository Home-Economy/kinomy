import SwiftUI

struct MeView: View {
  @Environment(AppModel.self) private var app
  @Environment(PinCoordinator.self) private var pins
  @State private var biometricsOn = false
  @State private var error: String?
  @State private var confirmSignOut = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        if let me = app.current {
          header(me)
          if app.isParent {
            group("Family") {
              link("person.2.fill", "Kids", "Allowance, limits, accounts") { KidsListView() }
              link("qrcode", "Invite", "Add a kid or another parent") { InviteView() }
              link("gearshape.fill", "Family settings", "Name and savings interest") { FamilySettingsView() }
            }
          }
          group("Security") {
            if PinVault.biometryAvailable {
              Toggle(isOn: Binding(get: { biometricsOn }, set: { on in Task { await setBiometrics(on, me) } })) {
                ListRow(icon: PinVault.biometryName == "Touch ID" ? "touchid" : "faceid",
                        title: "Use \(PinVault.biometryName)", subtitle: "Instead of typing your PIN")
              }
              .tint(Theme.accent)
              .padding(.vertical, Theme.Spacing.xs)
            }
            link("lock.fill", "Change PIN", nil) { ChangePinView() }
          }
          group("Families") {
            link("person.badge.plus", "Join another family", nil) { JoinFamilyView() }
          }
          ErrorText(message: error)
          Button("Sign out") { confirmSignOut = true }
            .buttonStyle(.pillSecondary)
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

  private func header(_ me: MembershipSummary) -> some View {
    HStack(spacing: Theme.Spacing.l) {
      Avatar(name: me.displayName, size: 64)
      VStack(alignment: .leading, spacing: 2) {
        Text(me.displayName).font(Theme.display(26)).tracking(Theme.displayTracking(26)).foregroundStyle(Theme.text)
        Text("$\(me.handle) · \(me.familyName) family").font(Theme.body(15)).foregroundStyle(Theme.muted)
        Text(me.role == .parent ? "Parent" : "Kid").font(Theme.body(13, weight: .semibold)).foregroundStyle(Theme.accentText)
      }
    }
    .padding(.top, Theme.Spacing.xl)
  }

  private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
      Text(title).sectionLabel().padding(.leading, Theme.Spacing.s)
      VStack(spacing: Theme.Spacing.xs) { content() }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.s)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
  }

  private func link<Dest: View>(_ icon: String, _ title: String, _ subtitle: String?, @ViewBuilder _ dest: @escaping () -> Dest) -> some View {
    NavigationLink { dest() } label: {
      ListRow(icon: icon, title: title, subtitle: subtitle) {
        Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.muted)
      }
      .padding(.vertical, Theme.Spacing.xs)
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
