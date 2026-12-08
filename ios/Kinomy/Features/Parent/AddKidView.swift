import SwiftUI

/// Kids → +: a kid invite QR. The kid scans it on their own phone and picks
/// their name, handle and PIN there; no account or email needed first.
struct AddKidView: View {
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      InviteView(fixedKind: "kid")
        .navigationTitle("")
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text).accessibilityLabel("Close")
          }
          ToolbarItem(placement: .topBarTrailing) {
            Button("Done") { dismiss() }.foregroundStyle(Theme.accentText)
          }
        }
    }
    .presentationBackground(Theme.background)
  }
}

/// Sheet wrapper for an existing kid's sign-in code (signed out, new phone).
struct KidLoginCodeSheet: View {
  let kidId: String
  let kidName: String
  let initial: KidLoginCode?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      KidLoginCodeView(kidId: kidId, kidName: kidName, initial: initial) { dismiss() }
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text).accessibilityLabel("Close")
          }
        }
    }
    .presentationBackground(Theme.background)
  }
}

/// The QR an existing kid scans to sign back in. Each new code replaces the last.
struct KidLoginCodeView: View {
  let kidId: String
  let kidName: String
  let initial: KidLoginCode?
  let done: () -> Void
  @Environment(AppModel.self) private var app
  @State private var code: KidLoginCode?
  @State private var error: String?
  @State private var refreshing = false

  var body: some View {
    ScrollView {
      VStack(spacing: Theme.Spacing.xl) {
        Text("Sign in \(kidName)").screenTitle().multilineTextAlignment(.center)
        Text("On \(kidName)'s phone: open kinomy, tap “I'm a kid: scan”, and point it here.")
          .font(Theme.body(16)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)

        if let code {
          TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = code.expiresAt.timeIntervalSince(ctx.date)
            VStack(spacing: Theme.Spacing.xl) {
              ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Color.white)
                QRCodeImage(value: KidLoginLink.url(code: code.code)).padding(Theme.Spacing.l)
                  .opacity(left > 0 ? 1 : 0.2)
                  .blur(radius: left > 0 ? 0 : 4)
              }
              .frame(width: 280, height: 280)

              Text(left > 0 ? "Works once · expires \(code.expiresAt.formatted(.relative(presentation: .numeric)))"
                   : refreshing ? "Getting a new code…" : "Expired")
                .font(Theme.body(15, weight: .medium))
                .foregroundStyle(left > 0 || refreshing ? Theme.muted : Theme.loss)
            }
          }
        } else {
          ZStack {
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Color.white)
            ProgressView().tint(Theme.background)
          }
          .frame(width: 280, height: 280)
        }
        ErrorText(message: error)
        Button("Done", action: done).buttonStyle(.pill)
        AsyncPillButton(title: "New code", style: .pillSecondary) { await refresh() }
      }
      .padding(Theme.Spacing.xl)
    }
    .screenBackground()
    .task {
      if code == nil {
        if let initial { code = initial } else { await refresh() }
      }
    }
    // Swap an expired code for a fresh one, once per code: if that fails, it stays expired and says so.
    .task(id: code?.code) {
      guard let current = code else { return }
      try? await Task.sleep(for: .seconds(max(0, current.expiresAt.timeIntervalSinceNow)))
      guard !Task.isCancelled, code?.code == current.code else { return }
      refreshing = true
      await refresh()
      refreshing = false
    }
  }

  private func refresh() async {
    error = nil
    do {
      code = try await app.api.call("create_kid_login_code", ["family_id": app.selectedFamilyId, "kid_id": kidId], as: KidLoginCode.self)
    } catch {
      self.error = errorMessage(error)
    }
  }
}
