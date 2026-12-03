import ClerkKit
import SwiftUI

/// One screen for both signing in and creating an account. Social buttons
/// and the identifier field appear only if the Clerk instance enables them.
struct AuthStartView: View {
  @Environment(AuthFlow.self) private var flow
  @Environment(Clerk.self) private var clerk
  @State private var error: String?
  @FocusState private var focused: Bool

  var body: some View {
    @Bindable var flow = flow
    ScrollView {
      VStack(spacing: Theme.Spacing.xl) {
        VStack(spacing: Theme.Spacing.m) {
          Mascot(pose: .waving, size: 120)
          Wordmark(size: 40)
          Text("Your family's money, for real.")
            .font(Theme.body(16))
            .foregroundStyle(Theme.muted)
        }
        .padding(.top, Theme.Spacing.xxl)

        if clerk.environment == nil {
          ProgressView().tint(Theme.muted).padding(.top, Theme.Spacing.xxl)
        } else {
          VStack(spacing: Theme.Spacing.m) {
            ForEach(flow.socialProviders, id: \.self) { provider in
              SocialButton(provider: provider) { try await flow.continueWith(provider) } onError: { error = $0 }
            }
          }

          if flow.showsIdentifierField {
            if !flow.socialProviders.isEmpty { OrDivider() }
            VStack(spacing: Theme.Spacing.m) {
              TextField("", text: $flow.identifier, prompt: Text(flow.identifierPlaceholder).foregroundStyle(Theme.muted))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(flow.usernameSignInEnabled ? .default : .emailAddress)
                .textContentType(.username)
                .submitLabel(.continue)
                .focused($focused)
                .kinomyField()
              ErrorText(message: error)
              AsyncPillButton(title: "Continue") { await start() }
                .disabled(flow.identifier.trimmingCharacters(in: .whitespaces).isEmpty)
            }
          } else {
            ErrorText(message: error)
          }

          Button { flow.showKidScan() } label: {
            Label("I'm a kid: scan to sign in", systemImage: "qrcode.viewfinder")
          }
          .buttonStyle(.pillSecondary)
          Text("Your parent shows the code from their phone (Me → Kids).")
            .font(Theme.body(13))
            .foregroundStyle(Theme.muted)
            .multilineTextAlignment(.center)
        }
      }
      .padding(Theme.Spacing.xl)
    }
    .scrollDismissesKeyboard(.interactively)
    .screenBackground()
    .onSubmit { Task { await start() } }
  }

  private func start() async {
    error = nil
    focused = false
    do {
      try await flow.start()
    } catch {
      self.error = AuthFlow.message(for: error)
    }
  }
}

private struct SocialButton: View {
  let provider: OAuthProvider
  let action: () async throws -> Void
  let onError: (String?) -> Void

  var body: some View {
    AsyncPillButton(title: "Continue with \(provider.name)", style: .pillSecondary) {
      do {
        onError(nil)
        try await action()
      } catch {
        onError(AuthFlow.message(for: error))
      }
    }
    .overlay(alignment: .leading) {
      Image(systemName: provider == .apple ? "apple.logo" : "globe")
        .font(.system(size: 18, weight: .semibold))
        .foregroundStyle(Theme.text)
        .padding(.leading, Theme.Spacing.xl)
        .allowsHitTesting(false)
    }
  }
}

private struct OrDivider: View {
  var body: some View {
    HStack(spacing: Theme.Spacing.m) {
      Rectangle().fill(Theme.divider).frame(height: 1)
      Text("or").font(Theme.body(14)).foregroundStyle(Theme.muted)
      Rectangle().fill(Theme.divider).frame(height: 1)
    }
  }
}
