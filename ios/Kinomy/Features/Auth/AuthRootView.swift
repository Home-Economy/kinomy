import SwiftUI

/// Signed-out entry point: the combined start screen and every follow-up step.
struct AuthRootView: View {
  @Environment(AppModel.self) private var model
  @State private var flow = AuthFlow()

  var body: some View {
    NavigationStack(path: $flow.path) {
      AuthStartView()
        .navigationDestination(for: AuthFlow.Step.self) { step in
          switch step {
          case .kidScan: KidSignInView()
          case .signInPassword: SignInPasswordView()
          case .signInCode(let strategy): SignInCodeView(strategy: strategy)
          case .signInSecondFactor: SecondFactorView()
          case .forgotPassword: ForgotPasswordView()
          case .newPassword: NewPasswordView()
          case .signUpCollect(let field): SignUpFieldView(field: field)
          case .signUpVerify(let field): SignUpVerifyView(field: field)
          case .signUpProfile: SignUpProfileView()
          }
        }
    }
    .environment(flow)
    .tint(Theme.accentText)
    // A kid sign-in link (e.g. scanned with the Camera app) opens the kid step.
    .onAppear(perform: openKidLinkIfAny)
    .onChange(of: model.pendingKidLoginCode) { _, _ in openKidLinkIfAny() }
  }

  private func openKidLinkIfAny() {
    if model.pendingKidLoginCode != nil, flow.path.last != .kidScan { flow.path = [.kidScan] }
  }
}
