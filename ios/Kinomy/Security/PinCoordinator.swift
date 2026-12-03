import SwiftUI

/// Collects the PIN for a money action: Face ID first (if the member turned
/// it on), otherwise the keypad sheet. Wrong PINs re-prompt with the
/// server's "n tries left"; a lock ends the attempt.
@MainActor
@Observable
final class PinCoordinator {
  struct Prompt: Identifiable {
    let id = UUID()
    let title: String
    var error: String?
  }

  var prompt: Prompt?
  /// Views that can present the keypad, in presentation order. SwiftUI can't
  /// put a sheet over another sheet from the root, so the top-most host
  /// (the deepest open sheet) presents it.
  var hosts: [UUID] = []
  private var continuation: CheckedContinuation<String?, Never>?

  /// Runs `action` with a PIN, re-prompting on wrong_pin.
  /// Returns nil if the member cancelled.
  func withPin<T>(
    membershipId: String,
    title: String,
    _ action: (String) async throws -> T
  ) async throws -> T? {
    var useBiometrics = PinVault.hasPin(membershipId: membershipId)
    var error: String?

    while true {
      let pin: String?
      if useBiometrics {
        pin = await PinVault.read(membershipId: membershipId, reason: title)
        if pin == nil { useBiometrics = false; continue } // fall back to keypad
      } else {
        pin = await ask(title: title, error: error)
      }
      guard let pin else { return nil }

      do {
        let result = try await action(pin)
        dismiss()
        return result
      } catch let apiError as APIError where apiError.code == "wrong_pin" {
        if useBiometrics {
          PinVault.delete(membershipId: membershipId) // stale saved PIN
          useBiometrics = false
        }
        Haptics.error()
        error = apiError.errorDescription
      } catch {
        dismiss()
        throw error
      }
    }
  }

  private func ask(title: String, error: String?) async -> String? {
    await withCheckedContinuation { continuation in
      self.continuation?.resume(returning: nil)
      self.continuation = continuation
      if prompt == nil {
        prompt = Prompt(title: title, error: error)
      } else {
        prompt?.error = error
      }
    }
  }

  /// Called by the keypad sheet.
  func submit(_ pin: String) {
    continuation?.resume(returning: pin)
    continuation = nil
  }

  func cancel() {
    continuation?.resume(returning: nil)
    continuation = nil
    prompt = nil
  }

  private func dismiss() {
    prompt = nil
  }
}

/// Attach to the root view and to the content of every sheet that asks for a PIN.
struct PinHost: ViewModifier {
  @Environment(PinCoordinator.self) private var pins
  @State private var id = UUID()

  func body(content: Content) -> some View {
    content
      .onAppear { pins.hosts.append(id) }
      .onDisappear { pins.hosts.removeAll { $0 == id } }
      .sheet(item: Binding(
        get: { pins.hosts.last == id ? pins.prompt : nil },
        set: { if $0 == nil, pins.hosts.last == id { pins.cancel() } }
      )) { prompt in
        PinPromptSheet(prompt: prompt)
      }
  }
}

extension View {
  func pinHost() -> some View { modifier(PinHost()) }
}

/// The keypad sheet.
struct PinPromptSheet: View {
  @Environment(PinCoordinator.self) private var coordinator
  let prompt: PinCoordinator.Prompt

  var body: some View {
    PinPad(title: prompt.title, error: prompt.error, onComplete: { coordinator.submit($0) })
      .overlay(alignment: .topTrailing) {
        Button("Cancel") { coordinator.cancel() }
          .font(Theme.body(16, weight: .medium))
          .foregroundStyle(Theme.accentText)
          .padding(Theme.Spacing.xl)
      }
      .presentationDetents([.large])
      .interactiveDismissDisabled()
  }
}
