import Foundation
import Security
import LocalAuthentication

/// Uses only this user's Nova generic-password namespace. Deletion is an explicit caller decision.
public actor HealthCredentialStore: HealthCredentialStorage {
    public static let shared = HealthCredentialStore()
    public init() {}
    private func query(endpointID: UUID, headerID: UUID) -> [String: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        return [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.nova.mac.health.headers",
         kSecAttrAccount as String: endpointID.uuidString + ":" + headerID.uuidString,
         kSecAttrSynchronizable as String: false,
         kSecUseDataProtectionKeychain as String: true,
         kSecUseAuthenticationContext as String: context]
    }
    public func value(endpointID: UUID, headerID: UUID) async throws -> String {
        try Task.checkCancellation()
        var attributes = query(endpointID: endpointID, headerID: headerID)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        try Task.checkCancellation()
        try check(status)
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else { throw HealthCredentialError.invalidValue }
        do { try HealthHeaderValidation.validateValue(value) } catch { throw HealthCredentialError.invalidValue }
        return value
    }
    public func set(_ value: String, endpointID: UUID, headerID: UUID) async throws {
        try HealthHeaderValidation.validateValue(value)
        try Task.checkCancellation()
        let base = query(endpointID: endpointID, headerID: headerID)
        var attributes = base
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: Data(value.utf8)] as CFDictionary)
        }
        try Task.checkCancellation()
        try check(status)
    }
    public func delete(endpointID: UUID, headerID: UUID) async throws {
        try Task.checkCancellation()
        let status = SecItemDelete(query(endpointID: endpointID, headerID: headerID) as CFDictionary)
        try Task.checkCancellation()
        if status != errSecItemNotFound { try check(status) }
    }
    private func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess: return
        case errSecItemNotFound: throw HealthCredentialError.missing
        case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled: throw HealthCredentialError.denied
        default: throw HealthCredentialError.unavailable
        }
    }
}
