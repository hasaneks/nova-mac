import Foundation

// Pure rules of the smart home scan: which Bonjour types are browsed, which found services are worth a resolve,
// how found services become rows (connectable candidates, or devices Nova only names), how duplicates fold, and
// which typed addresses the manual "Add by IP" path accepts. Network.framework stays in NovaMac.

/// Services browsed only to name what is on the network; Nova cannot control them.
public enum SmartHomeInfoService: String, CaseIterable, Sendable {
    case homeKit = "_hap._tcp"
    case matter = "_matter._tcp"
    case matterCommissioning = "_matterc._udp"
    case googleCast = "_googlecast._tcp"
    case airPlay = "_airplay._tcp"
    case sonos = "_sonos._tcp"

    public var badge: SmartHomeUnsupportedBadge {
        switch self {
        case .homeKit: .appleHome
        case .matter, .matterCommissioning: .matter
        case .googleCast, .airPlay, .sonos: .unsupported
        }
    }

    public var symbol: String {
        switch self {
        case .homeKit: "homekit"
        case .matter, .matterCommissioning: "dot.radiowaves.left.and.right"
        case .googleCast: "tv.and.mediabox"
        case .airPlay: "airplayvideo"
        case .sonos: "hifispeaker.fill"
        }
    }

    /// When one device announces several of these, the row keeps the most telling one (lower first).
    var rank: Int {
        switch self {
        case .homeKit: 0
        case .matter: 1
        case .matterCommissioning: 2
        case .sonos: 3
        case .googleCast: 4
        case .airPlay: 5
        }
    }
}

/// The short label on a device Nova does not control.
public enum SmartHomeUnsupportedBadge: String, Sendable {
    /// Already in Apple Home (HomeKit accessory).
    case appleHome
    /// A Matter device; added through Apple Home or Home Assistant.
    case matter
    case unsupported

    public var titleKey: String { "home.scan.badge." + rawValue }
}

public enum SmartHomeDiscoveryRules {
    /// How long one scan browses before it stops by itself.
    public static let scanDuration: Duration = .seconds(30)
    /// A resolve that has not answered by then is given up.
    public static let resolveTimeout: Duration = .seconds(5)

    /// Every type a scan browses: the providers' own, then the info-only ones. `NSBonjourServices` lists them all.
    public static func browsedTypes(providers: [SmartHomeProviderID] = SmartHomeProviderID.allCases) -> [String] {
        var seen = Set<String>()
        return (providers.flatMap(\.bonjourTypes) + SmartHomeInfoService.allCases.map(\.rawValue)).filter { seen.insert($0).inserted }
    }

    /// Every type Nova may browse; the plist test checks `NSBonjourServices` against it.
    public static var allTypes: [String] { browsedTypes() }

    /// Whether a found service is resolved to its address. Info-only services are only named; plain
    /// `_http._tcp` is everywhere (printers, routers), so only Shelly Gen1 names (`shelly…`) are resolved.
    public static func worthResolving(_ service: DiscoveredService) -> Bool {
        guard service.host == nil, SmartHomeInfoService(rawValue: service.type) == nil else { return false }
        if service.type == "_http._tcp" { return service.name.lowercased().hasPrefix("shelly") }
        return true
    }

    /// A candidate is trusted only at a local address, or at the peer the service itself resolved to.
    /// TXT records are not tied to the device that sent them.
    public static func isTrusted(_ candidate: SmartHomeCandidate, from service: DiscoveredService) -> Bool {
        let host = SmartHomeNetwork.bareHost(candidate.host)
        if SmartHomeNetwork.isLocalNetworkHost(host) { return true }
        guard let peer = service.host.map(SmartHomeNetwork.bareHost) else { return false }
        return !peer.isEmpty && peer == host
    }
}

/// A device a provider can connect, as a scan row.
public struct SmartHomeScanCandidate: Hashable, Identifiable, Sendable {
    public var candidate: SmartHomeCandidate
    /// Already saved as a connection: the row shows that instead of Connect.
    public var isConnected: Bool

    public init(candidate: SmartHomeCandidate, isConnected: Bool) {
        self.candidate = candidate
        self.isConnected = isConnected
    }

    public var id: SmartHomeAccountKey { candidate.key }
}

/// A device Nova only names, greyed with its badge.
public struct SmartHomeUnsupportedDevice: Hashable, Identifiable, Sendable {
    public var name: String
    public var service: SmartHomeInfoService
    public var host: String?

    public init(name: String, service: SmartHomeInfoService, host: String? = nil) {
        self.name = name
        self.service = service
        self.host = host
    }

    public var badge: SmartHomeUnsupportedBadge { service.badge }
    public var id: String { SmartHomeScanClassifier.foldedName(name) }
}

public struct SmartHomeScanResult: Equatable, Sendable {
    public var candidates: [SmartHomeScanCandidate]
    public var unsupported: [SmartHomeUnsupportedDevice]

    public init(candidates: [SmartHomeScanCandidate] = [], unsupported: [SmartHomeUnsupportedDevice] = []) {
        self.candidates = candidates
        self.unsupported = unsupported
    }

    public var isEmpty: Bool { candidates.isEmpty && unsupported.isEmpty }
}

public enum SmartHomeScanClassifier {
    /// Turns found services (in the order first seen) into rows.
    /// - A service the `classify` closure (the providers) recognises becomes a candidate when its address is trusted;
    ///   the same device seen through several types or interfaces is one row, the first one seen.
    /// - An info-only service becomes a greyed row, one per device name, unless a candidate is the same device
    ///   (Hue and Nanoleaf also announce HomeKit).
    public static func classify(_ services: [DiscoveredService],
                                connected: Set<SmartHomeAccountKey> = [],
                                classify: (DiscoveredService) -> SmartHomeCandidate?) -> SmartHomeScanResult {
        var candidates: [SmartHomeScanCandidate] = []
        var seenKeys = Set<SmartHomeAccountKey>()
        var candidateNames = Set<String>()
        var candidateHosts = Set<String>()
        var info: [String: (index: Int, device: SmartHomeUnsupportedDevice)] = [:]

        for service in services {
            if let infoService = SmartHomeInfoService(rawValue: service.type) {
                guard let name = cleanName(service.txt["fn"] ?? service.name) ?? cleanName(service.name) else { continue }
                let device = SmartHomeUnsupportedDevice(name: name, service: infoService,
                                                        host: service.host.map(SmartHomeNetwork.bareHost))
                let key = foldedName(name)
                if let existing = info[key] {
                    if infoService.rank < existing.device.service.rank {
                        var better = device
                        better.name = existing.device.name
                        better.host = better.host ?? existing.device.host
                        info[key] = (existing.index, better)
                    }
                } else {
                    info[key] = (info.count, device)
                }
                continue
            }
            guard let candidate = classify(service), SmartHomeDiscoveryRules.isTrusted(candidate, from: service),
                  seenKeys.insert(candidate.key).inserted else { continue }
            candidates.append(SmartHomeScanCandidate(candidate: candidate, isConnected: connected.contains(candidate.key)))
            candidateNames.insert(foldedName(candidate.name))
            candidateNames.insert(foldedName(service.name))
            candidateHosts.insert(SmartHomeNetwork.bareHost(candidate.host))
            if let host = service.host { candidateHosts.insert(SmartHomeNetwork.bareHost(host)) }
        }

        let unsupported = info.values.sorted { $0.index < $1.index }.map(\.device).filter { device in
            if candidateNames.contains(foldedName(device.name)) { return false }
            if let host = device.host, candidateHosts.contains(host) { return false }
            return true
        }
        return SmartHomeScanResult(candidates: candidates, unsupported: unsupported)
    }

    /// Case, accents and the `(2)` suffix Bonjour adds to a renamed duplicate are ignored.
    public static func foldedName(_ name: String) -> String {
        var value = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasSuffix(")"), let open = value.lastIndex(of: "("),
           value[value.index(after: open)..<value.index(before: value.endIndex)].allSatisfy(\.isNumber) {
            value = String(value[..<open]).trimmingCharacters(in: .whitespaces)
        }
        return value
    }

    /// Printable, trimmed, at most 64 characters; nil when empty.
    static func cleanName(_ text: String?) -> String? {
        guard let text else { return nil }
        let printable = String(String.UnicodeScalarView(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        let trimmed = printable.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(64))
    }
}

// MARK: - Manual address

/// An address typed for "Add by IP": a host (IPv4, IPv6 or `.local` name) on the local network, with an optional
/// port. A scheme and a trailing slash are tolerated; paths, user info and public hosts are not.
public struct SmartHomeManualAddress: Equatable, Sendable {
    public var host: String
    public var port: Int?

    public init?(_ text: String) {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 255,
              !value.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        for scheme in ["http://", "https://"] where value.lowercased().hasPrefix(scheme) { value.removeFirst(scheme.count) }
        while value.hasSuffix("/") { value.removeLast() }
        guard !value.isEmpty, !value.contains("/"), !value.contains("@"), !value.contains("?"), !value.contains("#") else { return nil }

        var host = value
        var port: Int?
        if value.hasPrefix("[") {
            // [IPv6] or [IPv6]:port
            guard let close = value.firstIndex(of: "]") else { return nil }
            host = String(value[value.index(after: value.startIndex)..<close])
            let rest = value[value.index(after: close)...]
            if !rest.isEmpty {
                guard rest.hasPrefix(":"), let number = Int(rest.dropFirst()) else { return nil }
                port = number
            }
        } else if value.filter({ $0 == ":" }).count == 1, let colon = value.firstIndex(of: ":") {
            host = String(value[..<colon])
            guard let number = Int(value[value.index(after: colon)...]) else { return nil }
            port = number
        }
        if let port, !(1...65_535).contains(port) { return nil }
        let bare = SmartHomeNetwork.bareHost(host)
        guard SmartHomeNetwork.isLocalNetworkHost(bare) else { return nil }
        if !bare.contains(":") {
            // A name: letters, digits, hyphens and dots only.
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.")
            guard bare.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        }
        self.host = bare
        self.port = port
    }
}

extension SmartHomeProviderID {
    /// The port a device of this provider answers on when none is typed.
    public var defaultPort: Int {
        switch self {
        case .homeAssistant: 8123
        case .hue: 443
        case .shelly, .wled, .esphome: 80
        case .elgato: 9123
        case .nanoleaf: 16021
        }
    }

    /// The service a typed address stands in for, so the provider's own `candidate(from:)` reads it.
    public func manualService(_ address: SmartHomeManualAddress) -> DiscoveredService {
        DiscoveredService(name: address.host, type: bonjourTypes.first ?? "", host: address.host, port: address.port ?? defaultPort)
    }
}

// MARK: - Pairing

/// What the pairing screen draws while it waits for the user.
public enum SmartHomePairingIllustration: Equatable, Sendable {
    /// A bridge with a round link button to press (Hue).
    case pressLinkButton
    /// A controller whose power button is held (Nanoleaf).
    case holdPowerButton
    /// Nothing to press: the device glyph.
    case device
}

extension SmartHomePairingMethod {
    public var illustration: SmartHomePairingIllustration {
        switch self {
        case .linkButton: .pressLinkButton
        case .holdPowerButton: .holdPowerButton
        case .none, .password, .token: .device
        }
    }

    /// Length of the button window, for the countdown ring; nil when nothing is pressed.
    public var buttonSeconds: Int? {
        switch self {
        case .linkButton(let seconds), .holdPowerButton(let seconds): max(1, seconds)
        case .none, .password, .token: nil
        }
    }

    /// The device may ask for a secret; the field shows only once it does (`PairingStep.needsSecret`).
    public var mayNeedSecret: Bool {
        switch self {
        case .password, .token: true
        case .none, .linkButton, .holdPowerButton: false
        }
    }
}

public enum SmartHomeFavoriteSuggestion {
    /// Up to `limit` devices preselected after pairing: controllable ones first (lights, plugs, switches,
    /// fans, covers), in the provider's order, skipping ones already favorites.
    public static func suggested(from devices: [SmartDevice], existing: SmartHomeFavorites, limit: Int = 4) -> [SmartDeviceID] {
        let fresh = devices.filter { !existing.contains($0.id) && $0.isAvailable }
        let preferred: [SmartDeviceKind] = [.light, .plug, .switch, .fan, .cover]
        let first = fresh.filter { preferred.contains($0.kind) }
        let rest = fresh.filter { !preferred.contains($0.kind) && $0.kind != .sensor && $0.kind != .binarySensor }
        let room = max(0, min(limit, SmartHomeFavorites.maximumCount - existing.count))
        return Array((first + rest).prefix(room).map(\.id))
    }
}
