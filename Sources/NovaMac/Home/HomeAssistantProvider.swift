import Foundation
import Synchronization

/// Home Assistant on the provider-neutral model: REST (`HomeAssistantClient`) for reads and service calls, and
/// the WebSocket API (`/api/websocket`) as the push channel while a home surface is visible. The long-lived token
/// stays in its own Keychain item (`com.nova.mac.homeassistant`), one for the single server Nova connects to; over
/// the socket it travels only in the auth message, never in the URL. Rooms come from the registries the socket
/// reads and are kept for REST reads too.
struct HomeAssistantProvider: SmartHomeProvider {
    static let id: SmartHomeProviderID = .homeAssistant
    /// Home Assistant keeps one token whatever the address.
    static let tokenScope = "homeAssistant"

    /// The socket stays open for hours and may reach the remote (Nabu Casa) address like REST does; the 30 s
    /// heartbeat keeps a quiet one alive. Same rules as REST: no redirects, system TLS validation, no cookies.
    private static let socketHTTP = SmartHomeHTTP(policy: SmartHomeHTTP.Policy(
        maximumBytes: HomeAssistantWebSocket.maximumFrameBytes, requestTimeout: 90, resourceTimeout: 24 * 3_600,
        allowsRemoteHosts: true))
    /// Rooms per connection as the last socket read them.
    private static let registries = Mutex<[SmartHomeAccountKey: HomeAssistantRegistry]>([:])

    private static func registry(_ key: SmartHomeAccountKey) -> HomeAssistantRegistry {
        registries.withLock { $0[key] } ?? HomeAssistantRegistry()
    }

    func candidate(from service: DiscoveredService) -> SmartHomeCandidate? {
        guard service.type == HomeAssistantServer.serviceType,
              var server = HomeAssistantServer(serviceName: service.name, txt: service.txt) else { return nil }
        if let host = service.host, let port = service.port { server.resolvedURL = HomeAssistantServer.resolvedURL(host: host, port: port) }
        return server.candidate
    }

    /// The token in `input` is checked against the server, then saved.
    func pair(_ candidate: SmartHomeCandidate, input: PairingInput) -> AsyncThrowingStream<PairingStep, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let token = input.secret?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
                        continuation.yield(.needsSecret)
                        continuation.finish()
                        return
                    }
                    guard HomeAssistantAPI.isValidToken(token) else { throw SmartHomeFailure.invalidCredentials }
                    continuation.yield(.connecting)
                    let account = candidate.account(hasSecret: true)
                    guard let base = account.baseURL else { throw SmartHomeFailure.notConfigured }
                    try await HomeAssistantClient.ping(base: base, token: token)
                    try await saveSecret(token, scope: Self.tokenScope)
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

    func secretScope(for accountID: String) -> String { Self.tokenScope }

    func requiresSecret(_ account: SmartHomeAccount) -> Bool { true }

    func secretExists(scope: String) async -> Bool? { await HomeAssistantCredentialStore.shared.exists() }

    func saveSecret(_ value: String, scope: String) async throws {
        guard HomeAssistantAPI.isValidToken(value) else { throw SmartHomeFailure.invalidCredentials }
        try await HomeAssistantCredentialStore.shared.set(value)
    }

    func deleteSecret(scope: String) async { await HomeAssistantCredentialStore.shared.delete() }

    private func connection(_ account: SmartHomeAccount) async throws -> (base: URL, token: String) {
        guard let base = account.baseURL else { throw SmartHomeFailure.notConfigured }
        return (base, try await HomeAssistantCredentialStore.shared.value())
    }

    // MARK: Reads

    /// `GET /api/` must answer; the version and location name from `GET /api/config` are optional.
    func info(_ account: SmartHomeAccount) async throws -> SmartHomeAccountInfo {
        let (base, token) = try await connection(account)
        try await HomeAssistantClient.ping(base: base, token: token)
        let config = try? await HomeAssistantClient.config(base: base, token: token)
        return SmartHomeAccountInfo(name: config?.locationName, version: config?.version)
    }

    func devices(_ account: SmartHomeAccount) async throws -> [SmartDevice] {
        let (base, token) = try await connection(account)
        let registry = Self.registry(account.key)
        return try await HomeAssistantClient.states(base: base, token: token)
            .map { registry.device($0, accountID: account.accountID) }
    }

    /// Each favorite on its own while there are few (`GET /api/states/{id}`, a few at a time), otherwise one full list.
    func refresh(_ account: SmartHomeAccount, ids: [SmartDeviceID]) async throws -> [SmartDeviceID: SmartDevice] {
        let entityIDs = ids.filter { $0.account == account.key }.map(\.nativeID)
        let (base, token) = try await connection(account)
        let found: [HomeAssistantEntity]
        switch HomeAssistantReadPlan.polling(favorites: entityIDs) {
        case .none: return [:]
        case .entities(let wanted): found = Array(try await HomeAssistantClient.states(wanted, base: base, token: token).values)
        case .full:
            let wanted = Set(entityIDs)
            found = try await HomeAssistantClient.states(base: base, token: token).filter { wanted.contains($0.entityID) }
        }
        let registry = Self.registry(account.key)
        let devices = found.map { registry.device($0, accountID: account.accountID) }
        return Dictionary(devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Push

    /// `ws(s)://<base>/api/websocket`: authenticates with the token, reads the registries and the states, then
    /// `.connected`, a `.snapshot` of the watched entities and each `.changed`. A ping every 30 s; a missed pong
    /// closes the socket and ends the stream, so the store polls and reconnects with backoff. A refused token
    /// ends it with `.invalidCredentials`.
    func updates(_ account: SmartHomeAccount, ids: Set<SmartDeviceID>) -> AsyncThrowingStream<SmartDeviceUpdate, Error>? {
        let watched = Set(ids.filter { $0.account == account.key }.map(\.nativeID))
        guard !watched.isEmpty, let base = account.baseURL, let url = HomeAssistantWebSocket.url(base: base),
              Self.socketHTTP.permits(url) else { return nil }
        let key = account.key, accountID = account.accountID
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let token = try await HomeAssistantCredentialStore.shared.value()
                    let socket = try Self.socketHTTP.webSocket(URLRequest(url: url))
                    let session = HomeAssistantSocketSession(HomeAssistantWebSocket(token: token, accountID: accountID, watched: watched))
                    socket.resume()
                    try await withTaskCancellationHandler {
                        let heartbeat = Task {
                            while !Task.isCancelled {
                                try await Task.sleep(for: .seconds(HomeAssistantWebSocket.heartbeatInterval))
                                switch session.heartbeat() {
                                case .send(let frame): try await socket.send(.string(frame))
                                case .wait: continue
                                case .dead:
                                    socket.cancel(with: .goingAway, reason: nil)
                                    return
                                }
                            }
                        }
                        defer {
                            heartbeat.cancel()
                            socket.cancel(with: .goingAway, reason: nil)
                        }
                        while true {
                            let frame: Data = switch try await socket.receive() {
                            case .string(let text): Data(text.utf8)
                            case .data(let data): data
                            @unknown default: Data()
                            }
                            let output = session.receive(frame)
                            for text in output.send { try await socket.send(.string(text)) }
                            if let failure = output.failure { throw failure }
                            for update in output.updates {
                                if case .snapshot = update {
                                    let registry = session.registry
                                    Self.registries.withLock { $0[key] = registry }
                                }
                                continuation.yield(update)
                            }
                        }
                    } onCancel: {
                        socket.cancel(with: .goingAway, reason: nil)
                    }
                } catch {
                    continuation.finish(throwing: SmartHomeHTTP.sanitized(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Actions

    func perform(_ action: SmartAction, on id: SmartDeviceID, _ account: SmartHomeAccount) async throws {
        guard let call = HomeAssistantAction(action, entityID: id.nativeID) else { throw SmartHomeFailure.unsupported }
        let (base, token) = try await connection(account)
        try await HomeAssistantClient.call(call, base: base, token: token)
    }

    /// Cloud-backed devices (Tuya) report a moment after the call returns.
    var confirmationDelay: Duration { .milliseconds(700) }

    func placeholder(for id: SmartDeviceID) -> SmartDevice { .homeAssistantPlaceholder(id) }

    /// The token and the rooms read with it.
    func forget(_ account: SmartHomeAccount) async {
        Self.registries.withLock { $0[account.key] = nil }
        await deleteSecret(scope: Self.tokenScope)
    }
}

/// The socket's protocol state, shared by the receive loop and the heartbeat.
private final class HomeAssistantSocketSession: Sendable {
    private let state: Mutex<HomeAssistantWebSocket>

    init(_ session: HomeAssistantWebSocket) { state = Mutex(session) }

    func receive(_ frame: Data) -> HomeAssistantWebSocket.Output { state.withLock { $0.receive(frame) } }

    func heartbeat() -> HomeAssistantWebSocket.Heartbeat { state.withLock { $0.heartbeat() } }

    var registry: HomeAssistantRegistry { state.withLock { $0.registry } }
}
