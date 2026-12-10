import Foundation
import LocalAuthentication
import Security

/// The Home Assistant long-lived access token in this user's Nova generic-password namespace.
/// The value leaves the Keychain only to build a request; the settings form never reads it back.
actor HomeAssistantCredentialStore {
    static let shared = HomeAssistantCredentialStore()
    static let service = "com.nova.mac.homeassistant"
    private static let account = "token"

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

    /// The stored token; `SmartHomeFailure.locked` while the keychain cannot be read without interaction.
    func value() throws -> String {
        var attributes = query()
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecInteractionNotAllowed { throw SmartHomeFailure.locked }
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8),
              HomeAssistantAPI.isValidToken(value) else { throw SmartHomeFailure.notConfigured }
        return value
    }

    /// Whether a token is stored, without reading it; nil while the keychain is locked.
    func exists() -> Bool? {
        var attributes = query()
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        switch SecItemCopyMatching(attributes as CFDictionary, nil) {
        case errSecSuccess: return true
        case errSecInteractionNotAllowed: return nil
        default: return false
        }
    }

    func set(_ value: String) throws {
        guard HomeAssistantAPI.isValidToken(value) else { throw SmartHomeFailure.invalidCredentials }
        let base = query()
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

    func delete() {
        _ = SecItemDelete(query() as CFDictionary)
    }
}

/// Plain URLSession against the user's own Home Assistant through `SmartHomeHTTP`: ephemeral, no redirects, an
/// 8 MB cap, and remote (Nabu Casa) addresses allowed. Tokens, responses and entity states are never logged.
/// Requests and JSON decoding run off the main actor; failures are `SmartHomeFailure`.
enum HomeAssistantClient {
    private static let http = SmartHomeHTTP(policy: .init(maximumBytes: HomeAssistantAPI.maximumBytes, allowsRemoteHosts: true))

    @concurrent private static func data(_ request: URLRequest?) async throws -> Data {
        try await http.data(request)
    }

    /// A parser's Home Assistant failure in the provider-neutral form.
    private static func parsed<T>(_ parse: () throws -> T) throws -> T {
        do { return try parse() } catch let failure as HomeAssistantFailure { throw SmartHomeFailure(failure) }
    }

    @concurrent static func ping(base: URL, token: String) async throws {
        let body = try await data(HomeAssistantAPI.pingRequest(base: base, token: token))
        guard HomeAssistantAPI.isAPIRunning(body) else { throw SmartHomeFailure.invalidResponse }
    }

    @concurrent static func config(base: URL, token: String) async throws -> HomeAssistantServerInfo {
        guard let info = HomeAssistantAPI.parseConfig(try await data(HomeAssistantAPI.configRequest(base: base, token: token))) else {
            throw SmartHomeFailure.invalidResponse
        }
        return info
    }

    @concurrent static func states(base: URL, token: String) async throws -> [HomeAssistantEntity] {
        let body = try await data(HomeAssistantAPI.statesRequest(base: base, token: token))
        return try parsed { try HomeAssistantAPI.parseStates(body) }
    }

    @concurrent static func state(_ entityID: String, base: URL, token: String) async throws -> HomeAssistantEntity? {
        let body = try await data(HomeAssistantAPI.stateRequest(entityID: entityID, base: base, token: token))
        return try parsed { try HomeAssistantAPI.parseState(body) }
    }

    /// The favorites alone, a few requests at a time. A favorite Home Assistant no longer knows (404) or that is
    /// outside the shown domains is missing from the result; any other failure fails the whole read.
    @concurrent static func states(_ entityIDs: [String], base: URL, token: String) async throws -> [String: HomeAssistantEntity] {
        try await withThrowingTaskGroup(of: (String, HomeAssistantEntity?).self) { group in
            var pending = entityIDs[...]
            func enqueue() {
                guard let id = pending.popFirst() else { return }
                group.addTask {
                    do { return (id, try await state(id, base: base, token: token)) }
                    catch SmartHomeFailure.notFound { return (id, nil) }
                }
            }
            for _ in 0..<HomeAssistantReadPlan.concurrency { enqueue() }
            var found: [String: HomeAssistantEntity] = [:]
            while let (id, entity) = try await group.next() {
                if let entity { found[id] = entity }
                enqueue()
            }
            return found
        }
    }

    /// The call waits until the action finishes; its list of changed states is not needed.
    @concurrent static func call(_ action: HomeAssistantAction, base: URL, token: String) async throws {
        _ = try await data(HomeAssistantAPI.serviceRequest(action, base: base, token: token))
    }
}
