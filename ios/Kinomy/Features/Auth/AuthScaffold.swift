import SwiftUI

/// Shared layout for every auth step: title, subtitle, fields, an error
/// line and one primary action at the bottom.
struct AuthScaffold<Fields: View>: View {
  let title: String
  var subtitle: String?
  let actionTitle: String
  var actionEnabled: Bool = true
  @Binding var error: String?
  let action: () async throws -> Void
  @ViewBuilder var fields: Fields

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        Text(title).screenTitle()
        if let subtitle {
          Text(subtitle).font(Theme.body(16)).foregroundStyle(Theme.muted)
        }
        fields.padding(.top, Theme.Spacing.s)
        ErrorText(message: error)
      }
      .padding(Theme.Spacing.xl)
    }
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom) {
      AsyncPillButton(title: actionTitle) { await run() }
        .disabled(!actionEnabled)
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.bottom, Theme.Spacing.l)
    }
    .screenBackground()
    .toolbarBackground(Theme.background, for: .navigationBar)
  }

  private func run() async {
    error = nil
    do {
      try await action()
    } catch {
      self.error = AuthFlow.message(for: error)
      if self.error != nil { Haptics.error() }
    }
  }
}

/// A text-button for secondary actions (resend code, forgot password).
struct AuthLinkButton: View {
  let title: String
  let action: () async throws -> Void
  @Binding var error: String?

  var body: some View {
    Button {
      Task {
        do { try await action() } catch { self.error = AuthFlow.message(for: error) }
      }
    } label: {
      Text(title).font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.accentText)
    }
    .frame(minHeight: Theme.Size.minTouch)
  }
}
