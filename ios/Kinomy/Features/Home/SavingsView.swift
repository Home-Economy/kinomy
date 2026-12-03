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

  var body: some View {
    NavigationStack {
      FormScreen(title: direction == .toSavings ? "Add to Savings" : "Move to Cash",
                 subtitle: direction == .toSavings
                   ? "From your \(Money.format(model.home?.balances.cashCents ?? 0)) cash."
                   : "From your \(Money.format(model.home?.balances.savingsCents ?? 0)) savings.",
                 actionTitle: "Move \(Money.format(cents))", actionEnabled: cents > 0, error: $error) {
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
      } fields: {
        MoneyField(label: "Amount", cents: $cents)
      }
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
