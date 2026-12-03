import CoreNFC

/// Reads the ID of an NFC card or sticker (NTAG, MIFARE and most other
/// ISO 14443 tags). The ID isn't secret, so the server caps every tap and
/// parents can freeze a card; this only reads it.
final class NFCReader: NSObject, NFCTagReaderSessionDelegate {
  enum ReadError: LocalizedError {
    case unreadable
    var errorDescription: String? { "This card can't be read. Try another one." }
  }

  static var isAvailable: Bool { NFCTagReaderSession.readingAvailable }

  // Touched only on the main queue (the session delivers there).
  private var session: NFCTagReaderSession?
  private var continuation: CheckedContinuation<String, Error>?

  /// The tag's ID as uppercase hex, e.g. "04A22B1A7C1190". Throws if the
  /// person cancels or the read fails.
  @MainActor
  func readUID(prompt: String = "Hold the card near the top of the iPhone.") async throws -> String {
    try await withCheckedThrowingContinuation { continuation in
      self.continuation?.resume(throwing: CancellationError())
      self.continuation = continuation
      let session = NFCTagReaderSession(pollingOption: [.iso14443, .iso15693], delegate: self, queue: .main)
      session?.alertMessage = prompt
      self.session = session
      session?.begin()
    }
  }

  private func finish(_ result: Result<String, Error>) {
    continuation?.resume(with: result)
    continuation = nil
    session = nil
  }

  func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

  func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
    // Also called after a successful read; finish() ignores the second call.
    finish(.failure(error))
  }

  func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
    guard let tag = tags.first else { return }
    session.connect(to: tag) { [weak self] error in
      guard let self else { return }
      if error != nil {
        session.restartPolling()
        return
      }
      let id: Data? = switch tag {
      case .miFare(let t): t.identifier
      case .iso7816(let t): t.identifier
      case .iso15693(let t): t.identifier
      case .feliCa(let t): t.currentIDm
      @unknown default: nil
      }
      guard let id, !id.isEmpty else {
        session.invalidate(errorMessage: ReadError.unreadable.errorDescription!)
        self.finish(.failure(ReadError.unreadable))
        return
      }
      self.finish(.success(id.map { String(format: "%02X", $0) }.joined()))
      session.alertMessage = "Got it"
      session.invalidate()
    }
  }
}

extension Error {
  /// The person closed the NFC sheet: not worth an error message.
  var isNFCCancel: Bool {
    if self is CancellationError { return true }
    guard let e = self as? NFCReaderError else { return false }
    return e.code == .readerSessionInvalidationErrorUserCanceled
  }
}
