import Foundation

// Values that pass between the provider abstraction (NovaMac `SmartHomeProvider`), discovery and the store.
// Pure, so classification, pairing state and log redaction can be tested.

/// A Bonjour service seen on the local network, with its TXT record and, once resolved, its host and port.
public struct DiscoveredService: Hashable, Identifiable, Sendable {
    /// Service instance name as announced.
    public var name: String
    /// `_hue._tcp`, `_shelly._tcp`… without the domain.
    public var type: String
    public var domain: String
    /// TXT keys lowercased; values as announced. They come from the network and are not trusted.
    public var txt: [String: String]
    /// Resolved peer, without brackets or zone; nil until resolved.
    public var host: String?
    public var port: Int?

    public init(name: String, type: String, domain: String = "local.", txt: [String: String] = [:], host: String? = nil, port: Int? = nil) {
        self.name = name
        self.type = type
        self.domain = domain
        self.txt = Dictionary(txt.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        self.host = host
        self.port = port.flatMap { (1...65_535).contains($0) ? $0 : nil }
    }

    public var id: String { [type, name, domain].joined(separator: "\u{1F}") }

    /// The resolved host is on the local network (`.local`, a private or link-local address).
    public var isLocal: Bool { host.map(SmartHomeNetwork.isLocalNetworkHost) ?? false }
}

/// How a found device joins Nova.
public enum SmartHomePairingMethod: Hashable, Sendable {
    /// Nothing to enter: a confirmation adds it (Elgato, WLED).
    case none
    /// Press the bridge's link button within `seconds` (Hue).
    case linkButton(seconds: Int)
    /// Hold the power button, then confirm within `seconds` (Nanoleaf).
    case holdPowerButton(seconds: Int)
    /// A device password; `optional` when the device may have none (Shelly, ESPHome).
    case password(optional: Bool)
    /// A token the user creates in the provider's own UI (Home Assistant).
    case token
}

/// A device or bridge a provider recognised in a discovered service, ready to pair.
public struct SmartHomeCandidate: Hashable, Identifiable, Sendable {
    public var provider: SmartHomeProviderID
    /// The account ID the connection will get (bridge ID, MAC, serial); stable across address changes when the
    /// device announces one.
    public var accountID: String
    public var name: String
    public var host: String
    public var port: Int?
    public var usesTLS: Bool
    /// Model or firmware text for the row, when announced.
    public var detail: String?
    public var pairing: SmartHomePairingMethod

    public init(provider: SmartHomeProviderID, accountID: String, name: String, host: String, port: Int? = nil,
                usesTLS: Bool = false, detail: String? = nil, pairing: SmartHomePairingMethod) {
        self.provider = provider
        self.accountID = accountID
        self.name = name
        self.host = host
        self.port = port
        self.usesTLS = usesTLS
        self.detail = detail
        self.pairing = pairing
    }

    public var key: SmartHomeAccountKey { SmartHomeAccountKey(provider: provider, accountID: accountID) }
    public var id: SmartHomeAccountKey { key }

    /// The account this candidate becomes once paired.
    public func account(hasSecret: Bool, addedAt: Date = Date()) -> SmartHomeAccount {
        SmartHomeAccount(provider: provider, accountID: accountID, displayName: name, host: host, port: port,
                         usesTLS: usesTLS, hasSecret: hasSecret, addedAt: addedAt)
    }
}

/// What the user typed for pairing. The secret is never printed: `description` redacts it.
public struct PairingInput: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var username: String?
    public var secret: String?

    public init(username: String? = nil, secret: String? = nil) {
        self.username = username
        self.secret = secret
    }

    public static let empty = PairingInput()

    public var description: String { "PairingInput(username: \(username == nil ? "nil" : "set"), secret: \(secret == nil ? "nil" : "redacted"))" }
    public var debugDescription: String { description }
}

/// Where a pairing is; the stream ends after `paired` or throws a `SmartHomeFailure`.
public enum PairingStep: Equatable, Sendable {
    case connecting
    /// Waiting for the link or power button; seconds left.
    case waitingForButton(remaining: Int)
    /// The device asks for a password or token the input did not carry.
    case needsSecret
    /// Done: the secret (if any) is already in the Keychain.
    case paired(SmartHomeAccount)
}

/// One message from a provider's update channel.
public enum SmartDeviceUpdate: Equatable, Sendable {
    /// A push channel (SSE, WebSocket) is open: polling stops until the stream ends.
    case connected
    /// Every watched device, read in one go.
    case snapshot([SmartDevice])
    case changed(SmartDevice)
    /// The provider no longer knows the device; it shows as unavailable.
    case removed(SmartDeviceID)
}

/// What a connection says about itself after a successful test.
public struct SmartHomeAccountInfo: Hashable, Sendable {
    public var name: String?
    public var version: String?

    public init(name: String? = nil, version: String? = nil) {
        self.name = name
        self.version = version
    }
}

public enum SmartHomeNetwork {
    /// `.local` names, RFC 1918 and link-local IPv4, and unique-local or link-local IPv6.
    public static func isLocalNetworkHost(_ host: String) -> Bool {
        let value = bareHost(host)
        guard !value.isEmpty else { return false }
        if value.hasSuffix(".local"), value.count > ".local".count { return true }
        var v4 = in_addr()
        if inet_pton(AF_INET, value, &v4) == 1 {
            let b = withUnsafeBytes(of: v4) { Array($0) }
            return b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 192 && b[1] == 168)
                || (b[0] == 169 && b[1] == 254)
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, value, &v6) == 1 {
            let b = withUnsafeBytes(of: v6) { Array($0) }
            return b[0] & 0xFE == 0xFC || (b[0] == 0xFE && b[1] & 0xC0 == 0x80)
        }
        return false
    }

    /// Lowercased, without brackets, IPv6 zone or trailing dots.
    public static func bareHost(_ host: String) -> String {
        var value = host.lowercased()
        if value.hasPrefix("["), value.hasSuffix("]") { value = String(value.dropFirst().dropLast()) }
        if let zone = value.firstIndex(of: "%") { value = String(value[..<zone]) }
        while value.hasSuffix(".") { value.removeLast() }
        return value
    }

    /// A URL as it may appear in a log: scheme, host and port only. Paths and queries can carry tokens
    /// (Nanoleaf puts its token in the path), user info can carry passwords.
    public static func logDescription(of url: URL?) -> String {
        guard let url, let scheme = url.scheme, let host = url.host(percentEncoded: false) else { return "<invalid>" }
        let shown = host.contains(":") ? "[\(host)]" : host
        return scheme + "://" + shown + (url.port.map { ":\($0)" } ?? "")
    }
}
