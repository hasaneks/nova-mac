import Foundation
import LocalAuthentication
import Security

/// Smart home secrets (Hue application keys, Nanoleaf tokens, device passwords), one generic-password item per
/// connection: service `com.nova.mac.smarthome`, account `<provider>:<accountID>`. Data-protection keychain, this
/// device only, never synchronized, never prompting. A value leaves the Keychain only to build a request; settings
/// never read it back. Home Assistant keeps its own item (`HomeAssistantCredentialStore`), so its token needs no move.
actor SmartHomeCredentialStore {
    static let shared = SmartHomeCredentialStore()
    static let service = "com.nova.mac.smarthome"
    static let maximumBytes = 8_192

    private func query(_ account: String) -> [String: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.service,
                kSecAttrAccount as String: account,
                kSecAttrSynchronizable as String: false,
                kSecUseDataProtectionKeychain as String: true,
                kSecUseAuthenticationContext as String: context]
    }

    /// Printable text without control characters, 1–8192 bytes.
    static func isValidSecret(_ value: String) -> Bool {
        (1...maximumBytes).contains(value.utf8.count) && !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// The stored secret; `.locked` while the keychain cannot be read without interaction, `.notConfigured` when none.
    func value(for account: String) throws -> String {
        var attributes = query(account)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecInteractionNotAllowed { throw SmartHomeFailure.locked }
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8),
              Self.isValidSecret(value) else { throw SmartHomeFailure.notConfigured }
        return value
    }

    /// Whether a secret is stored, without reading it; nil while the keychain is locked.
    func exists(_ account: String) -> Bool? {
        var attributes = query(account)
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        switch SecItemCopyMatching(attributes as CFDictionary, nil) {
        case errSecSuccess: return true
        case errSecInteractionNotAllowed: return nil
        default: return false
        }
    }

    func set(_ value: String, for account: String) throws {
        guard Self.isValidSecret(value) else { throw SmartHomeFailure.invalidCredentials }
        let base = query(account)
        var attributes = base
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: Data(value.utf8)] as CFDictionary)
        }
        if status == errSecInteractionNotAllowed { throw SmartHomeFailure.locked }
        guard status == errSecSuccess else { throw MetricsKeychainError.writeFailed }
    }

    func delete(_ account: String) {
        _ = SecItemDelete(query(account) as CFDictionary)
    }
}
