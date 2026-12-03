import AuthenticationServices
import ClerkKit
import SwiftUI

/// Drives the custom sign-in / sign-up flow. Mirrors ClerkKitUI's AuthView
/// routing: one combined entry (sign in, falling back to sign up when the
/// identifier is unknown), then a step per remaining requirement. Which steps
/// appear is decided at runtime from the Clerk instance's environment and the
/// SignIn / SignUp status — nothing about the instance's settings is
/// hardcoded here.
@MainActor
@Observable
final class AuthFlow {
  enum Step: Hashable {
    case kidScan
    case kidSetup(String) // invite token
    case signInPassword
    case signInCode(FactorStrategy)
    case signInSecondFactor
    case forgotPassword
    case newPassword
    case signUpCollect(SignUp.Field)
    case signUpVerify(SignUp.Field)
    case signUpProfile
  }

  var path: [Step] = []
  /// An invite the user already saw on the setup screen and chose to keep
  /// for after sign-up (parent invites), so it doesn't reopen.
  var deferredInviteToken: String?
  private(set) var signIn: SignIn?
  private(set) var signUp: SignUp?
  /// What the user typed on the first screen (shown on later steps).
  var identifier = ""

  /// Fields our flow can collect one at a time, in AuthView's priority order.
  static let fieldPriority: [SignUp.Field] = [.emailAddress, .phoneNumber, .username, .password]
  static let profileFields: Set<SignUp.Field> = [.firstName, .lastName, .legalAccepted]

  // MARK: Environment gating

  private var settings: Clerk.Environment.UserSettings? { Clerk.shared.environment?.userSettings }

  func attribute(_ key: String) -> Clerk.Environment.UserSettings.AttributesConfig? {
    settings?.attributes[key]
  }

  func attributeEnabled(_ key: String) -> Bool { attribute(key)?.enabled ?? false }

  var emailSignInEnabled: Bool { attribute("email_address").map { $0.enabled && $0.usedForFirstFactor } ?? false }
  var usernameSignInEnabled: Bool { attribute("username").map { $0.enabled && $0.usedForFirstFactor } ?? false }
  var showsIdentifierField: Bool { emailSignInEnabled || usernameSignInEnabled }

  var identifierPlaceholder: String {
    switch (emailSignInEnabled, usernameSignInEnabled) {
    case (true, true): "Email or username"
    case (true, false): "Email"
    default: "Username"
    }
  }

  var legalConsentEnabled: Bool { settings?.signUp.legalConsentEnabled ?? false }

  /// Social providers that can sign in, Apple first.
  var socialProviders: [OAuthProvider] {
    (settings?.social ?? [:]).values
      .filter { $0.enabled && $0.authenticatable }
      .map { OAuthProvider(strategy: $0.strategy) }
      .sorted { a, b in
        if a == .apple { return true }
        if b == .apple { return false }
        return a.name < b.name
      }
  }

  // MARK: Entry

  /// Sign in with the identifier; unknown identifiers start a sign-up.
  func start() async throws {
    let id = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
    do {
      let signIn = try await Clerk.shared.auth.signIn(id)
      try await route(signIn: signIn)
    } catch let error as ClerkAPIError where ["form_identifier_not_found", "invitation_account_not_exists"].contains(error.code) {
      let signUp: SignUp = if Self.looksLikeEmail(id) {
        try await Clerk.shared.auth.signUp(emailAddress: id)
      } else {
        try await Clerk.shared.auth.signUp(username: id)
      }
      try await route(signUp: signUp)
    }
  }

  /// A kid whose parent made their account: scanned code → server ticket →
  /// Clerk session. No email, no password.
  func signInAsKid(code: String) async throws {
    let ticket = try await APIClient.shared.kidLoginTicket(code: code)
    try await route(signIn: try await Clerk.shared.auth.signInWithTicket(ticket))
  }

  func showKidScan() { push(.kidScan) }
  func showKidSetup(token: String) { push(.kidSetup(token)) }

  /// A kid scanned a parent's invite: the server makes their login, joins
  /// them to the family, and returns a ticket that signs them in.
  func signUpAsKid(token: String, displayName: String, handle: String) async throws {
    let ticket = try await APIClient.shared.kidSignup(token: token, displayName: displayName, handle: handle)
    try await route(signIn: try await Clerk.shared.auth.signInWithTicket(ticket))
  }

  func continueWith(_ provider: OAuthProvider) async throws {
    // Apple must use the native sheet, not the web OAuth flow.
    let result: TransferFlowResult = if provider == .apple {
      try await Clerk.shared.auth.signInWithApple()
    } else {
      try await Clerk.shared.auth.signInWithOAuth(provider: provider)
    }
    switch result {
    case .signIn(let signIn): try await route(signIn: signIn)
    case .signUp(let signUp): try await route(signUp: signUp)
    }
  }

  // MARK: Routing (AuthNavigation.setToStepForStatus)

  func route(signIn: SignIn) async throws {
    self.signIn = signIn
    switch signIn.status {
    case .complete:
      finish()
    case .needsFirstFactor:
      let factors = signIn.supportedFirstFactors ?? []
      let hasPassword = factors.contains { $0.strategy == .password }
      let code = factors.first { $0.strategy == .emailCode } ?? factors.first { $0.strategy == .phoneCode }
      let prefersPassword = Clerk.shared.environment?.displayConfig.preferredSignInStrategy == .password
      if hasPassword && (prefersPassword || code == nil) {
        push(.signInPassword)
      } else if let code {
        try await sendFirstFactorCode(code)
        push(.signInCode(code.strategy))
      } else {
        throw AuthFlowError.unsupported
      }
    case .needsSecondFactor, .needsClientTrust:
      try await sendSecondFactorCodeIfNeeded()
      push(.signInSecondFactor)
    case .needsNewPassword:
      push(.newPassword)
    default:
      throw AuthFlowError.unsupported
    }
  }

  func route(signUp: SignUp) async throws {
    self.signUp = signUp
    switch signUp.status {
    case .complete:
      finish()
    case .missingRequirements:
      if let field = Self.firstByPriority(signUp.unverifiedFields) {
        switch field {
        case .emailAddress: _ = try await signUp.sendEmailCode()
        case .phoneNumber: _ = try await signUp.sendPhoneCode()
        default: break
        }
        push(.signUpVerify(field))
      } else if let field = Self.firstByPriority(signUp.missingFields) {
        push(.signUpCollect(field))
      } else if signUp.missingFields.allSatisfy({ Self.profileFields.contains($0) }), !signUp.missingFields.isEmpty {
        push(.signUpProfile)
      } else {
        throw AuthFlowError.unsupported
      }
    default:
      throw AuthFlowError.unsupported
    }
  }

  // MARK: Sign-in steps

  func submitPassword(_ password: String) async throws {
    guard let signIn else { throw AuthFlowError.unsupported }
    try await route(signIn: try await signIn.authenticateWithPassword(password))
  }

  func submitFirstFactorCode(_ code: String) async throws {
    guard let signIn else { throw AuthFlowError.unsupported }
    try await route(signIn: try await signIn.verifyCode(code))
  }

  func resendFirstFactorCode(_ strategy: FactorStrategy) async throws {
    guard let factor = signIn?.supportedFirstFactors?.first(where: { $0.strategy == strategy }) else { return }
    try await sendFirstFactorCode(factor)
  }

  private func sendFirstFactorCode(_ factor: Factor) async throws {
    guard let signIn else { return }
    if factor.strategy == .phoneCode {
      self.signIn = try await signIn.sendPhoneCode(phoneNumberId: factor.phoneNumberId)
    } else {
      self.signIn = try await signIn.sendEmailCode(emailAddressId: factor.emailAddressId)
    }
  }

  /// Authenticator apps need nothing sent; email/SMS second factors do.
  var secondFactorType: SignIn.MfaType? {
    let factors = signIn?.supportedSecondFactors ?? []
    if factors.contains(where: { $0.strategy == .totp }) { return .totp }
    if factors.contains(where: { $0.strategy == .phoneCode }) { return .phoneCode }
    if factors.contains(where: { $0.strategy == .emailCode }) { return .emailCode }
    return nil
  }

  func sendSecondFactorCodeIfNeeded() async throws {
    guard let signIn else { return }
    switch secondFactorType {
    case .phoneCode: self.signIn = try await signIn.sendMfaPhoneCode()
    case .emailCode: self.signIn = try await signIn.sendMfaEmailCode()
    default: break
    }
  }

  func submitSecondFactorCode(_ code: String) async throws {
    guard let signIn, let type = secondFactorType else { throw AuthFlowError.unsupported }
    try await route(signIn: try await signIn.verifyMfaCode(code, type: type))
  }

  var canResetPassword: Bool {
    signIn?.supportedFirstFactors?.contains { $0.strategy == .resetPasswordEmailCode || $0.strategy == .resetPasswordPhoneCode } ?? false
  }

  func startPasswordReset() async throws {
    guard let signIn else { return }
    let factors = signIn.supportedFirstFactors ?? []
    if factors.contains(where: { $0.strategy == .resetPasswordEmailCode }) {
      self.signIn = try await signIn.sendResetPasswordEmailCode()
    } else {
      self.signIn = try await signIn.sendResetPasswordPhoneCode()
    }
    push(.forgotPassword)
  }

  func submitResetCode(_ code: String) async throws {
    guard let signIn else { return }
    try await route(signIn: try await signIn.verifyCode(code))
  }

  func submitNewPassword(_ password: String) async throws {
    guard let signIn else { return }
    try await route(signIn: try await signIn.resetPassword(newPassword: password, signOutOfOtherSessions: true))
  }

  // MARK: Sign-up steps

  func submitField(_ field: SignUp.Field, value: String) async throws {
    guard let signUp else { throw AuthFlowError.unsupported }
    let updated: SignUp = switch field {
    case .emailAddress: try await signUp.update(emailAddress: value)
    case .phoneNumber: try await signUp.update(phoneNumber: value)
    case .username: try await signUp.update(username: value)
    case .password: try await signUp.update(password: value)
    default: signUp
    }
    try await route(signUp: updated)
  }

  func submitVerification(_ field: SignUp.Field, code: String) async throws {
    guard let signUp else { throw AuthFlowError.unsupported }
    let updated: SignUp = if field == .phoneNumber {
      try await signUp.verifyPhoneCode(code)
    } else {
      try await signUp.verifyEmailCode(code)
    }
    try await route(signUp: updated)
  }

  func resendVerification(_ field: SignUp.Field) async throws {
    guard let signUp else { return }
    if field == .phoneNumber {
      self.signUp = try await signUp.sendPhoneCode()
    } else {
      self.signUp = try await signUp.sendEmailCode()
    }
  }

  var profileNeedsFirstName: Bool { signUp?.missingFields.contains(.firstName) ?? false }
  var profileNeedsLastName: Bool { signUp?.missingFields.contains(.lastName) ?? false }
  var profileNeedsLegal: Bool { signUp?.missingFields.contains(.legalAccepted) ?? false }

  func submitProfile(firstName: String?, lastName: String?, legalAccepted: Bool?) async throws {
    guard let signUp else { throw AuthFlowError.unsupported }
    try await route(signUp: try await signUp.update(firstName: firstName, lastName: lastName, legalAccepted: legalAccepted))
  }

  // MARK: Helpers

  private func push(_ step: Step) {
    if path.last != step { path.append(step) }
  }

  /// Session is active; ContentView swaps to the app when clerk.user appears.
  private func finish() {
    path = []
    signIn = nil
    signUp = nil
    Haptics.success()
  }

  private static func firstByPriority(_ fields: [SignUp.Field]) -> SignUp.Field? {
    fieldPriority.first { fields.contains($0) }
  }

  static func looksLikeEmail(_ s: String) -> Bool {
    s.contains("@") && s.split(separator: "@").count == 2 && s.contains(".")
  }

  /// User-facing text for any error from the flow.
  static func message(for error: Error) -> String? {
    if isCancellation(error) { return nil }
    if let clerk = error as? ClerkAPIError { return clerk.longMessage ?? clerk.message ?? "Something went wrong." }
    if let flow = error as? AuthFlowError { return flow.errorDescription }
    if let api = error as? APIError { return api.errorDescription }
    return error.localizedDescription
  }

  static func isCancellation(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if let e = error as? ASAuthorizationError, e.code == .canceled { return true }
    if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin { return true }
    return false
  }
}

enum AuthFlowError: LocalizedError {
  case unsupported
  var errorDescription: String? { "This sign-in method isn't supported in the app yet." }
}
