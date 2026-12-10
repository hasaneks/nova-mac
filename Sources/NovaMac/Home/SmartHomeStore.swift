import AppKit
import Foundation
import Observation
import SwiftUI

/// State of the smart home tab, widgets and settings across providers: saved connections and favorites, the
/// devices read so far, the state expected right after a tap, and per-connection failures and backoff.
///
/// Reads run only while a home surface is on screen (`smartHomeVisibility`) or a native widget is placed
/// (`setNativeWidgetPlaced`), and only with Pro: every 10 seconds with the notch tab open, every 30 with only
/// widgets, 60 for a placed native widget, waiting longer after failures. A connection with a live push channel
/// is not polled. With nothing visible no timer, request or Keychain read runs. Without Pro nothing is sent and
/// nothing saved is deleted; it all comes back with Pro.
@MainActor @Observable final class SmartHomeStore {
    static let shared = SmartHomeStore()
    static let settingsKey = "NovaSmartHomeSettings"
    /// Saved before multiple providers; read once for the migration, never written.
    static let legacySettingsKey = "NovaHomeAssistantSettings"
    static let legacyPendingHostKey = "NovaHomeAssistantPendingHost"

    enum TestResult: Equatable { case running, connected, locked, failed(SmartHomeFailure) }
    enum SecretSaveResult: Equatable { case saved, invalid, failed }
    enum SecretState: Equatable { case saved, missing, locked }

    struct AccountStatus: Equatable {
        /// The last read failed this way; cleared by the next successful read.
        var failure: SmartHomeFailure?
        /// The keychain was locked at the last read.
        var locked = false
        /// A read succeeded since the address or secret last changed.
        var loaded = false
        /// The full device list was read since the address or secret last changed.
        var catalogLoaded = false
        var refreshing = false
        /// A push channel is open; nothing polls.
        var pushLive = false
        var info: SmartHomeAccountInfo?
        var testResult: TestResult?
    }

    /// What a home surface shows instead of tiles, in order of precedence.
    enum Availability: Equatable {
        case notConfigured
        case awaitingVerification
        case noFavorites
        case failed(SmartHomeFailure, SmartHomeProviderID)
        case loading(keychainLocked: Bool)
        case ready
    }

    private(set) var settings: SmartHomeSettings
    /// Every device read so far: full lists when loaded, refreshed favorites on each poll.
    private(set) var devices: [SmartDeviceID: SmartDevice] = [:]
    /// Per connection, the last full list sorted by name, for the favorites picker.
    private(set) var catalogs: [SmartHomeAccountKey: [SmartDevice]] = [:]
    private(set) var statuses: [SmartHomeAccountKey: AccountStatus] = [:]
    /// Per secret scope; absent until looked up.
    private(set) var secrets: [String: SecretState] = [:]
    private(set) var queue = SmartActionQueue()
    /// A failed action, shown briefly on the tile.
    private(set) var actionFailure: (id: SmartDeviceID, failure: SmartHomeFailure)?
    /// The favorite whose detail strip is open under the notch grid; not saved.
    var detailDeviceID: SmartDeviceID?
    /// Bumped by every change a home surface or a widget snapshot shows; observe it to write snapshots.
    private(set) var revision = 0

    @ObservationIgnored private var providers: [SmartHomeProviderID: any SmartHomeProvider] = [:]
    @ObservationIgnored private var surfaces: [UUID: SmartPollSchedule.Surface] = [:]
    @ObservationIgnored private var nativeWidgetPlaced = false
    @ObservationIgnored private var loops: [SmartHomeAccountKey: (id: UUID, task: Task<Void, Never>)] = [:]
    /// The running push channel per connection, with an ID so a finished channel never clears its successor.
    @ObservationIgnored private var pushes: [SmartHomeAccountKey: (id: UUID, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private var pushStates: [SmartHomeAccountKey: SmartPushState] = [:]
    /// Between `willSleep` and the wake: push channels stay closed.
    @ObservationIgnored private var asleep = false
    @ObservationIgnored private var inFlight: [SmartHomeAccountKey: (task: Task<Void, Never>, full: Bool)] = [:]
    /// Bumped by a new address or secret: answers from older reads are dropped.
    @ObservationIgnored private var generations: [SmartHomeAccountKey: Int] = [:]
    @ObservationIgnored private var failures: [SmartHomeAccountKey: Int] = [:]
    @ObservationIgnored private var lastAttempt: [SmartHomeAccountKey: Date] = [:]
    @ObservationIgnored private var running = false
    @ObservationIgnored private var gallery = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, providers: [any SmartHomeProvider] = SmartHomeProviders.builtIn) {
        self.defaults = defaults
        let current = defaults.data(forKey: Self.settingsKey)
        let legacy = defaults.data(forKey: Self.legacySettingsKey)
        settings = SmartHomeSettings.load(current: current, legacyHomeAssistant: legacy,
                                          legacyPendingHost: defaults.string(forKey: Self.legacyPendingHostKey))
        for provider in providers { register(provider) }
        // The migration runs once: from now on the new key is read.
        if current == nil, legacy != nil { persist() }
    }

    // MARK: Providers

    /// Makes a provider's connections readable; one per provider ID, a later one replaces an earlier one.
    func register(_ provider: any SmartHomeProvider) {
        providers[provider.providerID] = provider
    }

    func provider(_ id: SmartHomeProviderID) -> (any SmartHomeProvider)? { providers[id] }

    /// Network and Keychain reads may run: started and not a gallery fixture.
    private var canNetwork: Bool { running && !gallery }

    // MARK: Reading the state

    func account(_ key: SmartHomeAccountKey) -> SmartHomeAccount? { settings.account(key) }

    func status(_ key: SmartHomeAccountKey) -> AccountStatus { statuses[key] ?? AccountStatus() }

    func catalog(for key: SmartHomeAccountKey) -> [SmartDevice] { catalogs[key] ?? [] }

    func secretScope(for account: SmartHomeAccount) -> String? {
        provider(account.provider)?.secretScope(for: account.accountID)
    }

    func secretState(for account: SmartHomeAccount) -> SecretState? {
        secretScope(for: account).flatMap { secrets[$0] }
    }

    func secretState(scope: String) -> SecretState? { secrets[scope] }

    /// An address, and its secret when the provider needs one.
    func isConfigured(_ account: SmartHomeAccount) -> Bool {
        guard let provider = provider(account.provider), account.baseURL != nil else { return false }
        return !provider.requiresSecret(account) || secretState(for: account) == .saved
    }

    /// Configured and not waiting for Test on a new address: reads and taps may send the secret.
    func canRead(_ key: SmartHomeAccountKey) -> Bool {
        guard let account = account(key) else { return false }
        return isConfigured(account) && !account.awaitingVerification
    }

    /// A connection whose secret is known to be missing does not count as set up.
    private func isUsable(_ account: SmartHomeAccount) -> Bool {
        guard let provider = provider(account.provider), account.baseURL != nil else { return false }
        return !(provider.requiresSecret(account) && secretState(for: account) == .missing)
    }

    /// The device as shown: the expected state right after a tap, otherwise the last read.
    func device(_ id: SmartDeviceID) -> SmartDevice? { queue.shown(id) ?? devices[id] }

    func placeholder(_ id: SmartDeviceID) -> SmartDevice {
        provider(id.provider)?.placeholder(for: id)
            ?? SmartDevice(id: id, name: id.nativeID, kind: .sensor, state: SmartDeviceState(reachable: false))
    }

    /// Favorites in order. A favorite missing from a successful read, or from a connection whose read failed while
    /// another connection shows tiles, shows as unavailable, never as off.
    var favoriteDevices: [SmartDevice] {
        settings.activeFavorites.compactMap { id in
            let status = status(id.account)
            return device(id) ?? (status.loaded || status.failure != nil || status.locked ? placeholder(id) : nil)
        }
    }

    /// Each readable connection's last read, for stale badges and the full error card.
    var accountHealth: [SmartAccountHealth] {
        settings.accounts.filter { isUsable($0) && !$0.awaitingVerification }.map { account in
            let status = status(account.key)
            return SmartAccountHealth(key: account.key, loaded: status.loaded, failed: status.failure != nil || status.locked)
        }
    }

    /// Connections whose shown tiles carry a stale badge: failed while another shown connection is live.
    func staleAccounts(shown devices: [SmartDevice]) -> Set<SmartHomeAccountKey> {
        SmartHomeSurface.staleAccounts(shown: devices, health: accountHealth)
    }

    /// Why this connection's last read failed.
    func accountFailure(_ key: SmartHomeAccountKey) -> SmartHomeFailure? {
        let status = status(key)
        return status.failure ?? (status.locked ? .locked : nil)
    }

    /// A call to this device is running.
    func isBusy(_ id: SmartDeviceID) -> Bool { queue.isRunning(id) }

    func failure(for id: SmartDeviceID) -> SmartHomeFailure? {
        guard let actionFailure, actionFailure.id == id else { return nil }
        return actionFailure.failure
    }

    /// The keychain was locked at a secret lookup or a read.
    var keychainLocked: Bool {
        settings.accounts.contains { status($0.key).locked || secretState(for: $0) == .locked }
    }

    /// The first failed read among the connections, with its provider for wording.
    var latestFailure: (failure: SmartHomeFailure, provider: SmartHomeProviderID)? {
        for account in settings.accounts {
            if let failure = status(account.key).failure { return (failure, account.provider) }
        }
        return nil
    }

    /// The truthful reason no tiles are shown, or `.ready`.
    var availability: Availability {
        let usable = settings.accounts.filter(isUsable)
        guard !usable.isEmpty else { return .notConfigured }
        if usable.allSatisfy(\.awaitingVerification) { return .awaitingVerification }
        let keys = Set(usable.map(\.key))
        guard settings.activeFavorites.contains(where: { keys.contains($0.account) }) else { return .noFavorites }
        // A full error only when every connection failed without data; otherwise the others' tiles stay live.
        if SmartHomeSurface.allFailed(accountHealth),
           let failed = usable.first(where: { status($0.key).failure != nil }), let failure = status(failed.key).failure {
            return .failed(failure, failed.provider)
        }
        if favoriteDevices.isEmpty { return .loading(keychainLocked: keychainLocked) }
        return .ready
    }

    // MARK: Lifecycle

    func start(store _: AppStore) {
        guard !running else { return }
        running = true
        let center = NSWorkspace.shared.notificationCenter
        // After a locked keychain or sleep, look secrets up again and reopen connections once the session is back.
        observers = [NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.didWakeNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.sessionDidResume() }
            }
        }
        // Push channels close before sleep; the wake above reopens them.
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                // No channel reopens between now and the sleep; the wake clears it.
                self?.asleep = true
                self?.stopPushes()
            }
        })
        if hasDemand { restartLoops() }
    }

    func stop() {
        running = false
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        stopLoops()
        for (key, flight) in inFlight {
            flight.task.cancel()
            updateStatus(key) { $0.refreshing = false }
        }
        inFlight = [:]
    }

    /// A home surface came on screen: read now if due, then on the cadence of the most prominent surface.
    func surfaceAppeared(_ id: UUID, surface: SmartPollSchedule.Surface) {
        let notchWasVisible = surfaces.values.contains(.notch)
        surfaces[id] = surface
        if surface == .notch && !notchWasVisible { restartLoops() } else { startMissingLoops() }
    }

    func surfaceDisappeared(_ id: UUID) {
        surfaces[id] = nil
        if !hasDemand { stopLoops() }
    }

    /// A WidgetKit home widget is placed: keep favorites current in the background (60 s, or push).
    func setNativeWidgetPlaced(_ placed: Bool) {
        guard placed != nativeWidgetPlaced else { return }
        nativeWidgetPlaced = placed
        if placed { startMissingLoops() } else if !hasDemand { stopLoops() }
    }

    private var hasDemand: Bool { !surfaces.isEmpty || nativeWidgetPlaced }

    private var pollBase: TimeInterval {
        let active = Array(surfaces.values) + (nativeWidgetPlaced ? [.nativeWidget] : [])
        return SmartPollSchedule.base(for: active) ?? SmartPollSchedule.widgetInterval
    }

    private func restartLoops() {
        for key in loops.keys where settings.account(key) == nil { cancelLoop(key) }
        for account in settings.accounts { restartLoop(account.key) }
    }

    private func startMissingLoops() {
        for account in settings.accounts where loops[account.key] == nil { restartLoop(account.key) }
    }

    private func stopLoops() {
        for key in loops.keys { cancelLoop(key) }
        stopPushes()
    }

    private func cancelLoop(_ key: SmartHomeAccountKey) {
        loops[key]?.task.cancel()
        loops[key] = nil
    }

    private func restartLoop(_ key: SmartHomeAccountKey) {
        cancelLoop(key)
        guard canNetwork, hasDemand, settings.account(key) != nil, provider(key.provider) != nil else { return }
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            await self?.loadSecretStateIfNeeded(key)
            while !Task.isCancelled {
                guard let self else { return }
                guard self.canNetwork, self.canRead(key), !self.settings.favorites.ids(for: key).isEmpty else {
                    // Nothing to read: drop the finished task so the next surface, secret or favorite restarts it.
                    if self.loops[key]?.id == id { self.loops[key] = nil }
                    self.stopPush(key)
                    return
                }
                self.startPushIfDue(key)
                let base = self.pollBase
                guard let interval = SmartPollSchedule.pollInterval(pushLive: self.status(key).pushLive,
                                                                    failures: self.failures[key] ?? 0, base: base) else {
                    // A live push channel keeps the devices current; look again later in case it dropped.
                    do { try await Task.sleep(for: .seconds(base)) } catch { return }
                    continue
                }
                let elapsed = self.lastAttempt[key].map { Date().timeIntervalSince($0) } ?? .infinity
                if elapsed < 0 || elapsed >= interval {
                    await self.read(key)
                    continue
                }
                do { try await Task.sleep(for: .seconds(max(1, interval - elapsed))) } catch { return }
            }
        }
        loops[key] = (id, task)
    }

    /// The session became active or the Mac woke: a locked keychain may be open now, and push channels reopen.
    private func sessionDidResume() {
        guard running, !gallery else { return }
        asleep = false
        let waiting = settings.accounts.filter { account in
            let secret = secretState(for: account)
            return secret == nil || secret == .locked || status(account.key).locked
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            for account in waiting {
                if self.status(account.key).locked { self.lastAttempt[account.key] = nil }
                await self.loadSecretStateIfNeeded(account.key)
            }
            // Channels closed for sleep reopen now, without waiting out an earlier backoff; a loop asleep behind
            // a live channel wakes up instead of after its full interval.
            for key in self.pushStates.keys { self.pushStates[key]?.resumed() }
            if self.hasDemand { self.restartLoops() }
        }
    }

    // MARK: Push

    private func startPushIfDue(_ key: SmartHomeAccountKey) {
        guard !asleep, pushes[key] == nil, let account = account(key), let provider = provider(key.provider),
              (pushStates[key] ?? SmartPushState()).canStart(now: Date()),
              let stream = provider.updates(account, ids: Set(settings.favorites.ids(for: key))) else { return }
        let started = generation(key)
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            var failure: SmartHomeFailure?
            do {
                for try await update in stream {
                    guard let self, self.generation(key) == started, self.pushes[key]?.id == id else { return }
                    self.apply(update, for: key)
                }
            } catch let error as SmartHomeFailure {
                failure = error
            } catch {}
            // Stopped by Nova (`stopPush` already cleared it) or replaced: nothing more to do.
            guard let self, self.generation(key) == started, self.pushes[key]?.id == id, !Task.isCancelled else { return }
            self.pushes[key] = nil
            self.pushStates[key, default: SmartPushState()].ended(failure: failure, now: Date())
            self.updateStatus(key) { status in
                status.pushLive = false
                // A token refused over the channel shows like a refused poll; other drops just resume polling.
                if failure == .invalidCredentials { status.failure = failure }
            }
            if failure == .invalidCredentials { self.failures[key, default: 0] += 1 }
            self.bump()
            // Poll at once (when due) rather than after the interval the loop slept for while the channel was live.
            if self.loops[key] != nil { self.restartLoop(key) }
        }
        pushes[key] = (id, task)
    }

    private func apply(_ update: SmartDeviceUpdate, for key: SmartHomeAccountKey) {
        switch update {
        case .connected:
            updateStatus(key) { $0.pushLive = true; $0.failure = nil }
            pushStates[key, default: SmartPushState()].connected()
            failures[key] = 0
        case .snapshot(let list):
            for device in list where device.id.account == key { store(device) }
            updateStatus(key) { $0.loaded = true; $0.failure = nil; $0.locked = false }
        case .changed(let device):
            guard device.id.account == key else { return }
            store(device)
        case .removed(let id):
            guard id.account == key else { return }
            devices[id] = nil
        }
        queue.settle { self.devices[$0] }
        bump()
    }

    /// Closes the connection's channel (its socket or stream with it); the next one opens without backoff.
    private func stopPush(_ key: SmartHomeAccountKey) {
        pushes[key]?.task.cancel()
        pushes[key] = nil
        pushStates[key]?.stopped()
        if status(key).pushLive { updateStatus(key) { $0.pushLive = false } }
    }

    private func stopPushes() {
        for key in pushes.keys { stopPush(key) }
    }

    // MARK: Settings

    func updateSettings(_ change: (inout SmartHomeSettings) -> Void) {
        var copy = settings
        change(&copy)
        guard copy != settings else { return }
        let before = settings.favorites
        settings = copy
        persist()
        if before != copy.favorites {
            // Push channels watch the favorites they opened with; the loop reopens them with the new set.
            let keys = Set(before.ids.map(\.account)).union(copy.favorites.ids.map(\.account))
            for key in keys where before.ids(for: key) != copy.favorites.ids(for: key) { stopPush(key) }
        }
        if hasDemand { startMissingLoops() }
        bump()
    }

    private func persist() {
        guard !gallery, let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.settingsKey)
    }

    func toggleFavorite(_ id: SmartDeviceID) {
        updateSettings { $0.favorites.toggle(id) }
    }

    func moveFavorites(from source: IndexSet, to destination: Int) {
        updateSettings { $0.favorites.move(fromOffsets: source, toOffset: destination) }
    }

    /// Adds or updates a connection. A new address forgets what was read from the old one.
    func upsertAccount(_ account: SmartHomeAccount) {
        let previous = settings.account(account.key)
        updateSettings { $0.upsert(account) }
        if previous?.baseURL != account.baseURL { resetAccount(account.key) }
        else if loops[account.key] == nil, hasDemand { restartLoop(account.key) }
    }

    /// Saves a connection a provider just paired (its secret, if any, is already in the Keychain and was just
    /// checked against the device, so it is not waiting for Test). Nova talks to one Home Assistant: a new one
    /// takes the place of the saved one and keeps its favorites.
    @discardableResult func addPaired(_ paired: SmartHomeAccount) -> SmartHomeAccount {
        var account = paired
        account.awaitingVerification = false
        if account.provider == .homeAssistant, let current = settings.accounts(of: .homeAssistant).first, current.key != account.key {
            account.accountID = current.accountID
            account.addedAt = current.addedAt
        } else if let current = settings.account(account.key) {
            account.addedAt = current.addedAt
        }
        if account.hasSecret, let provider = provider(account.provider) {
            secrets[provider.secretScope(for: account.accountID)] = .saved
        }
        updateSettings { $0.upsert(account) }
        resetAccount(account.key)
        return account
    }

    /// Removes a connection. Its favorites and secret stay unless `forget`, so the same server added back finds them;
    /// `forget` also deletes its Keychain item and favorites.
    func removeAccount(_ key: SmartHomeAccountKey, forget: Bool = false) {
        guard let account = settings.account(key) else { return }
        updateSettings { $0.remove(key, favorites: forget) }
        resetAccount(key)
        cancelLoop(key)
        guard forget, !gallery, let provider = provider(key.provider) else { return }
        let scope = provider.secretScope(for: account.accountID)
        secrets[scope] = .missing
        Task { await provider.forget(account) }
    }

    /// Forgets everything read for the connection and cancels a read in flight; late answers are dropped.
    private func resetAccount(_ key: SmartHomeAccountKey) {
        generations[key, default: 0] += 1
        inFlight[key]?.task.cancel()
        inFlight[key] = nil
        stopPush(key)
        devices = devices.filter { $0.key.account != key }
        catalogs[key] = nil
        statuses[key] = nil
        queue.removeAll(for: key)
        if detailDeviceID?.account == key { detailDeviceID = nil }
        if actionFailure?.id.account == key { actionFailure = nil }
        failures[key] = nil; lastAttempt[key] = nil; pushStates[key] = nil
        restartLoop(key)
        bump()
    }

    private func generation(_ key: SmartHomeAccountKey) -> Int { generations[key] ?? 0 }

    private func updateStatus(_ key: SmartHomeAccountKey, _ change: (inout AccountStatus) -> Void) {
        var status = statuses[key] ?? AccountStatus()
        change(&status)
        if statuses[key] != status { statuses[key] = status }
    }

    private func bump() { revision &+= 1 }

    // MARK: Secrets

    /// Looks up whether the connection's secret exists (attributes only). A locked keychain leaves it to retry.
    func loadSecretStateIfNeeded(_ key: SmartHomeAccountKey) async {
        await loadSecretStateIfNeeded(provider: key.provider, accountID: key.accountID)
    }

    func loadSecretStateIfNeeded(provider id: SmartHomeProviderID, accountID: String) async {
        guard !gallery, let provider = provider(id) else { return }
        let scope = provider.secretScope(for: accountID)
        guard secrets[scope] == nil || secrets[scope] == .locked else { return }
        guard let exists = await provider.secretExists(scope: scope) else {
            secrets[scope] = .locked
            return
        }
        secrets[scope] = exists ? .saved : .missing
        for account in accounts(sharing: scope, provider: id) where status(account.key).locked {
            updateStatus(account.key) { $0.locked = false }
        }
    }

    private func accounts(sharing scope: String, provider id: SmartHomeProviderID) -> [SmartHomeAccount] {
        guard let provider = provider(id) else { return [] }
        return settings.accounts(of: id).filter { provider.secretScope(for: $0.accountID) == scope }
    }

    /// Saves a secret typed for a connection; a secret entered now is meant for the address on screen, so a
    /// waiting address change is accepted.
    func saveSecret(_ value: String, provider id: SmartHomeProviderID, accountID: String) async -> SecretSaveResult {
        guard !gallery, let provider = provider(id) else { return .invalid }
        let scope = provider.secretScope(for: accountID)
        do {
            try await provider.saveSecret(value, scope: scope)
        } catch SmartHomeFailure.invalidCredentials {
            return .invalid
        } catch {
            return .failed
        }
        secrets[scope] = .saved
        for var account in accounts(sharing: scope, provider: id) {
            account.hasSecret = true
            account.awaitingVerification = false
            updateSettings { $0.upsert(account) }
            resetAccount(account.key)
        }
        return .saved
    }

    func removeSecret(provider id: SmartHomeProviderID, accountID: String) async {
        guard !gallery, let provider = provider(id) else { return }
        let scope = provider.secretScope(for: accountID)
        await provider.deleteSecret(scope: scope)
        secrets[scope] = .missing
        for var account in accounts(sharing: scope, provider: id) {
            account.hasSecret = false
            account.awaitingVerification = false
            updateSettings { $0.upsert(account) }
            resetAccount(account.key)
        }
    }

    // MARK: Reads

    /// The settings picker: one full read when it opens and the list has not been read yet.
    func loadCatalogIfNeeded(_ key: SmartHomeAccountKey) async {
        await loadSecretStateIfNeeded(key)
        guard canNetwork, canRead(key) else { return }
        if !status(key).catalogLoaded { await read(key, full: true) }
        if status(key).catalogLoaded { await loadInfo(key) }
    }

    /// Name and version for the settings status row; a failure leaves the row without them.
    private func loadInfo(_ key: SmartHomeAccountKey) async {
        guard canNetwork, canRead(key), status(key).info == nil, let account = account(key),
              let provider = provider(key.provider) else { return }
        let started = generation(key)
        guard let info = try? await provider.info(account), generation(key) == started else { return }
        updateStatus(key) { $0.info = info }
    }

    /// The Test button: the provider checks the connection with its secret, then one full read fills the list.
    /// A waiting address change is accepted once the check passes.
    func test(_ key: SmartHomeAccountKey) async {
        guard canNetwork, status(key).testResult != .running else { return }
        await loadSecretStateIfNeeded(key)
        guard let account = account(key), let provider = provider(key.provider), isConfigured(account) else {
            let locked = account(key).map { secretState(for: $0) == .locked } ?? false
            updateStatus(key) { $0.testResult = locked ? .locked : .failed(.notConfigured) }
            return
        }
        let started = generation(key)
        updateStatus(key) { $0.testResult = .running }
        do {
            let info = try await provider.info(account)
            guard generation(key) == started else { return }
            updateStatus(key) { $0.info = info }
            if account.awaitingVerification, var current = settings.account(key) {
                current.awaitingVerification = false
                updateSettings { $0.upsert(current) }
                if loops[key] == nil, hasDemand { restartLoop(key) }
            }
            await read(key, full: true)
            guard generation(key) == started else { return }
            let status = status(key)
            updateStatus(key) { $0.testResult = status.locked ? .locked : status.failure.map { .failed($0) } ?? .connected }
        } catch SmartHomeFailure.locked {
            if generation(key) == started { updateStatus(key) { $0.testResult = .locked } }
        } catch let failure as SmartHomeFailure {
            if generation(key) == started { updateStatus(key) { $0.testResult = .failed(failure) } }
        } catch {
            if generation(key) == started { updateStatus(key) { $0.testResult = nil } }
        }
    }

    /// One read per connection at a time, in a store-owned task so a closing panel does not cancel a request
    /// already sent. A poll reads the connection's favorites; `full` reads every device for the picker.
    private func read(_ key: SmartHomeAccountKey, full: Bool = false) async {
        while let current = inFlight[key] {
            let coversRequest = current.full || !full
            await current.task.value
            if coversRequest { return }
        }
        guard canNetwork, canRead(key), let account = account(key), let provider = provider(key.provider) else { return }
        let ids = settings.favorites.ids(for: key)
        guard full || !ids.isEmpty else { return }
        let started = generation(key)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.lastAttempt[key] = Date()
            self.updateStatus(key) { $0.refreshing = true }
            defer {
                if self.generation(key) == started {
                    self.updateStatus(key) { $0.refreshing = false }
                    self.inFlight[key] = nil
                }
            }
            do {
                if full {
                    let list = try await provider.devices(account)
                    guard self.generation(key) == started else { return }
                    let sorted = list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    self.catalogs[key] = sorted
                    self.devices = self.devices.filter { $0.key.account != key }
                    for device in sorted where self.devices[device.id] == nil { self.devices[device.id] = device }
                    self.updateStatus(key) { $0.catalogLoaded = true }
                } else {
                    let found = try await provider.refresh(account, ids: ids)
                    guard self.generation(key) == started else { return }
                    // A favorite the provider no longer reports is dropped and shows as unavailable.
                    for id in ids { self.devices[id] = found[id] }
                }
                self.queue.settle { self.devices[$0] }
                self.updateStatus(key) { $0.failure = nil; $0.locked = false; $0.loaded = true }
                self.failures[key] = 0
            } catch is CancellationError {
                // A reset; its state is already cleared.
            } catch SmartHomeFailure.locked {
                guard self.generation(key) == started else { return }
                self.updateStatus(key) { $0.locked = true }
                self.failures[key, default: 0] += 1
            } catch {
                guard self.generation(key) == started else { return }
                let failure = (error as? SmartHomeFailure) ?? .invalidResponse
                if failure == .notConfigured { self.secrets[provider.secretScope(for: account.accountID)] = .missing }
                self.updateStatus(key) { $0.failure = failure }
                self.failures[key, default: 0] += 1
            }
            self.bump()
        }
        inFlight[key] = (task, full)
        await task.value
    }

    private func store(_ device: SmartDevice) {
        devices[device.id] = device
        if var list = catalogs[device.id.account], let index = list.firstIndex(where: { $0.id == device.id }) {
            list[index] = device
            catalogs[device.id.account] = list
        }
    }

    // MARK: Actions

    /// Shows the expected state at once, sends the action, then reads that device back. An adjustment asked for
    /// while the device's call is still running waits, replacing an older one of the same kind; on, off or toggle
    /// replaces everything waiting. Actions the device does not report a capability for are never sent.
    func perform(_ action: SmartAction, on id: SmartDeviceID) {
        guard let current = device(id) else { return }
        let key = id.account
        let sending = canNetwork && canRead(key) && provider(key.provider) != nil
        switch queue.submit(action, to: current, sending: sending) {
        case .rejected: return
        case .queued: bump(); return
        case .shown: actionFailure = nil; bump(); return
        case .send(let sent):
            actionFailure = nil
            bump()
            guard let account = account(key), let provider = provider(key.provider) else { _ = queue.finish(id); return }
            let started = generation(key)
            Task { @MainActor [weak self] in
                guard let self else { return }
                var failure: SmartHomeFailure?
                do {
                    try await provider.perform(sent, on: id, account)
                    try await Task.sleep(for: provider.confirmationDelay)
                    let fresh = try await provider.refresh(account, ids: [id])[id]
                    guard self.generation(key) == started else { return }
                    if let fresh {
                        self.store(fresh)
                        self.queue.confirm(fresh)
                    }
                } catch is CancellationError {
                } catch {
                    guard self.generation(key) == started else { return }
                    let reason = (error as? SmartHomeFailure) ?? .unreachable
                    failure = reason
                    self.actionFailure = (id, reason)
                    if reason == .invalidCredentials { self.updateStatus(key) { $0.failure = reason } }
                }
                guard self.generation(key) == started else { return }
                let next = self.queue.finish(id, failure: failure)
                self.bump()
                // The first waiting adjustment goes out; the rest queue again behind it.
                for action in next { self.perform(action, on: id) }
            }
        }
    }

    // MARK: Gallery

    #if DEBUG
    /// Debug gallery only: fixture state that never touches the network, the Keychain or stored settings.
    func galleryFixture(settings: SmartHomeSettings, devices: [SmartDevice], catalogs: [SmartHomeAccountKey: [SmartDevice]] = [:],
                        secrets: [String: SecretState], statuses: [SmartHomeAccountKey: AccountStatus],
                        detail: SmartDeviceID? = nil) {
        gallery = true
        stopLoops()
        for flight in inFlight.values { flight.task.cancel() }
        inFlight = [:]
        self.settings = settings
        self.devices = Dictionary(devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.catalogs = catalogs
        self.secrets = secrets
        self.statuses = statuses
        detailDeviceID = detail
        queue.removeAll()
        actionFailure = nil
        bump()
    }
    #endif
}

/// Keeps smart home devices current while this surface is on screen; the notch tab reads more often.
struct SmartHomeVisibility: ViewModifier {
    let active: Bool
    let surface: SmartPollSchedule.Surface
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { if active { SmartHomeStore.shared.surfaceAppeared(id, surface: surface) } }
            .onDisappear { SmartHomeStore.shared.surfaceDisappeared(id) }
            .onChange(of: active) { _, isActive in
                if isActive { SmartHomeStore.shared.surfaceAppeared(id, surface: surface) } else { SmartHomeStore.shared.surfaceDisappeared(id) }
            }
    }
}

extension View {
    func smartHomeVisibility(_ active: Bool, surface: SmartPollSchedule.Surface) -> some View {
        modifier(SmartHomeVisibility(active: active, surface: surface))
    }
}
