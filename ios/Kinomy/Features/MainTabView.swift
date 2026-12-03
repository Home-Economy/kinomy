import SwiftUI

struct MainTabView: View {
  @State private var tab: Tab = .home
  enum Tab { case home, chores, store, invest, me }

  var body: some View {
    TabView(selection: $tab) {
      NavigationStack { HomeView() }
        .tabItem { Label("Home", systemImage: "house.fill") }.tag(Tab.home)
      NavigationStack { ChoresView() }
        .tabItem { Label("Chores", systemImage: "checklist") }.tag(Tab.chores)
      NavigationStack { ComingSoonView(title: "Store", icon: "bag.fill", text: "Spend at the family store. Coming soon.") }
        .tabItem { Label("Store", systemImage: "bag.fill") }.tag(Tab.store)
      NavigationStack { ComingSoonView(title: "Invest", icon: "chart.line.uptrend.xyaxis", text: "Buy pretend shares of real companies. Coming soon.") }
        .tabItem { Label("Invest", systemImage: "chart.line.uptrend.xyaxis") }.tag(Tab.invest)
      NavigationStack { MeView() }
        .tabItem { Label("Me", systemImage: "person.crop.circle.fill") }.tag(Tab.me)
    }
    .tint(Theme.accentText)
    .onChange(of: tab) { _, _ in Haptics.tap() }
  }
}

struct ComingSoonView: View {
  let title: String
  let icon: String
  let text: String

  var body: some View {
    VStack(spacing: Theme.Spacing.l) {
      Spacer()
      Mascot(pose: .thinking, size: 130)
      Text(title).screenTitle()
      Text(text).font(Theme.body(16)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
      Spacer()
    }
    .padding(Theme.Spacing.xl)
    .frame(maxWidth: .infinity)
    .screenBackground()
  }
}
