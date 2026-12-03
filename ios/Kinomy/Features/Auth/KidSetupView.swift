import SwiftUI

/// A new kid scanned their parent's invite: they pick their own name and
/// handle, the server makes their login, and they're signed in. The PIN comes
/// right after (the app asks every new member for one).
struct KidSetupView: View {
  let token: String
  @Environment(AuthFlow.self) private var flow
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var preview: InvitePreview?
  @State private var loadError: String?
  @State private var name = ""
  @State private var handle = ""
  @State private var error: String?

  var body: some View {
    Group {
      if let preview, preview.kind == "kid" {
        AuthScaffold(title: "Join the \(preview.familyName) family",
                     subtitle: "Pick how your family sees you. You'll choose a PIN next.",
                     actionTitle: "Join", actionEnabled: !name.trimmed.isEmpty && Handle.isValid(handle), error: $error) {
          // This invite is being used now; don't reopen it as a join sheet later.
          model.clearInvite()
          try await flow.signUpAsKid(token: token, displayName: name.trimmed, handle: handle.trimmed.lowercased())
        } fields: {
          VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            Mascot(pose: .waving, size: 90).frame(maxWidth: .infinity)
            LabeledField("Your name", text: $name, prompt: "Kim", contentType: .givenName)
            HandleField(handle: $handle)
          }
        }
      } else if let preview {
        // A parent invite: parents make their own account; the invite is kept
        // and opens by itself once they're signed in.
        messageView(icon: "person.2.fill",
                    title: "Invite to the \(preview.familyName) family",
                    text: "This code is for a parent. Create your account first; you'll join the family right after.",
                    button: "Create my account") {
          flow.deferredInviteToken = token
          model.receiveInvite(token)
          flow.path = []
        }
      } else if let loadError {
        messageView(icon: "exclamationmark.circle", title: "Can't use this code", text: loadError, button: "Scan again") {
          model.clearInvite()
          dismiss()
        }
      } else {
        ProgressView().tint(Theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity).screenBackground()
      }
    }
    .task(id: token) { await load() }
  }

  private func load() async {
    loadError = nil
    do {
      preview = try await APIClient.shared.invitePreview(token: token)
    } catch {
      loadError = errorMessage(error)
    }
  }

  private func messageView(icon: String, title: String, text: String, button: String, action: @escaping () -> Void) -> some View {
    VStack(spacing: Theme.Spacing.l) {
      Spacer()
      Image(systemName: icon).font(.system(size: 48)).foregroundStyle(Theme.accentText)
      Text(title).screenTitle().multilineTextAlignment(.center)
      Text(text).font(Theme.body(16)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
      Spacer()
      Button(button, action: action).buttonStyle(.pill)
    }
    .padding(Theme.Spacing.xl)
    .screenBackground()
  }
}
