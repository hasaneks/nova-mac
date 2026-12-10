import Foundation
import LocalAuthentication
import Security

/// The enrolled face template, kept only in this Mac's data-protection Keychain: never synced,
/// never written to Nova's documents or logs.
actor FaceTemplateStore {
    static let shared = FaceTemplateStore()
    static let service = "com.nova.mac.face"
    private static let account = "template-v1"
    private static let maximumBytes = 512 * 1024

    private func query() -> [String: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.service,
                kSecAttrAccount as String: Self.account,
                kSecAttrSynchronizable as String: false,
                kSecUseDataProtectionKeychain as String: true,
                kSecUseAuthenticationContext as String: context]
    }

    func load() -> FaceTemplate? {
        var attributes = query()
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(attributes as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, data.count <= Self.maximumBytes,
              let template = try? JSONDecoder().decode(FaceTemplate.self, from: data), template.isUsable else { return nil }
        return template
    }

    func save(_ template: FaceTemplate) throws {
        let data = try JSONEncoder().encode(template)
        let base = query()
        var attributes = base
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        if status == errSecInteractionNotAllowed { throw MetricsKeychainError.locked }
        guard status == errSecSuccess else { throw MetricsKeychainError.writeFailed }
    }

    func delete() {
        _ = SecItemDelete(query() as CFDictionary)
    }
}
