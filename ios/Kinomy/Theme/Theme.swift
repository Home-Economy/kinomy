import SwiftUI

/// Design tokens: the "Cobalt" scheme. Every color, font and shape in the app
/// comes from here.
enum Theme {
  // MARK: Colors

  static let background = Color(hex: 0x0B0D14)   // deep navy
  static let surface = Color(hex: 0x161A26)      // cards
  static let surface2 = Color(hex: 0x232A3B)     // rows, secondary buttons
  static let divider = Color(hex: 0x1F2533)
  static let text = Color(hex: 0xF4F6FB)
  static let muted = Color(hex: 0x98A0B3)
  static let accent = Color(hex: 0x3366FF)       // cobalt: buttons
  static let onAccent = Color.white
  static let accentText = Color(hex: 0x7B9BFF)   // accent for text/icons on dark (passes contrast)
  static let accentTint = Color(hex: 0x3366FF).opacity(0.18) // icon circles
  static let caramel = Color(hex: 0xD9833F)      // mascot, brand moments only
  static let gain = Color(hex: 0x34D399)
  static let loss = Color(hex: 0xF87171)

  // MARK: Shapes

  enum Radius {
    static let card: CGFloat = 28
    static let tile: CGFloat = 22
    static let field: CGFloat = 16
  }

  enum Size {
    static let pillHeight: CGFloat = 50
    static let iconCircle: CGFloat = 40
    static let minTouch: CGFloat = 44
  }

  enum Spacing {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
  }

  // MARK: Fonts

  /// Bricolage Grotesque ExtraBold: wordmark, big balances, screen titles.
  static func display(_ size: CGFloat, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
    .custom("BricolageGrotesque-ExtraBold", size: size, relativeTo: style)
  }

  /// Inter: everything else.
  static func body(_ size: CGFloat = 16, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
    let name: String = switch weight {
    case .bold, .heavy, .black: "Inter-Bold"
    case .semibold: "Inter-SemiBold"
    case .medium: "Inter-Medium"
    default: "Inter-Regular"
    }
    return .custom(name, size: size, relativeTo: style)
  }

  /// Tight letter-spacing for display text, proportional to size.
  static func displayTracking(_ size: CGFloat) -> CGFloat { -0.03 * size }
}

extension Color {
  init(hex: UInt32, opacity: Double = 1) {
    self.init(
      .sRGB,
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255,
      opacity: opacity
    )
  }
}

// MARK: - Text styles

extension View {
  /// Screen titles.
  func screenTitle() -> some View {
    font(Theme.display(32, relativeTo: .largeTitle))
      .tracking(Theme.displayTracking(32))
      .foregroundStyle(Theme.text)
  }

  func sectionLabel() -> some View {
    font(Theme.body(13, weight: .semibold, relativeTo: .footnote))
      .foregroundStyle(Theme.muted)
      .textCase(.uppercase)
      .tracking(0.6)
  }
}

/// The lowercase "kinomy" wordmark.
struct Wordmark: View {
  var size: CGFloat = 28
  var color: Color = Theme.text

  var body: some View {
    Text("kinomy")
      .font(Theme.display(size))
      .tracking(Theme.displayTracking(size))
      .foregroundStyle(color)
      .accessibilityLabel("kinomy")
  }
}
