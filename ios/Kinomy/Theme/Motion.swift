import SwiftUI

// MARK: - Motion presets

enum KinomyMotion {
  static let snappy = Animation.spring(response: 0.32, dampingFraction: 0.78)
  static let bouncy = Animation.spring(response: 0.45, dampingFraction: 0.64)
  static let gentle = Animation.spring(response: 0.5, dampingFraction: 0.86)
  static let pop = Animation.spring(response: 0.24, dampingFraction: 0.62)
}

// MARK: - Slide to confirm (Cash App / Apple Pay style drag-to-pay)

/// Horizontal drag-to-confirm control with progressive fill, shimmer cue,
/// stepped haptics, and VoiceOver button fallback.
struct SlideToConfirm: View {
  let title: String
  var completedTitle: String = "Sending…"
  var icon: String = "arrow.right"
  var accentColor: Color = Theme.accent
  var isEnabled: Bool = true
  let action: () async -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var dragOffset: CGFloat = 0
  @State private var isDragging = false
  @State private var isRunning = false
  @State private var lockedIn = false
  @State private var hapticStage = 0
  @State private var shimmerPhase: CGFloat = -0.6

  private let height: CGFloat = 60
  private let inset: CGFloat = 4
  private var thumbSize: CGFloat { height - inset * 2 }

  var body: some View {
    GeometryReader { geo in
      let maxOffset = max(1, geo.size.width - height)
      let clamped = min(max(dragOffset, 0), maxOffset)
      let progress = lockedIn || isRunning ? 1.0 : clamped / maxOffset
      let activeWidth = height + (lockedIn || isRunning ? maxOffset : clamped)

      ZStack(alignment: .leading) {
        // Track
        Capsule()
          .fill(Theme.surface2)
          .overlay(
            Capsule()
              .strokeBorder(Color.white.opacity(isEnabled ? 0.08 : 0.03), lineWidth: 1)
          )

        // Progressive accent fill behind thumb
        Capsule()
          .fill(
            LinearGradient(
              colors: [
                (lockedIn ? Theme.gain : accentColor).opacity(0.92),
                lockedIn ? Theme.gain : accentColor,
              ],
              startPoint: .leading,
              endPoint: .trailing
            )
          )
          .frame(width: activeWidth)
          .opacity(isEnabled ? (0.24 + 0.76 * progress) : 0.12)

        // Idle label + animated shimmer + trailing chevrons
        HStack(spacing: 6) {
          Spacer(minLength: thumbSize + 10)
          Text(isRunning ? completedTitle : title)
            .font(Theme.body(16, weight: .semibold))
            .foregroundStyle(isRunning ? Theme.onAccent : (isEnabled ? Theme.text : Theme.muted))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .overlay {
              if isEnabled && !isRunning && !isDragging && !reduceMotion {
                LinearGradient(
                  colors: [.clear, Color.white.opacity(0.55), .clear],
                  startPoint: .leading,
                  endPoint: .trailing
                )
                .frame(width: 72)
                .offset(x: shimmerPhase * geo.size.width)
                .mask(
                  Text(title)
                    .font(Theme.body(16, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                )
                .allowsHitTesting(false)
              }
            }
          if !isRunning {
            Image(systemName: "chevron.right.2")
              .font(.system(size: 13, weight: .bold))
              .foregroundStyle(isEnabled ? Theme.muted : Theme.muted.opacity(0.4))
              .offset(x: !reduceMotion && isEnabled && !isDragging ? (shimmerPhase > 0 ? 3 : 0) : 0)
              .opacity(max(0, 1 - progress * 2.4))
          }
          Spacer(minLength: 16)
        }
        .opacity(isRunning ? 1 : max(0, 1 - progress * 1.9))

        // Running label centered when locked
        if isRunning {
          HStack(spacing: Theme.Spacing.s) {
            ProgressView().tint(Theme.onAccent)
            Text(completedTitle)
              .font(Theme.body(16, weight: .semibold))
              .foregroundStyle(Theme.onAccent)
          }
          .frame(maxWidth: .infinity)
          .transition(.opacity.combined(with: .scale(scale: 0.94)))
        }

        // Draggable thumb
        if !isRunning {
          Circle()
            .fill(isEnabled ? (lockedIn ? Theme.onAccent : accentColor) : Theme.surface)
            .frame(width: thumbSize, height: thumbSize)
            .shadow(color: (lockedIn ? Theme.gain : accentColor).opacity(isEnabled ? 0.38 : 0),
                    radius: isDragging ? 12 : 6, y: 2)
            .overlay {
              Image(systemName: lockedIn ? "checkmark" : icon)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(lockedIn ? Theme.gain : (isEnabled ? Theme.onAccent : Theme.muted))
                .scaleEffect(isDragging ? 1.08 : 1)
                .animation(KinomyMotion.pop, value: isDragging)
                .animation(KinomyMotion.pop, value: lockedIn)
            }
            .scaleEffect(isDragging ? 1.04 : 1)
            .padding(inset)
            .offset(x: lockedIn ? maxOffset : clamped)
            .gesture(
              DragGesture(minimumDistance: 0)
                .onChanged { value in
                  guard isEnabled, !isRunning, !lockedIn else { return }
                  if !isDragging {
                    isDragging = true
                    hapticStage = 0
                    Haptics.tap()
                  }
                  let next = min(max(value.translation.width, 0), maxOffset)
                  dragOffset = next
                  let ratio = next / maxOffset
                  if ratio >= 0.85 && hapticStage < 3 {
                    hapticStage = 3
                    Haptics.confirm()
                  } else if ratio >= 0.65 && hapticStage < 2 {
                    hapticStage = 2
                    Haptics.tick()
                  } else if ratio >= 0.35 && hapticStage < 1 {
                    hapticStage = 1
                    Haptics.tick()
                  }
                }
                .onEnded { value in
                  guard isEnabled, !isRunning, !lockedIn else { return }
                  isDragging = false
                  let final = min(max(value.translation.width, 0), maxOffset)
                  if final / maxOffset >= 0.82 {
                    trigger(maxOffset: maxOffset)
                  } else {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) {
                      dragOffset = 0
                    }
                    hapticStage = 0
                  }
                }
            )
        }
      }
      .frame(height: height)
      .opacity(isEnabled ? 1 : 0.5)
      .animation(KinomyMotion.snappy, value: isEnabled)
      .onAppear {
        guard !reduceMotion else { return }
        withAnimation(.linear(duration: 2.2).repeatForever(autoreverses: false)) {
          shimmerPhase = 0.8
        }
      }
    }
    .frame(height: height)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
    .accessibilityAddTraits(.isButton)
    .accessibilityHint(isEnabled ? "Slide right or double-tap to confirm" : "Disabled")
    .accessibilityAction {
      guard isEnabled, !isRunning else { return }
      trigger(maxOffset: 200)
    }
  }

  private func trigger(maxOffset: CGFloat) {
    Haptics.confirm()
    withAnimation(KinomyMotion.snappy) {
      lockedIn = true
      dragOffset = maxOffset
    }
    Task {
      try? await Task.sleep(for: .milliseconds(140))
      withAnimation(KinomyMotion.snappy) { isRunning = true }
      await action()
      // If the parent did not dismiss/navigate away (e.g. PIN canceled or error), reset cleanly.
      withAnimation(.spring(response: 0.42, dampingFraction: 0.75)) {
        isRunning = false
        lockedIn = false
        dragOffset = 0
        hapticStage = 0
      }
    }
  }
}

// MARK: - Payment celebration effects

/// Expanding concentric rings behind a success icon.
struct PulseRings: View {
  var color: Color = Theme.gain
  var size: CGFloat = 88
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var expanded = false

  var body: some View {
    ZStack {
      if !reduceMotion {
        ForEach(0..<2, id: \.self) { i in
          Circle()
            .stroke(color.opacity(expanded ? 0 : 0.45), lineWidth: 2.5)
            .frame(width: size, height: size)
            .scaleEffect(expanded ? (i == 0 ? 1.85 : 2.35) : 0.9)
            .animation(
              .easeOut(duration: 0.95).delay(Double(i) * 0.16),
              value: expanded
            )
        }
      }
    }
    .allowsHitTesting(false)
    .onAppear { expanded = true }
  }
}

/// Crisp geometric spark burst rendered on Canvas; runs once then stops.
struct CelebrationBurst: View {
  var primaryColor: Color = Theme.gain
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var startDate: Date?
  @State private var isFinished = false

  private struct Particle {
    let angle: Double
    let speed: Double
    let size: Double
    let spin: Double
    let isPill: Bool
    let colorIndex: Int
  }

  private static let particles: [Particle] = (0..<24).map { i in
    let baseAngle = (Double(i) / 24.0) * .pi * 2.0
    let jitter = sin(Double(i) * 3.7) * 0.16
    let speed = 78.0 + abs(cos(Double(i) * 2.3)) * 88.0
    let size = 4.5 + abs(sin(Double(i) * 1.9)) * 4.5
    let spin = (i.isMultiple(of: 2) ? 1.0 : -1.0) * (2.5 + Double(i % 4))
    return Particle(angle: baseAngle + jitter, speed: speed, size: size, spin: spin,
                    isPill: i % 3 == 0, colorIndex: i % 4)
  }

  var body: some View {
    if !reduceMotion {
      TimelineView(.animation(paused: isFinished)) { timeline in
        Canvas { context, size in
          guard let start = startDate else { return }
          let elapsed = timeline.date.timeIntervalSince(start)
          let duration = 1.15
          guard elapsed >= 0, elapsed <= duration else { return }

          let t = elapsed / duration
          // Smooth fast-out deceleration
          let ease = 1.0 - pow(1.0 - t, 3.0)
          let alpha = t < 0.65 ? 1.0 : max(0, 1.0 - (t - 0.65) / 0.35)
          let gravity = 52.0 * t * t
          let center = CGPoint(x: size.width / 2, y: size.height / 2)
          let palette: [Color] = [primaryColor, Theme.accentText, Theme.caramel, .white]

          for p in Self.particles {
            let dist = p.speed * ease
            let x = center.x + cos(p.angle) * dist
            let y = center.y + sin(p.angle) * dist + gravity
            let scale = max(0.25, 1.0 - t * 0.55)
            let w = p.size * scale
            let h = (p.isPill ? p.size * 1.9 : p.size) * scale

            var copy = context
            copy.opacity = alpha
            copy.translateBy(x: x, y: y)
            copy.rotate(by: .radians(p.angle + p.spin * t))
            let rect = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
            let path = p.isPill
              ? Path(roundedRect: rect, cornerRadius: w / 2)
              : Path(ellipseIn: rect)
            copy.fill(path, with: .color(palette[p.colorIndex]))
          }
        }
      }
      .allowsHitTesting(false)
      .task {
        // isFinished is state, so the timeline really pauses once the burst is over.
        startDate = Date()
        try? await Task.sleep(for: .seconds(1.3))
        isFinished = true
      }
    }
  }
}

/// Sender → Recipient animated transfer badge shown on payment receipts.
struct TransferRouteBadge: View {
  let fromName: String
  let toName: String
  var color: Color = Theme.gain
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var pulse = false

  var body: some View {
    HStack(spacing: Theme.Spacing.m) {
      Avatar(name: fromName, size: 36)
      HStack(spacing: 5) {
        ForEach(0..<3, id: \.self) { i in
          Circle()
            .fill(color)
            .frame(width: 5, height: 5)
            .opacity(reduceMotion ? 0.8 : (pulse ? 1.0 : 0.25))
            .scaleEffect(reduceMotion ? 1 : (pulse ? 1.15 : 0.75))
            .animation(
              .easeInOut(duration: 0.65)
                .repeatForever(autoreverses: true)
                .delay(Double(i) * 0.16),
              value: pulse
            )
        }
        Image(systemName: "arrow.right")
          .font(.system(size: 13, weight: .bold))
          .foregroundStyle(color)
      }
      Avatar(name: toName, size: 36)
    }
    .padding(.horizontal, Theme.Spacing.l)
    .padding(.vertical, Theme.Spacing.s)
    .background(Theme.surface, in: Capsule())
    .onAppear { pulse = true }
  }
}

// MARK: - Micro-interactions & transitions

/// Tactile press scale for interactive tiles and list cards.
struct CardPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.97 : 1)
      .animation(KinomyMotion.pop, value: configuration.isPressed)
  }
}

/// Gentle staggered entrance for cards and rows.
struct StaggeredAppear: ViewModifier {
  let index: Int
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var shown = false

  func body(content: Content) -> some View {
    content
      .opacity(shown || reduceMotion ? 1 : 0)
      .offset(y: shown || reduceMotion ? 0 : 12)
      .onAppear {
        guard !shown else { return }
        if reduceMotion {
          shown = true
        } else {
          withAnimation(.spring(response: 0.45, dampingFraction: 0.85).delay(Double(min(index, 8)) * 0.045)) {
            shown = true
          }
        }
      }
  }
}

extension View {
  func staggeredAppear(_ index: Int) -> some View {
    modifier(StaggeredAppear(index: index))
  }
}

/// Subtle breathing halo on an unread notification dot.
struct PulseDot: View {
  var color: Color = Theme.loss
  var size: CGFloat = 10
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var pulsing = false

  var body: some View {
    ZStack {
      if !reduceMotion {
        Circle()
          .fill(color.opacity(pulsing ? 0 : 0.45))
          .frame(width: size, height: size)
          .scaleEffect(pulsing ? 2.1 : 1)
          .animation(.easeOut(duration: 1.5).repeatForever(autoreverses: false), value: pulsing)
      }
      Circle()
        .fill(color)
        .frame(width: size, height: size)
    }
    .onAppear { pulsing = true }
  }
}
