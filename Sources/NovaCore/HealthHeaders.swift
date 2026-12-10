import Foundation

/// The identifier addresses a Keychain item; no credential value is persisted in a document.
public struct HealthHeaderReference: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public init(id: UUID = UUID(), name: String) { self.id = id; self.name = name }
}

public enum HealthHeaderError: Error, Equatable, Sendable {
    case tooManyHeaders, invalidName, forbiddenName, duplicateName, duplicateID, invalidValue, requiresHTTPS
}
public enum HealthCredentialError: Error, Equatable, Sendable { case missing, denied, unavailable, invalidValue }
public typealias HealthCredentialResolver = @Sendable (UUID, HealthHeaderReference) async throws -> String

public protocol HealthCredentialStorage: Sendable {
    func value(endpointID: UUID, headerID: UUID) async throws -> String
    func set(_ value: String, endpointID: UUID, headerID: UUID) async throws
    func delete(endpointID: UUID, headerID: UUID) async throws
}

public enum HealthHeaderValidation {
    public static let maximumHeaders = 8
    public static let maximumNameBytes = 64
    public static let maximumValueBytes = 4096
    private static let token = Set("!#$%&'*+-.^_`|~0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".utf8)
    private static let forbidden = Set(["host", "cookie", "cookie2", "content-length", "connection", "keep-alive", "te", "trailer", "transfer-encoding", "upgrade", "forwarded", "via"])
    public static func validateName(_ name: String) throws {
        guard !name.isEmpty, name.utf8.count <= maximumNameBytes, name.utf8.allSatisfy({ token.contains($0) }) else { throw HealthHeaderError.invalidName }
        let key = name.lowercased()
        guard !forbidden.contains(key), !key.hasPrefix("proxy-"), !key.hasPrefix("x-forwarded-") else { throw HealthHeaderError.forbiddenName }
    }
    public static func validateValue(_ value: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value.utf8.count <= maximumValueBytes,
              !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw HealthHeaderError.invalidValue }
    }
    public static func validate(_ headers: [HealthHeaderReference]) throws {
        guard headers.count <= maximumHeaders else { throw HealthHeaderError.tooManyHeaders }
        var names = Set<String>(); var ids = Set<UUID>()
        for header in headers {
            try validateName(header.name)
            guard names.insert(header.name.lowercased()).inserted else { throw HealthHeaderError.duplicateName }
            guard ids.insert(header.id).inserted else { throw HealthHeaderError.duplicateID }
        }
    }
}

public enum HealthRedirectRules {
    /// Header-free requests retain the existing same-host redirect policy. Credentials bind to the exact origin.
    public static func allowsRedirect(from origin: URL, to destination: URL, hasCredentials: Bool) -> Bool {
        guard let sourceScheme = origin.scheme?.lowercased(), let targetScheme = destination.scheme?.lowercased(),
              ["http", "https"].contains(targetScheme), destination.user == nil, destination.password == nil,
              let host = origin.host?.lowercased(), destination.host?.lowercased() == host,
              !(sourceScheme == "https" && targetScheme != "https") else { return false }
        guard hasCredentials else { return true }
        let sourcePort = origin.port ?? (sourceScheme == "https" ? 443 : 80)
        let targetPort = destination.port ?? (targetScheme == "https" ? 443 : 80)
        return sourceScheme == "https" && targetScheme == sourceScheme && sourcePort == targetPort
    }
}
