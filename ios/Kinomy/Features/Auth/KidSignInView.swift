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
    AuthScaffold(title: "Scan to sign in",
                 subtitle: "Ask a parent to open Me → Kids → your name → Sign-in code on their phone.",
                 actionTitle: "Sign in", actionEnabled: KidLoginLink.code(from: typed) != nil, error: $error) {
      guard let code = KidLoginLink.code(from: typed) else { return }
      try await flow.signInAsKid(code: code)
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
        if let code = KidLoginLink.code(from: value) {
          Task { await signIn(code) }
        } else if InviteLink.token(from: value) != nil {
          error = "That's a family invite code. Sign in first, then use Join with a code."
        } else {
          error = "That's not a kinomy sign-in code."
        }
      } onCancel: { scanning = false }
    }
    // Opened from a link (Camera app): sign in right away.
    .task { await usePendingCode() }
    .onChange(of: model.pendingKidLoginCode) { _, _ in Task { await usePendingCode() } }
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
