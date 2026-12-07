import SwiftUI

/// Four dots and a number pad, like Cash App. Calls onComplete with 4 digits
/// and clears itself; shakes when an error arrives.
struct PinPad: View {
  let title: String
  var subtitle: String? = nil
  var error: String?
  let onComplete: (String) -> Void

  @State private var digits = ""
  @State private var shake: CGFloat = 0

  var body: some View {
    VStack(spacing: Theme.Spacing.xl) {
      Spacer()
      Image(systemName: "lock.fill")
        .font(.system(size: 22, weight: .semibold))
        .foregroundStyle(Theme.accentText)
      Text(title)
        .font(Theme.display(26, relativeTo: .title))
        .tracking(Theme.displayTracking(26))
        .foregroundStyle(Theme.text)
        .multilineTextAlignment(.center)
      if let subtitle {
        Text(subtitle).font(Theme.body(15)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
      }

      HStack(spacing: 18) {
        ForEach(0..<4, id: \.self) { i in
          Circle()
            .fill(i < digits.count ? Theme.accentText : Theme.surface2)
            .frame(width: 16, height: 16)
            .scaleEffect(i < digits.count ? 1.15 : 1)
            .shadow(color: i < digits.count ? Theme.accent.opacity(0.45) : .clear, radius: 6)
            .animation(KinomyMotion.pop, value: digits.count)
        }
      }
      .modifier(Shake(amount: shake))
      .accessibilityLabel("\(digits.count) of 4 digits entered")

      Text(error ?? " ")
        .font(Theme.body(14, weight: .medium))
        .foregroundStyle(Theme.loss)
        .opacity(error == nil ? 0 : 1)

      Spacer()
      NumberPad(allowDecimal: false) { key in
        switch key {
        case .digit(let d):
          guard digits.count < 4 else { return }
          Haptics.tap()
          digits.append(String(d))
          if digits.count == 4 {
            let pin = digits
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
              digits = ""
              onComplete(pin)
            }
          }
        case .delete:
          if !digits.isEmpty { digits.removeLast() }
        case .decimal, .doubleZero:
          break
        }
      }
    }
    .padding(Theme.Spacing.xl)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .screenBackground()
    .onChange(of: error) { _, newValue in
      guard newValue != nil else { return }
      withAnimation(.linear(duration: 0.4)) { shake += 1 }
    }
  }
}

/// Number keypad shared by the PIN pad and the amount entry.
struct NumberPad: View {
  enum Key { case digit(Int), decimal, doubleZero, delete }
  enum BottomLeft { case none, decimal, doubleZero }

  var bottomLeft: BottomLeft
  let onKey: (Key) -> Void
  var onClear: (() -> Void)? = nil

  init(allowDecimal: Bool, onKey: @escaping (Key) -> Void) {
    self.bottomLeft = allowDecimal ? .decimal : .none
    self.onKey = onKey
    self.onClear = nil
  }

  init(bottomLeft: BottomLeft, onKey: @escaping (Key) -> Void, onClear: (() -> Void)? = nil) {
    self.bottomLeft = bottomLeft
    self.onKey = onKey
    self.onClear = onClear
  }

  private var bottomLeftLabel: String {
    switch bottomLeft {
    case .none: ""
    case .decimal: "."
    case .doubleZero: "00"
    }
  }

  private var rows: [[String]] {
    [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], [bottomLeftLabel, "0", "⌫"]]
  }

  var body: some View {
    VStack(spacing: Theme.Spacing.s) {
      ForEach(rows, id: \.self) { row in
        HStack(spacing: Theme.Spacing.s) {
          ForEach(row, id: \.self) { label in
            if label == "⌫" {
              Button { press(label) } label: {
                Image(systemName: "delete.left")
                  .font(.system(size: 22, weight: .medium))
                  .foregroundStyle(Theme.text)
                  .frame(maxWidth: .infinity, minHeight: 60)
                  .contentShape(Rectangle())
              }
              .buttonStyle(KeyStyle())
              .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.45)
                  .onEnded { _ in
                    if let onClear {
                      Haptics.confirm()
                      onClear()
                    }
                  }
              )
              .accessibilityLabel("Delete")
              .accessibilityHint(onClear == nil ? "" : "Hold to clear")
            } else {
              Button { press(label) } label: {
                Text(label)
                  .font(Theme.body(label == "00" ? 24 : 28, weight: .medium))
                  .foregroundStyle(Theme.text)
                  .frame(maxWidth: .infinity, minHeight: 60)
                  .contentShape(Rectangle())
              }
              .buttonStyle(KeyStyle())
              .opacity(label.isEmpty ? 0 : 1)
              .disabled(label.isEmpty)
              .accessibilityLabel(label)
            }
          }
        }
      }
    }
  }

  private func press(_ label: String) {
    switch label {
    case "⌫": onKey(.delete)
    case ".": onKey(.decimal)
    case "00": onKey(.doubleZero)
    default: onKey(.digit(Int(label) ?? 0))
    }
  }

  private struct KeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .background(configuration.isPressed ? Theme.surface2 : Color.clear,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
        .scaleEffect(configuration.isPressed ? 0.92 : 1)
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
  }
}

private struct Shake: GeometryEffect {
  var amount: CGFloat
  var animatableData: CGFloat {
    get { amount }
    set { amount = newValue }
  }

  func effectValue(size: CGSize) -> ProjectionTransform {
    ProjectionTransform(CGAffineTransform(translationX: 10 * sin(amount * .pi * 4), y: 0))
  }
}
