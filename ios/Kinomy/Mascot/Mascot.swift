import SwiftUI

/// Bo the bull. Brand moments only: onboarding, avatar, empty states,
/// celebrations. Never on money-critical screens (confirming a payment).
///
/// Art lives in Assets.xcassets as "bo-<pose>", built from assets/bo by
/// scripts/bo-assets.mjs. Every pose is square except `.peeking` (Bo's head,
/// cut off under the chin), which is wider than tall; `size` is its width.
struct Mascot: View {
  enum Pose: String, CaseIterable {
    case waving, cheer, celebrating, thinking, sleeping, worried, shrug
    case saving, tossing, card, chores, peeking
  }

  var pose: Pose = .waving
  var size: CGFloat = 120

  var body: some View {
    Image("bo-\(pose.rawValue)")
      .resizable()
      .scaledToFit()
      .frame(width: size, height: pose == .peeking ? size * 345 / 512 : size)
      .accessibilityLabel("Bo the bull")
  }
}

#Preview {
  ScrollView {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))]) {
      ForEach(Mascot.Pose.allCases, id: \.self) { pose in
        VStack {
          Mascot(pose: pose, size: 120)
          Text(pose.rawValue).font(.caption).foregroundStyle(Theme.muted)
        }
      }
    }
    .padding()
  }
  .screenBackground()
}
