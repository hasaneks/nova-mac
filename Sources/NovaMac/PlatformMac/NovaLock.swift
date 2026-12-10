import AppKit
import LocalAuthentication
import Observation

/// Nova's own app lock over LocalAuthentication: Touch ID, a paired Apple Watch or the Mac password,
/// whichever the system offers. It hides Nova's private content and settings only; it never locks,
/// unlocks or sleeps the Mac. The unlocked state lives in memory, so every launch starts locked.
@MainActor @Observable final class NovaLock {
    static let shared = NovaLock()

    enum Method: Equatable { case touchID, password
        var symbol: String { self == .touchID ? "touchid" : "lock" }
    }

    private(set) var isUnlocked = false
    private(set) var isAuthenticating = false
    private(set) var method: Method = .password

    @ObservationIgnored private weak var store: AppStore?
    @ObservationIgnored private var context: LAContext?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var distributedObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var idleTimer: Timer?

    private init() {}

    var preferences: SecurityPreferences { store?.document.security ?? .init() }
    var isEnabled: Bool { preferences.lockEnabled }
    var hidesPrivateContent: Bool { NovaLockPolicy.hidesPrivateContent(preferences, unlocked: isUnlocked) }
    var gatesSettings: Bool { NovaLockPolicy.gatesSettings(preferences, unlocked: isUnlocked) }

    func attach(_ store: AppStore) {
        let first = self.store == nil
        self.store = store
        lock()
        guard first else { return }
        refreshMethod()
        observeEnvironment()
    }

    /// Asks the system for the device owner. Returns true when Nova is unlocked afterwards.
    @discardableResult func unlock() async -> Bool {
        guard isEnabled else { return true }
        if isUnlocked { return true }
        guard await verifyOwner(reason: L("lock.reason.unlock")) else { return false }
        isUnlocked = true
        scheduleIdleCheck()
        return true
    }

    func lock() {
        context?.invalidate(); context = nil
        isUnlocked = false
        idleTimer?.invalidate(); idleTimer = nil
        AppCurtain.shared.lockStateChanged(relocked: true)
    }

    /// A fresh prompt for one curtained app, independent of Nova's own unlocked state.
    func authenticate(forApp name: String, allowFace: Bool = true) async -> Bool {
        guard isEnabled else { return true }
        guard await verifyOwner(reason: String(format: L("lock.reason.app"), name), allowFace: allowFace) else { return false }
        scheduleIdleCheck(force: true)
        return true
    }

    /// Applies new lock settings; turning the lock on or loosening it needs a fresh authentication.
    @discardableResult func apply(_ new: SecurityPreferences) async -> Bool {
        guard let store else { return false }
        let old = store.document.security
        if NovaLockPolicy.changeNeedsAuthentication(from: old, to: new) {
            guard await authenticate(reason: L(new.lockEnabled && !old.lockEnabled ? "lock.reason.enable" : "lock.reason.change"))
            else { return false }
            // The user just proved presence; keep Settings open instead of locking them out of it.
            if new.lockEnabled { isUnlocked = true }
        }
        store.setSecurityPreferences(new)
        if !new.lockEnabled { lock() } else if isUnlocked { scheduleIdleCheck() }
        AppCurtain.shared.lockStateChanged()
        return true
    }

    // MARK: Authentication

    /// The face scan and the system prompt (Touch ID, Watch or password) run at the same time when face
    /// unlock is set up; the first success wins and the other is cancelled at once. A missed face never
    /// holds up the prompt. Changing the lock's own settings never accepts a face; it always goes through
    /// `authenticate`.
    private func verifyOwner(reason: String, allowFace: Bool = true) async -> Bool {
        let face = FaceUnlock.shared
        guard allowFace, face.isReady, !face.isBusy, !isAuthenticating else { return await authenticate(reason: reason) }
        isAuthenticating = true
        defer { isAuthenticating = false }
        let context = LAContext()
        self.context = context
        refreshMethod(using: context)
        var error: NSError?
        let system = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
        var race = OwnerCheckRace(face: true, system: system)
        // Both checks report here; the race returns as soon as it is settled, never waiting for the loser.
        let (results, sink) = AsyncStream<(OwnerCheckRace.Source, Bool, Bool)>.makeStream()
        let faceCheck = Task { @MainActor in sink.yield((.face, await face.verify(), false)) }
        if system {
            Task { @MainActor [weak self] in
                let (granted, userEnded) = await self?.evaluateCurrentContext(reason: reason) ?? (false, false)
                sink.yield((.system, granted, userEnded))
            }
        }
        for await (source, success, userEnded) in results {
            // A relock while the checks ran invalidated this context; nothing may unlock after it,
            // so the check comes before the result is recorded.
            if self.context !== context { race.abandon() } else { race.record(source, success: success, userEnded: userEnded) }
            if race.isSettled { break }
        }
        // The loser stops now: the scan ends, the prompt closes. Their late replies change nothing.
        sink.finish()
        faceCheck.cancel()
        face.cancel()
        context.invalidate()
        let decision = race.decision
        guard self.context === context else { return false }
        self.context = nil
        if case .granted = decision { return true }
        return false
    }

    private func authenticate(reason: String) async -> Bool {
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        defer { isAuthenticating = false }
        let context = LAContext()
        self.context = context
        refreshMethod(using: context)
        var error: NSError?
        // Owner authentication falls back to the Mac password, so a Mac without Touch ID or a Watch still unlocks.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { self.context = nil; return false }
        let (granted, _) = await evaluateCurrentContext(reason: reason)
        // A relock while the prompt was up invalidates this context; never let a late reply unlock.
        guard self.context === context else { return false }
        self.context = nil
        return granted
    }

    /// Shows the system prompt for the current context. Returns whether it succeeded and whether the
    /// user ended it themselves (Cancel), which also ends a running face scan.
    private func evaluateCurrentContext(reason: String) async -> (granted: Bool, userEnded: Bool) {
        guard let current = context else { return (false, false) }
        let prompt = UncheckedContext(current)
        return await withCheckedContinuation { (continuation: CheckedContinuation<(Bool, Bool), Never>) in
            prompt.value.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, error in
                let code = (error as? LAError)?.code
                continuation.resume(returning: (success, code == .userCancel || code == .userFallback))
            }
        }
    }

    private func refreshMethod(using context: LAContext = LAContext()) {
        var error: NSError?
        let biometric = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        method = biometric && context.biometryType == .touchID ? .touchID : .password
    }

    // MARK: Relock

    private func handle(_ event: NovaLockEvent) {
        guard isUnlocked || context != nil || AppCurtain.shared.hasUnlockedApps else { return }
        if NovaLockPolicy.shouldRelock(after: event, preferences: preferences) { lock() }
    }

    private func scheduleIdleCheck(force: Bool = false) {
        idleTimer?.invalidate(); idleTimer = nil
        guard isUnlocked || force, preferences.relock.idleSeconds != nil else { return }
        let timer = Timer(timeInterval: 15, repeats: true) { _ in
            MainActor.assumeIsolated { NovaLock.shared.checkIdle() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
    }

    private func checkIdle() {
        let anyInput = CGEventType(rawValue: UInt32.max)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        handle(.idle(seconds: idle))
    }

    private func observeEnvironment() {
        let center = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, NovaLockEvent)] = [
            (NSWorkspace.willSleepNotification, .systemSleep),
            (NSWorkspace.screensDidSleepNotification, .screensSleep),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionResigned),
        ]
        for (name, event) in events {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { NovaLock.shared.handle(event) }
            })
        }
        // Undocumented and advisory only: it lets a manual screen lock relock Nova sooner.
        // Sleep, session and idle events above remain the lock's real triggers.
        distributedObservers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { NovaLock.shared.handle(.screenLocked) }
            })
    }
}

/// LAContext is documented as safe to use across threads but not annotated Sendable; it only crosses here
/// to start its own prompt.
private struct UncheckedContext: @unchecked Sendable {
    let value: LAContext
    init(_ value: LAContext) { self.value = value }
}
