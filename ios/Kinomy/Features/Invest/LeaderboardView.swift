import SwiftUI

/// Kids ranked by return over a week, a month or all time. For parents each
/// row opens that kid's investing.
struct LeaderboardView: View {
  @Environment(AppModel.self) private var model
  var linksToKids = false
  @State private var period = "week"
  @State private var entries: [LeaderboardResponse.Entry] = []
  @State private var error: String?
  @State private var loaded = false

  var body: some View {
    let ranked = entries.filter(\.investing)
    let podium = Array(ranked.prefix(3))
    let rest = entries.filter { e in !podium.contains { $0.id == e.id } }
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.Spacing.l) {
        PillSegments(options: [("week", "Week"), ("month", "Month"), ("all", "All time")], selection: $period)
        ErrorText(message: error)

        if loaded && entries.isEmpty {
          Card { EmptyState(pose: .thinking, title: "No investors yet", text: "Kids show up here once they make their first trade.") }
        }

        if !podium.isEmpty {
          Podium(entries: podium, myId: model.home?.me.membershipId, linksToKids: linksToKids)
            .staggeredAppear(0)
        }

        if !rest.isEmpty {
          SectionCard(podium.isEmpty ? nil : "Everyone else") {
            ForEach(rest) { e in
              let rank = ranked.firstIndex { $0.id == e.id }
              if linksToKids {
                NavigationLink { KidInvestingView(kidId: e.membershipId, name: e.displayName) } label: { row(rank, e) }
                  .buttonStyle(.plain)
              } else {
                row(rank, e)
              }
              if e.id != rest.last?.id { RowDivider(inset: 76) }
            }
          }
          .staggeredAppear(1)
        }
        if linksToKids && !entries.isEmpty {
          NoticeBanner(icon: "hand.tap.fill", text: "Tap a kid to see their portfolio and trading controls.", color: Theme.accentText)
        }
      }
      .padding(Theme.Spacing.l)
    }
    .screenBackground()
    .navigationTitle(linksToKids ? "Investing" : "Leaderboard")
    .task(id: "\(period)|\(model.tradingVersion)") { await load() }
  }

  private func row(_ rank: Int?, _ e: LeaderboardResponse.Entry) -> some View {
    let me = model.home?.me.membershipId == e.membershipId
    return HStack(spacing: Theme.Spacing.m) {
      Text(rank.map { "\($0 + 1)" } ?? "–")
        .font(Theme.body(14, weight: .bold)).foregroundStyle(Theme.muted).monospacedDigit().frame(width: 24)
      Avatar(name: e.displayName, size: 40)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(e.displayName).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
          if me { Chip(text: "You", color: Theme.accentText) }
        }
        Text("$\(e.handle)").font(Theme.body(13)).foregroundStyle(Theme.muted)
      }
      Spacer()
      if e.investing {
        Text(Market.bps(e.returnBps))
          .font(Theme.body(14, weight: .bold)).monospacedDigit()
          .foregroundStyle(Market.tone(e.returnBps.map(Double.init)))
          .padding(.horizontal, 10).padding(.vertical, 5)
          .background(Market.tone(e.returnBps.map(Double.init)).opacity(0.14), in: Capsule())
      } else {
        Text("Not investing").font(Theme.body(13, weight: .medium)).foregroundStyle(Theme.muted)
      }
    }
    .padding(.vertical, Theme.Spacing.m)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private func load() async {
    guard let familyId = model.selectedFamilyId else { return }
    do {
      entries = try await model.api.leaderboard(familyId: familyId, period: period).entries
      loaded = true
      error = nil
    } catch {
      self.error = errorMessage(error)
    }
  }
}

/// The top three as a podium: 2nd, 1st (raised, with a trophy), 3rd.
private struct Podium: View {
  let entries: [LeaderboardResponse.Entry]
  let myId: String?
  let linksToKids: Bool

  var body: some View {
    let order = entries.count >= 2 ? [1, 0] + (entries.count > 2 ? [2] : []) : [0]
    HStack(alignment: .bottom, spacing: Theme.Spacing.s) {
      ForEach(order, id: \.self) { i in
        let e = entries[i]
        if linksToKids {
          NavigationLink { KidInvestingView(kidId: e.membershipId, name: e.displayName) } label: { step(i, e) }
            .buttonStyle(CardPressStyle())
        } else {
          step(i, e)
        }
      }
    }
    .padding(.top, Theme.Spacing.l)
  }

  private static let medals: [Color] = [Theme.amber, Color(hex: 0xC7CEDB), Theme.caramel]

  private func step(_ i: Int, _ e: LeaderboardResponse.Entry) -> some View {
    let medal = Self.medals[i]
    let tone = Market.tone(e.returnBps.map(Double.init))
    return VStack(spacing: Theme.Spacing.s) {
      ZStack(alignment: .top) {
        Avatar(name: e.displayName, size: i == 0 ? 64 : 52)
          .overlay(Circle().strokeBorder(medal, lineWidth: 2.5))
        if i == 0 {
          Image(systemName: "crown.fill").font(.system(size: 18)).foregroundStyle(medal).offset(y: -20)
        }
      }
      Text(e.displayName + (e.membershipId == myId ? " (you)" : ""))
        .font(Theme.body(14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
      Text(Market.bps(e.returnBps)).font(Theme.body(14, weight: .bold)).monospacedDigit().foregroundStyle(tone)
      VStack {
        Text("\(i + 1)").font(Theme.display(i == 0 ? 34 : 26)).foregroundStyle(medal)
      }
      .frame(maxWidth: .infinity)
      .frame(height: i == 0 ? 96 : i == 1 ? 72 : 56, alignment: .top)
      .padding(.top, Theme.Spacing.s)
      .background(
        LinearGradient(colors: [medal.opacity(0.22), Theme.surface], startPoint: .top, endPoint: .bottom),
        in: UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.tile, topTrailingRadius: Theme.Radius.tile, style: .continuous)
      )
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("Number \(i + 1), \(e.displayName), \(Market.bps(e.returnBps))")
  }
}
