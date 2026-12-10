import Foundation
import Network
import Observation

/// Smart home devices on the local network, found with Network.framework's Bonjour browser: one
/// `NWBrowser(.bonjourWithTXTRecord)` per service type of the registered providers plus the info-only types
/// (HomeKit, Matter, Cast, AirPlay, Sonos), all declared in `NSBonjourServices`. A scan runs only while the scan
/// sheet is on screen and stops by itself after 30 seconds; nothing browses otherwise. A service a provider may
/// own is resolved once with a short TCP connection that sends nothing. Rows come from
/// `SmartHomeScanClassifier` (providers' `candidate(from:)`, local addresses only). Names and addresses are
/// never logged.
@MainActor @Observable final class SmartHomeDiscovery {
    static let shared = SmartHomeDiscovery()

    enum Status: Equatable {
        case idle
        case searching
        /// The 30-second scan ended; rows stay until the next scan.
        case finished
        /// Local network access is off for Nova (System Settings ▸ Privacy & Security ▸ Local Network).
        case denied
    }

    /// `kDNSServiceErr_PolicyDenied`: the local network privacy setting blocks browsing.
    static let policyDenied: DNSServiceErrorType = -65_570

    private(set) var status: Status = .idle
    /// Found services in the order first seen.
    private(set) var services: [DiscoveredService] = []

    @ObservationIgnored private var browsers: [String: NWBrowser] = [:]
    /// Per browsed type, the services of its last result set, with the endpoint each resolves through.
    @ObservationIgnored private var found: [String: [String: (service: DiscoveredService, endpoint: NWEndpoint)]] = [:]
    @ObservationIgnored private var resolved: [String: (host: String, port: Int)] = [:]
    @ObservationIgnored private var resolvers: [String: NWConnection] = [:]
    @ObservationIgnored private var attempted: Set<String> = []
    @ObservationIgnored private var firstSeen: [String: Int] = [:]
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var store: SmartHomeStore
    @ObservationIgnored private var gallery: SmartHomeScanResult?

    init(store: SmartHomeStore = .shared) { self.store = store }

    var isScanning: Bool { status == .searching }

    /// Showing debug gallery rows; nothing browses.
    var isFixture: Bool { gallery != nil }

    /// The registered providers, in `SmartHomeProviderID` order.
    var providers: [any SmartHomeProvider] { SmartHomeProviderID.allCases.compactMap(store.provider) }

    /// Rows for the scan sheet: connectable devices, then the ones Nova only names.
    var result: SmartHomeScanResult {
        if let gallery { return gallery }
        let connected = Set(store.settings.accounts.map(\.key))
        let providers = self.providers
        return SmartHomeScanClassifier.classify(services, connected: connected) { service in
            for provider in providers where type(of: provider).bonjourTypes.contains(service.type) {
                if let candidate = provider.candidate(from: service) { return candidate }
            }
            return nil
        }
    }

    // MARK: Scanning

    /// Starts a fresh scan: rows from an earlier one are dropped.
    func start() {
        guard gallery == nil else { return }
        stop()
        services = []; found = [:]; resolved = [:]; firstSeen = [:]
        status = .searching
        let types = SmartHomeDiscoveryRules.browsedTypes(providers: providers.map(\.providerID))
        for type in types { browse(type) }
        timeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: SmartHomeDiscoveryRules.scanDuration)
            guard !Task.isCancelled, let self, self.status == .searching else { return }
            self.stop()
            self.status = .finished
        }
    }

    /// Stops every browser and resolve; the rows stay.
    func stop() {
        for browser in browsers.values { browser.cancel() }
        browsers = [:]
        for connection in resolvers.values { connection.cancel() }
        resolvers = [:]
        attempted = []
        timeout?.cancel(); timeout = nil
        if status == .searching { status = .finished }
    }

    private func browse(_ type: String) {
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: "local."), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.update(type, results) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.browserStateChanged(type, state) }
        }
        browsers[type] = browser
        browser.start(queue: .main)
    }

    private func browserStateChanged(_ type: String, _ state: NWBrowser.State) {
        guard browsers[type] != nil else { return }
        switch state {
        case .ready:
            // Access was turned on while the sheet was showing.
            if status == .denied { start() }
        case .waiting(let error):
            if Self.isPolicyDenied(error) { refused() }
        case .failed(let error):
            browsers[type]?.cancel(); browsers[type] = nil
            if Self.isPolicyDenied(error) { refused() }
        default:
            break
        }
    }

    private func refused() {
        guard status != .denied else { return }
        stop()
        status = .denied
        PermissionCenter.shared.recordLocalNetwork(.denied)
    }

    static func isPolicyDenied(_ error: NWError) -> Bool {
        if case .dns(let code) = error { return code == policyDenied }
        return false
    }

    private func update(_ type: String, _ results: Set<NWBrowser.Result>) {
        guard browsers[type] != nil else { return }
        var next: [String: (service: DiscoveredService, endpoint: NWEndpoint)] = [:]
        for result in results {
            guard case .service(let name, let serviceType, let domain, _) = result.endpoint else { continue }
            var txt: [String: String] = [:]
            if case .bonjour(let record) = result.metadata { txt = record.dictionary }
            let service = DiscoveredService(name: name, type: Self.bareType(serviceType, fallback: type), domain: domain, txt: txt)
            // The same service on Wi-Fi and Ethernet is one row; the endpoint first seen for it stays.
            if let earlier = found[type]?[service.id], next[service.id] == nil, results.contains(where: { $0.endpoint == earlier.endpoint }) {
                next[service.id] = (service, earlier.endpoint)
            } else if next[service.id] == nil {
                next[service.id] = (service, result.endpoint)
            }
        }
        found[type] = next
        if !next.isEmpty { PermissionCenter.shared.recordLocalNetwork(.granted) }
        rebuild()
    }

    /// `_hue._tcp.` → `_hue._tcp`.
    private static func bareType(_ type: String, fallback: String) -> String {
        let trimmed = type.hasSuffix(".") ? String(type.dropLast()) : type
        return trimmed.isEmpty ? fallback : trimmed
    }

    private func rebuild() {
        var all: [String: (service: DiscoveredService, endpoint: NWEndpoint)] = [:]
        for entries in found.values { all.merge(entries) { first, _ in first } }
        for (id, connection) in resolvers where all[id] == nil {
            connection.cancel(); resolvers[id] = nil
        }
        for id in all.keys.sorted() where firstSeen[id] == nil { firstSeen[id] = firstSeen.count }
        services = all.values.map { entry in
            var service = entry.service
            if let address = resolved[service.id] { service.host = address.host; service.port = address.port }
            return service
        }
        .sorted { firstSeen[$0.id, default: 0] < firstSeen[$1.id, default: 0] }
        for service in services where SmartHomeDiscoveryRules.worthResolving(service) {
            if let endpoint = all[service.id]?.endpoint { resolve(service.id, endpoint) }
        }
    }

    // MARK: Resolving

    /// Connects just long enough to learn the address, then closes; gives up after 5 seconds.
    private func resolve(_ id: String, _ endpoint: NWEndpoint) {
        guard !attempted.contains(id), status == .searching else { return }
        attempted.insert(id)
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = false
        let connection = NWConnection(to: endpoint, using: parameters)
        resolvers[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready:
                    var address: (String, Int)?
                    if case .hostPort(let host, let port) = connection.currentPath?.remoteEndpoint {
                        address = (Self.text(host), Int(port.rawValue))
                    }
                    self?.finishResolve(id, address: address)
                case .failed, .waiting:
                    self?.finishResolve(id, address: nil)
                default: break
                }
            }
        }
        connection.start(queue: .main)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: SmartHomeDiscoveryRules.resolveTimeout)
            guard let self, self.resolvers[id] === connection else { return }
            self.finishResolve(id, address: nil)
        }
    }

    private func finishResolve(_ id: String, address: (host: String, port: Int)?) {
        guard let connection = resolvers.removeValue(forKey: id) else { return }
        connection.cancel()
        guard let address, !address.host.isEmpty else { return }
        resolved[id] = address
        if let index = services.firstIndex(where: { $0.id == id }) {
            services[index].host = address.host
            services[index].port = address.port
        }
    }

    /// The address as text; an IPv6 interface (`%en0`) is kept so a link-local address stays usable.
    static func text(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let address): "\(address)"
        case .ipv6(let address):
            if let interface = address.interface, !"\(address)".contains("%") { "\(address)%\(interface.name)" } else { "\(address)" }
        case .name(let name, _): name
        @unknown default: ""
        }
    }

    // MARK: Manual address

    /// "Add by IP": the provider reads the typed address as if it had been announced, after its own probe when it
    /// has one. Nil when the provider does not recognise a device there.
    func candidate(at address: SmartHomeManualAddress, provider id: SmartHomeProviderID) async -> SmartHomeCandidate? {
        guard let provider = store.provider(id) else { return nil }
        let candidate: SmartHomeCandidate?
        if let probing = provider as? any SmartHomeManualProbing {
            candidate = try? await probing.probe(address)
        } else {
            candidate = provider.candidate(from: id.manualService(address))
        }
        guard let candidate, SmartHomeNetwork.isLocalNetworkHost(candidate.host) else { return nil }
        return candidate
    }

    // MARK: Permission prompt

    /// Starts one short browse so macOS shows its local network prompt. True when the browse was refused,
    /// false when it ran, nil when it could not tell within a few seconds (the prompt is still open).
    static func triggerLocalNetworkPrompt() async -> Bool? {
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjour(type: HomeAssistantServer.serviceType, domain: "local."), using: parameters)
        let once = PromptAnswer()
        let answer: Bool? = await withCheckedContinuation { continuation in
            once.continuation = continuation
            browser.stateUpdateHandler = { state in
                MainActor.assumeIsolated {
                    switch state {
                    case .waiting(let error), .failed(let error): if isPolicyDenied(error) { once.finish(true) }
                    default: break
                    }
                }
            }
            browser.browseResultsChangedHandler = { results, _ in
                MainActor.assumeIsolated { if !results.isEmpty { once.finish(false) } }
            }
            browser.start(queue: .main)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                once.finish(nil)
            }
        }
        browser.cancel()
        return answer
    }

    #if DEBUG
    /// Debug gallery only: fixed rows and status; no browse runs.
    func galleryFixture(_ result: SmartHomeScanResult, status: Status) {
        stop()
        gallery = result
        self.status = status
    }
    #endif
}

/// Resumes the prompt's wait once, whichever answer comes first.
@MainActor private final class PromptAnswer {
    var continuation: CheckedContinuation<Bool?, Never>?
    func finish(_ value: Bool?) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

/// A provider that can check a typed address itself (read the bridge ID or serial over the local API) before
/// pairing, instead of reading the address as a bare announced service.
protocol SmartHomeManualProbing: SmartHomeProvider {
    /// The device at `address`, or nil when it is not this provider's; local addresses only.
    func probe(_ address: SmartHomeManualAddress) async throws -> SmartHomeCandidate?
}
