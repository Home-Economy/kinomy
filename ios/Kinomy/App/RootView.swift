import ClerkKit
import SwiftUI

/// Signed out → auth. Signed in → onboarding until the member has a family
/// and a PIN, then the tabs.
struct RootView: View {
  @Environment(Clerk.self) private var clerk
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var scenePhase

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
      if let userId = clerk.user?.id { await model.bootstrap(userId: userId) }
    }
    .onChange(of: scenePhase) { _, phase in
      switch phase {
      case .active:
        model.realtime.setForeground(true)
        if model.phase == .ready { Task { await model.refresh() } }
      case .background:
        model.realtime.setForeground(false)
      default:
        break
      }
    }
    .pinHost()
  }

  @ViewBuilder private var signedIn: some View {
    switch model.phase {
    case .loading:
      SplashView()
    case .needsFamily:
      FamilyStartView()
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
      Mascot(pose: .shrug, size: 130)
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
