import CryptoKit
import Foundation
import Security
import Synchronization

/// Philips Hue bridges over the local CLIP API v2 (`HueAPI` builds and parses everything). Pairing presses the
/// bridge's link button; the application key lives in the Keychain (`hue:<bridgeid>`) and only travels in the
/// `hue-application-key` header. Changes arrive over the bridge's SSE channel while a home surface is visible.
///
/// TLS: a bridge is reached by IP, so host names cannot be checked, and Nova does not ship Signify's root CA.
/// Instead the leaf certificate's common name must be the bridge ID (both the CA-signed and the older
/// self-signed bridge certificates carry it), and pairing records the leaf's SHA-256 next to the key
/// (`hue:<bridgeid>#tls`). Every later connection must present exactly that certificate. The link-button press
/// is the trust ceremony; a bridge that changes its certificate needs pairing again. The system's evaluation is
/// replaced only for these Hue sessions, never globally.
struct HueProvider: SmartHomeProvider {
    static let id: SmartHomeProviderID = .hue
    /// Keychain account suffix of the pinned certificate fingerprint (not secret, but integrity matters).
    static let pinSuffix = "#tls"

    func candidate(from service: DiscoveredService) -> SmartHomeCandidate? { service.hueCandidate }

    /// A bridge at a typed address: `GET /api/0/config` (no key) names it. The certificate must carry the same
    /// bridge ID the answer reports.
    func probe(host: String, port: Int? = nil) async throws -> SmartHomeCandidate {
        guard let base = HueAPI.baseURL(host: host, port: port) else { throw SmartHomeFailure.notConfigured }
        let capture = HueCertificateCapture(bridgeID: nil)
        let http = SmartHomeHTTP(policy: HueSessions.policy(trust: { capture.evaluate($0, host: $1) }))
        // A one-off session: released once the probe is done.
        defer { http.invalidate() }
        let data = try await http.data(HueAPI.configRequest(base: base))
        guard let config = HueBridgeConfig(data: data) else { throw SmartHomeFailure.invalidResponse }
        guard HueAPI.bridgeID(capture.commonName) == config.bridgeID else { throw SmartHomeFailure.untrustedCertificate }
        return config.candidate(host: SmartHomeNetwork.bareHost(host), port: port)
    }

    /// Asks the bridge for a key once a second for 30 seconds; error 101 means the button is not pressed yet.
    func pair(_ candidate: SmartHomeCandidate, input: PairingInput) -> AsyncThrowingStream<PairingStep, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard candidate.provider == .hue, let bridgeID = HueAPI.bridgeID(candidate.accountID),
                          let base = HueAPI.baseURL(host: candidate.host, port: candidate.port) else {
                        throw SmartHomeFailure.notConfigured
                    }
                    continuation.yield(.connecting)
                    let capture = HueCertificateCapture(bridgeID: bridgeID)
                    let http = SmartHomeHTTP(policy: HueSessions.policy(trust: { capture.evaluate($0, host: $1) }))
                    defer { http.invalidate() }
                    let clock = ContinuousClock(), start = clock.now
                    var key: String?
                    while key == nil {
                        let data = try await http.data(HueAPI.pairingRequest(base: base))
                        switch HuePairingResult(data: data) {
                        case .success(let applicationKey):
                            key = applicationKey
                        case .linkButtonNotPressed:
                            let remaining = HueAPI.pairingSeconds - Int(start.duration(to: clock.now).components.seconds)
                            guard remaining > 0 else { throw SmartHomeFailure.pairingTimedOut }
                            continuation.yield(.waitingForButton(remaining: remaining))
                            try await Task.sleep(for: .seconds(1))
                        case .failure, .invalid:
                            throw SmartHomeFailure.invalidResponse
                        }
                    }
                    guard let key, let fingerprint = capture.fingerprint else { throw SmartHomeFailure.untrustedCertificate }
                    let scope = secretScope(for: bridgeID)
                    try await SmartHomeCredentialStore.shared.set(fingerprint, for: scope + Self.pinSuffix)
                    try await saveSecret(key, scope: scope)
                    await HueSessions.shared.reset(bridgeID)
                    var account = candidate.account(hasSecret: true)
                    account.accountID = bridgeID
                    account.usesTLS = true
                    continuation.yield(.paired(account))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: SmartHomeHTTP.sanitized(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Secret

    func requiresSecret(_ account: SmartHomeAccount) -> Bool { true }

    func saveSecret(_ value: String, scope: String) async throws {
        guard HueAPI.isValidApplicationKey(value) else { throw SmartHomeFailure.invalidCredentials }
        try await SmartHomeCredentialStore.shared.set(value, for: scope)
    }

    /// The key goes with its pinned certificate: a new key comes only from pairing, which pins again.
    func deleteSecret(scope: String) async {
        await SmartHomeCredentialStore.shared.delete(scope)
        await SmartHomeCredentialStore.shared.delete(scope + Self.pinSuffix)
        await HueSessions.shared.resetAll()
    }

    // MARK: Reads

    /// The key must read the bridge resource, whose ID must be this bridge's; name and version come from the
    /// public config.
    func info(_ account: SmartHomeAccount) async throws -> SmartHomeAccountInfo {
        let connection = try await HueSessions.shared.connection(account)
        let data = try await connection.http.data(HueAPI.resourceRequest(base: connection.base, type: "bridge", key: connection.key))
        guard let bridge = try HueAPI.resources(from: data).first(where: { $0.type == "bridge" }),
              HueAPI.bridgeID(bridge.bridgeID) == connection.bridgeID else { throw SmartHomeFailure.invalidResponse }
        let configData = try? await connection.http.data(HueAPI.configRequest(base: connection.base))
        let config = configData.flatMap(HueBridgeConfig.init(data:))
        return SmartHomeAccountInfo(name: config?.name, version: config?.softwareVersion)
    }

    func devices(_ account: SmartHomeAccount) async throws -> [SmartDevice] {
        let connection = try await HueSessions.shared.connection(account)
        return try await HueSessions.shared.resources(connection, full: true).devices(accountID: connection.bridgeID)
    }

    /// Lights, scenes and links only; devices, rooms and zones come from the last full read while it is recent.
    func refresh(_ account: SmartHomeAccount, ids: [SmartDeviceID]) async throws -> [SmartDeviceID: SmartDevice] {
        let wanted = ids.filter { $0.account == account.key }
        guard !wanted.isEmpty else { return [:] }
        let connection = try await HueSessions.shared.connection(account)
        let resources = try await HueSessions.shared.resources(connection, full: false)
        let found = wanted.compactMap { resources.device(id: $0.nativeID, accountID: connection.bridgeID) }
        return Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The bridge's SSE channel: `.connected` once open, a snapshot of the watched devices, then every change.
    func updates(_ account: SmartHomeAccount, ids: Set<SmartDeviceID>) -> AsyncThrowingStream<SmartDeviceUpdate, Error>? {
        let watched = Set(ids.filter { $0.account == account.key }.map { $0.nativeID.lowercased() })
        guard !watched.isEmpty else { return nil }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let connection = try await HueSessions.shared.connection(account)
                    let (bytes, _) = try await connection.stream.open(HueAPI.eventStreamRequest(base: connection.base, key: connection.key))
                    try await withTaskCancellationHandler {
                        defer { bytes.task.cancel() }
                        continuation.yield(.connected)
                        // Read after the channel opened, so no change falls between the two.
                        var resources = try await HueSessions.shared.resources(connection, full: false)
                        let accountID = connection.bridgeID
                        func id(_ native: String) -> SmartDeviceID { SmartDeviceID(provider: .hue, accountID: accountID, nativeID: native) }
                        continuation.yield(.snapshot(watched.compactMap { resources.device(id: $0, accountID: accountID) }))
                        for native in watched where resources[native] == nil { continuation.yield(.removed(id(native))) }

                        var parser = SSEParser()
                        var chunk: [UInt8] = []
                        chunk.reserveCapacity(4_096)
                        for try await byte in bytes {
                            chunk.append(byte)
                            guard byte == 0x0A || chunk.count >= 4_096 else { continue }
                            for event in parser.feed(chunk) where event.type == "message" {
                                let change = resources.apply(HueEvent.parse(event.data))
                                for native in change.changed.intersection(watched) {
                                    if let device = resources.device(id: native, accountID: accountID) { continuation.yield(.changed(device)) }
                                }
                                for native in change.removed.intersection(watched) { continuation.yield(.removed(id(native))) }
                            }
                            chunk.removeAll(keepingCapacity: true)
                        }
                    } onCancel: {
                        bytes.task.cancel()
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: SmartHomeHTTP.sanitized(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Actions

    /// One `PUT` within the bridge's rate limits; a toggle reads the light's power first.
    func perform(_ action: SmartAction, on id: SmartDeviceID, _ account: SmartHomeAccount) async throws {
        guard id.account == account.key, HueAPI.isValidResourceID(id.nativeID) else { throw SmartHomeFailure.notFound }
        let connection = try await HueSessions.shared.connection(account)
        var isOn: Bool?
        if action == .toggle {
            let data = try await connection.http.data(HueAPI.resourceRequest(base: connection.base, type: "light", id: id.nativeID,
                                                                             key: connection.key))
            guard let light = try HueAPI.resources(from: data).first(where: { $0.type == "light" }) else { throw SmartHomeFailure.notFound }
            isOn = light.on ?? false
        }
        guard let command = HueCommand(action, id: id.nativeID, isOn: isOn) else { throw SmartHomeFailure.unsupported }
        try await HueSessions.shared.waitForTurn(command.type, bridgeID: connection.bridgeID)
        do {
            let data = try await connection.http.data(HueAPI.commandRequest(base: connection.base, command, key: connection.key))
            guard HueAPI.commandSucceeded(data) else { throw SmartHomeFailure.invalidResponse }
        } catch SmartHomeFailure.rateLimited {
            await HueSessions.shared.backOff(command.type, bridgeID: connection.bridgeID)
            throw SmartHomeFailure.rateLimited
        }
    }

    func placeholder(for id: SmartDeviceID) -> SmartDevice {
        SmartDevice(id: id, name: "Philips Hue", kind: .light, state: SmartDeviceState(reachable: false))
    }
}

// MARK: Sessions, cache and rate limits

/// One HTTP session pair per paired bridge (pinned to its certificate), the last full resource read, and the
/// rate-limit buckets every action on a bridge shares.
actor HueSessions {
    static let shared = HueSessions()

    struct Connection: Sendable {
        let bridgeID: String
        let base: URL
        let key: String
        let http: SmartHomeHTTP
        /// Long idle timeouts for the event stream.
        let stream: SmartHomeHTTP
    }

    /// Bridges answer by IP on the local network; scene lists can be large.
    static func policy(trust: @escaping @Sendable (SecTrust, String) -> Bool) -> SmartHomeHTTP.Policy {
        var policy = SmartHomeHTTP.Policy()
        policy.maximumBytes = 4_000_000
        policy.trust = trust
        return policy
    }

    /// The bridge may stay silent for minutes; the stream is reopened at least hourly.
    static func streamPolicy(trust: @escaping @Sendable (SecTrust, String) -> Bool) -> SmartHomeHTTP.Policy {
        var policy = policy(trust: trust)
        policy.requestTimeout = 600
        policy.resourceTimeout = 3_600
        return policy
    }

    /// Devices, rooms and zones change rarely: a poll reuses them this long.
    static let structureLifetime: TimeInterval = 600

    private var clients: [String: (pin: String, http: SmartHomeHTTP, stream: SmartHomeHTTP)] = [:]
    private var structure: [String: (resources: [HueResource], at: Date)] = [:]
    private var lightLimits: [String: HueRateLimit] = [:]
    private var groupLimits: [String: HueRateLimit] = [:]

    func connection(_ account: SmartHomeAccount) async throws -> Connection {
        guard account.provider == .hue, let bridgeID = HueAPI.bridgeID(account.accountID),
              let base = HueAPI.baseURL(host: account.host, port: account.port) else { throw SmartHomeFailure.notConfigured }
        let scope = SmartHomeAccountKey(provider: .hue, accountID: bridgeID).description
        let key = try await SmartHomeCredentialStore.shared.value(for: scope)
        let pin: String
        do {
            let stored = try await SmartHomeCredentialStore.shared.value(for: scope + HueProvider.pinSuffix)
            guard let normalized = HueTrustPolicy.normalizedFingerprint(stored) else { throw SmartHomeFailure.untrustedCertificate }
            pin = normalized
        } catch SmartHomeFailure.notConfigured {
            // A key without a recorded certificate: pairing again records one.
            throw SmartHomeFailure.untrustedCertificate
        }
        if let client = clients[bridgeID], client.pin == pin {
            return Connection(bridgeID: bridgeID, base: base, key: key, http: client.http, stream: client.stream)
        }
        let trust: @Sendable (SecTrust, String) -> Bool = { trust, _ in
            guard let leaf = HueCertificate.leaf(of: trust) else { return false }
            return HueTrustPolicy.accepts(commonName: leaf.commonName, fingerprint: leaf.fingerprint, bridgeID: bridgeID, pin: pin)
        }
        let client = (pin: pin, http: SmartHomeHTTP(policy: Self.policy(trust: trust)),
                      stream: SmartHomeHTTP(policy: Self.streamPolicy(trust: trust)))
        release(clients[bridgeID])
        clients[bridgeID] = client
        return Connection(bridgeID: bridgeID, base: base, key: key, http: client.http, stream: client.stream)
    }

    /// A replaced client's sessions finish what runs and are released (a session keeps its delegate until then).
    private func release(_ client: (pin: String, http: SmartHomeHTTP, stream: SmartHomeHTTP)?) {
        client?.http.invalidate()
        client?.stream.invalidate()
    }

    func reset(_ bridgeID: String) {
        release(clients[bridgeID])
        clients[bridgeID] = nil
        structure[bridgeID] = nil
    }

    func resetAll() {
        for client in clients.values { release(client) }
        clients.removeAll()
        structure.removeAll()
    }

    /// Lights and scenes (and their links), with devices, rooms and zones read again when `full` or stale.
    func resources(_ connection: Connection, full: Bool) async throws -> HueResources {
        func read(_ type: String) async throws -> [HueResource] {
            let data = try await connection.http.data(HueAPI.resourceRequest(base: connection.base, type: type, key: connection.key))
            return try HueAPI.resources(from: data)
        }
        var cached = structure[connection.bridgeID]
        if full || cached.map({ Date().timeIntervalSince($0.at) > Self.structureLifetime }) ?? true {
            var parts = try await read("device") + read("room")
            // Zones are optional for names; a bridge without them still lists its lights.
            parts += (try? await read("zone")) ?? []
            cached = (parts, Date())
            structure[connection.bridgeID] = cached
        }
        var all = try await read("light")
        all += try await read("scene")
        all += (try? await read("zigbee_connectivity")) ?? []
        return HueResources((cached?.resources ?? []) + all)
    }

    /// Waits for a send slot; refuses when the queue is already more than two seconds long.
    func waitForTurn(_ type: HueCommand.ResourceType, bridgeID: String) async throws {
        var limit = limits(type, bridgeID)
        let delay = limit.reserve()
        if delay > 2 {
            limit.release()
            store(limit, type, bridgeID)
            throw SmartHomeFailure.rateLimited
        }
        store(limit, type, bridgeID)
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
    }

    func backOff(_ type: HueCommand.ResourceType, bridgeID: String) {
        var limit = limits(type, bridgeID)
        limit.backOff(1)
        store(limit, type, bridgeID)
    }

    private func limits(_ type: HueCommand.ResourceType, _ bridgeID: String) -> HueRateLimit {
        switch type {
        case .light: lightLimits[bridgeID] ?? .lights()
        case .scene: groupLimits[bridgeID] ?? .groups()
        }
    }

    private func store(_ limit: HueRateLimit, _ type: HueCommand.ResourceType, _ bridgeID: String) {
        switch type {
        case .light: lightLimits[bridgeID] = limit
        case .scene: groupLimits[bridgeID] = limit
        }
    }
}

// MARK: Certificates

enum HueCertificate {
    /// The server's leaf certificate: its common name and the SHA-256 of its DER bytes in lowercase hex.
    static func leaf(of trust: SecTrust) -> (commonName: String?, fingerprint: String)? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else { return nil }
        var name: CFString?
        _ = SecCertificateCopyCommonName(leaf, &name)
        let der = SecCertificateCopyData(leaf) as Data
        let fingerprint = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        return (name as String?, fingerprint)
    }
}

/// Trust for a session that has no pin yet (pairing, a typed address): the common name must be a bridge ID
/// (`bridgeID` when known), and every connection of the session must present the same certificate, which is
/// then recorded.
final class HueCertificateCapture: Sendable {
    private let bridgeID: String?
    private let state = Mutex<(commonName: String?, fingerprint: String?)>((nil, nil))

    init(bridgeID: String?) { self.bridgeID = bridgeID }

    var commonName: String? { state.withLock { $0.commonName } }
    var fingerprint: String? { state.withLock { $0.fingerprint } }

    func evaluate(_ trust: SecTrust, host: String) -> Bool {
        guard let leaf = HueCertificate.leaf(of: trust) else { return false }
        if let bridgeID {
            guard HueTrustPolicy.accepts(commonName: leaf.commonName, fingerprint: leaf.fingerprint, bridgeID: bridgeID, pin: nil) else {
                return false
            }
        } else {
            guard HueAPI.bridgeID(leaf.commonName) != nil else { return false }
        }
        return state.withLock { current in
            if let seen = current.fingerprint { return seen == leaf.fingerprint }
            current = (leaf.commonName, leaf.fingerprint)
            return true
        }
    }
}
