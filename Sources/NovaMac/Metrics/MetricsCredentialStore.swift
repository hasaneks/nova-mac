import Foundation
import LocalAuthentication
import Security

/// Keychain states that are not a missing or wrong key: a locked keychain (the read is skipped, not failed)
/// and a write the Keychain refused.
enum MetricsKeychainError: Error, Equatable { case locked, writeFailed }

/// Metrics secret keys in this user's Nova generic-password namespace, one item per provider.
/// Values leave the Keychain only to build a request; the settings form never reads them back.
actor MetricsCredentialStore {
    static let shared = MetricsCredentialStore()
    static let service = "com.nova.mac.metrics"

    private func query(_ kind: MetricsProviderKind) -> [String: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.service,
                kSecAttrAccount as String: kind.rawValue,
                kSecAttrSynchronizable as String: false,
                kSecUseDataProtectionKeychain as String: true,
                kSecUseAuthenticationContext as String: context]
    }

    /// The stored key; `MetricsKeychainError.locked` while the keychain cannot be read without interaction.
    func value(_ kind: MetricsProviderKind) throws -> String {
        var attributes = query(kind)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecInteractionNotAllowed { throw MetricsKeychainError.locked }
        guard status == errSecSuccess,
              let data = result as? Data, let value = String(data: data, encoding: .utf8),
              MetricsCredentialValidation.isValidKey(value, for: kind) else { throw MetricsFailure.notConfigured }
        return value
    }

    /// Whether a key is stored, without reading its value; nil while the keychain is locked.
    func exists(_ kind: MetricsProviderKind) -> Bool? {
        var attributes = query(kind)
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        switch SecItemCopyMatching(attributes as CFDictionary, nil) {
        case errSecSuccess: return true
        case errSecInteractionNotAllowed: return nil
        default: return false
        }
    }

    func set(_ value: String, for kind: MetricsProviderKind) throws {
        guard MetricsCredentialValidation.isValidKey(value, for: kind) else { throw MetricsFailure.invalidKey }
        let base = query(kind)
        var attributes = base
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: Data(value.utf8)] as CFDictionary)
        }
        if status == errSecInteractionNotAllowed { throw MetricsKeychainError.locked }
        guard status == errSecSuccess else { throw MetricsKeychainError.writeFailed }
    }

    func delete(_ kind: MetricsProviderKind) {
        _ = SecItemDelete(query(kind) as CFDictionary)
    }
}
