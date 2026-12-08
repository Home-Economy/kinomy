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
  /// Bumps on general realtime events for the selected family.
  private(set) var version = 0
  /// Scoped counters so store events don't refetch trading screens and vice versa.
  private(set) var storeVersion = 0
  private(set) var tradingVersion = 0

  @ObservationIgnored private var debouncedRefreshTask: Task<Void, Never>?
  @ObservationIgnored private var activeRefreshTask: Task<Void, Error>?
  @ObservationIgnored private var lastHomeLoadAt: Date = .distantPast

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
      self.handleRealtimeEvent(event)
    }
  }

  private func handleRealtimeEvent(_ event: Realtime.Event) {
    switch event.type {
    case "store_item":
      storeVersion += 1
      return
    case "store_sale":
      storeVersion += 1
      version += 1
      scheduleRefresh()
    case "order":
      tradingVersion += 1
      version += 1
      scheduleRefresh()
    case "transaction":
      tradingVersion += 1
      version += 1
      scheduleRefresh()
    case "notification":
      version += 1
      scheduleRefresh()
    default:
      storeVersion += 1
      tradingVersion += 1
      version += 1
      scheduleRefresh()
    }
  }

  /// Coalesces rapid bursts of realtime events (e.g. order + transaction + notification)
  /// and skips redundant refetches right after a local mutation already refreshed.
  private func scheduleRefresh() {
    debouncedRefreshTask?.cancel()
    debouncedRefreshTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(250))
      guard let self, !Task.isCancelled else { return }
      if Date().timeIntervalSince(self.lastHomeLoadAt) < 0.35 { return }
      await self.refresh()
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

  /// After sign-in (or launch with a session): paint immediately from disk cache
  /// when available, and fetch `me`, `home`, and `activity` in parallel when a
  /// family is already remembered (eliminates a full sequential launch RTT).
  func bootstrap(userId: String? = nil) async {
    pendingKidLoginCode = nil // only means something while signed out
    let hydrated = await hydrateSnapshot(userId: userId)
    if !hydrated {
      phase = .loading
    }

    do {
      if let rememberedFamilyId = selectedFamilyId {
        async let meRaw = api.callRaw("me")
        async let homeRaw: Data? = try? api.callRaw("home", ["family_id": rememberedFamilyId])
        async let activityRaw: Data? = try? api.callRaw("activity", ["family_id": rememberedFamilyId, "limit": 30])

        let (mData, hData, aData) = try await (meRaw, homeRaw, activityRaw)
        let freshMe = try await api.decodeOffMain(MeResponse.self, from: mData)
        me = freshMe
        if current == nil { select(memberships.first?.familyId) }
        realtime.start()
        PushRegistration.shared.requestAuthorization()

        guard let current else {
          phase = .needsFamily
          return
        }
        guard current.hasPin else {
          phase = .needsPin
          return
        }

        if current.familyId == rememberedFamilyId, let hData {
          let freshHome = try await api.decodeOffMain(Home.self, from: hData)
          let freshActivity: ActivityPage? = if let aData {
            try? await api.decodeOffMain(ActivityPage.self, from: aData)
          } else { nil }
          applyHome(freshHome, activityPage: freshActivity, animated: hydrated)
          persistSnapshot(userId: userId, familyId: current.familyId, meData: mData, homeData: hData, activityData: aData)
          phase = .ready
          if freshActivity == nil {
            Task { await self.refreshActivityOnly(familyId: current.familyId) }
          }
          return
        }

        try await loadHome(userId: userId, meData: mData)
        phase = .ready
      } else {
        let mData = try await api.callRaw("me")
        me = try await api.decodeOffMain(MeResponse.self, from: mData)
        if current == nil { select(memberships.first?.familyId) }
        realtime.start()
        PushRegistration.shared.requestAuthorization()
        try await enterCurrentFamily(userId: userId, meData: mData)
      }
    } catch {
      if !hydrated {
        phase = .failed((error as? APIError)?.errorDescription ?? error.localizedDescription)
      }
    }
  }

  /// Refreshes family metadata (`me` + `home`) in place without tearing down the UI.
  func refreshFamilyMetadata() async {
    guard let familyId = selectedFamilyId else { return }
    async let meTask: MeResponse? = try? api.call("me")
    async let homeTask: Void = refresh()
    if let freshMe = await meTask {
      me = freshMe
    }
    _ = await homeTask
  }

  private func enterCurrentFamily(userId: String? = nil, meData: Data? = nil) async throws {
    guard let current else {
      phase = .needsFamily
      return
    }
    guard current.hasPin else {
      phase = .needsPin
      return
    }
    try await loadHome(userId: userId, meData: meData)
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
    debouncedRefreshTask?.cancel()
    activeRefreshTask?.cancel()
    realtime.stop()
    await PushRegistration.shared.unregister()
    try? await Clerk.shared.auth.signOut()
    api.clearCaches()
    SnapshotStore.clearAll()
    me = nil
    home = nil
    activity = []
    phase = .loading
  }

  // MARK: Data

  func refresh() async {
    if let active = activeRefreshTask {
      try? await active.value
      return
    }
    let task = Task<Void, Error> {
      try await self.loadHome()
    }
    activeRefreshTask = task
    defer { activeRefreshTask = nil }
    try? await task.value
  }

  func loadHome(userId: String? = nil, meData: Data? = nil) async throws {
    guard let familyId = selectedFamilyId else { return }
    async let homeRaw = api.callRaw("home", ["family_id": familyId])
    async let pageRaw: Data? = try? api.callRaw("activity", ["family_id": familyId, "limit": 30])
    let (hData, pData) = try await (homeRaw, pageRaw)
    let h = try await api.decodeOffMain(Home.self, from: hData)
    let p: ActivityPage? = if let pData {
      try? await api.decodeOffMain(ActivityPage.self, from: pData)
    } else { nil }
    applyHome(h, activityPage: p, animated: true)
    persistSnapshot(userId: userId ?? Clerk.shared.user?.id, familyId: familyId, meData: meData, homeData: hData, activityData: pData)
  }

  private func applyHome(_ h: Home, activityPage: ActivityPage?, animated: Bool) {
    lastHomeLoadAt = Date()
    if let previous = lastCash, let cash = h.balances.cashCents, cash > previous { Haptics.received() }
    lastCash = h.balances.cashCents
    let apply = {
      self.home = h
      if let p = activityPage {
        self.activity = p.items
        self.activityHasMore = p.items.count == 30
      }
    }
    if animated {
      withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { apply() }
    } else {
      apply()
    }
  }

  private func refreshActivityOnly(familyId: String) async {
    guard let p: ActivityPage = try? await api.call("activity", ["family_id": familyId, "limit": 30]),
          selectedFamilyId == familyId else { return }
    activity = p.items
    activityHasMore = p.items.count == 30
  }

  private func hydrateSnapshot(userId: String?) async -> Bool {
    guard let uid = userId ?? Clerk.shared.user?.id,
          let familyId = selectedFamilyId,
          let snap = await SnapshotStore.load(userId: uid, familyId: familyId) else { return false }
    guard let cachedMe = try? await api.decodeOffMain(MeResponse.self, from: snap.me),
          let cachedHome = try? await api.decodeOffMain(Home.self, from: snap.home) else { return false }
    let cachedActivity = snap.activity.flatMap { try? APIClient.makeDecoder().decode(ActivityPage.self, from: $0) }
    me = cachedMe
    guard let cur = current, cur.familyId == familyId, cur.hasPin else { return false }
    home = cachedHome
    lastCash = cachedHome.balances.cashCents
    if let p = cachedActivity {
      activity = p.items
      activityHasMore = p.items.count == 30
    }
    phase = .ready
    return true
  }

  private func persistSnapshot(userId: String?, familyId: String, meData: Data?, homeData: Data, activityData: Data?) {
    guard let uid = userId else { return }
    SnapshotStore.save(userId: uid, familyId: familyId, meData: meData, homeData: homeData, activityData: activityData)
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

/// Persists raw JSON snapshots of `me`, `home`, and `activity` under Library/Caches
/// so cold launches paint immediately while fresh network data loads in parallel.
enum SnapshotStore {
  struct Snapshot: Sendable {
    let me: Data
    let home: Data
    let activity: Data?
  }

  private static var rootDir: URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("kinomy-snapshots", isDirectory: true)
  }

  private static func safe(_ raw: String) -> String {
    raw.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
  }

  private static func dir(userId: String, familyId: String) -> URL {
    rootDir.appendingPathComponent(safe(userId), isDirectory: true)
      .appendingPathComponent(safe(familyId), isDirectory: true)
  }

  static func load(userId: String, familyId: String) async -> Snapshot? {
    let folder = dir(userId: userId, familyId: familyId)
    return await Task.detached(priority: .userInitiated) {
      let fm = FileManager.default
      let meURL = folder.appendingPathComponent("me.json")
      let homeURL = folder.appendingPathComponent("home.json")
      guard let me = try? Data(contentsOf: meURL),
            let home = try? Data(contentsOf: homeURL) else { return nil }
      // Ignore very old snapshots (> 7 days).
      if let attrs = try? fm.attributesOfItem(atPath: homeURL.path),
         let mod = attrs[.modificationDate] as? Date,
         Date().timeIntervalSince(mod) > 7 * 24 * 3600 {
        return nil
      }
      let activity = try? Data(contentsOf: folder.appendingPathComponent("activity.json"))
      return Snapshot(me: me, home: home, activity: activity)
    }.value
  }

  static func save(userId: String, familyId: String, meData: Data?, homeData: Data, activityData: Data?) {
    let folder = dir(userId: userId, familyId: familyId)
    Task.detached(priority: .utility) {
      let fm = FileManager.default
      try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
      if let meData { try? meData.write(to: folder.appendingPathComponent("me.json"), options: .atomic) }
      try? homeData.write(to: folder.appendingPathComponent("home.json"), options: .atomic)
      if let activityData { try? activityData.write(to: folder.appendingPathComponent("activity.json"), options: .atomic) }
    }
  }

  static func clearAll() {
    let root = rootDir
    Task.detached(priority: .utility) {
      try? FileManager.default.removeItem(at: root)
    }
  }
}
