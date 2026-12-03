import ClerkKit
import SwiftUI

struct SignInPasswordView: View {
  @Environment(AuthFlow.self) private var flow
  @State private var password = ""
  @State private var error: String?

  var body: some View {
    AuthScaffold(title: "Enter your password", subtitle: flow.identifier, actionTitle: "Sign in",
                 actionEnabled: !password.isEmpty, error: $error) {
      try await flow.submitPassword(password)
    } fields: {
      VStack(alignment: .leading, spacing: Theme.Spacing.s) {
        SecureField("", text: $password, prompt: Text("Password").foregroundStyle(Theme.muted))
          .textContentType(.password)
          .kinomyField()
        if flow.canResetPassword {
          AuthLinkButton(title: "Forgot password?", action: { try await flow.startPasswordReset() }, error: $error)
        }
      }
    }
  }
}

struct SignInCodeView: View {
  @Environment(AuthFlow.self) private var flow
  let strategy: FactorStrategy
  @State private var code = ""
  @State private var error: String?

  var body: some View {
    AuthScaffold(title: "Check your \(strategy == .phoneCode ? "messages" : "email")",
                 subtitle: "We sent a 6-digit code to \(flow.signIn?.identifier ?? flow.identifier).",
                 actionTitle: "Continue", actionEnabled: code.count == 6, error: $error) {
      try await flow.submitFirstFactorCode(code)
    } fields: {
      VStack(alignment: .leading, spacing: Theme.Spacing.s) {
        CodeField(code: $code)
        AuthLinkButton(title: "Send a new code", action: { try await flow.resendFirstFactorCode(strategy) }, error: $error)
      }
    }
  }
}

struct SecondFactorView: View {
  @Environment(AuthFlow.self) private var flow
  @State private var code = ""
  @State private var error: String?

  var body: some View {
    AuthScaffold(title: "Two-step verification",
                 subtitle: flow.secondFactorType == .totp
                   ? "Enter the code from your authenticator app."
                   : "Enter the code we just sent you.",
                 actionTitle: "Verify", actionEnabled: code.count == 6, error: $error) {
      try await flow.submitSecondFactorCode(code)
    } fields: {
      VStack(alignment: .leading, spacing: Theme.Spacing.s) {
        CodeField(code: $code)
        if flow.secondFactorType != .totp {
          AuthLinkButton(title: "Send a new code", action: { try await flow.sendSecondFactorCodeIfNeeded() }, error: $error)
        }
      }
    }
  }
}

struct ForgotPasswordView: View {
  @Environment(AuthFlow.self) private var flow
  @State private var code = ""
  @State private var error: String?

  var body: some View {
    AuthScaffold(title: "Reset your password",
                 subtitle: "Enter the code we sent to \(flow.signIn?.identifier ?? flow.identifier).",
                 actionTitle: "Continue", actionEnabled: code.count == 6, error: $error) {
      try await flow.submitResetCode(code)
    } fields: {
      CodeField(code: $code)
    }
  }
}

struct NewPasswordView: View {
  @Environment(AuthFlow.self) private var flow
  @State private var password = ""
  @State private var confirm = ""
  @State private var error: String?

  var body: some View {
    AuthScaffold(title: "New password", subtitle: "You'll be signed out on your other devices.",
                 actionTitle: "Save password", actionEnabled: password.count >= 8 && password == confirm, error: $error) {
      try await flow.submitNewPassword(password)
    } fields: {
      VStack(spacing: Theme.Spacing.m) {
        SecureField("", text: $password, prompt: Text("New password").foregroundStyle(Theme.muted))
          .textContentType(.newPassword).kinomyField()
        SecureField("", text: $confirm, prompt: Text("Confirm password").foregroundStyle(Theme.muted))
          .textContentType(.newPassword).kinomyField()
      }
    }
  }
}

/// Six-digit one-time code input with autofill from Messages/Mail.
struct CodeField: View {
  @Binding var code: String

  var body: some View {
    TextField("", text: $code, prompt: Text("6-digit code").foregroundStyle(Theme.muted))
      .keyboardType(.numberPad)
      .textContentType(.oneTimeCode)
      .font(Theme.body(22, weight: .semibold))
      .monospacedDigit()
      .kinomyField()
      .onChange(of: code) { _, new in
        let digits = String(new.filter(\.isNumber).prefix(6))
        if digits != new { code = digits }
      }
  }
}
