import SwiftUI

/// First screen after sign-up when the user isn't in any family yet.
struct FamilyStartView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
      Spacer()
      Mascot(pose: .waving, size: 140).frame(maxWidth: .infinity)
      Text("Welcome to kinomy").screenTitle()
      Text("Parents run the family bank. Kids earn, save and pay — with pretend money that works like the real thing.")
        .font(Theme.body(16)).foregroundStyle(Theme.muted)
      Spacer()
      NavigationLink { JoinFamilyView(initialToken: model.pendingInviteToken) } label: { Text("Join with a code") }
        .buttonStyle(.pill)
      NavigationLink { CreateFamilyView() } label: { Text("I'm a parent — start a family") }
        .buttonStyle(.pillSecondary)
      Button("Sign out") { Task { await model.signOut() } }
        .font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.muted)
        .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouch)
    }
    .padding(Theme.Spacing.xl)
    .screenBackground()
  }
}

struct CreateFamilyView: View {
  @Environment(AppModel.self) private var model
  @State private var familyName = ""
  @State private var displayName = ""
  @State private var handle = ""
  @State private var error: String?

  var body: some View {
    FormScreen(title: "Start a family", actionTitle: "Create family", actionEnabled: valid, error: $error) {
      let result: CreatedFamily = try await model.api.call("create_family", [
        "name": familyName.trimmed,
        "display_name": displayName.trimmed,
        "handle": handle.trimmed.lowercased(),
        "timezone": TimeZone.current.identifier,
      ])
      await model.didJoin(familyId: result.familyId)
    } fields: {
      LabeledField("Family name", text: $familyName, prompt: "Rivera family")
      LabeledField("Your name", text: $displayName, prompt: "Mom", contentType: .givenName)
      HandleField(handle: $handle)
    }
  }

  private var valid: Bool { !familyName.trimmed.isEmpty && !displayName.trimmed.isEmpty && Handle.isValid(handle) }
}

struct JoinFamilyView: View {
  @Environment(AppModel.self) private var model
  var initialToken: String?
  @State private var token: String?
  @State private var typed = ""
  @State private var displayName = ""
  @State private var handle = ""
  @State private var scanning = false
  @State private var error: String?

  var body: some View {
    Group {
      if let token {
        FormScreen(title: "Join your family", subtitle: "Pick how your family sees you.",
                   actionTitle: "Join", actionEnabled: !displayName.trimmed.isEmpty && Handle.isValid(handle), error: $error) {
          let joined: Joined = try await model.api.call("redeem_invite", [
            "token": token, "display_name": displayName.trimmed, "handle": handle.trimmed.lowercased(),
          ])
          model.pendingInviteToken = nil
          await model.didJoin(familyId: joined.familyId)
        } fields: {
          LabeledField("Your name", text: $displayName, prompt: "Kim", contentType: .givenName)
          HandleField(handle: $handle)
        }
      } else {
        FormScreen(title: "Scan the code", subtitle: "Ask a parent to open Me → Invite on their phone.",
                   actionTitle: "Continue", actionEnabled: InviteLink.token(from: typed) != nil, error: $error) {
          token = InviteLink.token(from: typed)
        } fields: {
          Button { scanning = true } label: { Label("Scan QR code", systemImage: "qrcode.viewfinder") }
            .buttonStyle(.pillSecondary)
          LabeledField("Or paste the code", text: $typed, prompt: "Invite code")
        }
      }
    }
    .onAppear { if token == nil, let initialToken { token = initialToken } }
    .fullScreenCover(isPresented: $scanning) {
      QRScannerView { value in
        scanning = false
        if let t = InviteLink.token(from: value) { token = t } else { error = "That's not a kinomy code." }
      } onCancel: { scanning = false }
    }
  }
}

/// Handles: 3–20 lowercase letters, numbers or underscores. Checked again on the server.
enum Handle {
  static func isValid(_ s: String) -> Bool {
    s.trimmed.lowercased().range(of: "^[a-z0-9_]{3,20}$", options: .regularExpression) != nil
  }
}

struct HandleField: View {
  @Binding var handle: String

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
      Text("Handle").sectionLabel()
      HStack(spacing: 2) {
        Text("$").font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.muted)
        TextField("", text: $handle, prompt: Text("yourname").foregroundStyle(Theme.muted))
          .textInputAutocapitalization(.never).autocorrectionDisabled()
          .onChange(of: handle) { _, new in
            let cleaned = String(new.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" }.prefix(20))
            if cleaned != new { handle = cleaned }
          }
      }
      .kinomyField()
      Text("Your family pays you at $\(handle.isEmpty ? "yourname" : handle).")
        .font(Theme.body(13)).foregroundStyle(Theme.muted)
    }
  }
}

extension String {
  var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
