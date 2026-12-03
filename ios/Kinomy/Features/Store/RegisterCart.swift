import Foundation

/// The register's cart: items in the order they were added, with quantities.
/// Prices come from the store data; the server recomputes and checks the total.
struct RegisterCart {
  struct Line: Identifiable { var item: StoreItem; var quantity: Int; var id: String { item.itemId } }
  private(set) var lines: [Line] = []

  var total: Int { lines.reduce(0) { $0 + $1.item.priceCents * $1.quantity } }
  var count: Int { lines.reduce(0) { $0 + $1.quantity } }
  var isEmpty: Bool { lines.isEmpty }

  func quantity(of item: StoreItem) -> Int { lines.first { $0.item.itemId == item.itemId }?.quantity ?? 0 }

  mutating func add(_ item: StoreItem) { set(item, quantity(of: item) + 1) }

  mutating func set(_ item: StoreItem, _ quantity: Int) {
    let q = min(99, quantity)
    if let i = lines.firstIndex(where: { $0.item.itemId == item.itemId }) {
      if q <= 0 { lines.remove(at: i) } else { lines[i].quantity = q }
    } else if q > 0 {
      lines.append(Line(item: item, quantity: q))
    }
  }

  /// New store data: keep quantities, take new prices, drop removed items.
  mutating func refresh(_ items: [StoreItem]) {
    lines = lines.compactMap { line in
      items.first { $0.itemId == line.item.itemId }.map { Line(item: $0, quantity: line.quantity) }
    }
  }

  mutating func clear() { lines = [] }

  /// The register_* cart arguments.
  var args: [String: Any?] {
    ["item_ids": lines.map(\.item.itemId), "quantities": lines.map(\.quantity), "amount_cents": total, "note": nil]
  }
}
