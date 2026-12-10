import Foundation
import Observation

/// State of the optional metrics tab. Reads happen only while the tab is on screen (at most every
/// 5 minutes, Railway every minute, plus the refresh button) and, when the user turns on moments, a slow
/// hidden check (today's revenue every 15 minutes, deploys every 5). Analytics never reads in the background.
/// With the tab off nothing runs: no timer, no request, no Keychain access.
@MainActor @Observable final class MetricsStore {
    static let shared = MetricsStore()
    static let settingsKey = "NovaMetricsSettings"

    enum TestResult: Equatable { case running, connected, locked, failed(MetricsFailure) }
    enum KeySaveResult: Equatable { case saved, invalid, failed }

    private(set) var settings: MetricsSettings
    private(set) var snapshots: [MetricsProviderKind: MetricsSnapshot] = [:]
    private(set) var failures: [MetricsProviderKind: MetricsFailure] = [:]
    /// Whether a key is stored; nil until first looked up (or while the keychain is locked).
    private(set) var keySaved: [MetricsProviderKind: Bool] = [:]
    private(set) var refreshing: Set<MetricsProviderKind> = []
    private(set) var testResults: [MetricsProviderKind: TestResult] = [:]

    /// When a read last went out. Kept when the view that asked goes away, so reopening the panel does not re-read early.
    @ObservationIgnored private var lastAttempt: [MetricsProviderKind: Date] = [:]
    /// When a full read last went out; a today-only check does not hold back the visible loop, refresh or Test.
    @ObservationIgnored private var lastFullAttempt: [MetricsProviderKind: Date] = [:]
    /// The scope of the read in flight, so a full request waiting on a today-only check runs after it.
    @ObservationIgnored private var inFlightScope: [MetricsProviderKind: MetricsFetchScope] = [:]
    /// Wait after a rate limit; no read of any kind goes out until it ends.
    @ObservationIgnored private var backoff: [MetricsProviderKind: MetricsBackoff] = [:]
    /// The last read found the keychain locked.
    @ObservationIgnored private var lockedRead: Set<MetricsProviderKind> = []
    /// Bumped by a new or removed key and a changed project: answers from older reads are dropped.
    @ObservationIgnored private var generation: [MetricsProviderKind: Int] = [:]
    /// Reads run in store-owned tasks, so a closing panel does not cancel a request already sent.
    @ObservationIgnored private var inFlight: [MetricsProviderKind: Task<Void, Never>] = [:]
    /// What the next sale or deploy change is measured from; cleared when moments are switched on so a backlog
    /// is not announced at once.
    @ObservationIgnored private var momentBaseline: [MetricsProviderKind: MetricsSnapshot] = [:]
    /// A today-only check that disagreed with the last full read (another currency) asks for a full read next.
    @ObservationIgnored private var needsFullRead: Set<MetricsProviderKind> = []
    @ObservationIgnored private weak var store: AppStore?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var backgroundTask: Task<Void, Never>?
    @ObservationIgnored private var keyStateLoaded = false
    @ObservationIgnored private var gallery = false
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = defaults.data(forKey: Self.settingsKey).flatMap { try? JSONDecoder().decode(MetricsSettings.self, from: $0) }
            ?? MetricsSettings()
    }

    /// Providers switched on in settings, in a stable order.
    var enabledProviders: [MetricsProviderKind] { MetricsProviderKind.allCases.filter { settings[$0].enabled } }

    /// Enabled, with a stored key and (where needed) a valid project or property ID.
    /// A Railway project token names its own project, so the field is not consulted.
    func isConfigured(_ kind: MetricsProviderKind) -> Bool {
        guard settings[kind].enabled, keySaved[kind] == true else { return false }
        if kind == .railway, settings.railwayTokenKind == .project { return true }
        return MetricsCredentialValidation.projectIDSatisfied(settings[kind].projectID, for: kind)
    }
    var configuredProviders: [MetricsProviderKind] { enabledProviders.filter(isConfigured) }

    // MARK: Lifecycle

    func start(store: AppStore) {
        guard !running else { return }
        running = true
        self.store = store
        observe()
        applyBackground()
    }

    func stop() {
        running = false
        backgroundTask?.cancel(); backgroundTask = nil
    }

    private func observe() {
        guard running, let store else { return }
        withObservationTracking {
            _ = store.document.notch.enabledContents
            _ = store.document.preferences.notchEnabled
            _ = settings
            _ = keySaved
        } onChange: {
            Task { @MainActor in
                MetricsStore.shared.applyBackground()
                MetricsStore.shared.observe()
            }
        }
    }

    private var moduleEnabled: Bool {
        guard let store else { return false }
        return store.document.preferences.notchEnabled && store.document.notch.enabledContents.contains(.revenue)
    }

    /// Providers whose opt-in hidden check is on.
    private var momentProviders: [MetricsProviderKind] {
        enabledProviders.filter { settings.momentsEnabled(for: $0) && MetricsSchedule.backgroundInterval(for: $0) != nil }
    }

    private static func backgroundInterval(_ kind: MetricsProviderKind) -> TimeInterval {
        MetricsSchedule.backgroundInterval(for: kind) ?? MetricsSchedule.backgroundInterval
    }

    /// The slow hidden check runs only with the tab enabled, moments on and a configured provider.
    private func applyBackground() {
        guard running, !gallery, moduleEnabled, !momentProviders.isEmpty else {
            backgroundTask?.cancel(); backgroundTask = nil
            return
        }
        // Key lookup finishes asynchronously; `keySaved` changing re-runs this.
        loadKeyStateIfNeeded()
        guard momentProviders.contains(where: isConfigured) else {
            backgroundTask?.cancel(); backgroundTask = nil
            return
        }
        guard backgroundTask == nil else { return }
        backgroundTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let wait = self.momentProviders.filter(self.isConfigured)
                    .map { self.delay($0, lastAttempt: self.lastAttempt[$0], interval: Self.backgroundInterval($0)) }
                    .min() ?? MetricsSchedule.backgroundInterval
                do { try await Task.sleep(for: .seconds(max(wait, 1))) } catch { return }
                for kind in self.momentProviders.filter(self.isConfigured)
                where self.delay(kind, lastAttempt: self.lastAttempt[kind], interval: Self.backgroundInterval(kind)) <= 0 {
                    let partial = kind.category == .revenue && self.snapshots[kind] != nil && !self.needsFullRead.contains(kind)
                    await self.fetch(kind, scope: partial ? .today : .full)
                }
            }
        }
    }

    // MARK: Settings

    func updateSettings(_ change: (inout MetricsSettings) -> Void) {
        var copy = settings
        change(&copy)
        guard copy != settings else { return }
        let old = settings
        settings = copy
        // A different project, token kind, Adapty basis or zone, or a provider switched on or off, drops what was read for it.
        for kind in MetricsProviderKind.allCases
        where copy[kind].enabled != old[kind].enabled || copy[kind].projectID != old[kind].projectID
            || (kind == .railway && copy.railwayTokenKind != old.railwayTokenKind)
            || (kind == .adapty && (copy.adaptyRevenueBasis != old.adaptyRevenueBasis || copy.adaptyTimeZone != old.adaptyTimeZone)) {
            reset(kind)
        }
        // Another breakdown: a read of the old one is dropped and the visible loop (keyed by the breakdown) reads now.
        if copy.analyticsBreakdown != old.analyticsBreakdown { invalidateReads(.googleAnalytics) }
        for kind in MetricsProviderKind.allCases where copy.momentsEnabled(for: kind) && !old.momentsEnabled(for: kind) {
            momentBaseline[kind] = nil
        }
        guard !gallery, let data = try? JSONEncoder().encode(copy) else { return }
        defaults.set(data, forKey: Self.settingsKey)
    }

    /// Forgets everything read for a provider and cancels its read in flight; late answers are dropped by generation.
    private func reset(_ kind: MetricsProviderKind) {
        invalidateReads(kind)
        snapshots[kind] = nil; failures[kind] = nil; testResults[kind] = nil
        momentBaseline[kind] = nil; needsFullRead.remove(kind); lockedRead.remove(kind)
        guard !gallery else { return }
        Task { await MetricsProviders.resetCaches(kind) }
    }

    /// Cancels the read in flight and makes the next one due; late answers are dropped by generation.
    private func invalidateReads(_ kind: MetricsProviderKind) {
        generation[kind, default: 0] += 1
        inFlight[kind]?.cancel(); inFlight[kind] = nil; inFlightScope[kind] = nil
        refreshing.remove(kind)
        lastAttempt[kind] = nil; lastFullAttempt[kind] = nil
    }

    /// Seconds until a read is due by its interval and any rate-limit wait; zero or less means now.
    private func delay(_ kind: MetricsProviderKind, lastAttempt: Date?, interval: TimeInterval) -> TimeInterval {
        let now = Date()
        return max(MetricsSchedule.delayUntilDue(lastAttempt: lastAttempt, now: now, interval: interval),
                   backoff[kind]?.remaining(now: now) ?? 0)
    }

    private func isBackedOff(_ kind: MetricsProviderKind) -> Bool { backoff[kind]?.isBlocked(now: Date()) ?? false }

    /// Looks up which keys exist (attributes only). Called when the tab or its settings appear.
    /// A locked keychain leaves the state unknown and is asked again next time.
    func loadKeyStateIfNeeded() {
        guard !keyStateLoaded, !gallery else { return }
        keyStateLoaded = true
        Task { @MainActor in
            var locked = false
            for kind in MetricsProviderKind.allCases {
                if let exists = await MetricsCredentialStore.shared.exists(kind) { keySaved[kind] = exists } else { locked = true }
            }
            if locked { keyStateLoaded = false }
        }
    }

    /// Stores a validated key in the Keychain; the field is cleared by the caller and never refilled.
    /// A Google key file is stored as only the fields a token needs.
    func saveKey(_ key: String, for kind: MetricsProviderKind) async -> KeySaveResult {
        var value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .googleAnalytics { value = GoogleServiceAccount.parse(value)?.minimizedJSON ?? "" }
        guard !gallery, MetricsCredentialValidation.isValidKey(value, for: kind) else { return .invalid }
        do { try await MetricsCredentialStore.shared.set(value, for: kind) } catch { return .failed }
        keySaved[kind] = true
        backoff[kind] = nil
        reset(kind)
        return .saved
    }

    func removeKey(for kind: MetricsProviderKind) async {
        guard !gallery else { return }
        await MetricsCredentialStore.shared.delete(kind)
        keySaved[kind] = false
        backoff[kind] = nil
        reset(kind)
    }

    // MARK: Reads

    /// Runs while the tab is on screen (the view's task, keyed by the configured providers); cancelled when it leaves.
    func visibleLoop() async {
        guard !gallery else { return }
        loadKeyStateIfNeeded()
        while !Task.isCancelled, !configuredProviders.isEmpty {
            for kind in configuredProviders
            where self.delay(kind, lastAttempt: lastFullAttempt[kind], interval: MetricsSchedule.visibleInterval(for: kind)) <= 0 {
                guard !Task.isCancelled else { return }
                await fetch(kind, scope: .full)
            }
            let wait = configuredProviders
                .map { self.delay($0, lastAttempt: lastFullAttempt[$0], interval: MetricsSchedule.visibleInterval(for: $0)) }
                .min() ?? MetricsSchedule.visibleInterval
            do { try await Task.sleep(for: .seconds(max(wait, 1))) } catch { return }
        }
    }

    /// The refresh button: a full read, at most every 30 seconds per provider (Railway 60), never during a rate-limit wait.
    func refreshNow() async {
        guard !gallery else { return }
        for kind in configuredProviders
        where delay(kind, lastAttempt: lastFullAttempt[kind], interval: MetricsSchedule.manualCooldown(for: kind)) <= 0 {
            await fetch(kind, scope: .full)
        }
    }

    /// The settings Test button: waits for a read in flight, reuses a full result from the manual cooldown,
    /// otherwise makes one full read, and reports connected, a locked keychain or the failure. A rate-limit wait is
    /// reported, not broken.
    func test(_ kind: MetricsProviderKind) async {
        guard !gallery, testResults[kind] != .running else { return }
        guard isConfigured(kind) else { testResults[kind] = .failed(.notConfigured); return }
        let started = generation[kind, default: 0]
        testResults[kind] = .running
        if let task = inFlight[kind] { await task.value }
        if generation[kind, default: 0] == started, !isBackedOff(kind),
           MetricsSchedule.isDue(lastAttempt: lastFullAttempt[kind], now: Date(), interval: MetricsSchedule.manualCooldown(for: kind))
            || (snapshots[kind] == nil && failures[kind] == nil) {
            await fetch(kind, scope: .full, announces: false)
        }
        // A new key or project during the test leaves no stale verdict.
        guard generation[kind, default: 0] == started else { return }
        if isBackedOff(kind) {
            testResults[kind] = .failed(.rateLimited)
        } else if lockedRead.contains(kind) {
            testResults[kind] = .locked
        } else if let failure = failures[kind] {
            testResults[kind] = .failed(failure)
        } else {
            testResults[kind] = snapshots[kind] == nil ? nil : .connected
        }
    }

    /// One read per provider at a time, in a store-owned task the caller awaits. A full read asked for while a
    /// today-only check is out runs once that check ends. Nothing goes out during a rate-limit wait.
    private func fetch(_ kind: MetricsProviderKind, scope: MetricsFetchScope, announces: Bool = true) async {
        while let task = inFlight[kind] {
            let running = inFlightScope[kind]
            await task.value
            if scope == .today || running == .full { return }
        }
        guard isConfigured(kind), !isBackedOff(kind) else { return }
        let task = Task { @MainActor [weak self] () -> Void in await self?.read(kind, scope: scope, announces: announces) }
        inFlight[kind] = task
        inFlightScope[kind] = scope
        await task.value
    }

    private func read(_ kind: MetricsProviderKind, scope: MetricsFetchScope, announces: Bool) async {
        let started = generation[kind, default: 0]
        refreshing.insert(kind)
        defer {
            if generation[kind, default: 0] == started { refreshing.remove(kind); inFlight[kind] = nil; inFlightScope[kind] = nil }
        }
        lastAttempt[kind] = Date()
        if scope == .full { lastFullAttempt[kind] = lastAttempt[kind] }
        lockedRead.remove(kind)
        let projectID = settings[kind].projectID
        do {
            let key = try await MetricsCredentialStore.shared.value(kind)
            let credentials = MetricsCredentials(key: key, projectID: projectID, currency: snapshots[kind]?.revenue?.currency,
                                                 analyticsBreakdown: settings.analyticsBreakdown,
                                                 railwayTokenKind: settings.railwayTokenKind,
                                                 adaptyRevenueBasis: settings.adaptyRevenueBasis,
                                                 adaptyTimeZone: settings.adaptyZone(fallback: .current))
            let result = try await MetricsProviders.provider(for: kind).fetch(credentials, scope: scope, now: Date())
            // A new key, project or switch while the request was out: drop the answer.
            guard generation[kind, default: 0] == started, settings[kind].enabled else { return }
            backoff[kind] = nil
            let snapshot: MetricsSnapshot
            if scope == .today, let previous = snapshots[kind]?.revenue, let partial = result.revenue {
                guard let merged = previous.merging(today: partial) else {
                    needsFullRead.insert(kind)
                    failures[kind] = nil
                    return
                }
                snapshot = .revenue(merged)
            } else {
                snapshot = result
            }
            if scope == .full { needsFullRead.remove(kind) }
            snapshots[kind] = snapshot
            failures[kind] = nil
            if announces, settings.momentsEnabled(for: kind) {
                announceChanges(kind, previous: momentBaseline[kind], current: snapshot)
                momentBaseline[kind] = snapshot
            }
        } catch is CancellationError {
            // A closing panel never cancels a read; this is a reset, whose state is already cleared.
        } catch MetricsKeychainError.locked {
            // Locked keychain: skipped until the next due time, never shown as "not configured".
            guard generation[kind, default: 0] == started else { return }
            lockedRead.insert(kind)
        } catch let limit as MetricsRateLimit {
            guard generation[kind, default: 0] == started else { return }
            backoff[kind, default: MetricsBackoff()].record(retryAfter: limit.retryAfter, now: Date())
            failures[kind] = .rateLimited
        } catch let failure as MetricsFailure {
            guard generation[kind, default: 0] == started else { return }
            if failure == .rateLimited { backoff[kind, default: MetricsBackoff()].record(retryAfter: nil, now: Date()) }
            failures[kind] = failure
        } catch {
            guard generation[kind, default: 0] == started else { return }
            failures[kind] = .invalidResponse
        }
    }

    // MARK: Moments

    private func announceChanges(_ kind: MetricsProviderKind, previous: MetricsSnapshot?, current: MetricsSnapshot) {
        switch current {
        case .revenue(let snapshot):
            if let delta = RevenueSaleDetector.newSale(previous: previous?.revenue, current: snapshot) {
                announceSale(kind, amount: delta, currency: snapshot.currency)
            }
        case .deploys(let snapshot):
            announceDeploys(DeployChangeDetector.events(previous: previous?.deploys, current: snapshot))
        case .analytics:
            break
        }
    }

    private func announceSale(_ kind: MetricsProviderKind, amount: Double, currency: String) {
        guard let store, moduleEnabled else { return }
        let text = "+" + RevenueFormat.amount(amount, currency: currency, locale: store.locale) + " · " + kind.displayName
        store.showMoment(NotchMoment(kind: .general, key: "revenue:" + kind.rawValue, symbol: NotchRevenueModule.symbol,
                                     title: L("revenue.newSale"), text: text, privateText: kind.displayName, tone: .positive))
    }

    /// One moment per read: the first event (failures lead) and how many others there were.
    private func announceDeploys(_ events: [DeployEvent]) {
        guard let store, moduleEnabled, let first = events.first else { return }
        store.showMoment(Self.deployMoment(first, others: events.count - 1))
    }

    static func deployMoment(_ event: DeployEvent, others: Int) -> NotchMoment {
        let failed = event.kind == .failed
        var text = event.service.serviceName
        if !event.service.projectName.isEmpty { text += " · " + event.service.projectName }
        if others > 0 { text += " +" + String(others) }
        return NotchMoment(kind: .general, key: "deploy:railway", symbol: failed ? "xmark.octagon.fill" : "checkmark.seal.fill",
                           title: L(failed ? "deploy.failed" : "deploy.finished"), text: text,
                           privateText: MetricsProviderKind.railway.displayName, tone: failed ? .warning : .positive)
    }

    // MARK: Gallery

    #if DEBUG
    /// Debug gallery only: fixture figures that never touch the network, the Keychain or stored settings.
    func galleryFixture(settings: MetricsSettings, snapshots: [MetricsProviderKind: MetricsSnapshot],
                        failures: [MetricsProviderKind: MetricsFailure] = [:], keysSaved: Bool = true) {
        gallery = true
        backgroundTask?.cancel(); backgroundTask = nil
        self.settings = settings
        self.snapshots = snapshots
        self.failures = failures
        keySaved = Dictionary(uniqueKeysWithValues: MetricsProviderKind.allCases.map { ($0, keysSaved && settings[$0].enabled) })
    }
    #endif
}
