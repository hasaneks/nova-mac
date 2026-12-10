import Foundation

/// WLED over its JSON API, with live state from its WebSocket (`/ws`). No auth (the OTA password guards only
/// firmware updates) and no secret. Each WLED instance is one connection keyed by its MAC, with one light
/// device: power, brightness and the main segment's color. Effects, palettes and segments are left alone.
struct WLEDProvider: SmartHomeProvider {
    static let id: SmartHomeProviderID = .wled

    /// The WebSocket is pinged this often; a missing pong ends the stream so the store reconnects.
    static let pingInterval: Duration = .seconds(20)
    /// The first state must arrive this soon after opening the socket.
    static let connectTimeout: Duration = .seconds(10)

    private let http = SmartHomeHTTP(policy: SmartHomeHTTP.Policy(maximumBytes: 128_000, requestTimeout: 5, resourceTimeout: 10))

    func candidate(from service: DiscoveredService) -> SmartHomeCandidate? { WLEDAPI.candidate(from: service) }

    /// The user's Add is the consent: `/json/info` names the device and gives its MAC, and `/json/state` must answer.
    func pair(_ candidate: SmartHomeCandidate, input: PairingInput) -> AsyncThrowingStream<PairingStep, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(.connecting)
                    guard let base = candidate.account(hasSecret: false).baseURL else { throw SmartHomeFailure.notConfigured }
                    let info = try WLEDInfo.parse(try await http.data(WLEDAPI.infoRequest(base: base)))
                    _ = try WLEDState.parse(try await http.data(WLEDAPI.stateRequest(base: base)))
                    guard let account = WLEDAPI.account(for: candidate, info: info) else { throw SmartHomeFailure.invalidResponse }
                    continuation.yield(.paired(account))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: SmartHomeHTTP.sanitized(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: No secret

    func requiresSecret(_ account: SmartHomeAccount) -> Bool { false }

    func secretExists(scope: String) async -> Bool? { false }

    func saveSecret(_ value: String, scope: String) async throws { throw SmartHomeFailure.unsupported }

    func deleteSecret(scope: String) async {}

    func forget(_ account: SmartHomeAccount) async {}

    // MARK: Reads

    private func base(_ account: SmartHomeAccount) throws -> URL {
        guard let base = account.baseURL else { throw SmartHomeFailure.notConfigured }
        return base
    }

    func info(_ account: SmartHomeAccount) async throws -> SmartHomeAccountInfo {
        let info = try WLEDInfo.parse(try await http.data(WLEDAPI.infoRequest(base: try base(account))))
        return SmartHomeAccountInfo(name: info.displayName, version: info.version)
    }

    func devices(_ account: SmartHomeAccount) async throws -> [SmartDevice] {
        let base = try base(account)
        async let info = http.data(WLEDAPI.infoRequest(base: base))
        async let state = http.data(WLEDAPI.stateRequest(base: base))
        let name = try WLEDInfo.parse(try await info).displayName ?? account.displayName
        return [SmartDevice(wled: try WLEDState.parse(try await state), accountID: account.accountID, name: name, updatedAt: Date())]
    }

    /// Between pushes only the state is read; the name comes from the saved connection.
    func refresh(_ account: SmartHomeAccount, ids: [SmartDeviceID]) async throws -> [SmartDeviceID: SmartDevice] {
        guard ids.contains(where: { $0.account == account.key }) else { return [:] }
        let state = try WLEDState.parse(try await http.data(WLEDAPI.stateRequest(base: try base(account))))
        let device = SmartDevice(wled: state, accountID: account.accountID, name: account.displayName, updatedAt: Date())
        return [device.id: device]
    }

    // MARK: Push

    /// `ws://host/ws`: WLED sends `{"state","info"}` on connect and after every change. `.connected` and a
    /// `.snapshot` follow the first message, `.changed` every later one. Local hosts only.
    func updates(_ account: SmartHomeAccount, ids: Set<SmartDeviceID>) -> AsyncThrowingStream<SmartDeviceUpdate, Error>? {
        guard let base = account.baseURL, let url = WLEDAPI.webSocketURL(base: base),
              let host = url.host(percentEncoded: false), SmartHomeNetwork.isLocalNetworkHost(host) else { return nil }
        let accountID = account.accountID, savedName = account.displayName
        return AsyncThrowingStream { continuation in
            let socket = WLEDSocket(url: url)
            let task = Task {
                let watchdog = Task {
                    try await Task.sleep(for: Self.connectTimeout)
                    socket.close()
                }
                let pinger = Task {
                    while !Task.isCancelled {
                        try await Task.sleep(for: Self.pingInterval)
                        guard await socket.ping() else { socket.close(); return }
                    }
                }
                defer { watchdog.cancel(); pinger.cancel(); socket.close() }
                do {
                    var opened = false
                    while !Task.isCancelled {
                        guard let message = WLEDMessage.parse(try await socket.receive()) else { continue }
                        let name = message.info?.displayName ?? savedName
                        let device = SmartDevice(wled: message.state, accountID: accountID, name: name, updatedAt: Date())
                        if opened {
                            continuation.yield(.changed(device))
                        } else {
                            opened = true
                            watchdog.cancel()
                            continuation.yield(.connected)
                            continuation.yield(.snapshot([device]))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Task.isCancelled ? CancellationError() : SmartHomeFailure.unreachable)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
                socket.close()
            }
        }
    }

    // MARK: Actions

    /// One `POST /json/state`. Colors go out as `[r,g,b,0]`: the white channel is cleared on RGBW strips so
    /// the color shows as picked, and an RGB strip ignores it.
    func perform(_ action: SmartAction, on id: SmartDeviceID, _ account: SmartHomeAccount) async throws {
        guard id.account == account.key, id.nativeID == WLEDAPI.nativeID else { throw SmartHomeFailure.notFound }
        guard let command = WLEDCommand(action, rgbw: true) else { throw SmartHomeFailure.unsupported }
        _ = try await http.data(WLEDAPI.updateRequest(base: try base(account), command: command))
    }

    var confirmationDelay: Duration { .milliseconds(200) }

    func placeholder(for id: SmartDeviceID) -> SmartDevice {
        SmartDevice(id: id, name: id.nativeID, kind: .light, capabilities: [.power, .brightness, .color],
                    state: SmartDeviceState(reachable: false))
    }
}

/// One WebSocket to a WLED device on its own ephemeral session: no cookies, cache or credentials, redirects
/// refused, messages capped. Nothing here logs.
private struct WLEDSocket: Sendable {
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    init(url: URL) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        // Longer than the ping interval, so an idle but healthy socket is never timed out.
        configuration.timeoutIntervalForRequest = 60
        session = URLSession(configuration: configuration, delegate: RedirectRefusal(), delegateQueue: nil)
        task = session.webSocketTask(with: url)
        task.maximumMessageSize = WLEDAPI.maximumMessageBytes
        task.resume()
    }

    /// The next message as bytes; throws once the socket closes or fails.
    func receive() async throws -> Data {
        switch try await task.receive() {
        case .string(let text): return Data(text.utf8)
        case .data(let data): return data
        @unknown default: return Data()
        }
    }

    /// Whether a pong came back.
    func ping() async -> Bool {
        await withCheckedContinuation { continuation in
            task.sendPing { error in continuation.resume(returning: error == nil) }
        }
    }

    /// Closes the socket and releases the session (and its delegate); safe to call more than once.
    func close() {
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }

    private final class RedirectRefusal: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(SmartHomeRedirectPolicy.follow(request, from: task.originalRequest))
        }
    }
}
