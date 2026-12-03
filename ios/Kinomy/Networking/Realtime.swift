import Foundation

/// Live updates. The server sends small events ({type, id, family_id}) when
/// something changes for this user; the app refetches what it shows.
@MainActor
final class Realtime {
  struct Event: Decodable {
    let type: String        // "transaction" | "notification"
    let id: String
    let familyId: String
  }

  var onEvent: ((Event) -> Void)?

  private var task: URLSessionWebSocketTask?
  private var running = false
  private var backoff: Double = 1
  private let decoder: JSONDecoder = {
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

  private func connect() async {
    guard running else { return }
    do {
      var request = URLRequest(url: AppConfig.realtimeURL)
      request.setValue("Bearer \(try await APIClient.shared.bearerToken())", forHTTPHeaderField: "Authorization")
      let task = URLSession.shared.webSocketTask(with: request)
      self.task = task
      task.resume()
      backoff = 1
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
      if let data, let event = try? decoder.decode(Event.self, from: data) {
        onEvent?(event)
      }
    }
  }
}
