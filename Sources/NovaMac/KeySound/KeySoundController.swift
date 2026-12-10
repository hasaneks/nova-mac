import AppKit
import Observation
import OSLog

/// Runs the optional keyboard sound from `document.keySound`. The key listener, the frontmost-app
/// observer and the audio engine exist only while the module is on (the engine also stops when typing
/// pauses). Each key passes the auto-repeat filter, then the rules (excluded app, quiet hours, a call),
/// and only then plays.
@MainActor @Observable final class KeySoundController {
    static let shared = KeySoundController()

    /// Input Monitoring or Accessibility is granted.
    private(set) var hasAccess = KeyEventListener.hasAccess
    /// The path keys arrive by; `.none` while nothing listens.
    private(set) var listenMode: KeyListenMode = .none
    var isListening: Bool { listenMode != .none }
    /// Key events that reached the controller since it started, for the settings indicator. A count only.
    private(set) var detectedCount = 0
    /// The outcome of the last settings test, cleared after a moment.
    private(set) var testResult: TestResult?

    enum TestResult: Equatable {
        case played, failed
        case muted(KeySoundMute)
    }
    /// The communication app whose call silences keys right now, for the settings row; nil when the rule is off.
    var callMuteApp: String? {
        guard let store, store.document.keySound.needsMicrophoneSignal else { return nil }
        return PrivacyIndicators.shared.callAppBundleID
    }
    /// Whole seconds left of the settings page's "Nova off" window; 0 while Nova sounds.
    private(set) var pauseRemaining = 0
    /// The last app other than Nova that came forward, for the settings quick add.
    private(set) var recentAppBundleID: String?

    @ObservationIgnored private weak var store: AppStore?
    @ObservationIgnored private var running = false
    @ObservationIgnored private let engine = KeySoundEngine()
    @ObservationIgnored private var filter = KeyEventFilter()
    @ObservationIgnored private var preferences = KeySoundPreferences()
    @ObservationIgnored private var frontmostBundleID: String?
    @ObservationIgnored private var activationObserver: NSObjectProtocol?
    @ObservationIgnored private var appObserver: NSObjectProtocol?
    @ObservationIgnored private var accessPoll: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var testTask: Task<Void, Never>?
    @ObservationIgnored private var testClearTask: Task<Void, Never>?
    @ObservationIgnored private var tally = KeySoundTally()
    @ObservationIgnored private var pause: KeySoundPause?
    @ObservationIgnored private var pauseTask: Task<Void, Never>?
    #if DEBUG
    /// The debug probe feeds `receive` directly, with no listener installed.
    @ObservationIgnored private var synthetic = false
    #endif
    private static let log = Logger(subsystem: "com.limoncreatif.nova", category: "KeySound")
    /// The output list is watched only while the picked output is missing and the engine plays on the default.
    @ObservationIgnored private var watchingDevices = false
    @ObservationIgnored private var deviceObservationArmed = false
    static let accessPollInterval: Duration = .seconds(2)
    static let accessPollLimit: Duration = .seconds(300)

    func start(store: AppStore) {
        guard !running else { return }
        running = true
        self.store = store
        KeyEventListener.shared.onKey = { [weak self] key, phase, isRepeat in self?.receive(key, phase, isRepeat: isRepeat) }
        KeyEventListener.shared.onRevoked = { [weak self] in self?.apply() }
        engine.onRouteChange = { [weak self] in self?.updateDeviceWatch() }
        engine.onIdleStop = { [weak self] in self?.logTally() }
        // Grants have no change notification; re-check when Nova comes forward.
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                    object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { KeySoundController.shared.apply() }
        }
        apply()
        observe()
    }

    func stop() {
        logTally()
        running = false
        accessPoll?.cancel(); accessPoll = nil
        previewTask?.cancel(); previewTask = nil
        endPause()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
        stopListening()
        engine.teardown()
        updateDeviceWatch()
    }

    // MARK: Output

    /// Follows the engine's route: a picked output that was missing is watched for until it is listed again.
    private func updateDeviceWatch() {
        let needed = running && engine.isOnFallbackRoute
        guard needed != watchingDevices else { return }
        watchingDevices = needed
        OutputDeviceController.shared.setNeeded(needed, by: .keySound)
        guard needed else { return }
        // Off this call stack: a reroute rebuilds the engine, which reports its route again.
        Task { @MainActor in KeySoundController.shared.devicesChanged() }
    }

    private func observeDevices() {
        guard watchingDevices, !deviceObservationArmed else { return }
        deviceObservationArmed = true
        withObservationTracking {
            _ = OutputDeviceController.shared.devices
        } onChange: {
            Task { @MainActor in
                KeySoundController.shared.deviceObservationArmed = false
                KeySoundController.shared.devicesChanged()
            }
        }
    }

    private func devicesChanged() {
        guard watchingDevices else { return }
        engine.rerouteIfReturned(availableUIDs: OutputDeviceController.shared.devices.map(\.uid))
        observeDevices()
    }

    private func observe() {
        guard running, let store else { return }
        withObservationTracking {
            _ = store.document.keySound
        } onChange: {
            Task { @MainActor in
                KeySoundController.shared.apply()
                KeySoundController.shared.observe()
            }
        }
    }

    /// Re-evaluates the listener and the engine settings. Safe to call often.
    func apply() {
        guard running, let store else { return }
        preferences = store.document.keySound
        configureEngine(pack: preferences.pack)
        hasAccess = KeyEventListener.hasAccess
        if preferences.enabled {
            // Also reinstalls on the other path when a grant was added or removed; releases are not listened to
            // at all while only presses sound.
            listenMode = KeyEventListener.shared.install(modifiers: preferences.modifierSounds, releases: !preferences.pressOnly)
            if listenMode == .inputMonitoring { accessPoll?.cancel(); accessPoll = nil }
            if isListening {
                startAppObserver()
                engine.prewarm()
            } else {
                // Keep the listener's record of the refused attempt: it retries only when a grant changes.
                stopListening(uninstall: false)
            }
        } else {
            stopListening()
            endPause()
            if previewTask == nil { engine.teardown() }
        }
    }

    private func configureEngine(pack: KeySoundPack) {
        engine.pack = pack
        engine.roomEcho = preferences.roomEcho
        engine.volume = KeySoundVolume.gain(preferences.volume)
        engine.outputDeviceUID = preferences.outputDeviceUID
    }

    private func stopListening(uninstall: Bool = true) {
        if uninstall { KeyEventListener.shared.uninstall() }
        listenMode = .none
        if let appObserver { NSWorkspace.shared.notificationCenter.removeObserver(appObserver) }
        appObserver = nil
        filter = KeyEventFilter()
    }

    private func startAppObserver() {
        guard appObserver == nil else { return }
        noteFrontmost(NSWorkspace.shared.frontmostApplication)
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                        object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            MainActor.assumeIsolated { KeySoundController.shared.noteFrontmost(bundleID: bundleID) }
        }
    }

    private func noteFrontmost(_ app: NSRunningApplication?) { noteFrontmost(bundleID: app?.bundleIdentifier) }

    private func noteFrontmost(bundleID: String?) {
        frontmostBundleID = bundleID
        if let bundleID, bundleID != Bundle.main.bundleIdentifier, recentAppBundleID != bundleID { recentAppBundleID = bundleID }
    }

    // MARK: Keys

    /// Every key event from the listener enters here: counted, filtered, checked against the rules, played.
    func receive(_ key: KeyClass, _ phase: KeyPhase, isRepeat: Bool) {
        guard isListening || isSynthetic else { return }
        // A release or modifier event already in flight when its option was turned off stays silent.
        guard preferences.sounds(key, phase) else { return }
        detectedCount &+= 1
        tally.noteReceived()
        guard filter.accept(key, phase, isAutorepeat: isRepeat, at: ProcessInfo.processInfo.systemUptime) else {
            tally.noteFiltered()
            return
        }
        if let reason = muteReason() {
            tally.noteMuted(reason)
            return
        }
        tally.notePlayed(rendered: engine.play(key, phase))
    }

    private var isSynthetic: Bool {
        #if DEBUG
        synthetic
        #else
        false
        #endif
    }

    private func muteReason() -> KeySoundMute? {
        if preferences.enabled, pause?.isActive(at: ProcessInfo.processInfo.systemUptime) == true { return .paused }
        let context = KeySoundContext(frontmostBundleID: frontmostBundleID, date: Date(),
                                      callApp: PrivacyIndicators.shared.callAppBundleID,
                                      quietHours: store?.document.routines.quietHours ?? .init())
        // No screen-recording rule: macOS has no documented API that tells whether another app records the
        // screen, so it is intentionally absent rather than guessed.
        return preferences.muteReason(context)
    }

    /// Counts only, once per typing pause.
    private func logTally() {
        guard !tally.isEmpty else { return }
        Self.log.notice("Key sound: \(self.tally.summary, privacy: .public) via \(self.listenMode.rawValue, privacy: .public)")
        tally = KeySoundTally()
    }

    // MARK: Settings

    /// The system prompt (first time) and the Input Monitoring pane; the grant is then watched for a while.
    func requestAccess() {
        KeyEventListener.requestAccess()
        accessPoll?.cancel()
        accessPoll = Task { @MainActor [weak self] in
            let clock = ContinuousClock()
            let deadline = clock.now + Self.accessPollLimit
            while clock.now < deadline {
                do { try await Task.sleep(for: Self.accessPollInterval) } catch { return }
                guard let self, self.running else { return }
                // Accessibility alone already listens; keep watching until Input Monitoring arrives.
                let mode = KeyEventListener.preferredMode
                if mode != .none, mode != self.listenMode || !self.hasAccess { self.apply() }
                if mode == .inputMonitoring {
                    self.accessPoll = nil
                    return
                }
            }
            self?.accessPoll = nil
        }
    }

    /// Starts or ends the "Nova off" window: Nova's key sound is silent for `KeySoundPause.duration`, then resumes
    /// by itself. The countdown ticks once a second only while the window is open.
    func togglePause() {
        if pause != nil { endPause(); return }
        let pause = KeySoundPause(from: ProcessInfo.processInfo.systemUptime)
        self.pause = pause
        pauseRemaining = pause.remaining(at: ProcessInfo.processInfo.systemUptime)
        pauseTask = Task { @MainActor [weak self] in
            while true {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                let left = pause.remaining(at: ProcessInfo.processInfo.systemUptime)
                if left == 0 { self.pauseTask = nil; self.endPause(); return }
                self.pauseRemaining = left
            }
        }
    }

    private func endPause() {
        pauseTask?.cancel(); pauseTask = nil
        pause = nil
        if pauseRemaining != 0 { pauseRemaining = 0 }
    }

    /// One key press through the same rules and engine as a typed key; the result shows for a moment.
    func test() {
        testTask?.cancel()
        let result: TestResult
        if let reason = muteReason() {
            result = .muted(reason)
        } else {
            configureEngine(pack: preferences.pack)
            let down = engine.play(.normal, .down)
            result = down ? .played : .failed
            if down, !preferences.pressOnly {
                testTask = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
                    self?.engine.play(.normal, .up)
                }
            }
        }
        testResult = result
        testClearTask?.cancel()
        testClearTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.testResult = nil
        }
    }

    /// A short typing phrase in `pack`, played even before the module is on or allowed.
    func preview(_ pack: KeySoundPack) {
        previewTask?.cancel()
        if let store { preferences = store.document.keySound }
        configureEngine(pack: pack)
        let pressOnly = preferences.pressOnly
        let phrase: [(KeyClass, KeyPhase, Int)] = [
            (.normal, .down, 0), (.normal, .up, 70), (.normal, .down, 50), (.normal, .up, 60), (.normal, .down, 70),
            (.normal, .up, 65), (.space, .down, 90), (.space, .up, 90), (.normal, .down, 80), (.normal, .up, 60),
            (.returnKey, .down, 120), (.returnKey, .up, 100)
        ]
        previewTask = Task { @MainActor [weak self] in
            // The pack's clips are built off the main thread; the phrase waits for them, not the old pack's.
            await self?.engine.prepareCurrentClips()
            guard !Task.isCancelled else { return }
            for (key, phase, delay) in phrase {
                if delay > 0 { do { try await Task.sleep(for: .milliseconds(delay)) } catch { return } }
                if phase == .down || !pressOnly { self?.engine.play(key, phase) }
            }
            self?.previewTask = nil
            // Off again: the engine goes with the preview's idle stop.
            if self?.store?.document.keySound.enabled != true {
                try? await Task.sleep(for: .seconds(KeySoundEngine.idleStop))
                if self?.store?.document.keySound.enabled != true, self?.previewTask == nil { self?.engine.teardown() }
            }
        }
    }
}

#if DEBUG
extension KeySoundController {
    /// Runs the controller on `store` with synthetic keys only (no listener, no observers), for the probe.
    func startSynthetic(store: AppStore) {
        self.store = store
        running = true
        synthetic = true
        preferences = store.document.keySound
        configureEngine(pack: preferences.pack)
        engine.onIdleStop = { [weak self] in self?.logTally() }
        engine.prewarm()
    }

    func stopSynthetic() {
        logTally()
        endPause()
        synthetic = false
        running = false
        engine.teardown()
    }

    /// Lets the settings render read `store` without starting anything.
    func attachProbeStore(_ store: AppStore?) { self.store = store }

    var probeEngine: KeySoundEngine { engine }
    var probeTally: KeySoundTally { tally }
}
#endif

extension KeySoundPreferences {
    /// The audio process signals are needed only for the call rule.
    var needsMicrophoneSignal: Bool { enabled && muteDuringCalls }
}
