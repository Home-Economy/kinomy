import SwiftUI

/// Kid savings: balance, rate, interest so far this month, and moves in/out.
/// Moving out needs the PIN and is blocked while frozen (server rules).
struct SavingsView: View {
  @Environment(AppModel.self) private var model
  @Environment(PinCoordinator.self) private var pins
  @State private var direction: Direction?
  enum Direction: String, Identifiable { case toSavings, fromSavings; var id: String { rawValue } }

  var body: some View {
    let b = model.home?.balances
    let rate = model.home?.family.savingsRateBps ?? 0
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        Card {
          VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Savings").font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.muted)
            BalanceText(cents: b?.savingsCents ?? 0, size: 50)
            Text(rate > 0 ? "Earning \(Money.rate(rate)) a year, paid monthly" : "Your parents haven't set an interest rate yet")
              .font(Theme.body(15, weight: .medium)).foregroundStyle(rate > 0 ? Theme.gain : Theme.muted)
            HStack(spacing: Theme.Spacing.m) {
              Button("Add") { direction = .toSavings }.buttonStyle(.pill)
              Button("Move out") { direction = .fromSavings }.buttonStyle(.pillSecondary)
            }
            .padding(.top, Theme.Spacing.m)
          }
        }
        HStack(spacing: Theme.Spacing.m) {
          Tile(icon: "sparkles", title: "This month",
               value: Money.format(Int((b?.interestAccruedThisMonth ?? 0).rounded(.down))),
               caption: "Interest so far")
          Tile(icon: "banknote.fill", title: "Cash", value: Money.format(b?.cashCents ?? 0), caption: "Ready to spend")
        }
        Text("Interest is pretend money from your family bank. It grows every day and lands in Savings at the start of each month.")
          .font(Theme.body(14)).foregroundStyle(Theme.muted)
          .padding(.horizontal, Theme.Spacing.s)
      }
      .padding(Theme.Spacing.l)
    }
    .refreshable { await model.refresh() }
    .navigationTitle("Savings")
    .navigationBarTitleDisplayMode(.inline)
    .screenBackground()
    .sheet(item: $direction) { d in SavingsMoveSheet(direction: d) }
  }
}

private struct SavingsMoveSheet: View {
  let direction: SavingsView.Direction
  @Environment(AppModel.self) private var model
  @Environment(PinCoordinator.self) private var pins
  @Environment(\.dismiss) private var dismiss
  @State private var cents = 0
  @State private var error: String?
  @State private var key = APIClient.newIdempotencyKey()

  private var maxAvailable: Int {
    direction == .toSavings
      ? (model.home?.balances.cashCents ?? 0)
      : (model.home?.balances.savingsCents ?? 0)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
          Text(direction == .toSavings ? "Add to Savings" : "Move to Cash").screenTitle()
          Text(direction == .toSavings
            ? "From your \(Money.format(model.home?.balances.cashCents ?? 0)) cash."
            : "From your \(Money.format(model.home?.balances.savingsCents ?? 0)) savings.")
            .font(Theme.body(16)).foregroundStyle(Theme.muted)
          MoneyField(label: "Amount", cents: $cents)
          if maxAvailable > 0 {
            Button("Move all (\(Money.format(maxAvailable)))") {
              Haptics.tap()
              withAnimation(KinomyMotion.snappy) { cents = maxAvailable }
            }
            .font(Theme.body(14, weight: .semibold))
            .foregroundStyle(Theme.accentText)
            .buttonStyle(CardPressStyle())
          }
          ErrorText(message: error)
        }
        .padding(Theme.Spacing.xl)
      }
      .scrollDismissesKeyboard(.interactively)
      .safeAreaInset(edge: .bottom) {
        SlideToConfirm(
          title: cents > 0 ? "Slide to move \(Money.format(cents))" : "Enter an amount",
          completedTitle: "Moving…",
          icon: direction == .toSavings ? "building.columns.fill" : "arrow.right",
          isEnabled: cents > 0 && cents <= maxAvailable
        ) {
          error = nil
          do {
            guard let familyId = model.selectedFamilyId, let me = model.current else { return }
            if direction == .toSavings {
              try await model.api.run("move_to_savings", ["family_id": familyId, "amount_cents": cents, "idempotency_key": key])
            } else {
              let done: OKResult? = try await pins.withPin(membershipId: me.membershipId, title: "Move \(Money.format(cents)) to Cash") { pin in
                try await model.api.run("move_from_savings", [
                  "family_id": familyId, "amount_cents": cents, "pin": pin, "idempotency_key": key,
                ])
              }
              guard done != nil else { return }
            }
            Haptics.success()
            await model.refresh()
            dismiss()
          } catch {
            self.error = errorMessage(error)
            Haptics.error()
          }
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.bottom, Theme.Spacing.l)
        .background(Theme.background)
      }
      .navigationBarTitleDisplayMode(.inline)
      .screenBackground()
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Theme.text)
        }
      }
      .onChange(of: cents) { _, _ in key = APIClient.newIdempotencyKey() }
    }
    .pinHost()
    .presentationDetents([.medium, .large])
    .presentationBackground(Theme.background)
  }
}
