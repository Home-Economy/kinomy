import SwiftUI

/// Kids ranked by return over a week, a month or all time. For parents each
/// row opens that kid's investing.
struct LeaderboardView: View {
  @Environment(AppModel.self) private var model
  var linksToKids = false
  @State private var period = "week"
  @State private var entries: [LeaderboardResponse.Entry] = []
  @State private var error: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        Picker("Period", selection: $period) {
          Text("Week").tag("week")
          Text("Month").tag("month")
          Text("All time").tag("all")
        }
        .pickerStyle(.segmented)
        ErrorText(message: error)
        VStack(spacing: 0) {
          ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
            if linksToKids {
              NavigationLink { KidInvestingView(kidId: e.membershipId, name: e.displayName) } label: { row(i, e) }
                .buttonStyle(.plain)
            } else {
              row(i, e)
            }
            if e.id != entries.last?.id { Rectangle().fill(Theme.divider).frame(height: 1) }
          }
        }
        .padding(.horizontal, Theme.Spacing.l)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        if linksToKids {
          Text("Tap a kid to see their portfolio and trading controls.").font(Theme.body(13)).foregroundStyle(Theme.muted)
        }
      }
      .padding(Theme.Spacing.l)
    }
    .screenBackground()
    .navigationTitle(linksToKids ? "Investing" : "Leaderboard")
    .task(id: "\(period)|\(model.tradingVersion)") { await load() }
  }

  private func row(_ i: Int, _ e: LeaderboardResponse.Entry) -> some View {
    let me = model.home?.me.membershipId == e.membershipId
    return HStack(spacing: Theme.Spacing.m) {
      Group {
        if e.investing && i == 0 { Image(systemName: "trophy.fill").foregroundStyle(Theme.caramel) }
        else { Text(e.investing ? "\(i + 1)" : "·").foregroundStyle(Theme.muted) }
      }
      .font(Theme.body(14, weight: .semibold)).frame(width: 24)
      Avatar(name: e.displayName, size: 36)
      VStack(alignment: .leading, spacing: 2) {
        Text(e.displayName + (me ? " (you)" : "")).font(Theme.body(16, weight: me ? .semibold : .medium)).foregroundStyle(Theme.text)
        Text("$\(e.handle)").font(Theme.body(13)).foregroundStyle(Theme.muted)
      }
      Spacer()
      Text(e.investing ? Market.bps(e.returnBps) : "Not investing")
        .font(Theme.body(15, weight: .semibold)).monospacedDigit()
        .foregroundStyle(e.investing ? Market.tone(e.returnBps.map(Double.init)) : Theme.muted)
    }
    .frame(minHeight: 56)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private func load() async {
    guard let familyId = model.selectedFamilyId else { return }
    do {
      entries = try await model.api.leaderboard(familyId: familyId, period: period).entries
      error = nil
    } catch {
      self.error = errorMessage(error)
    }
  }
}
