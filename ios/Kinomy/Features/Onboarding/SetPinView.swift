import SwiftUI

/// Choose a 4-digit PIN (typed twice), then optionally turn on Face ID.
struct SetPinView: View {
  @Environment(AppModel.self) private var model
  @State private var first: String?
  @State private var error: String?
  @State private var offerBiometrics: String?

  var body: some View {
    Group {
      if let pin = offerBiometrics {
        BiometricsOfferView(pin: pin) { await model.didSetPin() }
      } else {
        PinPad(title: first == nil ? "Create your PIN" : "Type it again",
               subtitle: first == nil ? "You'll use it to send money in \(model.current?.familyName ?? "your family")." : nil,
               error: error) { pin in
          Task { await handle(pin) }
        }
      }
    }
  }

  private func handle(_ pin: String) async {
    guard let first else {
      self.first = pin
      error = nil
      return
    }
    guard pin == first else {
      self.first = nil
      error = "Those didn't match. Start over."
      Haptics.error()
      return
    }
    guard let familyId = model.current?.familyId else { return }
    do {
      try await model.api.run("set_pin", ["family_id": familyId, "pin": pin])
      Haptics.success()
      if PinVault.biometryAvailable { offerBiometrics = pin } else { await model.didSetPin() }
    } catch {
      self.first = nil
      self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription
    }
  }
}

struct BiometricsOfferView: View {
  @Environment(AppModel.self) private var model
  let pin: String
  let done: () async -> Void

  var body: some View {
    VStack(spacing: Theme.Spacing.xl) {
      Spacer()
      Image(systemName: PinVault.biometryName == "Touch ID" ? "touchid" : "faceid")
        .font(.system(size: 64, weight: .regular)).foregroundStyle(Theme.accentText)
      Text("Use \(PinVault.biometryName)?").screenTitle()
      Text("Skip typing your PIN when you send money. You can change this in Me.")
        .font(Theme.body(16)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
      Spacer()
      AsyncPillButton(title: "Turn on \(PinVault.biometryName)") {
        if let id = model.current?.membershipId { _ = PinVault.save(pin, membershipId: id) }
        await done()
      }
      AsyncPillButton(title: "Not now", style: .pillSecondary) { await done() }
    }
    .padding(Theme.Spacing.xl)
    .screenBackground()
  }
}
