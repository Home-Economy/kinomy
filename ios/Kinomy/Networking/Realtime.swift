import Foundation

/// Live updates. The server sends small events ({type, id, family_id}) when
/// something changes for this user; the app refetches what it shows.
///
/// Live prices ride the same socket: `subscribe(familyId:symbols:)` asks for
/// a symbol's trades ({"type":"price", symbol, price, time, prev_close}),
/// which land in `prices`. Subscriptions are counted per screen and re-sent
/// after a reconnect.
/// Per-symbol observable price box so ticks for one symbol never invalidate
/// views displaying a different symbol.
@MainActor
@Observable
final class LivePriceBox {
  var quote: LiveQuote?
}

@MainActor
@Observable
final class Realtime {
  struct Event: Decodable {
    let type: String        // "transaction" | "notification" | "order"
    let id: String
    let familyId: String
  }

  private struct WireMessage: Decodable {
    let type: String
    // Event fields
    let id: String?
    let familyId: String?
    // Price fields
    let symbol: String?
    @DecimalString var price: Decimal?
    let time: String?
    @DecimalString var prevClose: Decimal?
  }

  /// Per-symbol live price boxes; reading `price(for:)` only subscribes the
  /// caller to updates for that single symbol.
  @ObservationIgnored private var priceBoxes: [String: LivePriceBox] = [:]

  func price(for symbol: String) -> LiveQuote? {
    box(for: symbol).quote
  }

  private func box(for symbol: String) -> LivePriceBox {
    if let existing = priceBoxes[symbol] { return existing }
    let created = LivePriceBox()
    priceBoxes[symbol] = created
    return created
  }

  @ObservationIgnored var onEvent: ((Event) -> Void)?

  @ObservationIgnored private var task: URLSessionWebSocketTask?
  @ObservationIgnored private var loopTask: Task<Void, Never>?
  @ObservationIgnored private var running = false
  @ObservationIgnored private var foreground = true
  @ObservationIgnored private var backoff: Double = 1
  /// "familyId|symbol" -> how many screens want it.
  @ObservationIgnored private var refs: [String: Int] = [:]
  @ObservationIgnored private let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.keyDecodingStrategy = .convertFromSnakeCase
    return d
  }()

  func start() {
    guard !running else { return }
    running = true
    if foreground { startLoop() }
  }

  func stop() {
    running = false
    tearDownSocket()
  }

  /// Pause socket when backgrounded and reconnect promptly on foreground.
  func setForeground(_ isForeground: Bool) {
    guard foreground != isForeground else { return }
    foreground = isForeground
    if isForeground {
      if running {
        backoff = 1
        startLoop()
      }
    } else {
      tearDownSocket()
    }
  }

  private func startLoop() {
    guard loopTask == nil else { return }
    loopTask = Task { [weak self] in
      await self?.runLoop()
    }
  }

  private func tearDownSocket() {
    loopTask?.cancel()
    loopTask = nil
    task?.cancel(with: .goingAway, reason: nil)
    task = nil
  }

  /// After joining a family, so the server starts sending its events.
  func refreshMemberships() {
    task?.send(.string("refresh")) { _ in }
  }

  /// Live prices for these symbols until `unsubscribe` is called with the same list.
  func subscribe(familyId: String, symbols: [String]) {
    var added: [String] = []
    for s in Set(symbols) {
      let key = "\(familyId)|\(s)"
      let n = refs[key, default: 0]
      refs[key] = n + 1
      if n == 0 { added.append(s) }
    }
    if !added.isEmpty { sendJSON(["type": "subscribe", "family_id": familyId, "symbols": added]) }
  }

  func unsubscribe(familyId: String, symbols: [String]) {
    var removed: [String] = []
    for s in Set(symbols) {
      let key = "\(familyId)|\(s)"
      let n = refs[key, default: 0] - 1
      if n <= 0 { refs[key] = nil; removed.append(s) } else { refs[key] = n }
    }
    if !removed.isEmpty { sendJSON(["type": "unsubscribe", "family_id": familyId, "symbols": removed]) }
  }

  private func resubscribeAll() {
    var byFamily: [String: [String]] = [:]
    for key in refs.keys {
      let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
      guard parts.count == 2 else { continue }
      byFamily[parts[0], default: []].append(parts[1])
    }
    for (familyId, symbols) in byFamily {
      sendJSON(["type": "subscribe", "family_id": familyId, "symbols": symbols])
    }
  }

  private func sendJSON(_ object: [String: Any]) {
    guard let task, let data = try? JSONSerialization.data(withJSONObject: object),
          let text = String(data: data, encoding: .utf8) else { return }
    task.send(.string(text)) { _ in }
  }

  private func runLoop() async {
    defer { loopTask = nil }
    while running && foreground && !Task.isCancelled {
      do {
        var request = URLRequest(url: AppConfig.realtimeURL)
        request.setValue("Bearer \(try await APIClient.shared.bearerToken())", forHTTPHeaderField: "Authorization")
        let task = URLSession.shared.webSocketTask(with: request)
        self.task = task
        task.resume()
        resubscribeAll()
        let receivedAny = await receive(on: task)
        if receivedAny { backoff = 1 }
      } catch {
        // fall through to retry
      }
      task?.cancel(with: .goingAway, reason: nil)
      task = nil
      guard running && foreground && !Task.isCancelled else { return }
      try? await Task.sleep(for: .seconds(backoff))
      backoff = min(backoff * 2, 30)
    }
  }

  private func receive(on task: URLSessionWebSocketTask) async -> Bool {
    var receivedAny = false
    while running && foreground && !Task.isCancelled {
      guard let message = try? await task.receive() else { return receivedAny }
      if !receivedAny {
        receivedAny = true
        backoff = 1
      }
      let data: Data? = switch message {
      case .string(let text): text.data(using: .utf8)
      case .data(let data): data
      @unknown default: nil
      }
      guard let data, let m = try? decoder.decode(WireMessage.self, from: data) else { continue }
      if m.type == "price" {
        if let symbol = m.symbol, let price = m.price {
          let target = box(for: symbol)
          let prev = m.prevClose ?? target.quote?.prevClose
          if target.quote?.price != price || target.quote?.prevClose != prev {
            target.quote = LiveQuote(price: price, prevClose: prev, time: m.time)
          }
        }
      } else if let id = m.id, let familyId = m.familyId {
        onEvent?(Event(type: m.type, id: id, familyId: familyId))
      }
    }
    return receivedAny
  }
}
