import Foundation
import Synchronization

/// Shelly relays, plugs, dimmers, covers and H&T sensors over their local APIs; no Shelly cloud. Gen2+ (Plus, Pro,
/// Gen3, Gen4) through JSON-RPC (`POST /rpc`, notifications over the `/rpc` WebSocket), Gen1 through its HTTP API
/// (polled). One connection per device, keyed by its MAC. No password by default; a device password is checked
/// with HTTP digest (SHA-256) on Gen2+ and basic authentication on Gen1, and kept in the Keychain together with the
/// Gen1 username (`ShellyCredential`). Request building and parsing live in NovaCore `ShellyAPI`.
struct ShellyProvider: SmartHomeProvider {
    static let id: SmartHomeProviderID = .shelly

    fileprivate static let client = ShellyClient()
    /// Generations seen this session, so `updates` can say "polling only" for Gen1 without a request.
    private static let generations = Mutex<[SmartHomeAccountKey: Int]>([:])

    fileprivate struct Connection: Sendable {
        var key: SmartHomeAccountKey
        var base: URL
        var info: ShellyDeviceInfo
        var credential: ShellyCredential?
    }

    func candidate(from service: DiscoveredService) -> SmartHomeCandidate? { ShellyAPI.candidate(from: service) }

    /// A device at an address the user typed (Add by IP): `GET /shelly`, which needs no password on any generation.
    static func probe(host: String, port: Int? = nil) async throws -> SmartHomeCandidate {
        let account = SmartHomeAccount(provider: id, accountID: "probe", displayName: "", host: SmartHomeNetwork.bareHost(host),
                                       port: port, addedAt: Date())
        guard SmartHomeNetwork.isLocalNetworkHost(account.host) else { throw SmartHomeFailure.notLocal }
        guard let base = account.baseURL else { throw SmartHomeFailure.notConfigured }
        let info = try await client.probe(base)
        guard let candidate = ShellyAPI.candidate(host: account.host, port: account.port, info: info) else { throw SmartHomeFailure.notLocal }
        return candidate
    }

    /// Probes the device; without a password it is added right away (the user's Connect is the consent), with one
    /// it asks for it, checks it against the device and stores it.
    func pair(_ candidate: SmartHomeCandidate, input: PairingInput) -> AsyncThrowingStream<PairingStep, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(.connecting)
                    let host = SmartHomeNetwork.bareHost(candidate.host)
                    guard SmartHomeNetwork.isLocalNetworkHost(host) else { throw SmartHomeFailure.notLocal }
                    let probe = SmartHomeAccount(provider: Self.id, accountID: candidate.accountID, displayName: candidate.name,
                                                 host: host, port: candidate.port, addedAt: Date())
                    guard let base = probe.baseURL else { throw SmartHomeFailure.notConfigured }
                    let info = try await Self.client.probe(base)
                    // Old Gen1 names carry the last six MAC digits only; anything else is another device at this address.
                    guard info.mac.hasSuffix(candidate.accountID.lowercased()) else { throw SmartHomeFailure.notFound }
                    let account = SmartHomeAccount(provider: Self.id, accountID: info.accountID, displayName: displayName(candidate, info),
                                                   host: host, port: candidate.port, hasSecret: info.authEnabled, addedAt: Date())
                    let scope = secretScope(for: account.accountID)
                    var credential: ShellyCredential?
                    if info.authEnabled {
                        guard let secret = input.secret, !secret.isEmpty else {
                            continuation.yield(.needsSecret)
                            continuation.finish()
                            return
                        }
                        // Gen2+ always use `admin`; Gen1 lets the user choose.
                        credential = ShellyCredential(username: info.usesRPC ? nil : input.username, password: secret)
                        guard let stored = credential?.stored, SmartHomeCredentialStore.isValidSecret(stored) else {
                            throw SmartHomeFailure.invalidCredentials
                        }
                    }
                    let connection = Connection(key: account.key, base: base, info: info, credential: credential)
                    try await read(connection)
                    if let credential {
                        try await SmartHomeCredentialStore.shared.set(credential.stored, for: scope)
                    } else {
                        // A password kept from an earlier pairing would otherwise be sent to a device that has none.
                        await deleteSecret(scope: scope)
                    }
                    await Self.client.remember(info, base: base, for: account.key)
                    Self.remember(info, for: account.key)
                    continuation.yield(.paired(account))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.sanitized(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The user's name for the device, otherwise the announced name unless it is only the device ID.
    private func displayName(_ candidate: SmartHomeCandidate, _ info: ShellyDeviceInfo) -> String {
        if let name = info.name { return name }
        let announced = candidate.name.lowercased()
        return announced.hasPrefix("shelly") && announced.contains("-") ? info.displayName : candidate.name
    }

    // MARK: Secret

    /// A password typed in settings is the `admin` user's; what pairing stores already carries its username.
    func saveSecret(_ value: String, scope: String) async throws {
        let stored = ShellyCredential(stored: value).stored
        guard SmartHomeCredentialStore.isValidSecret(stored) else { throw SmartHomeFailure.invalidCredentials }
        try await SmartHomeCredentialStore.shared.set(stored, for: scope)
        await Self.client.forgetAuthentication()
    }

    func forget(_ account: SmartHomeAccount) async {
        await deleteSecret(scope: secretScope(for: account.accountID))
        await Self.client.invalidate(account.key)
    }

    // MARK: Reading

    func info(_ account: SmartHomeAccount) async throws -> SmartHomeAccountInfo {
        // A test reads afresh: the address, the model and the password may all have changed.
        await Self.client.invalidate(account.key)
        return try await using(account) { connection in
            try await read(connection)
            return SmartHomeAccountInfo(name: connection.info.displayName, version: connection.info.firmware)
        }
    }

    func devices(_ account: SmartHomeAccount) async throws -> [SmartDevice] {
        try await using(account) { connection in try await devices(connection) }
    }

    private func devices(_ connection: Connection) async throws -> [SmartDevice] {
        let client = Self.client
        if connection.info.usesRPC {
            let status = try await client.rpc(.getStatus, connection)
            let config = try await client.cachedConfiguration(connection) { try await client.rpc(.getConfig, connection) }
            return try ShellyAPI.gen2Devices(status: status, config: config, info: connection.info, accountID: connection.key.accountID)
        }
        let status = try await client.gen1(.status, connection)
        let settings = try await client.cachedConfiguration(connection) { try await client.gen1(.settings, connection) }
        return try ShellyAPI.gen1Devices(status: status, settings: settings, info: connection.info, accountID: connection.key.accountID)
    }

    /// One authenticated read: proves the address, the device and the password.
    private func read(_ connection: Connection) async throws {
        if connection.info.usesRPC {
            try ShellyAPI.checkRPCResponse(try await Self.client.rpc(.getStatus, connection))
        } else {
            _ = try await Self.client.gen1(.status, connection)
        }
    }

    /// Notifications over the `/rpc` WebSocket (Gen2+); nil for Gen1, which the store polls.
    func updates(_ account: SmartHomeAccount, ids: Set<SmartDeviceID>) -> AsyncThrowingStream<SmartDeviceUpdate, Error>? {
        if Self.generations.withLock({ $0[account.key] }) == 1 { return nil }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let connection = try await connection(for: account)
                    // Gen1 has no push channel: the stream ends without `.connected` and later calls return nil.
                    if connection.info.usesRPC {
                        try await Self.watch(connection, ids: ids) { continuation.yield($0) }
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

    func perform(_ action: SmartAction, on id: SmartDeviceID, _ account: SmartHomeAccount) async throws {
        guard let component = ShellyComponent(nativeID: id.nativeID) else { throw SmartHomeFailure.unsupported }
        try await using(account) { connection in
            var action = action.clamped
            if component.isCover, action == .toggle {
                // Shelly covers have no toggle: it depends on where the cover is right now.
                guard let device = try await devices(connection).first(where: { $0.id == id }) else { throw SmartHomeFailure.notFound }
                action = ShellyAPI.coverAction(forToggleOn: device)
            }
            if connection.info.usesRPC {
                guard let call = ShellyAPI.rpcCall(for: action, on: component) else { throw SmartHomeFailure.unsupported }
                try ShellyAPI.checkRPCResponse(try await Self.client.rpc(call, connection))
            } else {
                guard let call = ShellyAPI.gen1Call(for: action, on: component) else { throw SmartHomeFailure.unsupported }
                _ = try await Self.client.gen1(call, connection)
            }
        }
    }

    func placeholder(for id: SmartDeviceID) -> SmartDevice { ShellyAPI.placeholder(for: id) }

    // MARK: Connection

    private func connection(for account: SmartHomeAccount) async throws -> Connection {
        guard let base = account.baseURL else { throw SmartHomeFailure.notConfigured }
        guard SmartHomeNetwork.isLocalNetworkHost(account.host) else { throw SmartHomeFailure.notLocal }
        let info = try await Self.client.info(for: account.key, base: base)
        Self.remember(info, for: account.key)
        let credential = account.hasSecret
            ? ShellyCredential(stored: try await SmartHomeCredentialStore.shared.value(for: secretScope(for: account.accountID)))
            : nil
        return Connection(key: account.key, base: base, info: info, credential: credential)
    }

    /// Runs `body` on the account's connection; a failure other than a refused password forgets what was learnt
    /// about the device, so the next read probes again (a new address, a firmware update, another device).
    private func using<T: Sendable>(_ account: SmartHomeAccount, _ body: (Connection) async throws -> T) async throws -> T {
        do {
            return try await body(try await connection(for: account))
        } catch {
            let failure = Self.sanitized(error)
            if failure is SmartHomeFailure, failure as? SmartHomeFailure != .invalidCredentials, failure as? SmartHomeFailure != .locked {
                await Self.client.invalidate(account.key)
            }
            throw failure
        }
    }

    private static func remember(_ info: ShellyDeviceInfo, for key: SmartHomeAccountKey) {
        generations.withLock { $0[key] = info.generation }
    }

    /// Cancellation stays cancellation; everything else becomes a `SmartHomeFailure` carrying no network text.
    fileprivate static func sanitized(_ error: Error) -> Error { SmartHomeHTTP.sanitized(error) }

    // MARK: WebSocket

    /// Keeps `ws://<host>/rpc` open: subscribes, answers the authentication challenge, pings every 30 s and
    /// reports changes until the socket closes, the task is cancelled or the device refuses.
    private static func watch(_ connection: Connection, ids: Set<SmartDeviceID>,
                              yield: @escaping @Sendable (SmartDeviceUpdate) -> Void) async throws {
        let socket = try client.socketHTTP.webSocket(ShellyAPI.webSocketURL(base: connection.base).map { URLRequest(url: $0) })
        socket.resume()
        try await withTaskCancellationHandler {
            var channel = ShellyRPCChannel(info: connection.info, accountID: connection.key.accountID,
                                           credential: connection.credential, watched: ids)
            let pinger = Task {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(30))
                    try await ping(socket)
                }
            }
            defer {
                pinger.cancel()
                socket.cancel(with: .goingAway, reason: nil)
            }
            for frame in channel.start() { try await socket.send(.string(String(decoding: frame, as: UTF8.self))) }
            var announced = false
            while true {
                let message = try await socket.receive()
                let data: Data = switch message {
                case .string(let text): Data(text.utf8)
                case .data(let data): data
                @unknown default: Data()
                }
                let output = channel.receive(data)
                for frame in output.send { try await socket.send(.string(String(decoding: frame, as: UTF8.self))) }
                if let failure = output.failure { throw failure }
                if !output.updates.isEmpty, !announced {
                    // Open and answering (authenticated when it must be): the store stops polling.
                    announced = true
                    yield(.connected)
                }
                for update in output.updates { yield(update) }
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }

    /// A ping that fails (no pong) closes the socket, which ends the receive loop.
    private static func ping(_ socket: URLSessionWebSocketTask) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            socket.sendPing { error in
                if let error {
                    socket.cancel(with: .abnormalClosure, reason: nil)
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }
}

/// What Nova learnt about each device this session (its `/shelly` answer, its configuration, the last digest
/// challenge) and the requests that use it. Holds no password: credentials come with each connection.
private actor ShellyClient {
    /// Non-2xx answers come back with their headers (`SmartHomeHTTP.response`): a digest challenge is a 401.
    let http = SmartHomeHTTP(policy: SmartHomeHTTP.Policy(maximumBytes: 1_000_000))
    /// The `/rpc` WebSocket stays open for hours; a quiet socket is kept alive by the 30 s ping.
    let socketHTTP = SmartHomeHTTP(policy: SmartHomeHTTP.Policy(maximumBytes: 1_000_000, requestTimeout: 90,
                                                                  resourceTimeout: 24 * 3_600))
    /// Names and modes change rarely; configuration is read again after this long.
    private static let configurationLifetime: TimeInterval = 300

    private var infos: [SmartHomeAccountKey: (base: URL, info: ShellyDeviceInfo)] = [:]
    private var configurations: [SmartHomeAccountKey: (data: Data, read: Date)] = [:]
    /// The last digest challenge per device and the nonce count used with it.
    private var challenges: [URL: (challenge: ShellyDigestChallenge, nc: Int)] = [:]

    func probe(_ base: URL) async throws -> ShellyDeviceInfo {
        let answer = try await http.response(ShellyAPI.infoRequest(base: base))
        if let failure = SmartHomeFailure.status(answer.status) { throw failure }
        return try ShellyAPI.info(answer.body)
    }

    /// The device's `/shelly` answer, probed once per address; a different device there reads as not found.
    func info(for key: SmartHomeAccountKey, base: URL) async throws -> ShellyDeviceInfo {
        if let known = infos[key], known.base == base { return known.info }
        let info = try await probe(base)
        guard info.accountID == key.accountID else { throw SmartHomeFailure.notFound }
        infos[key] = (base, info)
        return info
    }

    func remember(_ info: ShellyDeviceInfo, base: URL, for key: SmartHomeAccountKey) {
        infos[key] = (base, info)
        configurations[key] = nil
    }

    func invalidate(_ key: SmartHomeAccountKey) {
        if let base = infos[key]?.base { challenges[base] = nil }
        infos[key] = nil
        configurations[key] = nil
    }

    func forgetAuthentication() { challenges.removeAll() }

    fileprivate func cachedConfiguration(_ connection: ShellyProvider.Connection,
                                         read: @Sendable () async throws -> Data) async throws -> Data {
        if let cached = configurations[connection.key], Date().timeIntervalSince(cached.read) < Self.configurationLifetime {
            return cached.data
        }
        let data = try await read()
        configurations[connection.key] = (data, Date())
        return data
    }

    fileprivate func rpc(_ call: ShellyRPCCall, _ connection: ShellyProvider.Connection) async throws -> Data {
        try await send(ShellyAPI.rpcRequest(base: connection.base, call: call), connection)
    }

    fileprivate func gen1(_ call: ShellyGen1Call, _ connection: ShellyProvider.Connection) async throws -> Data {
        guard let request = ShellyAPI.gen1Request(base: connection.base, call: call) else { throw SmartHomeFailure.notConfigured }
        return try await send(request, connection)
    }

    /// Sends with the device's authentication: basic on Gen1; on Gen2+ the last digest challenge (if any) is
    /// answered up front, and a 401 carrying a fresh challenge is answered once more.
    private func send(_ request: URLRequest, _ connection: ShellyProvider.Connection) async throws -> Data {
        var request = request
        guard let credential = connection.credential else { return try check(await http.response(request), rpc: connection.info.usesRPC) }
        guard connection.info.usesRPC else {
            request.setValue(ShellyDigest.basicAuthorization(username: credential.username, password: credential.password),
                             forHTTPHeaderField: "Authorization")
            return try check(await http.response(request), rpc: false)
        }
        if authorize(&request, base: connection.base, credential: credential) {
            let answer = try await http.response(request)
            guard answer.status == 401 else { return try check(answer, rpc: true) }
            return try await answerChallenge(answer, request: request, connection: connection, credential: credential)
        }
        let answer = try await http.response(request)
        guard answer.status == 401 else { return try check(answer, rpc: true) }
        return try await answerChallenge(answer, request: request, connection: connection, credential: credential)
    }

    private func answerChallenge(_ response: SmartHomeHTTP.Response, request: URLRequest, connection: ShellyProvider.Connection,
                                 credential: ShellyCredential) async throws -> Data {
        guard let header = response.header("WWW-Authenticate"),
              let challenge = ShellyDigestChallenge(header: header) else { throw SmartHomeFailure.invalidCredentials }
        challenges[connection.base] = (challenge, 0)
        var request = request
        guard authorize(&request, base: connection.base, credential: credential) else { throw SmartHomeFailure.unsupported }
        let answer = try await http.response(request)
        if answer.status == 401 { challenges[connection.base] = nil }
        return try check(answer, rpc: true)
    }

    /// Adds a digest `Authorization` for the stored challenge; false when there is none (or its algorithm is unknown).
    private func authorize(_ request: inout URLRequest, base: URL, credential: ShellyCredential) -> Bool {
        guard var state = challenges[base] else { return false }
        state.nc += 1
        challenges[base] = state
        guard let header = ShellyDigest.authorization(state.challenge, method: request.httpMethod ?? "GET",
                                                      uri: ShellyAPI.digestURI(of: request.url), username: ShellyAPI.username,
                                                      password: credential.password, nc: state.nc,
                                                      cnonce: ShellyDigest.makeCnonce()) else { return false }
        request.setValue(header, forHTTPHeaderField: "Authorization")
        return true
    }

    /// The body of a 2xx answer; otherwise the RPC error it carries or the status' failure.
    private func check(_ answer: SmartHomeHTTP.Response, rpc: Bool) throws -> Data {
        guard let failure = SmartHomeFailure.status(answer.status) else { return answer.body }
        if rpc, answer.status != 401 {
            do { try ShellyAPI.checkRPCResponse(answer.body) } catch let error as SmartHomeFailure where error != .invalidResponse { throw error }
        }
        throw failure
    }
}
