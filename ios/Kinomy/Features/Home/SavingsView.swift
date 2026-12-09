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
    let savings = b?.savingsCents ?? 0
    let accrued = Int((b?.interestAccruedThisMonth ?? 0).rounded(.down))
    // A year at today's balance and rate (simple, for a feel of it).
    let yearly = savings * rate / 10_000
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
          HStack(spacing: Theme.Spacing.s) {
            Text("Savings").font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.muted)
            if rate > 0 { Chip(text: "\(Money.rate(rate)) a year", icon: "arrow.up.right", color: Theme.gain) }
          }
          BalanceText(cents: savings, size: 50)
          Text(rate > 0 ? "Interest is paid into Savings on the 1st of each month." : "Your parents haven't set an interest rate yet.")
            .font(Theme.body(14)).foregroundStyle(Theme.muted)
          HStack(spacing: Theme.Spacing.m) {
            Button { direction = .toSavings } label: { Label("Add", systemImage: "plus") }.buttonStyle(.pill)
            Button { direction = .fromSavings } label: { Label("Move out", systemImage: "arrow.up.right") }.buttonStyle(.pillSecondary)
          }
          .padding(.top, Theme.Spacing.m)
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
          RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.surface)
            .overlay(alignment: .bottomTrailing) {
              Circle().fill(Theme.gain.opacity(0.16)).frame(width: 200).blur(radius: 60).offset(x: 60, y: 60)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .overlay(alignment: .topTrailing) {
          Mascot(pose: .saving, size: 84).offset(x: -10, y: -6).allowsHitTesting(false)
        }
        .staggeredAppear(0)

        HStack(spacing: Theme.Spacing.m) {
          StatTile(label: "This month", value: Money.format(accrued), valueColor: accrued > 0 ? Theme.gain : Theme.text,
                   icon: "sparkles", iconColor: Theme.amber)
          StatTile(label: "In a year", value: rate > 0 ? "+\(Money.format(yearly))" : "—",
                   valueColor: rate > 0 ? Theme.gain : Theme.muted, icon: "calendar", iconColor: Theme.sky)
        }
        .staggeredAppear(1)

        SectionCard("Cash") {
          HStack(spacing: Theme.Spacing.m) {
            IconCircle(systemName: "banknote.fill", color: Theme.accentText)
            VStack(alignment: .leading, spacing: 2) {
              Text("Ready to spend").font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
              Text("Move some into Savings to earn more").font(Theme.body(13)).foregroundStyle(Theme.muted)
            }
            Spacer()
            Text(Money.format(b?.cashCents ?? 0)).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text).monospacedDigit()
          }
          .padding(.vertical, Theme.Spacing.m)
        }
        .staggeredAppear(2)

        SectionCard("How it works") {
          step(1, "Add money", "Move cash into Savings any time.")
          RowDivider(inset: 44)
          step(2, "It grows every day", rate > 0 ? "At \(Money.rate(rate)) a year, from your family bank." : "Once a parent sets a rate.")
          RowDivider(inset: 44)
          step(3, "Paid monthly", "Interest lands in Savings on the 1st. It's pretend money, but it adds up.")
        }
        .staggeredAppear(3)
      }
      .padding(Theme.Spacing.l)
      .padding(.top, Theme.Spacing.s)
    }
    .refreshable { await model.refresh() }
    .navigationTitle("Savings")
    .navigationBarTitleDisplayMode(.inline)
    .screenBackground()
    .sheet(item: $direction) { d in SavingsMoveSheet(direction: d) }
  }

  private func step(_ n: Int, _ title: String, _ text: String) -> some View {
    HStack(alignment: .top, spacing: Theme.Spacing.m) {
      Text("\(n)").font(Theme.body(14, weight: .bold)).foregroundStyle(Theme.gain)
        .frame(width: 30, height: 30).background(Theme.gain.opacity(0.15), in: Circle())
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.text)
        Text(text).font(Theme.body(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
    .padding(.vertical, Theme.Spacing.m)
    .accessibilityElement(children: .combine)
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
