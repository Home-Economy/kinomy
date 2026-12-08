import SwiftUI

/// Pay / Request / Charge: cents-shifting keypad → who + note → slide to confirm → PIN → celebratory receipt.
/// The server decides everything (balance, limits, frozen); this only asks.
struct MoneyFlow: View {
  enum Mode: String, Identifiable {
    case pay, request, charge
    var id: String { rawValue }
  }

  let mode: Mode
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var cents = 0
  @State private var path: [Step] = []
  @State private var receipt: Receipt?

  /// The amount rides in the path value: the root body never reads `cents`, so a
  /// destination closure reading it directly can be built from a stale body and show $0.
  enum Step: Hashable {
    case recipient(cents: Int)
    var cents: Int { switch self { case .recipient(let cents): cents } }
  }
  struct Receipt { let amount: Int; let who: String; let memo: String? }

  var body: some View {
    NavigationStack(path: $path) {
      Group {
        if let receipt {
          ReceiptView(mode: mode, receipt: receipt, senderName: model.current?.displayName ?? "You") { dismiss() }
            .transition(.asymmetric(
              insertion: .opacity.combined(with: .scale(scale: 0.94)),
              removal: .opacity
            ))
        } else {
          AmountEntry(mode: mode, cents: $cents) { amount in path.append(.recipient(cents: amount)) }
            .transition(.opacity)
        }
      }
      .animation(KinomyMotion.snappy, value: receipt != nil)
      .navigationDestination(for: Step.self) { step in
        let amount = step.cents
        RecipientStep(mode: mode, cents: amount) { who, note in
          withAnimation(KinomyMotion.snappy) {
            receipt = Receipt(amount: amount, who: who, memo: note)
            path = []
          }
          Task { await model.refresh() }
        }
      }
      .toolbar {
        if receipt == nil {
          ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: { Image(systemName: "xmark") }
              .foregroundStyle(Theme.text).accessibilityLabel("Close")
          }
        }
      }
    }
    .tint(Theme.accentText)
    .pinHost()
    .presentationBackground(Theme.background)
  }
}

private struct AmountEntry: View {
  let mode: MoneyFlow.Mode
  @Binding var cents: Int
  let next: (Int) -> Void
  @Environment(AppModel.self) private var model
  @State private var bump = 0
  @State private var popTick = 0

  private let quickAmounts = [500, 1000, 2000, 5000]

  private var availableCash: Int? {
    guard mode == .pay, !model.isParent else { return nil }
    return model.home?.balances.cashCents
  }

  private var overBalance: Bool {
    guard let cash = availableCash else { return false }
    return cents > cash
  }

  private var canContinue: Bool {
    cents > 0 && !overBalance
  }

  var body: some View {
    VStack(spacing: Theme.Spacing.m) {
      Spacer()

      VStack(spacing: Theme.Spacing.s) {
        Text(mode == .pay ? "Enter amount" : mode == .request ? "Request amount" : "Charge amount")
          .sectionLabel()

        Text(Money.format(cents))
          .font(Theme.display(64)).tracking(Theme.displayTracking(64))
          .foregroundStyle(overBalance ? Theme.loss : (cents == 0 ? Theme.muted : Theme.text))
          .monospacedDigit()
          .contentTransition(.numericText(value: Double(cents)))
          .lineLimit(1).minimumScaleFactor(0.4)
          .phaseAnimator([0, 1], trigger: popTick) { view, phase in
            view.scaleEffect(phase == 1 ? 1.045 : 1)
          } animation: { _ in .spring(response: 0.16, dampingFraction: 0.55) }
          .phaseAnimator([0, 1, 2], trigger: bump) { view, phase in
            view.offset(x: phase == 1 ? -9 : phase == 2 ? 7 : 0)
          } animation: { _ in .spring(response: 0.1, dampingFraction: 0.35) }
          .animation(KinomyMotion.snappy, value: overBalance)
          .animation(KinomyMotion.snappy, value: cents == 0)

        if let cash = availableCash {
          Text(overBalance ? "More than your \(Money.format(cash)) balance" : "\(Money.format(cash)) available")
            .font(Theme.body(15, weight: .medium))
            .foregroundStyle(overBalance ? Theme.loss : Theme.muted)
            .contentTransition(.interpolate)
            .animation(KinomyMotion.snappy, value: overBalance)
        } else {
          Text("Digits fill from cents")
            .font(Theme.body(13, weight: .medium))
            .foregroundStyle(Theme.muted.opacity(cents == 0 ? 0.8 : 0))
            .animation(KinomyMotion.snappy, value: cents == 0)
        }
      }

      Spacer()

      // Quick preset chips
      HStack(spacing: Theme.Spacing.s) {
        ForEach(quickAmounts, id: \.self) { preset in
          let active = cents == preset
          Button {
            Haptics.tap()
            withAnimation(KinomyMotion.snappy) {
              cents = preset
              popTick += 1
            }
          } label: {
            Text(Money.format(preset).replacingOccurrences(of: ".00", with: ""))
              .font(Theme.body(14, weight: .semibold))
              .foregroundStyle(active ? Theme.onAccent : Theme.text)
              .padding(.horizontal, 14)
              .padding(.vertical, 8)
              .background(active ? Theme.accent : Theme.surface, in: Capsule())
          }
          .buttonStyle(CardPressStyle())
        }
      }

      NumberPad(
        bottomLeft: .doubleZero,
        onKey: { key in withAnimation(KinomyMotion.snappy) { apply(key) } },
        onClear: {
          guard cents > 0 else { return }
          withAnimation(KinomyMotion.snappy) {
            cents = 0
            popTick += 1
          }
        }
      )

      Button(mode == .pay ? "Choose who to pay" : mode == .request ? "Choose who to ask" : "Choose kid") {
        Haptics.tap()
        next(cents)
      }
      .buttonStyle(.pill)
      .disabled(!canContinue)
    }
    .padding(.horizontal, Theme.Spacing.xl)
    .padding(.bottom, Theme.Spacing.l)
    .screenBackground()
  }

  private func apply(_ key: NumberPad.Key) {
    switch key {
    case .digit(let d):
      guard let next = Money.appendDigit(cents, d) else {
        bump += 1
        Haptics.error()
        return
      }
      if next == cents && d == 0 { return }
      cents = next
      popTick += 1
      Haptics.tap()
    case .doubleZero:
      guard cents > 0, let next = Money.appendDoubleZero(cents) else {
        if cents > 0 { bump += 1; Haptics.error() }
        return
      }
      cents = next
      popTick += 1
      Haptics.tap()
    case .delete:
      guard cents > 0 else { return }
      cents = Money.dropDigit(cents)
      popTick += 1
      Haptics.tap()
    case .decimal:
      break
    }
  }
}

private struct RecipientStep: View {
  let mode: MoneyFlow.Mode
  let cents: Int
  let done: (String, String?) -> Void

  @Environment(AppModel.self) private var model
  @Environment(PinCoordinator.self) private var pins
  @State private var selected: MemberCard?
  @State private var memo = ""
  @State private var error: String?
  /// One key per intent: a retry after a network error can't pay twice.
  /// Changing who or the note makes it a new intent. (A new amount pushes a
  /// fresh step, so it gets a fresh key too.)
  @State private var idempotencyKey = APIClient.newIdempotencyKey()

  private let quickEmoji = ["🍕", "🎮", "🎬", "🧋", "🎁", "💸"]

  /// Parents share the bank, so they only pay or charge kids.
  private var candidates: [MemberCard] {
    let me = model.current?.membershipId
    return (model.home?.members ?? []).filter { m in
      m.membershipId != me && (!model.isParent || m.role == .kid) && (mode != .charge || m.role == .kid)
    }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        HStack(alignment: .firstTextBaseline) {
          Text(Money.format(cents)).screenTitle().monospacedDigit()
          Spacer()
          Text(mode == .request ? "Request" : mode == .charge ? "Charge" : "Pay")
            .font(Theme.body(13, weight: .semibold))
            .foregroundStyle(mode == .charge ? Theme.caramel : Theme.accentText)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background((mode == .charge ? Theme.caramel : Theme.accent).opacity(0.18), in: Capsule())
        }

        Text(mode == .request ? "Request from" : mode == .charge ? "Charge" : "Pay").sectionLabel()

        VStack(spacing: Theme.Spacing.s) {
          ForEach(Array(candidates.enumerated()), id: \.element.id) { idx, m in
            let isSelected = selected == m
            Button {
              withAnimation(KinomyMotion.snappy) { selected = m }
              Haptics.tap()
            } label: {
              HStack(spacing: Theme.Spacing.m) {
                Avatar(name: m.displayName)
                VStack(alignment: .leading, spacing: 2) {
                  Text(m.displayName).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                  Text("$\(m.handle)").font(Theme.body(14)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                  .font(.system(size: 22))
                  .foregroundStyle(isSelected ? Theme.accentText : Theme.surface2)
                  .symbolEffect(.bounce, value: isSelected)
              }
              .padding(Theme.Spacing.l)
              .background(
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                  .fill(isSelected ? Theme.accent.opacity(0.14) : Theme.surface)
              )
              .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                  .strokeBorder(isSelected ? Theme.accent : Color.clear, lineWidth: 1.5)
              )
              .contentShape(Rectangle())
            }
            .buttonStyle(CardPressStyle())
            .staggeredAppear(idx)
          }
        }

        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
          LabeledField("Note", text: $memo, prompt: mode == .request ? "What's it for?" : "Add a note")
          HStack(spacing: Theme.Spacing.s) {
            ForEach(quickEmoji, id: \.self) { em in
              Button {
                Haptics.tap()
                let joined = memo.trimmed.isEmpty ? em : "\(memo.trimmed) \(em)"
                memo = String(joined.prefix(140))
              } label: {
                Text(em)
                  .font(.system(size: 20))
                  .frame(width: 40, height: 40)
                  .background(Theme.surface, in: Circle())
              }
              .buttonStyle(CardPressStyle())
              .accessibilityLabel("Add \(em)")
            }
          }
        }

        ErrorText(message: error)
      }
      .padding(Theme.Spacing.xl)
    }
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom) {
      SlideToConfirm(
        title: slideTitle,
        completedTitle: mode == .request ? "Requesting…" : mode == .charge ? "Charging…" : "Sending…",
        icon: mode == .request ? "paperplane.fill" : mode == .charge ? "bolt.fill" : "arrow.right",
        accentColor: mode == .charge ? Theme.caramel : Theme.accent,
        isEnabled: selected != nil
      ) {
        await submit()
      }
      .padding(.horizontal, Theme.Spacing.xl)
      .padding(.top, Theme.Spacing.s)
      .padding(.bottom, Theme.Spacing.l)
      .background(Theme.background)
    }
    .screenBackground()
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      if selected == nil && candidates.count == 1 {
        selected = candidates.first
      }
    }
    .onChange(of: selected) { _, _ in idempotencyKey = APIClient.newIdempotencyKey() }
    .onChange(of: memo) { _, _ in idempotencyKey = APIClient.newIdempotencyKey() }
  }

  private var slideTitle: String {
    guard let who = selected?.displayName else {
      return mode == .request ? "Pick someone to ask" : "Pick someone first"
    }
    return switch mode {
    case .pay: "Slide to pay \(who)"
    case .request: "Slide to ask \(who)"
    case .charge: "Slide to charge \(who)"
    }
  }

  private func submit() async {
    guard let to = selected, let familyId = model.selectedFamilyId, let me = model.current else { return }
    error = nil
    let note: String? = memo.trimmed.isEmpty ? nil : memo.trimmed
    do {
      switch mode {
      case .request:
        let _: RequestCreated = try await model.api.call("request_money", [
          "family_id": familyId, "from_membership_id": to.membershipId, "amount_cents": cents,
          "memo": note, "idempotency_key": idempotencyKey,
        ])
      case .pay, .charge:
        let title = "\(mode == .pay ? "Pay" : "Charge") \(to.displayName) \(Money.format(cents))"
        let result: MoneyResult? = try await pins.withPin(membershipId: me.membershipId, title: title) { pin -> MoneyResult in
          if mode == .pay {
            return try await model.api.call("pay", [
              "family_id": familyId, "to_membership_id": to.membershipId, "amount_cents": cents,
              "memo": note, "pin": pin, "idempotency_key": idempotencyKey,
            ])
          } else {
            return try await model.api.call("charge", [
              "family_id": familyId, "kid_membership_id": to.membershipId, "amount_cents": cents,
              "memo": note, "pin": pin, "idempotency_key": idempotencyKey,
            ])
          }
        }
        guard result != nil else { return } // cancelled the PIN
      }
      Haptics.success()
      done(to.displayName, note)
    } catch {
      self.error = errorMessage(error)
      Haptics.error()
    }
  }
}

private struct ReceiptView: View {
  let mode: MoneyFlow.Mode
  let receipt: MoneyFlow.Receipt
  let senderName: String
  let close: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var stage = 0
  @State private var shownAmount = 0

  private var badgeColor: Color {
    mode == .request ? Theme.accentText : Theme.gain
  }

  var body: some View {
    VStack(spacing: Theme.Spacing.l) {
      Spacer()

      ZStack {
        CelebrationBurst(primaryColor: badgeColor)
          .frame(width: 260, height: 260)
        PulseRings(color: badgeColor, size: 88)
        Circle()
          .fill(badgeColor.opacity(0.16))
          .frame(width: 92, height: 92)
          .scaleEffect(stage >= 1 ? 1 : 0.35)
          .opacity(stage >= 1 ? 1 : 0)
        Image(systemName: mode == .request ? "paperplane.fill" : "checkmark")
          .font(.system(size: mode == .request ? 34 : 40, weight: .bold))
          .foregroundStyle(badgeColor)
          .offset(x: mode == .request && stage < 1 ? -18 : 0, y: mode == .request && stage < 1 ? 18 : 0)
          .scaleEffect(stage >= 1 ? 1 : 0.3)
          .opacity(stage >= 1 ? 1 : 0)
      }
      .frame(height: 150)

      VStack(spacing: Theme.Spacing.s) {
        BalanceText(cents: shownAmount, size: 52)
          .opacity(stage >= 1 ? 1 : 0)
          .offset(y: stage >= 1 ? 0 : 12)

        Text(line)
          .font(Theme.body(17, weight: .medium))
          .foregroundStyle(Theme.muted)
          .opacity(stage >= 2 ? 1 : 0)
          .offset(y: stage >= 2 ? 0 : 8)

        if let memo = receipt.memo, !memo.isEmpty {
          Text("“\(memo)”")
            .font(Theme.body(15, weight: .medium))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Theme.surface, in: Capsule())
            .opacity(stage >= 2 ? 1 : 0)
            .scaleEffect(stage >= 2 ? 1 : 0.9)
        }
      }

      TransferRouteBadge(
        fromName: mode == .charge ? receipt.who : senderName,
        toName: mode == .charge ? senderName : receipt.who,
        color: badgeColor
      )
      .opacity(stage >= 2 ? 1 : 0)
      .offset(y: stage >= 2 ? 0 : 10)

      Spacer()

      Button("Done") {
        Haptics.tap()
        close()
      }
      .buttonStyle(.pill)
      .opacity(stage >= 3 ? 1 : 0)
      .offset(y: stage >= 3 ? 0 : 14)
    }
    .padding(Theme.Spacing.xl)
    .screenBackground()
    .navigationBarBackButtonHidden()
    .task {
      if reduceMotion {
        stage = 3
        shownAmount = receipt.amount
        return
      }
      withAnimation(KinomyMotion.bouncy) { stage = 1 }
      try? await Task.sleep(for: .milliseconds(90))
      withAnimation(.spring(response: 0.65, dampingFraction: 0.85)) { shownAmount = receipt.amount }
      try? await Task.sleep(for: .milliseconds(160))
      withAnimation(KinomyMotion.snappy) { stage = 2 }
      try? await Task.sleep(for: .milliseconds(140))
      withAnimation(KinomyMotion.snappy) { stage = 3 }
    }
  }

  private var line: String {
    switch mode {
    case .pay: "Paid to \(receipt.who)"
    case .request: "Requested from \(receipt.who)"
    case .charge: "Charged to \(receipt.who)"
    }
  }
}
