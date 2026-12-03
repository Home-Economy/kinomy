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
