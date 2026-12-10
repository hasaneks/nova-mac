import Foundation

/// Nanoleaf panels through OpenAPI v1 on port 16021. Pairing waits for the user to hold the power button, then
/// keeps the auth token in the Keychain (`nanoleaf:<id>`). The panel is one light; its first 12 effects are
/// scenes. Live state comes from the panel's event stream.
///
/// The token is part of every URL path, so nothing here logs a request or a URL, and every error leaving this
/// file is a `SmartHomeFailure` (a raw `URLError` would carry the URL in its user info).
struct NanoleafProvider: SmartHomeProvider {
    static let id: SmartHomeProviderID = .nanoleaf

    private static let http = SmartHomeHTTP()
    /// The event stream stays open while a home surface is visible; the panel may stay quiet for minutes.
    private static let streamHTTP = SmartHomeHTTP(policy: SmartHomeHTTP.Policy(requestTimeout: 300, resourceTimeout: 6 * 3_600))

    func candidate(from service: DiscoveredService) -> SmartHomeCandidate? { NanoleafAPI.candidate(from: service) }

    /// Asks for a token once a second for 30 seconds while the user holds the power button (5–7 s), then saves it.
    func pair(_ candidate: SmartHomeCandidate, input: PairingInput) -> AsyncThrowingStream<PairingStep, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(.connecting)
                    let base = NanoleafAPI.baseURL(candidate.account(hasSecret: false))
                    let window = ButtonPairingWindow.nanoleaf
                    let clock = ContinuousClock()
                    let start = clock.now
                    var token: String?
                    while token == nil {
                        let elapsed = start.duration(to: clock.now)
                        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                        guard let remaining = window.remaining(after: seconds) else { throw SmartHomeFailure.pairingTimedOut }
                        continuation.yield(.waitingForButton(remaining: remaining))
                        let outcome: NanoleafAPI.PairingOutcome
                        do {
                            outcome = NanoleafAPI.pairingOutcome(body: try await Self.http.data(NanoleafAPI.pairingRequest(base: base)))
                        } catch let failure as SmartHomeFailure {
                            outcome = NanoleafAPI.pairingOutcome(failure: failure)
                        }
                        switch outcome {
                        case .token(let value): token = value
                        case .waitForButton: try await Task.sleep(for: .seconds(window.interval))
                        case .failed(let failure): throw failure
                        }
                    }
                    guard let token else { throw SmartHomeFailure.pairingTimedOut }
                    let info = try? await Self.read(base: base, token: token)
                    var account = candidate.account(hasSecret: true)
                    account.accountID = NanoleafAPI.pairedAccountID(candidate: candidate.accountID, info: info)
                    try await saveSecret(token, scope: secretScope(for: account.accountID))
                    continuation.yield(.paired(account))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.sanitized(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Secret

    func requiresSecret(_ account: SmartHomeAccount) -> Bool { true }

    func saveSecret(_ value: String, scope: String) async throws {
        guard NanoleafAPI.isValidToken(value) else { throw SmartHomeFailure.invalidCredentials }
        try await SmartHomeCredentialStore.shared.set(value, for: scope)
    }

    private func connection(_ account: SmartHomeAccount) async throws -> (base: URL, token: String) {
        guard let base = NanoleafAPI.baseURL(account) else { throw SmartHomeFailure.notConfigured }
        let token = try await SmartHomeCredentialStore.shared.value(for: secretScope(for: account.accountID))
        guard NanoleafAPI.isValidToken(token) else { throw SmartHomeFailure.notConfigured }
        return (base, token)
    }

    private static func read(base: URL?, token: String) async throws -> NanoleafAPI.Info {
        guard let info = NanoleafAPI.info(from: try await http.data(NanoleafAPI.infoRequest(base: base, token: token))) else {
            throw SmartHomeFailure.invalidResponse
        }
        return info
    }

    /// Anything but a `SmartHomeFailure` or a cancellation becomes `.unreachable`, so no URL travels on.
    private static func sanitized(_ error: Error) -> Error {
        switch error {
        case let failure as SmartHomeFailure: failure
        case is CancellationError: error
        default: SmartHomeFailure.unreachable
        }
    }

    // MARK: Reads

    func info(_ account: SmartHomeAccount) async throws -> SmartHomeAccountInfo {
        do {
            let (base, token) = try await connection(account)
            let info = try await Self.read(base: base, token: token)
            return SmartHomeAccountInfo(name: info.name, version: info.firmwareVersion)
        } catch {
            throw Self.sanitized(error)
        }
    }

    /// One read gives the light and its effects.
    func devices(_ account: SmartHomeAccount) async throws -> [SmartDevice] {
        do {
            let (base, token) = try await connection(account)
            return NanoleafAPI.devices(try await Self.read(base: base, token: token), accountID: account.accountID)
        } catch {
            throw Self.sanitized(error)
        }
    }

    /// The event stream (state and effects): opened first, then one full read as the snapshot, then each change
    /// applied to it. Effects carry no state of their own, so only the light changes.
    func updates(_ account: SmartHomeAccount, ids: Set<SmartDeviceID>) -> AsyncThrowingStream<SmartDeviceUpdate, Error>? {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (base, token) = try await connection(account)
                    let (bytes, _) = try await Self.streamHTTP.open(NanoleafAPI.eventsRequest(base: base, token: token))
                    let dataTask = bytes.task
                    try await withTaskCancellationHandler {
                        defer { dataTask.cancel() }
                        var info = try await Self.read(base: base, token: token)
                        continuation.yield(.connected)
                        continuation.yield(.snapshot(NanoleafAPI.devices(info, accountID: account.accountID)))
                        var parser = SSEParser(maximumBytes: NanoleafAPI.maximumEventBytes)
                        for try await byte in bytes {
                            guard let event = parser.feed(byte), let type = event.lastEventID.flatMap({ Int($0) }) else { continue }
                            let next = NanoleafAPI.applying(NanoleafAPI.events(from: event.data), type: type, to: info)
                            guard next != info else { continue }
                            info = next
                            continuation.yield(.changed(NanoleafAPI.light(info, accountID: account.accountID)))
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

    /// A toggle and a color temperature first read the panel: the API has no toggle, and its range clamps the value.
    func perform(_ action: SmartAction, on id: SmartDeviceID, _ account: SmartHomeAccount) async throws {
        do {
            let (base, token) = try await connection(account)
            var isOn: Bool?
            var range: ClosedRange<Int>?
            let action = action.clamped
            if id.nativeID == NanoleafAPI.lightID {
                switch action {
                case .toggle, .kelvin:
                    let info = try await Self.read(base: base, token: token)
                    isOn = info.isOn
                    range = info.kelvinRange
                default: break
                }
            }
            guard let request = NanoleafAPI.actionRequest(action, nativeID: id.nativeID, base: base, token: token,
                                                          isOn: isOn, kelvinRange: range) else {
                throw SmartHomeFailure.unsupported
            }
            _ = try await Self.http.data(request)
        } catch {
            throw Self.sanitized(error)
        }
    }

    func placeholder(for id: SmartDeviceID) -> SmartDevice {
        let isEffect = id.nativeID.hasPrefix(NanoleafAPI.effectPrefix)
        return SmartDevice(id: id, name: isEffect ? String(id.nativeID.dropFirst(NanoleafAPI.effectPrefix.count)) : "Nanoleaf",
                           kind: isEffect ? .scene : .light, state: SmartDeviceState(reachable: false))
    }

    /// Asks the panel to drop the token (best effort, it may be offline), then deletes it from the Keychain.
    func forget(_ account: SmartHomeAccount) async {
        if let (base, token) = try? await connection(account) {
            _ = try? await Self.http.data(NanoleafAPI.deleteTokenRequest(base: base, token: token))
        }
        await deleteSecret(scope: secretScope(for: account.accountID))
    }
}
