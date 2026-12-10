import Foundation

/// One smart home ecosystem on the local network. A provider is a stateless value: it classifies discovered
/// services, pairs, keeps its secrets in the Keychain and turns its API into `SmartDevice`s and back. All state
/// (accounts, cache, schedule, optimism) lives in `SmartHomeStore`, which calls a provider only while a home
/// surface is visible and the user has Pro.
///
/// Adding a provider:
/// 1. Pure request builders and parsers in `NovaCore/<Vendor>API.swift`, with tests.
/// 2. A `struct <Vendor>Provider: SmartHomeProvider` in `Home/Providers/`, using `SmartHomeHTTP` (local hosts only).
/// 3. Add it to `SmartHomeProviders.builtIn`; its `SmartHomeProviderID` already lists its Bonjour types.
protocol SmartHomeProvider: Sendable {
    static var id: SmartHomeProviderID { get }
    /// The Bonjour types this provider classifies; `Info-Additions.plist` must list them.
    static var bonjourTypes: [String] { get }

    /// The device or bridge behind a discovered service, or nil when it is not this provider's.
    func candidate(from service: DiscoveredService) -> SmartHomeCandidate?
    /// Pairs with `candidate` after the user's explicit Connect: steps while waiting for a button or a secret,
    /// then `.paired` with the secret already saved; throws a `SmartHomeFailure`.
    func pair(_ candidate: SmartHomeCandidate, input: PairingInput) -> AsyncThrowingStream<PairingStep, Error>

    // MARK: Secrets

    /// The Keychain account a connection's secret lives under; `<provider>:<accountID>` unless the provider keeps
    /// one secret for all its connections.
    func secretScope(for accountID: String) -> String
    /// Whether reads need a stored secret first.
    func requiresSecret(_ account: SmartHomeAccount) -> Bool
    /// Whether a secret is stored, without reading it; nil while the keychain is locked.
    func secretExists(scope: String) async -> Bool?
    /// Validates and stores a secret; `.invalidCredentials` when it cannot be one, `.locked`, or a write failure.
    func saveSecret(_ value: String, scope: String) async throws
    func deleteSecret(scope: String) async

    // MARK: Reading and acting

    /// Checks the connection with its secret (Test) and says what it is.
    func info(_ account: SmartHomeAccount) async throws -> SmartHomeAccountInfo
    /// Every device the connection offers, for the favorites picker.
    func devices(_ account: SmartHomeAccount) async throws -> [SmartDevice]
    /// Just these devices, as cheaply as the API allows. A device missing from the result is gone (shown as
    /// unavailable); any failure fails the whole read.
    func refresh(_ account: SmartHomeAccount, ids: [SmartDeviceID]) async throws -> [SmartDeviceID: SmartDevice]
    /// A push channel (SSE, WebSocket) for these devices, or nil when the provider only polls. The stream sends
    /// `.connected` once open; while it runs the store does not poll. It ends or throws when the channel drops.
    func updates(_ account: SmartHomeAccount, ids: Set<SmartDeviceID>) -> AsyncThrowingStream<SmartDeviceUpdate, Error>?
    /// Sends `action`; the store has already checked `SmartAction.isAllowed(on:)` against the shown state.
    func perform(_ action: SmartAction, on id: SmartDeviceID, _ account: SmartHomeAccount) async throws
    /// How long after an action the device is read back; cloud-backed devices report late.
    var confirmationDelay: Duration { get }
    /// A favorite the provider did not report, shown as unavailable.
    func placeholder(for id: SmartDeviceID) -> SmartDevice
    /// Removes what the provider stored for the connection (its secret).
    func forget(_ account: SmartHomeAccount) async
}

extension SmartHomeProvider {
    static var bonjourTypes: [String] { id.bonjourTypes }
    var providerID: SmartHomeProviderID { Self.id }

    func secretScope(for accountID: String) -> String {
        SmartHomeAccountKey(provider: Self.id, accountID: accountID).description
    }

    func requiresSecret(_ account: SmartHomeAccount) -> Bool { account.hasSecret }

    func secretExists(scope: String) async -> Bool? { await SmartHomeCredentialStore.shared.exists(scope) }

    func saveSecret(_ value: String, scope: String) async throws { try await SmartHomeCredentialStore.shared.set(value, for: scope) }

    func deleteSecret(scope: String) async { await SmartHomeCredentialStore.shared.delete(scope) }

    func refresh(_ account: SmartHomeAccount, ids: [SmartDeviceID]) async throws -> [SmartDeviceID: SmartDevice] {
        let wanted = Set(ids)
        return Dictionary(try await devices(account).filter { wanted.contains($0.id) }.map { ($0.id, $0) },
                          uniquingKeysWith: { first, _ in first })
    }

    func updates(_ account: SmartHomeAccount, ids: Set<SmartDeviceID>) -> AsyncThrowingStream<SmartDeviceUpdate, Error>? { nil }

    var confirmationDelay: Duration { .milliseconds(300) }

    func placeholder(for id: SmartDeviceID) -> SmartDevice {
        SmartDevice(id: id, name: id.nativeID, kind: .sensor, state: SmartDeviceState(reachable: false))
    }

    func forget(_ account: SmartHomeAccount) async { await deleteSecret(scope: secretScope(for: account.accountID)) }
}

/// The providers Nova ships; `SmartHomeStore` registers each one at launch.
enum SmartHomeProviders {
    static let builtIn: [any SmartHomeProvider] = [
        HomeAssistantProvider(),
        HueProvider(),
        ShellyProvider(),
        ElgatoProvider(),
        WLEDProvider(),
        NanoleafProvider(),
        ESPHomeProvider(),
    ]
}
