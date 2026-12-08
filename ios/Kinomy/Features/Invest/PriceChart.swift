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
  @State private var basePoints: [Point] = []
  @State private var failed = false
  @State private var selected: Date?

  static let ranges = ["1D", "1W", "1M", "3M", "1Y", "5Y"]

  private struct Point: Identifiable {
    let time: Date
    let price: Decimal
    let value: Double
    var id: Date { time }
  }

  private var points: [Point] {
    var out = basePoints
    if let live = model.realtime.price(for: symbol), let last = out.last {
      let liveTime = max(Date(), last.time.addingTimeInterval(1))
      out.append(Point(time: liveTime, price: live.price, value: NSDecimalNumber(decimal: live.price).doubleValue))
    }
    return out
  }

  var body: some View {
    let pts = points
    let up = (pts.last?.price ?? 0) >= (pts.first?.price ?? 0)
    let hit = nearest(in: pts, to: selected)
    VStack(spacing: Theme.Spacing.m) {
      ZStack {
        Chart {
          ForEach(pts) { p in
            LineMark(x: .value("Time", p.time), y: .value("Price", p.value))
              .foregroundStyle(up ? Theme.gain : Theme.loss)
          }
          if let s = hit {
            RuleMark(x: .value("Time", s.time)).foregroundStyle(Theme.muted.opacity(0.5))
          }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXSelection(value: $selected)
        .onChange(of: selected) { _, newDate in
          onScrub(nearest(in: pts, to: newDate).map { ($0.price, $0.time) })
        }
        if failed && basePoints.isEmpty {
          Text("Chart unavailable").font(Theme.body(14)).foregroundStyle(Theme.muted)
        }
      }
      .frame(height: 220)
      RangePicker(ranges: Self.ranges, selection: $range)
    }
    .task(id: "\(symbol)|\(range)") { await load() }
  }

  /// O(log N) binary search over chronologically sorted chart points.
  private func nearest(in pts: [Point], to target: Date?) -> Point? {
    guard let target, !pts.isEmpty else { return nil }
    var lo = 0
    var hi = pts.count - 1
    while lo < hi {
      let mid = (lo + hi) / 2
      if pts[mid].time < target { lo = mid + 1 } else { hi = mid }
    }
    if lo == 0 { return pts[0] }
    let prev = pts[lo - 1]
    let curr = pts[lo]
    return abs(prev.time.timeIntervalSince(target)) <= abs(curr.time.timeIntervalSince(target)) ? prev : curr
  }

  private func load() async {
    guard let familyId = model.selectedFamilyId else { return }
    do {
      let bars = try await model.api.marketBars(familyId: familyId, symbol: symbol, range: range)
      basePoints = bars.compactMap { b in
        b.c.map { c in Point(time: Date(timeIntervalSince1970: TimeInterval(b.t)), price: c, value: NSDecimalNumber(decimal: c).doubleValue) }
      }
      failed = false
    } catch {
      basePoints = []
      failed = true
    }
  }
}
