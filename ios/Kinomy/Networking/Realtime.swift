import Foundation

/// Live updates. The server sends small events ({type, id, family_id}) when
/// something changes for this user; the app refetches what it shows.
///
/// Live prices ride the same socket: `subscribe(familyId:symbols:)` asks for
/// a symbol's trades ({"type":"price", symbol, price, time, prev_close}),
/// which land in `prices`. Subscriptions are counted per screen and re-sent
/// after a reconnect.
@MainActor
@Observable
final class Realtime {
  struct Event: Decodable {
    let type: String        // "transaction" | "notification" | "order"
    let id: String
    let familyId: String
  }

  private struct Kind: Decodable { let type: String }
  private struct PriceMessage: Decodable {
    let symbol: String
    @DecimalString var price: Decimal?
    let time: String?
    @DecimalString var prevClose: Decimal?
  }

  /// The latest live price per symbol.
  private(set) var prices: [String: LiveQuote] = [:]

  @ObservationIgnored var onEvent: ((Event) -> Void)?

  @ObservationIgnored private var task: URLSessionWebSocketTask?
  @ObservationIgnored private var running = false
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
    Task { await connect() }
  }

  func stop() {
    running = false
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

  private func connect() async {
    guard running else { return }
    do {
      var request = URLRequest(url: AppConfig.realtimeURL)
      request.setValue("Bearer \(try await APIClient.shared.bearerToken())", forHTTPHeaderField: "Authorization")
      let task = URLSession.shared.webSocketTask(with: request)
      self.task = task
      task.resume()
      backoff = 1
      resubscribeAll()
      await receive(on: task)
    } catch {
      // fall through to retry
    }
    guard running else { return }
    try? await Task.sleep(for: .seconds(backoff))
    backoff = min(backoff * 2, 30)
    await connect()
  }

  private func receive(on task: URLSessionWebSocketTask) async {
    while running {
      guard let message = try? await task.receive() else { return }
      let data: Data? = switch message {
      case .string(let text): text.data(using: .utf8)
      case .data(let data): data
      @unknown default: nil
      }
      guard let data, let kind = try? decoder.decode(Kind.self, from: data) else { continue }
      if kind.type == "price" {
        if let m = try? decoder.decode(PriceMessage.self, from: data), let price = m.price {
          prices[m.symbol] = LiveQuote(price: price, prevClose: m.prevClose ?? prices[m.symbol]?.prevClose, time: m.time)
        }
      } else if let event = try? decoder.decode(Event.self, from: data) {
        onEvent?(event)
      }
    }
  }
}
