import SwiftUI

/// A kid signs in by scanning the code on their parent's phone.
struct KidSignInView: View {
  @Environment(AuthFlow.self) private var flow
  @Environment(AppModel.self) private var model
  @State private var typed = ""
  @State private var scanning = false
  @State private var error: String?
  @State private var working = false

  var body: some View {
    AuthScaffold(title: "Scan your parent's code",
                 subtitle: "New to kinomy? Your parent taps Me → Kids → +. Already set up? They open your name → Sign-in code.",
                 actionTitle: "Continue", actionEnabled: !typed.trimmed.isEmpty, error: $error) {
      await handle(typed)
    } fields: {
      VStack(alignment: .leading, spacing: Theme.Spacing.m) {
        Button { scanning = true } label: { Label("Scan QR code", systemImage: "qrcode.viewfinder") }
          .buttonStyle(.pillSecondary)
        if working {
          HStack(spacing: Theme.Spacing.s) {
            ProgressView().tint(Theme.muted)
            Text("Signing in…").font(Theme.body(15)).foregroundStyle(Theme.muted)
          }
        }
        TextField("", text: $typed, prompt: Text("Or paste the code").foregroundStyle(Theme.muted))
          .textInputAutocapitalization(.never).autocorrectionDisabled()
          .kinomyField()
      }
    }
    .fullScreenCover(isPresented: $scanning) {
      QRScannerView { value in
        scanning = false
        Task { await handle(value) }
      } onCancel: { scanning = false }
    }
    // Opened from a link (Camera app): sign in right away.
    .task { await usePendingCode() }
    .onChange(of: model.pendingKidLoginCode) { _, _ in Task { await usePendingCode() } }
  }

  /// A sign-in code signs an existing kid in; an invite sets up a new kid.
  private func handle(_ value: String) async {
    error = nil
    let v = value.trimmed
    if let url = URL(string: v), url.scheme == "kinomy" {
      if let code = KidLoginLink.code(from: url) { return await signIn(code) }
      if let token = InviteLink.token(from: url) { return flow.showKidSetup(token: token) }
    }
    guard v.range(of: "^[A-Za-z0-9_-]{16,64}$", options: .regularExpression) != nil else {
      error = "That's not a kinomy code."
      Haptics.error()
      return
    }
    // A bare code typed by hand: sign-in codes and invites look alike.
    working = true
    defer { working = false }
    do {
      try await flow.signInAsKid(code: v)
    } catch let e as APIError where e.code == "login_code_invalid" {
      flow.showKidSetup(token: v)
    } catch {
      self.error = AuthFlow.message(for: error)
    }
  }

  private func usePendingCode() async {
    guard let code = model.pendingKidLoginCode else { return }
    model.pendingKidLoginCode = nil
    await signIn(code)
  }

  private func signIn(_ code: String) async {
    error = nil
    working = true
    defer { working = false }
    do {
      try await flow.signInAsKid(code: code)
    } catch {
      self.error = AuthFlow.message(for: error)
      if self.error != nil { Haptics.error() }
    }
  }
}
