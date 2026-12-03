import SwiftUI
import UIKit

/// Bo the bull. Brand moments only: onboarding, avatar, empty states,
/// celebrations. Never on money-critical screens (confirming a payment).
///
/// Final art: add transparent PNGs to Assets.xcassets named "bo-<pose>"
/// (e.g. "bo-waving"). Until an image exists, a drawn placeholder is shown.
struct Mascot: View {
  enum Pose: String, CaseIterable {
    case waving, celebrating, thinking, sleeping, worried, hugging, peeking
  }

  var pose: Pose = .waving
  var size: CGFloat = 120

  var body: some View {
    Group {
      if let image = UIImage(named: "bo-\(pose.rawValue)") {
        Image(uiImage: image).resizable().scaledToFit()
      } else {
        BoPlaceholder(pose: pose)
      }
    }
    .frame(width: size, height: size)
    .accessibilityLabel("Bo the bull")
  }
}

/// Drawn stand-in until the final illustrations arrive.
private struct BoPlaceholder: View {
  let pose: Mascot.Pose
  private let cream = Color(hex: 0xF3E6CC)
  private let muzzle = Color(hex: 0xF2A7A0)
  private let lime = Color(hex: 0xA3E635)
  private let ink = Color(hex: 0x2A1A0E)

  var body: some View {
    GeometryReader { geo in
      let s = min(geo.size.width, geo.size.height)
      ZStack {
        // Horns
        HornShape().fill(cream).frame(width: s * 0.3, height: s * 0.2)
          .rotationEffect(.degrees(-20)).offset(x: -s * 0.3, y: -s * 0.3)
        HornShape().fill(cream).frame(width: s * 0.3, height: s * 0.2)
          .scaleEffect(x: -1).rotationEffect(.degrees(20)).offset(x: s * 0.3, y: -s * 0.3)
        // Head
        Circle().fill(Theme.caramel).frame(width: s * 0.78, height: s * 0.74).offset(y: s * 0.02)
        // Eyes
        eyes(s)
        // Muzzle
        Ellipse().fill(muzzle).frame(width: s * 0.46, height: s * 0.28).offset(y: s * 0.2)
        HStack(spacing: s * 0.1) {
          Capsule().fill(ink.opacity(0.55)).frame(width: s * 0.05, height: s * 0.07)
          Capsule().fill(ink.opacity(0.55)).frame(width: s * 0.05, height: s * 0.07)
        }
        .offset(y: s * 0.19)
        // The lime "bull market" arrow (red down arrow when worried)
        Image(systemName: pose == .worried ? "arrow.down.right" : "arrow.up.right")
          .font(.system(size: s * 0.16, weight: .black))
          .foregroundStyle(pose == .worried ? Theme.loss : ink)
          .frame(width: s * 0.28, height: s * 0.28)
          .background(pose == .worried ? Theme.surface2 : lime, in: Circle())
          .offset(x: s * 0.32, y: s * 0.3)
        if pose == .hugging {
          Circle().fill(Color(hex: 0xF5C542)).frame(width: s * 0.26)
            .overlay(Text("$").font(.system(size: s * 0.14, weight: .black)).foregroundStyle(ink))
            .offset(x: -s * 0.3, y: s * 0.32)
        }
      }
      .frame(width: s, height: s)
    }
  }

  @ViewBuilder
  private func eyes(_ s: CGFloat) -> some View {
    HStack(spacing: s * 0.2) {
      ForEach(0..<2, id: \.self) { _ in
        if pose == .sleeping {
          Capsule().fill(ink).frame(width: s * 0.09, height: s * 0.022)
        } else {
          Circle().fill(ink).frame(width: s * 0.075)
        }
      }
    }
    .offset(y: -s * 0.06)
  }
}

private struct HornShape: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: r.maxX, y: r.maxY))
    p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY), control: CGPoint(x: r.minX, y: r.maxY))
    p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.midY), control: CGPoint(x: r.midX * 0.6, y: r.midY))
    p.closeSubpath()
    return p
  }
}

#Preview {
  ScrollView(.horizontal) {
    HStack {
      ForEach(Mascot.Pose.allCases, id: \.self) { Mascot(pose: $0, size: 140) }
    }
    .padding()
  }
  .screenBackground()
}
