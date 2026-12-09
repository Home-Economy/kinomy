import SwiftUI

// MARK: - Buttons

/// Pill buttons: cobalt (primary) and gray (secondary). 50 pt tall.
struct PillButtonStyle: ButtonStyle {
  enum Kind { case primary, secondary, destructive }
  var kind: Kind = .primary
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(Theme.body(17, weight: .semibold))
      .foregroundStyle(foreground)
      .frame(maxWidth: .infinity, minHeight: Theme.Size.pillHeight)
      .background(background, in: Capsule())
      .opacity(isEnabled ? 1 : 0.45)
      .scaleEffect(configuration.isPressed ? 0.97 : 1)
      .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
      .contentShape(Capsule())
  }

  private var foreground: Color {
    switch kind {
    case .primary: Theme.onAccent
    case .secondary: Theme.text
    case .destructive: Theme.loss
    }
  }

  private var background: Color {
    switch kind {
    case .primary: Theme.accent
    case .secondary, .destructive: Theme.surface2
    }
  }
}

extension ButtonStyle where Self == PillButtonStyle {
  static var pill: PillButtonStyle { PillButtonStyle(kind: .primary) }
  static var pillSecondary: PillButtonStyle { PillButtonStyle(kind: .secondary) }
  static var pillDestructive: PillButtonStyle { PillButtonStyle(kind: .destructive) }
}

/// A pill button that shows a spinner while its async action runs.
struct AsyncPillButton: View {
  let title: String
  var style: PillButtonStyle = .pill
  let action: () async -> Void
  @State private var running = false

  var body: some View {
    Button {
      guard !running else { return }
      running = true
      Task {
        await action()
        running = false
      }
    } label: {
      ZStack {
        Text(title).opacity(running ? 0 : 1)
        if running { ProgressView().tint(style.kind == .primary ? .white : Theme.text) }
      }
    }
    .buttonStyle(style)
  }
}

// MARK: - Surfaces

struct Card<Content: View>: View {
  var padding: CGFloat = Theme.Spacing.xl
  @ViewBuilder var content: Content

  var body: some View {
    content
      .padding(padding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
  }
}

/// 40 pt round icon circle with an accent tint (activity rows, lists).
struct IconCircle: View {
  let systemName: String
  var tint: Color = Theme.accentText
  var background: Color = Theme.accentTint

  var body: some View {
    Image(systemName: systemName)
      .font(.system(size: 17, weight: .medium))
      .foregroundStyle(tint)
      .frame(width: Theme.Size.iconCircle, height: Theme.Size.iconCircle)
      .background(background, in: Circle())
  }
}

/// Initials avatar for family members.
struct Avatar: View {
  let name: String
  var size: CGFloat = Theme.Size.iconCircle

  var body: some View {
    Text(initials)
      .font(Theme.body(size * 0.38, weight: .semibold))
      .foregroundStyle(Theme.text)
      .frame(width: size, height: size)
      .background(Theme.surface2, in: Circle())
      .accessibilityHidden(true)
  }

  private var initials: String {
    let parts = name.split(separator: " ").prefix(2)
    let letters = parts.compactMap(\.first).map(String.init).joined()
    return letters.isEmpty ? "?" : letters.uppercased()
  }
}

// MARK: - Inputs

struct FieldStyle: ViewModifier {
  func body(content: Content) -> some View {
    content
      .font(Theme.body(17))
      .foregroundStyle(Theme.text)
      .tint(Theme.accentText)
      .padding(.horizontal, Theme.Spacing.l)
      .frame(minHeight: 54)
      .background(Theme.surface2, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
  }
}

extension View {
  func kinomyField() -> some View { modifier(FieldStyle()) }

  /// Full-screen navy background used by every screen.
  func screenBackground() -> some View {
    background(Theme.background.ignoresSafeArea())
  }
}

/// Inline error text under a form.
struct ErrorText: View {
  let message: String?

  var body: some View {
    if let message {
      Text(message)
        .font(Theme.body(14, weight: .medium))
        .foregroundStyle(Theme.loss)
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity)
    }
  }
}

/// A row in a settings-style list.
struct ListRow<Trailing: View>: View {
  let icon: String
  let title: String
  var subtitle: String? = nil
  @ViewBuilder var trailing: Trailing

  var body: some View {
    HStack(spacing: Theme.Spacing.m) {
      IconCircle(systemName: icon)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
        if let subtitle {
          Text(subtitle).font(Theme.body(14)).foregroundStyle(Theme.muted)
        }
      }
      Spacer(minLength: 0)
      trailing
    }
    .frame(minHeight: Theme.Size.minTouch)
    .contentShape(Rectangle())
  }
}

extension ListRow where Trailing == EmptyView {
  init(icon: String, title: String, subtitle: String? = nil) {
    self.init(icon: icon, title: title, subtitle: subtitle) { EmptyView() }
  }
}

// MARK: - Palette for icons and chips

extension Theme {
  /// Secondary hues for category icons (never for money direction: that's gain/loss).
  static let violet = Color(hex: 0xA78BFA)
  static let sky = Color(hex: 0x38BDF8)
  static let amber = Color(hex: 0xFBBF24)
  static let pink = Color(hex: 0xF472B6)
}

extension IconCircle {
  /// An icon circle tinted with one hue (icon in the hue, background a soft wash of it).
  init(systemName: String, color: Color) {
    self.init(systemName: systemName, tint: color, background: color.opacity(0.16))
  }
}

// MARK: - Grouped sections

/// A hairline between rows in a card, inset past the leading icon.
struct RowDivider: View {
  var inset: CGFloat = 52
  var body: some View {
    Rectangle().fill(Theme.divider).frame(height: 1).padding(.leading, inset)
  }
}

/// Section label above a surface card. Rows inside are laid out edge to edge;
/// put `RowDivider()` between them.
struct SectionCard<Content: View, Accessory: View>: View {
  let title: String?
  @ViewBuilder var accessory: Accessory
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.s) {
      if let title {
        HStack(alignment: .firstTextBaseline) {
          Text(title).sectionLabel()
          Spacer(minLength: 0)
          accessory
        }
        .padding(.horizontal, Theme.Spacing.s)
      }
      VStack(spacing: 0) { content }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.xs)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
  }
}

extension SectionCard where Accessory == EmptyView {
  init(_ title: String?, @ViewBuilder content: () -> Content) {
    self.init(title: title, accessory: { EmptyView() }, content: content)
  }
}

/// A tappable settings-style row: tinted icon, title, optional subtitle, chevron.
struct NavRow: View {
  let icon: String
  var color: Color = Theme.accentText
  let title: String
  var subtitle: String? = nil
  var value: String? = nil

  var body: some View {
    HStack(spacing: Theme.Spacing.m) {
      IconCircle(systemName: icon, color: color)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(Theme.body(16, weight: .medium)).foregroundStyle(Theme.text)
        if let subtitle {
          Text(subtitle).font(Theme.body(13)).foregroundStyle(Theme.muted).lineLimit(2)
        }
      }
      Spacer(minLength: Theme.Spacing.s)
      if let value {
        Text(value).font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.muted).monospacedDigit()
      }
      Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted.opacity(0.7))
    }
    .padding(.vertical, Theme.Spacing.m)
    .contentShape(Rectangle())
  }
}

// MARK: - Segmented control

/// A pill segmented control in the app's colors (the system one reads as stock gray on navy).
struct PillSegments<Value: Hashable>: View {
  let options: [(value: Value, label: String)]
  @Binding var selection: Value
  @Namespace private var ns

  var body: some View {
    HStack(spacing: 4) {
      ForEach(options.indices, id: \.self) { i in
        let option = options[i]
        let on = option.value == selection
        Button {
          guard !on else { return }
          Haptics.tick()
          withAnimation(KinomyMotion.snappy) { selection = option.value }
        } label: {
          Text(option.label)
            .font(Theme.body(14, weight: .semibold))
            .foregroundStyle(on ? Theme.text : Theme.muted)
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background {
              if on {
                Capsule().fill(Theme.surface2)
                  .overlay(Capsule().strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
                  .matchedGeometryEffect(id: "pill", in: ns)
              }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
    .padding(4)
    .background(Theme.surface, in: Capsule())
  }
}

// MARK: - Notices and empty states

/// A soft colored banner for status notes (market closed, trading off, frozen).
struct NoticeBanner: View {
  let icon: String
  let text: String
  var color: Color = Theme.caramel

  var body: some View {
    HStack(alignment: .top, spacing: Theme.Spacing.m) {
      Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(color)
        .padding(.top, 1)
      Text(text).font(Theme.body(14, weight: .medium)).foregroundStyle(Theme.text.opacity(0.9))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, Theme.Spacing.l).padding(.vertical, Theme.Spacing.m)
    .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).strokeBorder(color.opacity(0.22), lineWidth: 1))
    .accessibilityElement(children: .combine)
  }
}

/// Mascot, title and a line of help, for lists with nothing in them.
struct EmptyState: View {
  var pose: Mascot.Pose = .sleeping
  let title: String
  var text: String? = nil
  var mascotSize: CGFloat = 96

  var body: some View {
    VStack(spacing: Theme.Spacing.s) {
      Mascot(pose: pose, size: mascotSize).padding(.bottom, Theme.Spacing.xs)
      Text(title).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
      if let text {
        Text(text).font(Theme.body(14)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, Theme.Spacing.xl)
    .padding(.horizontal, Theme.Spacing.l)
  }
}

/// Small rounded label (role, status, "you").
struct Chip: View {
  let text: String
  var icon: String? = nil
  var color: Color = Theme.accentText

  var body: some View {
    HStack(spacing: 4) {
      if let icon { Image(systemName: icon).font(.system(size: 10, weight: .bold)) }
      Text(text).font(Theme.body(12, weight: .semibold))
    }
    .foregroundStyle(color)
    .padding(.horizontal, 9).padding(.vertical, 4)
    .background(color.opacity(0.15), in: Capsule())
  }
}

/// A round badge for a ticker: its first letters on a color picked from the symbol.
struct SymbolBadge: View {
  let symbol: String
  var size: CGFloat = 40

  private static let hues: [Color] = [Theme.accentText, Theme.violet, Theme.sky, Theme.gain, Theme.amber, Theme.pink, Theme.caramel]

  var body: some View {
    let color = Self.hues[abs(symbol.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) }) % Self.hues.count]
    let letters = String(symbol.replacingOccurrences(of: "-USD", with: "").prefix(symbol.count > 4 ? 3 : 4))
    Text(letters)
      .font(Theme.body(letters.count > 3 ? size * 0.26 : size * 0.3, weight: .bold))
      .foregroundStyle(color)
      .lineLimit(1).minimumScaleFactor(0.6)
      .frame(width: size, height: size)
      .background(color.opacity(0.15), in: Circle())
      .accessibilityHidden(true)
  }
}

/// A small label/value tile for summary rows.
struct StatTile: View {
  let label: String
  let value: String
  var valueColor: Color = Theme.text
  var icon: String? = nil
  var iconColor: Color = Theme.accentText

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(iconColor) }
        Text(label).font(Theme.body(13, weight: .medium)).foregroundStyle(Theme.muted).lineLimit(1)
      }
      Text(value).font(Theme.display(22)).tracking(Theme.displayTracking(22)).foregroundStyle(valueColor)
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
    }
    .padding(Theme.Spacing.l)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
    .accessibilityElement(children: .combine)
  }
}
