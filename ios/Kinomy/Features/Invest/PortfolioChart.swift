import Charts
import SwiftUI

/// The investing value over time: a scrubbable line, green when up over the
/// range and red when down.
struct PortfolioChart: View {
  @Environment(AppModel.self) private var model
  var kidId: String? = nil
  /// Called while scrubbing with the point under the finger (nil when released).
  var onScrub: (PortfolioHistory.Point?) -> Void = { _ in }
  @State private var range = "1D"
  @State private var points: [PortfolioHistory.Point] = []
  @State private var selected: Date?

  static let ranges = ["1D", "1W", "1M", "1Y", "ALL"]

  var body: some View {
    let up = (points.last?.valueCents ?? 0) >= (points.first?.valueCents ?? 0)
    VStack(spacing: Theme.Spacing.m) {
      Chart(points, id: \.at) { p in
        LineMark(x: .value("Time", p.at), y: .value("Value", Double(p.valueCents) / 100))
          .interpolationMethod(.monotone)
          .foregroundStyle(up ? Theme.gain : Theme.loss)
        if let s = selectedPoint, s.at == p.at {
          RuleMark(x: .value("Time", s.at)).foregroundStyle(Theme.muted.opacity(0.5))
        }
      }
      .chartXAxis(.hidden)
      .chartYAxis(.hidden)
      .chartYScale(domain: .automatic(includesZero: false))
      .chartXSelection(value: $selected)
      .frame(height: 160)
      .onChange(of: selected) { _, _ in onScrub(selectedPoint) }

      RangePicker(ranges: Self.ranges, selection: $range)
    }
    .task(id: "\(range)|\(model.version)") { await load() }
  }

  private var selectedPoint: PortfolioHistory.Point? {
    guard let selected else { return nil }
    return points.min { abs($0.at.timeIntervalSince(selected)) < abs($1.at.timeIntervalSince(selected)) }
  }

  private func load() async {
    guard let familyId = model.selectedFamilyId else { return }
    if let h = try? await model.api.portfolioHistory(familyId: familyId, kidId: kidId, range: range) {
      points = h.points
    }
  }
}

/// 1D · 1W · 1M … as a row of small capsules.
struct RangePicker: View {
  let ranges: [String]
  @Binding var selection: String

  var body: some View {
    HStack(spacing: Theme.Spacing.xs) {
      ForEach(ranges, id: \.self) { r in
        Button {
          selection = r
          Haptics.tap()
        } label: {
          Text(r)
            .font(Theme.body(13, weight: .semibold))
            .foregroundStyle(selection == r ? Theme.text : Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(selection == r ? Theme.surface2 : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == r ? .isSelected : [])
      }
    }
  }
}
