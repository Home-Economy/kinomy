import SwiftUI

/// One PIN unlocks trading for 15 minutes (api.unlock_trading). Trading calls
/// carry the unlock token instead of the PIN. The token lives in memory only,
/// so quitting the app locks trading again.
@MainActor
@Observable
final class TradeUnlock {
  struct Token { let familyId: String; let membershipId: String; let value: String; let expiresAt: Date }

  private(set) var token: Token?

  /// When the unlock for this member runs out, or nil while locked.
  func expiresAt(for membership: MembershipSummary?) -> Date? {
    guard let token, let membership, token.familyId == membership.familyId,
          token.membershipId == membership.membershipId, token.expiresAt > .now else { return nil }
    return token.expiresAt
  }

  /// Runs a trading call with the unlock token, asking for the PIN first when
  /// there is none (or the server says it ran out). nil when the PIN was cancelled.
  func withAuth<T>(
    model: AppModel, pins: PinCoordinator,
    title: String = "Unlock trading for 15 minutes",
    _ call: (String) async throws -> T
  ) async throws -> T? {
    guard let familyId = model.selectedFamilyId, let me = model.current else { return nil }
    if expiresAt(for: me) != nil, let live = token {
      do {
        return try await call(live.value)
      } catch let error as APIError where error.code == "unlock_expired" {
        token = nil
      }
    }
    let unlocked: TradingUnlocked? = try await pins.withPin(membershipId: me.membershipId, title: title) { pin in
      try await model.api.unlockTrading(familyId: familyId, pin: pin)
    }
    guard let unlocked else { return nil }
    token = Token(familyId: familyId, membershipId: me.membershipId, value: unlocked.unlockToken, expiresAt: unlocked.expiresAt)
    return try await call(unlocked.unlockToken)
  }

  /// Locks now; the next trade asks for the PIN again.
  func lock(api: APIClient) async {
    guard let current = token else { return }
    token = nil
    try? await api.lockTrading(familyId: current.familyId, unlockToken: current.value)
  }
}

/// "12:40" with an open lock while trading is unlocked (tap to lock), or a quiet "Locked".
struct UnlockChip: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    if let expires = model.tradeUnlock.expiresAt(for: model.current), expires > Date() {
      TimelineView(.periodic(from: .now, by: 1)) { ctx in
        let left = Int(expires.timeIntervalSince(ctx.date).rounded(.up))
        if left > 0 {
          Button {
            Haptics.tap()
            Task { await model.tradeUnlock.lock(api: model.api) }
          } label: {
            Label(String(format: "%d:%02d", left / 60, left % 60), systemImage: "lock.open.fill")
              .font(Theme.body(13, weight: .semibold)).monospacedDigit()
              .foregroundStyle(Theme.gain)
              .padding(.horizontal, 10).padding(.vertical, 5)
              .background(Theme.gain.opacity(0.14), in: Capsule())
          }
          .accessibilityLabel("Trading unlocked for \(left / 60) minutes. Lock now")
        } else {
          lockedLabel
        }
      }
    } else {
      lockedLabel
    }
  }

  private var lockedLabel: some View {
    Label("Locked", systemImage: "lock.fill")
      .font(Theme.body(13, weight: .semibold))
      .foregroundStyle(Theme.muted)
      .padding(.horizontal, 10).padding(.vertical, 5)
      .background(Theme.surface2.opacity(0.7), in: Capsule())
      .accessibilityLabel("Trading locked. Your next trade asks for your PIN")
  }
}

/// Sets, moves or removes the auto-sell and loss limit on the kid's position.
struct PositionExitsView: View {
  let position: Position
  let done: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(PinCoordinator.self) private var pins
  @Environment(\.dismiss) private var dismiss
  @State private var tpOn = false
  @State private var slOn = false
  @State private var tpText = ""
  @State private var slText = ""
  @State private var error: String?

  private var long: Bool { !position.isShort }
  private var ref: Decimal? { model.realtime.price(for: position.symbol)?.price ?? position.price }
  private var tp: Decimal? { tpOn ? Market.decimal(from: tpText) : nil }
  private var sl: Decimal? { slOn ? Market.decimal(from: slText) : nil }

  private var wrong: Bool {
    guard let ref else { return false }
    if let tp, long ? tp <= ref : tp >= ref { return true }
    if let sl, long ? sl >= ref : sl <= ref { return true }
    return false
  }
  private var incomplete: Bool { (tpOn && tp == nil) || (slOn && sl == nil) }
  private var changed: Bool {
    tp != position.exits?.takeProfit?.price || sl != position.exits?.stopLoss?.price
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        HStack(alignment: .firstTextBaseline) {
          Text("Exits for \(position.symbol)").screenTitle()
          Spacer()
          UnlockChip()
        }
        Text("Now \(Market.price(ref)). \(long ? "Auto-sell goes above the price and the loss limit below it." : "For a short, auto-sell goes below the price and the loss limit above it.")")
          .font(Theme.body(15)).foregroundStyle(Theme.muted)

        exitRow("Auto-sell", isOn: $tpOn, text: $tpText, move: long ? 0.1 : -0.1)
        exitRow("Loss limit", isOn: $slOn, text: $slText, move: long ? -0.05 : 0.05)

        if wrong {
          Text(long ? "Auto-sell goes above the price and the loss limit below it." : "For a short, auto-sell goes below the price and the loss limit above it.")
            .font(Theme.body(13)).foregroundStyle(Theme.loss)
        }
        ErrorText(message: error)
        AsyncPillButton(title: tp != nil || sl != nil ? "Save exits" : "Remove exits") { await save() }
          .disabled(!changed || wrong || incomplete)
      }
      .padding(Theme.Spacing.l)
    }
    .screenBackground()
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Button { dismiss() } label: { Image(systemName: "xmark") }
          .foregroundStyle(Theme.text).accessibilityLabel("Close")
      }
    }
    .pinHost()
    .livePrices([position.symbol])
    .onAppear {
      if let t = position.exits?.takeProfit?.price { tpOn = true; tpText = Market.apiString(t) }
      if let s = position.exits?.stopLoss?.price { slOn = true; slText = Market.apiString(s) }
    }
  }

  private func exitRow(_ label: String, isOn: Binding<Bool>, text: Binding<String>, move: Decimal) -> some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
      Toggle(isOn: isOn) {
        Text(label).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
      }
      .tint(Theme.accent)
      .onChange(of: isOn.wrappedValue) { _, on in
        if on, text.wrappedValue.isEmpty, let ref { text.wrappedValue = Market.priceText(ref, movedBy: move) }
      }
      if isOn.wrappedValue {
        HStack(spacing: 4) {
          Text("$").foregroundStyle(Theme.muted)
          TextField("0", text: text)
            .keyboardType(.decimalPad)
            .font(Theme.body(22, weight: .semibold))
            .monospacedDigit()
        }
        .kinomyField()
      }
    }
  }

  private func save() async {
    guard let familyId = model.selectedFamilyId else { return }
    error = nil
    do {
      let saved: PositionExits?? = try await model.tradeUnlock.withAuth(model: model, pins: pins) { token in
        try await model.api.setPositionExits(
          familyId: familyId, symbol: position.symbol,
          takeProfitPrice: tp.map(Market.apiString), stopLossPrice: sl.map(Market.apiString),
          unlockToken: token)
      }
      guard saved != nil else { return } // PIN cancelled
      Haptics.success()
      done()
      dismiss()
    } catch {
      Haptics.error()
      self.error = errorMessage(error)
    }
  }
}
