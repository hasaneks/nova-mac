import Foundation

/// Elgato Key Light, Key Light Air, Ring Light and Light Strip over the accessory's local HTTP API (port 9123).
/// No auth and no secret; no push channel, so the store polls while a home surface is visible. Each accessory
/// is one connection keyed by its serial number, with one light device.
struct ElgatoProvider: SmartHomeProvider {
    static let id: SmartHomeProviderID = .elgato

    private let http = SmartHomeHTTP(policy: SmartHomeHTTP.Policy(maximumBytes: 64_000, requestTimeout: 5, resourceTimeout: 10))

    func candidate(from service: DiscoveredService) -> SmartHomeCandidate? { ElgatoAPI.candidate(from: service) }

    /// The user's Add is the consent: the accessory is asked who it is and that its light answers, then the
    /// connection is keyed by its serial number.
    func pair(_ candidate: SmartHomeCandidate, input: PairingInput) -> AsyncThrowingStream<PairingStep, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(.connecting)
                    guard let base = candidate.account(hasSecret: false).baseURL else { throw SmartHomeFailure.notConfigured }
                    let info = try ElgatoAccessoryInfo.parse(try await http.data(ElgatoAPI.accessoryInfoRequest(base: base)))
                    guard try !ElgatoLight.parse(try await http.data(ElgatoAPI.lightsRequest(base: base))).isEmpty,
                          let account = ElgatoAPI.account(for: candidate, info: info) else { throw SmartHomeFailure.invalidResponse }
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

    func info(_ account: SmartHomeAccount) async throws -> SmartHomeAccountInfo {
        let info = try await accessoryInfo(account)
        return SmartHomeAccountInfo(name: info.name, version: info.firmwareVersion)
    }

    /// The accessory and its first light, read together. Polling uses this too (the default `refresh`), so a
    /// name changed in Elgato's app shows and a Light Strip keeps its color control while in white mode.
    func devices(_ account: SmartHomeAccount) async throws -> [SmartDevice] {
        async let info = accessoryInfo(account)
        async let light = firstLight(account)
        let accessory = try await info
        return [SmartDevice(elgato: try await light, accountID: account.accountID, name: accessory.name ?? account.displayName,
                            isLightStrip: accessory.isLightStrip, updatedAt: Date())]
    }

    private func base(_ account: SmartHomeAccount) throws -> URL {
        guard let base = account.baseURL else { throw SmartHomeFailure.notConfigured }
        return base
    }

    private func accessoryInfo(_ account: SmartHomeAccount) async throws -> ElgatoAccessoryInfo {
        try ElgatoAccessoryInfo.parse(try await http.data(ElgatoAPI.accessoryInfoRequest(base: try base(account))))
    }

    private func firstLight(_ account: SmartHomeAccount) async throws -> ElgatoLight {
        guard let light = try ElgatoLight.parse(try await http.data(ElgatoAPI.lightsRequest(base: try base(account)))).first else {
            throw SmartHomeFailure.invalidResponse
        }
        return light
    }

    // MARK: Actions

    /// Elgato has no toggle of its own: the light is read first and the opposite sent.
    func perform(_ action: SmartAction, on id: SmartDeviceID, _ account: SmartHomeAccount) async throws {
        guard id.account == account.key, id.nativeID == ElgatoAPI.nativeID else { throw SmartHomeFailure.notFound }
        let currentlyOn = action == .toggle ? try await firstLight(account).isOn : false
        guard let update = ElgatoLightUpdate(action, currentlyOn: currentlyOn) else { throw SmartHomeFailure.unsupported }
        _ = try await http.data(ElgatoAPI.updateRequest(base: try base(account), update: update))
    }

    func placeholder(for id: SmartDeviceID) -> SmartDevice {
        SmartDevice(id: id, name: id.nativeID, kind: .light, capabilities: [.power, .brightness, .colorTemperature],
                    state: SmartDeviceState(reachable: false))
    }
}
