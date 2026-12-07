import ClerkKit
import SwiftUI

/// App-wide state for the signed-in user: their families, the selected one,
/// and what the home screen shows. Everything here is read from the server.
@MainActor
@Observable
final class AppModel {
  enum Phase: Equatable { case loading, needsFamily, needsPin, ready, failed(String) }

  private(set) var phase: Phase = .loading
  private(set) var me: MeResponse?
  private(set) var home: Home?
  private(set) var activity: [ActivityItem] = []
  private(set) var activityHasMore = true
  /// Bumps on every realtime event for the selected family, so screens with
  /// their own data (store, register) can refetch.
  private(set) var version = 0

  /// A kid sign-in link opened while signed out. Memory only: it's good for
  /// 10 minutes, so there's no point keeping it across launches.
  var pendingKidLoginCode: String?

  /// An invite link that hasn't been used yet (kinomy://join?token=).
  /// Saved to disk so it survives signing up and the app being closed.
  private(set) var pendingInviteToken: String?

  let api = APIClient.shared
  /// The realtime socket; screens read live prices from `realtime.prices`.
  let realtime = Realtime()
  /// The 15-minute trading unlock (memory only).
  let tradeUnlock = TradeUnlock()
  private var lastCash: Int?

  private static let familyKey = "kinomy.selectedFamilyId"
  /// Remembered across launches; change it only through select(_:).
  private(set) var selectedFamilyId: String?

  var memberships: [MembershipSummary] { me?.memberships ?? [] }
  var current: MembershipSummary? { memberships.first { $0.familyId == selectedFamilyId } }
  var isParent: Bool { current?.role == .parent }

  init() {
    selectedFamilyId = UserDefaults.standard.string(forKey: AppModel.familyKey)
    pendingInviteToken = PendingInvite.load()
    realtime.onEvent = { [weak self] event in
      guard let self, event.familyId == self.selectedFamilyId else { return }
      self.version += 1
      Task { await self.refresh() }
    }
  }

  private func select(_ familyId: String?) {
    selectedFamilyId = familyId
    UserDefaults.standard.set(familyId, forKey: AppModel.familyKey)
  }

  // MARK: Invites

  /// Called when an invite link opens the app, signed in or not.
  func receiveInvite(_ token: String) {
    pendingInviteToken = token
    PendingInvite.save(token)
  }

  /// After the invite is used, or the server says it's dead.
  func clearInvite() {
    pendingInviteToken = nil
    PendingInvite.save(nil)
  }

  // MARK: Lifecycle

  /// After sign-in (or launch with a session): load families, pick one.
  func bootstrap() async {
    phase = .loading
    pendingKidLoginCode = nil // only means something while signed out
    do {
      me = try await api.call("me")
      if current == nil { select(memberships.first?.familyId) }
      realtime.start()
      PushRegistration.shared.requestAuthorization()
      try await enterCurrentFamily()
    } catch {
      phase = .failed((error as? APIError)?.errorDescription ?? error.localizedDescription)
    }
  }

  private func enterCurrentFamily() async throws {
    guard let current else {
      phase = .needsFamily
      return
    }
    guard current.hasPin else {
      phase = .needsPin
      return
    }
    try await loadHome()
    phase = .ready
  }

  func switchFamily(to familyId: String) async {
    guard familyId != selectedFamilyId else { return }
    select(familyId)
    home = nil
    activity = []
    lastCash = nil
    try? await enterCurrentFamily()
  }

  /// After creating or joining a family.
  func didJoin(familyId: String) async {
    select(familyId)
    realtime.refreshMemberships()
    await bootstrap()
  }

  func didSetPin() async {
    me = try? await api.call("me")
    try? await enterCurrentFamily()
  }

  func signOut() async {
    realtime.stop()
    await PushRegistration.shared.unregister()
    try? await Clerk.shared.auth.signOut()
    me = nil
    home = nil
    activity = []
    phase = .loading
  }

  // MARK: Data

  func refresh() async {
    try? await loadHome()
  }

  func loadHome() async throws {
    guard let familyId = selectedFamilyId else { return }
    async let home: Home = api.call("home", ["family_id": familyId])
    async let page: ActivityPage = api.call("activity", ["family_id": familyId, "limit": 30])
    let (h, p) = try await (home, page)

    if let previous = lastCash, let cash = h.balances.cashCents, cash > previous { Haptics.received() }
    lastCash = h.balances.cashCents
    withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
      self.home = h
      self.activity = p.items
    }
    activityHasMore = p.items.count == 30
  }

  func loadMoreActivity() async {
    guard activityHasMore, let familyId = selectedFamilyId, let last = activity.last else { return }
    guard let page: ActivityPage = try? await api.call(
      "activity", ["family_id": familyId, "before_seq": last.seq, "limit": 30]) else { return }
    activity.append(contentsOf: page.items)
    activityHasMore = page.items.count == 30
  }
}

/// The saved invite code. Kept at most 7 days (the longest invite lifetime);
/// the server is the real judge of whether it still works.
enum PendingInvite {
  private static let tokenKey = "kinomy.pendingInvite.token"
  private static let dateKey = "kinomy.pendingInvite.savedAt"
  private static let maxAge: TimeInterval = 7 * 24 * 3600

  static func load() -> String? {
    let d = UserDefaults.standard
    guard let token = d.string(forKey: tokenKey),
          let saved = d.object(forKey: dateKey) as? Date,
          Date().timeIntervalSince(saved) < maxAge else {
      save(nil)
      return nil
    }
    return token
  }

  static func save(_ token: String?) {
    let d = UserDefaults.standard
    if let token {
      d.set(token, forKey: tokenKey)
      d.set(Date(), forKey: dateKey)
    } else {
      d.removeObject(forKey: tokenKey)
      d.removeObject(forKey: dateKey)
    }
  }
}
