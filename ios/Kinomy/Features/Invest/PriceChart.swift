import Charts
import SwiftUI

/// A symbol's price over a range (closes from chart bars), scrubbable, green
/// or red by the change over the range. The live price extends the line.
struct PriceChart: View {
  @Environment(AppModel.self) private var model
  let symbol: String
  /// Called while scrubbing with (price, time), or nil when released.
  var onScrub: ((Decimal, Date)?) -> Void = { _ in }
  @State private var range = "1D"
  @State private var bars: [BarsResponse.Bar] = []
  @State private var failed = false
  @State private var selected: Date?

  static let ranges = ["1D", "1W", "1M", "3M", "1Y", "5Y"]

  private struct Point: Identifiable { let time: Date; let price: Decimal; var id: Date { time } }

  private var points: [Point] {
    var out = bars.compactMap { b in b.c.map { Point(time: Date(timeIntervalSince1970: TimeInterval(b.t)), price: $0) } }
    if let live = model.realtime.prices[symbol], let last = out.last {
      out.append(Point(time: max(Date(), last.time.addingTimeInterval(1)), price: live.price))
    }
    return out
  }

  var body: some View {
    let pts = points
    let up = (pts.last?.price ?? 0) >= (pts.first?.price ?? 0)
    VStack(spacing: Theme.Spacing.m) {
      ZStack {
        Chart(pts) { p in
          LineMark(x: .value("Time", p.time), y: .value("Price", NSDecimalNumber(decimal: p.price).doubleValue))
            .foregroundStyle(up ? Theme.gain : Theme.loss)
          if let s = nearest(pts), s.time == p.time {
            RuleMark(x: .value("Time", s.time)).foregroundStyle(Theme.muted.opacity(0.5))
          }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXSelection(value: $selected)
        .onChange(of: selected) { _, _ in onScrub(nearest(pts).map { ($0.price, $0.time) }) }
        if failed && bars.isEmpty {
          Text("Chart unavailable").font(Theme.body(14)).foregroundStyle(Theme.muted)
        }
      }
      .frame(height: 220)
      RangePicker(ranges: Self.ranges, selection: $range)
    }
    .task(id: "\(symbol)|\(range)") { await load() }
  }

  private func nearest(_ pts: [Point]) -> Point? {
    guard let selected else { return nil }
    return pts.min { abs($0.time.timeIntervalSince(selected)) < abs($1.time.timeIntervalSince(selected)) }
  }

  private func load() async {
    guard let familyId = model.selectedFamilyId else { return }
    do {
      bars = try await model.api.marketBars(familyId: familyId, symbol: symbol, range: range)
      failed = false
    } catch {
      bars = []
      failed = true
    }
  }
}
