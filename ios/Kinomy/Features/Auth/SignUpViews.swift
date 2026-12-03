import ClerkKit
import SwiftUI

/// Collects one missing sign-up field (email, phone, username or password).
struct SignUpFieldView: View {
  @Environment(AuthFlow.self) private var flow
  let field: SignUp.Field
  @State private var value = ""
  @State private var error: String?

  var body: some View {
    AuthScaffold(title: title, subtitle: subtitle, actionTitle: "Continue",
                 actionEnabled: !value.trimmingCharacters(in: .whitespaces).isEmpty, error: $error) {
      try await flow.submitField(field, value: field == .password ? value : value.trimmingCharacters(in: .whitespaces))
    } fields: {
      input
    }
  }

  @ViewBuilder private var input: some View {
    switch field {
    case .password:
      SecureField("", text: $value, prompt: Text("Password").foregroundStyle(Theme.muted))
        .textContentType(.newPassword).kinomyField()
    case .emailAddress:
      TextField("", text: $value, prompt: Text("you@example.com").foregroundStyle(Theme.muted))
        .keyboardType(.emailAddress).textContentType(.emailAddress)
        .textInputAutocapitalization(.never).autocorrectionDisabled().kinomyField()
    case .phoneNumber:
      TextField("", text: $value, prompt: Text("+1 555 123 4567").foregroundStyle(Theme.muted))
        .keyboardType(.phonePad).textContentType(.telephoneNumber).kinomyField()
    default:
      TextField("", text: $value, prompt: Text("Username").foregroundStyle(Theme.muted))
        .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled().kinomyField()
    }
  }

  private var title: String {
    switch field {
    case .password: "Create a password"
    case .emailAddress: "Add your email"
    case .phoneNumber: "Add your phone"
    default: "Pick a username"
    }
  }

  private var subtitle: String? {
    switch field {
    case .password: "At least 8 characters."
    case .username: "You'll use it to sign in. No email needed."
    default: nil
    }
  }
}

struct SignUpVerifyView: View {
  @Environment(AuthFlow.self) private var flow
  let field: SignUp.Field
  @State private var code = ""
  @State private var error: String?

  var body: some View {
    AuthScaffold(title: field == .phoneNumber ? "Verify your phone" : "Verify your email",
                 subtitle: "We sent a 6-digit code to \((field == .phoneNumber ? flow.signUp?.phoneNumber : flow.signUp?.emailAddress) ?? "you").",
                 actionTitle: "Verify", actionEnabled: code.count == 6, error: $error) {
      try await flow.submitVerification(field, code: code)
    } fields: {
      VStack(alignment: .leading, spacing: Theme.Spacing.s) {
        CodeField(code: $code)
        AuthLinkButton(title: "Send a new code", action: { try await flow.resendVerification(field) }, error: $error)
      }
    }
  }
}

/// Name and/or legal consent, whichever the instance requires.
struct SignUpProfileView: View {
  @Environment(AuthFlow.self) private var flow
  @State private var firstName = ""
  @State private var lastName = ""
  @State private var accepted = false
  @State private var error: String?

  var body: some View {
    AuthScaffold(title: "Almost done", actionTitle: "Create account", actionEnabled: canSubmit, error: $error) {
      try await flow.submitProfile(
        firstName: flow.profileNeedsFirstName ? firstName.trimmingCharacters(in: .whitespaces) : nil,
        lastName: flow.profileNeedsLastName ? lastName.trimmingCharacters(in: .whitespaces) : nil,
        legalAccepted: flow.profileNeedsLegal ? accepted : nil)
    } fields: {
      VStack(alignment: .leading, spacing: Theme.Spacing.m) {
        if flow.profileNeedsFirstName {
          TextField("", text: $firstName, prompt: Text("First name").foregroundStyle(Theme.muted))
            .textContentType(.givenName).kinomyField()
        }
        if flow.profileNeedsLastName {
          TextField("", text: $lastName, prompt: Text("Last name").foregroundStyle(Theme.muted))
            .textContentType(.familyName).kinomyField()
        }
        if flow.profileNeedsLegal {
          Toggle(isOn: $accepted) {
            Text("I agree to the Terms of Service and Privacy Policy")
              .font(Theme.body(15)).foregroundStyle(Theme.text)
          }
          .tint(Theme.accent)
          .frame(minHeight: Theme.Size.minTouch)
        }
      }
    }
  }

  private var canSubmit: Bool {
    (!flow.profileNeedsFirstName || !firstName.trimmingCharacters(in: .whitespaces).isEmpty)
      && (!flow.profileNeedsLastName || !lastName.trimmingCharacters(in: .whitespaces).isEmpty)
      && (!flow.profileNeedsLegal || accepted)
  }
}
