import SwiftUI

struct HomeView: View {
  @Environment(AppModel.self) private var model
  @Environment(PinCoordinator.self) private var pins
  @State private var flow: MoneyFlow.Mode?
  @State private var showNotifications = false
  @State private var payCode: PayCode?
  @State private var payCodeError: String?

  var body: some View {
    ScrollView {
      VStack(spacing: Theme.Spacing.l) {
        HomeTopBar(showNotifications: $showNotifications)
        if let home = model.home {
          BalanceCard(home: home, isParent: model.isParent) { flow = $0 }
            .staggeredAppear(0)
          if !model.isParent {
            tiles(home)
              .staggeredAppear(1)
            payAtStore(home)
              .staggeredAppear(2)
          }
          RequestsSection(home: home)
            .staggeredAppear(3)
          ActivitySection()
            .staggeredAppear(4)
        } else {
          ProgressView().tint(Theme.muted).padding(.top, 80)
        }
      }
      .padding(.horizontal, Theme.Spacing.l)
      .padding(.bottom, Theme.Spacing.xxl)
    }
    .refreshable { await model.refresh() }
    .screenBackground()
    .toolbar(.hidden, for: .navigationBar)
    .sheet(item: $flow) { mode in MoneyFlow(mode: mode) }
    .sheet(isPresented: $showNotifications) { NotificationsView() }
    .sheet(item: $payCode) { code in PayCodeView(code: code) }
  }

  /// Show a QR code to pay at the family store's register.
  @ViewBuilder private func payAtStore(_ home: Home) -> some View {
    VStack(spacing: Theme.Spacing.s) {
      AsyncPillButton(title: "Pay at the store", style: .pillSecondary) {
        payCodeError = nil
        do {
          if let code = try await model.createPayCode(pins: pins) { payCode = code }
        } catch {
          payCodeError = errorMessage(error)
          Haptics.error()
        }
      }
      .disabled(home.me.frozen)
      ErrorText(message: payCodeError)
    }
  }

  @ViewBuilder private func tiles(_ home: Home) -> some View {
    HStack(spacing: Theme.Spacing.m) {
      NavigationLink { SavingsView() } label: {
        Tile(icon: "building.columns.fill", title: "Savings",
             value: Money.format(home.balances.savingsCents ?? 0),
             caption: home.family.savingsRateBps > 0 ? "\(Money.rate(home.family.savingsRateBps)) a year" : "Earns interest",
             numericValue: Double(home.balances.savingsCents ?? 0))
      }
      .buttonStyle(CardPressStyle())
      if let investing = home.investing {
        NavigationLink { InvestView() } label: {
          Tile(icon: "chart.line.uptrend.xyaxis", title: "Investing",
               value: Money.format(investing.valueCents),
               caption: investing.dayChangeCents == 0 ? "Buy and sell shares" : "\(Money.signed(investing.dayChangeCents)) today",
               numericValue: Double(investing.valueCents))
        }
        .buttonStyle(CardPressStyle())
      } else {
        // Older servers don't send the investing summary.
        Tile(icon: "chart.line.uptrend.xyaxis", title: "Investing", value: "Soon", caption: "Coming soon")
          .opacity(0.6)
      }
    }
  }
}

private struct HomeTopBar: View {
  @Environment(AppModel.self) private var model
  @Binding var showNotifications: Bool

  var body: some View {
    HStack(spacing: Theme.Spacing.m) {
      Mascot(pose: .peeking, size: 30)
        .frame(width: Theme.Size.iconCircle, height: Theme.Size.iconCircle)
        .background(Theme.caramel.opacity(0.18), in: Circle())

      Menu {
        ForEach(model.memberships) { m in
          Button {
            Task { await model.switchFamily(to: m.familyId) }
          } label: {
            if m.familyId == model.selectedFamilyId {
              Label("\(m.familyName) family", systemImage: "checkmark")
            } else {
              Text("\(m.familyName) family")
            }
          }
        }
      } label: {
        HStack(spacing: 4) {
          Text("\(model.current?.familyName ?? "") family")
            .font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
          Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.muted)
        }
        .frame(minHeight: Theme.Size.minTouch)
      }
      .accessibilityLabel("Switch family")

      Spacer()

      Button { showNotifications = true } label: {
        Image(systemName: "bell.fill")
          .font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.text)
          .frame(width: Theme.Size.iconCircle, height: Theme.Size.iconCircle)
          .background(Theme.surface, in: Circle())
          .overlay(alignment: .topTrailing) {
            if (model.home?.unreadNotifications ?? 0) > 0 {
              PulseDot(color: Theme.loss, size: 10).offset(x: -2, y: 2)
            }
          }
      }
      .accessibilityLabel("Notifications")
    }
    .padding(.top, Theme.Spacing.s)
  }
}

struct BalanceCard: View {
  let home: Home
  let isParent: Bool
  let start: (MoneyFlow.Mode) -> Void

  var body: some View {
    Card {
      VStack(alignment: .leading, spacing: Theme.Spacing.s) {
        Text(isParent ? "Family bank" : "Cash balance").font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.muted)
        if isParent {
          Text("∞").font(Theme.display(50)).foregroundStyle(Theme.text)
            .accessibilityLabel("Unlimited")
          let out = -(home.balances.treasuryCents ?? 0)
          Text("\(Money.format(max(out, 0))) out with the kids")
            .font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.muted)
        } else {
          BalanceText(cents: home.balances.cashCents ?? 0, size: 50)
          let week = home.balances.weekChangeCents ?? 0
          Text("\(Money.signed(week)) this week")
            .font(Theme.body(15, weight: .semibold))
            .foregroundStyle(week > 0 ? Theme.gain : week < 0 ? Theme.loss : Theme.muted)
        }
        HStack(spacing: Theme.Spacing.m) {
          Button("Pay") { start(.pay) }.buttonStyle(.pill)
          Button(isParent ? "Charge" : "Request") { start(isParent ? .charge : .request) }.buttonStyle(.pillSecondary)
        }
        .padding(.top, Theme.Spacing.m)
      }
    }
    .background(alignment: .topTrailing) {
      // Bo peeks over the card edge (brand moment, not a money screen). Behind
      // the card, so the card hides where the head art is cut off.
      Mascot(pose: .peeking, size: 64).offset(x: -18, y: -30).allowsHitTesting(false)
    }
    .padding(.top, Theme.Spacing.l)
  }
}

struct Tile: View {
  let icon: String
  let title: String
  let value: String
  let caption: String
  var numericValue: Double? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
      IconCircle(systemName: icon)
      Text(title).font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.muted)
      Group {
        if let numericValue {
          Text(value)
            .contentTransition(.numericText(value: numericValue))
            .animation(KinomyMotion.gentle, value: numericValue)
        } else {
          Text(value)
        }
      }
      .font(Theme.display(24)).tracking(Theme.displayTracking(24)).foregroundStyle(Theme.text)
      .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
      Text(caption).font(Theme.body(13)).foregroundStyle(Theme.muted).lineLimit(1)
    }
    .padding(Theme.Spacing.l)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
  }
}
