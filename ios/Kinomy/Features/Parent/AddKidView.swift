import SwiftUI

/// A parent adds a kid on their own phone. The server makes the kid's login
/// (no email, no password); the kid then scans the code shown next.
struct AddKidView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var handle = ""
  @State private var created: KidLoginCode?
  @State private var error: String?

  var body: some View {
    NavigationStack {
      Group {
        if let created {
          KidLoginCodeView(kidId: created.membershipId, kidName: name.trimmed, initial: created) { dismiss() }
        } else {
          FormScreen(title: "Add a kid", subtitle: "They'll sign in on their phone by scanning a code. No email or password.",
                     actionTitle: "Add kid", actionEnabled: !name.trimmed.isEmpty && Handle.isValid(handle), error: $error) {
            guard let familyId = app.selectedFamilyId else { return }
            let code = try await app.api.addKid(familyId: familyId, displayName: name.trimmed, handle: handle.trimmed.lowercased())
            Haptics.success()
            withAnimation { created = code }
            await app.refresh()
          } fields: {
            LabeledField("Their name", text: $name, prompt: "Kim", contentType: .givenName)
            HandleField(handle: $handle)
            NavigationLink { InviteView() } label: {
              Text("Already has kinomy? Invite them instead")
                .font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.accentText)
                .frame(minHeight: Theme.Size.minTouch)
            }
          }
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text).accessibilityLabel("Close")
        }
      }
    }
    .presentationBackground(Theme.background)
  }
}

/// Sheet wrapper for an existing kid's page.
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

/// The QR a kid scans to sign in. Makes a fresh code if none was given or
/// when the parent asks; each new code replaces the last.
struct KidLoginCodeView: View {
  let kidId: String
  let kidName: String
  let initial: KidLoginCode?
  let done: () -> Void
  @Environment(AppModel.self) private var app
  @State private var code: KidLoginCode?
  @State private var error: String?

  var body: some View {
    ScrollView {
      VStack(spacing: Theme.Spacing.xl) {
        Text("Sign in \(kidName)").screenTitle().multilineTextAlignment(.center)
        Text("On \(kidName)'s phone: open kinomy, tap “I'm a kid: scan to sign in”, and point it here.")
          .font(Theme.body(16)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)

        ZStack {
          RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Color.white)
          if let code {
            QRCodeImage(value: KidLoginLink.url(code: code.code)).padding(Theme.Spacing.l)
          } else {
            ProgressView().tint(Theme.background)
          }
        }
        .frame(width: 280, height: 280)

        if let code {
          TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = code.expiresAt.timeIntervalSince(ctx.date)
            Text(left > 0 ? "Works once · expires \(code.expiresAt.formatted(.relative(presentation: .numeric)))" : "Expired")
              .font(Theme.body(15, weight: .medium))
              .foregroundStyle(left > 0 ? Theme.muted : Theme.loss)
          }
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
