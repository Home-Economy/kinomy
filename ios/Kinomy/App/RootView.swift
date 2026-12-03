import ClerkKit
import SwiftUI

/// Signed out → auth. Signed in → onboarding until the member has a family
/// and a PIN, then the tabs.
struct RootView: View {
  @Environment(Clerk.self) private var clerk
  @Environment(AppModel.self) private var model
  @Environment(PinCoordinator.self) private var pins

  var body: some View {
    Group {
      if !clerk.isLoaded {
        SplashView()
      } else if clerk.user == nil {
        AuthRootView()
      } else {
        signedIn
      }
    }
    .task(id: clerk.user?.id) {
      if clerk.user != nil { await model.bootstrap() }
    }
    .sheet(item: Binding(get: { pins.prompt }, set: { if $0 == nil { pins.cancel() } })) { prompt in
      PinPromptSheet(prompt: prompt)
    }
  }

  @ViewBuilder private var signedIn: some View {
    switch model.phase {
    case .loading:
      SplashView()
    case .needsFamily:
      NavigationStack { FamilyStartView() }
    case .needsPin:
      SetPinView()
    case .ready:
      MainTabView()
    case .failed(let message):
      ErrorStateView(message: message) { Task { await model.bootstrap() } }
    }
  }
}

struct SplashView: View {
  var body: some View {
    VStack(spacing: Theme.Spacing.l) {
      Wordmark(size: 44)
      ProgressView().tint(Theme.muted)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .screenBackground()
  }
}

struct ErrorStateView: View {
  let message: String
  let retry: () -> Void
  @Environment(AppModel.self) private var model

  var body: some View {
    VStack(spacing: Theme.Spacing.l) {
      Mascot(pose: .worried, size: 120)
      Text("Can't load kinomy").screenTitle()
      Text(message).font(Theme.body(16)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
      Button("Try again", action: retry).buttonStyle(.pill)
      Button("Sign out") { Task { await model.signOut() } }.buttonStyle(.pillSecondary)
    }
    .padding(Theme.Spacing.xl)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .screenBackground()
  }
}
