import Foundation
import LocalAuthentication
import os
import Security

/// Keeps a member's PIN in the Keychain behind Face ID / Touch ID, so
/// biometrics can stand in for typing it. The server still verifies the PIN
/// on every money action; this only saves typing.
enum PinVault {
  private static let service = "com.jiayangchen.kinomy.pin"

  private struct BiometrySnapshot {
    let available: Bool
    let name: String
    let checkedAt: Date
  }
  private static let biometryCache = OSAllocatedUnfairLock<BiometrySnapshot?>(initialState: nil)

  private static func biometryInfo() -> BiometrySnapshot {
    biometryCache.withLock { cached in
      if let cached, Date().timeIntervalSince(cached.checkedAt) < 5 { return cached }
      let context = LAContext()
      let ok = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
      let name = context.biometryType == .touchID ? "Touch ID" : "Face ID"
      let fresh = BiometrySnapshot(available: ok, name: name, checkedAt: Date())
      cached = fresh
      return fresh
    }
  }

  static var biometryAvailable: Bool { biometryInfo().available }

  static var biometryName: String { biometryInfo().name }

  /// Stores the PIN; reading it back requires biometrics enrolled now.
  static func save(_ pin: String, membershipId: String) -> Bool {
    delete(membershipId: membershipId)
    guard let access = SecAccessControlCreateWithFlags(
      nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil
    ) else { return false }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: membershipId,
      kSecValueData as String: Data(pin.utf8),
      kSecAttrAccessControl as String: access,
    ]
    return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
  }

  static func hasPin(membershipId: String) -> Bool {
    let context = LAContext()
    context.interactionNotAllowed = true
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: membershipId,
      kSecUseAuthenticationContext as String: context,
    ]
    let status = SecItemCopyMatching(query as CFDictionary, nil)
    return status == errSecSuccess || status == errSecInteractionNotAllowed
  }

  /// Shows the Face ID prompt. nil if cancelled, failed, or not stored.
  static func read(membershipId: String, reason: String) async -> String? {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        let context = LAContext()
        context.localizedReason = reason
        let query: [String: Any] = [
          kSecClass as String: kSecClassGenericPassword,
          kSecAttrService as String: service,
          kSecAttrAccount as String: membershipId,
          kSecReturnData as String: true,
          kSecUseAuthenticationContext as String: context,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
          continuation.resume(returning: String(data: data, encoding: .utf8))
        } else {
          continuation.resume(returning: nil)
        }
      }
    }
  }

  static func delete(membershipId: String) {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: membershipId,
    ]
    SecItemDelete(query as CFDictionary)
  }
}
