import Foundation

/// ESPHome nodes through the documented `web_server` component only: its event stream (`GET /events`) for the
/// device list and live state, its REST paths for reads and actions. The native API (protobuf over Noise) is
/// not used; a node without `web_server` fails pairing as `.unsupported`. The optional web_server password is
/// kept as `user:password` in the Keychain (`esphome:<mac>`) and sent only as a Basic Authorization header.
struct ESPHomeProvider: SmartHomeProvider {
    static let id: SmartHomeProviderID = .esphome

    private static let http = SmartHomeHTTP()
    /// web_server pings its event stream regularly; a long quiet spell means the node is gone.
    private static let streamHTTP = SmartHomeHTTP(policy: SmartHomeHTTP.Policy(requestTimeout: 120, resourceTimeout: 6 * 3_600))
    /// Reads of single entities at a time.
    private static let parallelReads = 4

    func candidate(from service: DiscoveredService) -> SmartHomeCandidate? { ESPHomeAPI.candidate(from: service) }

    /// Opens the event stream, with the typed password when there is one: answering proves web_server is on.
    /// A refusal without a password asks for one; no answer or no stream means web_server is off (`.unsupported`).
    func pair(_ candidate: SmartHomeCandidate, input: PairingInput) -> AsyncThrowingStream<PairingStep, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var credentials: String?
                    if let secret = input.secret, !secret.isEmpty {
                        guard let joined = ESPHomeAPI.credentials(username: input.username, password: secret) else {
                            throw SmartHomeFailure.invalidCredentials
                        }
                        credentials = joined
                    }
                    continuation.yield(.connecting)
                    let base = ESPHomeAPI.baseURL(candidate.account(hasSecret: false))
                    do {
                        _ = try await Self.firstEvent(base: base, credentials: credentials)
                    } catch let failure as SmartHomeFailure {
                        switch ESPHomeAPI.probeOutcome(failure, sentCredentials: credentials != nil) {
                        case .needsSecret:
                            continuation.yield(.needsSecret)
                            continuation.finish()
                            return
                        case .failed(let failure): throw failure
                        }
                    }
                    if let credentials { try await saveSecret(credentials, scope: secretScope(for: candidate.accountID)) }
                    continuation.yield(.paired(candidate.account(hasSecret: credentials != nil)))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.sanitized(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Secret

    func saveSecret(_ value: String, scope: String) async throws {
        guard ESPHomeAPI.isValidCredentials(value) else { throw SmartHomeFailure.invalidCredentials }
        try await SmartHomeCredentialStore.shared.set(value, for: scope)
    }

    private func connection(_ account: SmartHomeAccount) async throws -> (base: URL, credentials: String?) {
        guard let base = ESPHomeAPI.baseURL(account) else { throw SmartHomeFailure.notConfigured }
        guard account.hasSecret else { return (base, nil) }
        return (base, try await SmartHomeCredentialStore.shared.value(for: secretScope(for: account.accountID)))
    }

    private static func sanitized(_ error: Error) -> Error {
        switch error {
        case let failure as SmartHomeFailure: failure
        case is CancellationError: error
        default: SmartHomeFailure.unreachable
        }
    }

    // MARK: Event stream

    /// Reads `GET /events` for up to `seconds`, handing each event to `handle` until it returns true. A
    /// connection dropped well before the time is up fails as `.unreachable`.
    private static func readEvents(base: URL?, credentials: String?, seconds: Double,
                                   handle: (SSEEvent) -> Bool) async throws {
        let (bytes, _) = try await streamHTTP.open(ESPHomeAPI.eventsRequest(base: base, credentials: credentials))
        let dataTask = bytes.task
        let deadline = Task {
            try? await Task.sleep(for: .seconds(seconds))
            dataTask.cancel()
        }
        defer {
            deadline.cancel()
            dataTask.cancel()
        }
        let clock = ContinuousClock()
        let start = clock.now
        var parser = SSEParser(maximumBytes: ESPHomeAPI.maximumEventBytes)
        do {
            try await withTaskCancellationHandler {
                for try await byte in bytes {
                    if let event = parser.feed(byte), handle(event) { return }
                }
            } onCancel: {
                dataTask.cancel()
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            // The deadline cancelling the transfer is the normal end; an earlier drop is a failure.
            if start.duration(to: clock.now) < .seconds(seconds * 0.9) { throw SmartHomeFailure.unreachable }
        }
    }

    /// The first event (web_server sends `ping` with the node's title first): proves the stream is there.
    private static func firstEvent(base: URL?, credentials: String?) async throws -> SSEEvent? {
        var first: SSEEvent?
        try await readEvents(base: base, credentials: credentials, seconds: ESPHomeAPI.initialBurstSeconds) { event in
            first = event
            return true
        }
        return first
    }

    /// The burst of state events web_server sends to every new stream client, one per entity, read for 3 s.
    private static func initialBurst(base: URL?, credentials: String?) async throws -> ESPHomeAPI.EntityTable {
        var table = ESPHomeAPI.EntityTable()
        try await readEvents(base: base, credentials: credentials, seconds: ESPHomeAPI.initialBurstSeconds) { event in
            table.apply(event)
            return false
        }
        return table
    }

    // MARK: Reads

    /// The node's title from the stream's opening `ping`.
    func info(_ account: SmartHomeAccount) async throws -> SmartHomeAccountInfo {
        do {
            let (base, credentials) = try await connection(account)
            let event = try await Self.firstEvent(base: base, credentials: credentials)
            struct Ping: Decodable { var title: String? }
            let title = event.flatMap { $0.type == "ping" ? try? JSONDecoder().decode(Ping.self, from: Data($0.data.utf8)).title : nil }
            return SmartHomeAccountInfo(name: title.flatMap { $0.isEmpty ? nil : String($0.prefix(64)) })
        } catch {
            throw Self.sanitized(error)
        }
    }

    func devices(_ account: SmartHomeAccount) async throws -> [SmartDevice] {
        do {
            let (base, credentials) = try await connection(account)
            return try await Self.initialBurst(base: base, credentials: credentials).devices(accountID: account.accountID)
        } catch {
            throw Self.sanitized(error)
        }
    }

    /// Each entity on its own (`GET /<domain>/<id>?detail=all`), a few at a time; one the node no longer has
    /// (404) is left out.
    func refresh(_ account: SmartHomeAccount, ids: [SmartDeviceID]) async throws -> [SmartDeviceID: SmartDevice] {
        do {
            let (base, credentials) = try await connection(account)
            let wanted = ids.filter { $0.account == account.key }
            var found: [SmartDeviceID: SmartDevice] = [:]
            for start in stride(from: 0, to: wanted.count, by: Self.parallelReads) {
                let batch = wanted[start..<min(wanted.count, start + Self.parallelReads)]
                try await withThrowingTaskGroup(of: SmartDevice?.self) { group in
                    for id in batch {
                        group.addTask {
                            guard let request = ESPHomeAPI.stateRequest(nativeID: id.nativeID, base: base, credentials: credentials) else { return nil }
                            do {
                                let entity = ESPHomeAPI.entityState(from: try await Self.http.data(request))
                                return entity.flatMap { ESPHomeAPI.device($0, accountID: account.accountID) }
                            } catch SmartHomeFailure.notFound {
                                return nil
                            }
                        }
                    }
                    for try await device in group { if let device { found[device.id] = device } }
                }
            }
            return found
        } catch {
            throw Self.sanitized(error)
        }
    }

    /// The event stream: its first burst and every later state event, merged per entity (later events leave the
    /// name out) and passed on for the watched devices.
    func updates(_ account: SmartHomeAccount, ids: Set<SmartDeviceID>) -> AsyncThrowingStream<SmartDeviceUpdate, Error>? {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (base, credentials) = try await connection(account)
                    let (bytes, _) = try await Self.streamHTTP.open(ESPHomeAPI.eventsRequest(base: base, credentials: credentials))
                    let dataTask = bytes.task
                    try await withTaskCancellationHandler {
                        defer { dataTask.cancel() }
                        continuation.yield(.connected)
                        var parser = SSEParser(maximumBytes: ESPHomeAPI.maximumEventBytes)
                        var table = ESPHomeAPI.EntityTable()
                        for try await byte in bytes {
                            guard let event = parser.feed(byte), let entity = table.apply(event),
                                  let device = ESPHomeAPI.device(entity, accountID: account.accountID), ids.contains(device.id) else { continue }
                            continuation.yield(.changed(device))
                        }
                    } onCancel: {
                        dataTask.cancel()
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.sanitized(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Actions

    /// A fan speed first reads the fan's number of speeds; everything else is one `POST`.
    func perform(_ action: SmartAction, on id: SmartDeviceID, _ account: SmartHomeAccount) async throws {
        do {
            let (base, credentials) = try await connection(account)
            let action = action.clamped
            var speedCount: Int?
            if case .speed = action {
                let entity = ESPHomeAPI.entityState(from: try await Self.http.data(
                    ESPHomeAPI.stateRequest(nativeID: id.nativeID, base: base, credentials: credentials)))
                speedCount = entity?.speedCount
            }
            guard let request = ESPHomeAPI.actionRequest(action, nativeID: id.nativeID, base: base, credentials: credentials,
                                                         speedCount: speedCount) else {
                throw SmartHomeFailure.unsupported
            }
            _ = try await Self.http.data(request)
        } catch {
            throw Self.sanitized(error)
        }
    }

    func placeholder(for id: SmartDeviceID) -> SmartDevice {
        let entity = ESPHomeAPI.EntityID(id.nativeID)
        let kind: SmartDeviceKind = switch entity?.domain {
        case "light": .light
        case "switch": .switch
        case "fan": .fan
        case "cover": .cover
        case "binary_sensor": .binarySensor
        case "button": .scene
        default: .sensor
        }
        return SmartDevice(id: id, name: entity.map { ESPHomeAPI.displayName(objectID: $0.objectID) } ?? id.nativeID,
                           kind: kind, state: SmartDeviceState(reachable: false))
    }
}
