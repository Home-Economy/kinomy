import SwiftUI

/// Pay / Request / Charge: amount on a keypad → who + note → PIN → receipt.
/// The server decides everything (balance, limits, frozen); this only asks.
struct MoneyFlow: View {
  enum Mode: String, Identifiable {
    case pay, request, charge
    var id: String { rawValue }
  }

  let mode: Mode
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var amountText = "0"
  @State private var path: [Step] = []
  @State private var receipt: Receipt?

  enum Step: Hashable { case recipient }
  struct Receipt { let amount: Int; let who: String }

  var cents: Int { Money.cents(fromKeypad: amountText) }

  var body: some View {
    NavigationStack(path: $path) {
      Group {
        if let receipt {
          ReceiptView(mode: mode, receipt: receipt) { dismiss() }
        } else {
          AmountEntry(mode: mode, text: $amountText) { path.append(.recipient) }
        }
      }
      .navigationDestination(for: Step.self) { _ in
        RecipientStep(mode: mode, cents: cents) { who in
          receipt = Receipt(amount: cents, who: who)
          path = []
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
  @Binding var text: String
  let next: () -> Void
  @Environment(AppModel.self) private var model
  @State private var bump = 0

  var body: some View {
    VStack(spacing: Theme.Spacing.l) {
      Spacer()
      Text(Money.format(Money.cents(fromKeypad: text)))
        .font(Theme.display(64)).tracking(Theme.displayTracking(64))
        .foregroundStyle(Theme.text).monospacedDigit()
        .contentTransition(.numericText())
        .lineLimit(1).minimumScaleFactor(0.4)
        .phaseAnimator([0, 1], trigger: bump) { view, phase in
          view.offset(x: phase == 1 ? 8 : 0)
        } animation: { _ in .spring(response: 0.12, dampingFraction: 0.3) }
      if mode == .pay, let cash = model.home?.balances.cashCents {
        Text("\(Money.format(cash)) available").font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.muted)
      }
      Spacer()
      NumberPad(allowDecimal: true) { key in
        withAnimation(.snappy) { apply(key) }
      }
      Button(mode == .pay ? "Pay" : mode == .request ? "Request" : "Charge") { next() }
        .buttonStyle(.pill)
        .disabled(Money.cents(fromKeypad: text) == 0)
    }
    .padding(Theme.Spacing.xl)
    .screenBackground()
  }

  private func apply(_ key: NumberPad.Key) {
    var t = text
    switch key {
    case .digit(let d):
      if let dot = t.firstIndex(of: "."), t.distance(from: dot, to: t.endIndex) > 2 { bump += 1; return }
      if t == "0" { t = "" }
      if t.replacingOccurrences(of: ".", with: "").count >= 7 { bump += 1; return }
      t += String(d)
    case .decimal:
      if t.contains(".") { bump += 1; return }
      t += "."
    case .delete:
      t = String(t.dropLast())
      if t.isEmpty { t = "0" }
    }
    Haptics.tap()
    text = t
  }
}

private struct RecipientStep: View {
  let mode: MoneyFlow.Mode
  let cents: Int
  let done: (String) -> Void

  @Environment(AppModel.self) private var model
  @Environment(PinCoordinator.self) private var pins
  @State private var selected: MemberCard?
  @State private var memo = ""
  @State private var error: String?
  /// One key per intent: a retry after a network error can't pay twice.
  /// Changing who or the note makes it a new intent. (A new amount pushes a
  /// fresh step, so it gets a fresh key too.)
  @State private var idempotencyKey = APIClient.newIdempotencyKey()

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
        Text(Money.format(cents)).screenTitle()
        Text(mode == .request ? "Request from" : mode == .charge ? "Charge" : "Pay").sectionLabel()
        VStack(spacing: 0) {
          ForEach(candidates) { m in
            Button { selected = m; Haptics.tap() } label: {
              HStack(spacing: Theme.Spacing.m) {
                Avatar(name: m.displayName)
                VStack(alignment: .leading, spacing: 2) {
                  Text(m.displayName).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
                  Text("$\(m.handle)").font(Theme.body(14)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Image(systemName: selected == m ? "checkmark.circle.fill" : "circle")
                  .font(.system(size: 22)).foregroundStyle(selected == m ? Theme.accentText : Theme.surface2)
              }
              .padding(Theme.Spacing.l)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))

        LabeledField("Note", text: $memo, prompt: mode == .request ? "What's it for?" : "Add a note")
        ErrorText(message: error)
      }
      .padding(Theme.Spacing.xl)
    }
    .safeAreaInset(edge: .bottom) {
      AsyncPillButton(title: actionTitle) { await submit() }
        .disabled(selected == nil)
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.bottom, Theme.Spacing.l)
    }
    .screenBackground()
    .navigationBarTitleDisplayMode(.inline)
    .onChange(of: selected) { _, _ in idempotencyKey = APIClient.newIdempotencyKey() }
    .onChange(of: memo) { _, _ in idempotencyKey = APIClient.newIdempotencyKey() }
  }

  private var actionTitle: String {
    let who = selected?.displayName ?? ""
    return switch mode {
    case .pay: "Pay \(who)"
    case .request: "Request from \(who)"
    case .charge: "Charge \(who)"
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
      done(to.displayName)
    } catch {
      self.error = errorMessage(error)
      Haptics.error()
    }
  }
}

private struct ReceiptView: View {
  let mode: MoneyFlow.Mode
  let receipt: MoneyFlow.Receipt
  let close: () -> Void
  @State private var appeared = false

  var body: some View {
    VStack(spacing: Theme.Spacing.l) {
      Spacer()
      Image(systemName: mode == .request ? "paperplane.circle.fill" : "checkmark.circle.fill")
        .font(.system(size: 76, weight: .regular))
        .foregroundStyle(mode == .request ? Theme.accentText : Theme.gain)
        .scaleEffect(appeared ? 1 : 0.4)
        .opacity(appeared ? 1 : 0)
      Text(Money.format(receipt.amount)).font(Theme.display(50)).tracking(Theme.displayTracking(50))
        .foregroundStyle(Theme.text).monospacedDigit()
      Text(line).font(Theme.body(17, weight: .medium)).foregroundStyle(Theme.muted)
      Spacer()
      Button("Done", action: close).buttonStyle(.pill)
    }
    .padding(Theme.Spacing.xl)
    .screenBackground()
    .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { appeared = true } }
    .navigationBarBackButtonHidden()
  }

  private var line: String {
    switch mode {
    case .pay: "Paid to \(receipt.who)"
    case .request: "Requested from \(receipt.who)"
    case .charge: "Charged to \(receipt.who)"
    }
  }
}
