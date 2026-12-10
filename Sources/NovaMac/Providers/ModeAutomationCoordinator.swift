import AppKit
import IOKit.ps
import Observation

/// One current-state evaluation after wake; missed scene ticks are never replayed.
@MainActor @Observable final class ModeAutomationCoordinator {
    private(set) var manualOverrideUntil: Date?
    var onMode: ((UUID) -> Void)?
    var onScene: ((UUID) -> Void)?
    @ObservationIgnored private var configuration: Configuration?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var cycleDeadline: Date?
    @ObservationIgnored private var sleeping = false
    @ObservationIgnored private var screensAwake = true
    @ObservationIgnored private var sessionActive = true
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var observers: AutomationWorkspaceObservers?
    @ObservationIgnored private let date: () -> Date
    @ObservationIgnored private let timeZone: () -> TimeZone
    @ObservationIgnored private let power: () -> AutomationPowerState?
    @ObservationIgnored private let automaticTicks: Bool

    private struct Configuration: Equatable {
        var preferences: ModeAutomationPreferences
        var modeIDs: Set<UUID>
        var modeID: UUID
        var sceneIDs: [UUID]
        var sceneID: UUID
        var cycle: SceneCyclePreferences
        var effectiveRules: [ModeAutomationRule] {
            preferences.enabled ? preferences.rules.filter { $0.enabled && modeIDs.contains($0.targetModeID) } : []
        }
        var active: Bool {
            !effectiveRules.isEmpty || (cycle.enabled && sceneIDs.count > 1)
        }
    }

    init(observeWorkspace: Bool = true, automaticTicks: Bool = true,
         date: @escaping () -> Date = Date.init,
         timeZone: @escaping () -> TimeZone = { .current },
         power: @escaping () -> AutomationPowerState? = { ModeAutomationCoordinator.currentPowerState() }) {
        self.date = date; self.timeZone = timeZone; self.power = power; self.automaticTicks = automaticTicks
        if observeWorkspace {
            let center = NSWorkspace.shared.notificationCenter
            let sleep = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pauseForSleep() }
            }
            let wake = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resumeAfterWake() }
            }
            let inactive = center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setSessionActive(false) }
            }
            let active = center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setSessionActive(true) }
            }
            let screensSleep = center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setScreensAwake(false) }
            }
            let screensWake = center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setScreensAwake(true) }
            }
            observers = AutomationWorkspaceObservers(center: center, tokens: [sleep, wake, inactive, active, screensSleep, screensWake])
        }
    }

    func configure(preferences: ModeAutomationPreferences, modeIDs: Set<UUID>,
                   modeID: UUID, sceneIDs: [UUID], sceneID: UUID, cycle: SceneCyclePreferences) {
        guard !stopped else { return }
        guard (try? preferences.validate()) != nil, (try? cycle.validate()) != nil else {
            configuration = nil; task?.cancel(); task = nil; cycleDeadline = nil; manualOverrideUntil = nil
            return
        }
        let next = Configuration(preferences: preferences, modeIDs: modeIDs,
                                 modeID: modeID, sceneIDs: sceneIDs, sceneID: sceneID, cycle: cycle)
        guard configuration != next else { return }
        let old = configuration
        configuration = next
        if old?.modeID != modeID || old?.sceneID != sceneID || old?.sceneIDs != sceneIDs || old?.cycle != cycle {
            resetSceneDeadline()
        }
        if !preferences.enabled { manualOverrideUntil = nil }
        restart()
    }

    func manualModeSelection() {
        if let config = configuration, config.preferences.enabled {
            manualOverrideUntil = date().addingTimeInterval(Double(config.preferences.manualOverrideMinutes) * 60)
        }
        resetSceneDeadline(); restart()
    }

    func manualSceneSelection() { resetSceneDeadline(); restart() }
    func resume() { manualOverrideUntil = nil; restart() }
    var isRunning: Bool { task != nil }

    /// Also used by the injected-clock behavior fixture; does not schedule work itself.
    func evaluate() {
        guard !stopped, !sleeping, sessionActive, let config = configuration, config.active else { return }
        let now = date()
        if let until = manualOverrideUntil, now >= until { manualOverrideUntil = nil }
        let needsPower = config.effectiveRules.contains {
            if case .power = $0.trigger { return true }; return false
        }
        let context = ModeAutomationContext(now: now, timeZone: timeZone(), powerState: needsPower ? power() : nil)
        if let target = AutomationPolicy.destination(in: config.preferences, context: context,
            modeIDs: config.modeIDs, manualOverrideUntil: manualOverrideUntil), target != config.modeID {
            // The owner applies and reconfigures synchronously, resetting the new scene deadline.
            onMode?(target)
            return
        }
        guard screensAwake, config.cycle.enabled, config.sceneIDs.count > 1,
              let deadline = cycleDeadline, now >= deadline else { return }
        cycleDeadline = now.addingTimeInterval(config.cycle.intervalSeconds)
        if let next = SceneCyclePolicy.nextSceneID(in: config.sceneIDs, currentSceneID: config.sceneID) { onScene?(next) }
    }

    func pauseForSleep() { sleeping = true; task?.cancel(); task = nil; cycleDeadline = nil }
    func resumeAfterWake() { sleeping = false; resetSceneDeadline(); restart() }
    func setSessionActive(_ active: Bool) {
        sessionActive = active
        if active { resetSceneDeadline(); restart() }
        else { task?.cancel(); task = nil; cycleDeadline = nil }
    }
    func setScreensAwake(_ awake: Bool) {
        screensAwake = awake
        resetSceneDeadline(); restart()
    }
    func stop() { stopped = true; task?.cancel(); task = nil; configuration = nil; cycleDeadline = nil; manualOverrideUntil = nil; observers = nil }

    private func resetSceneDeadline() {
        guard screensAwake, let config = configuration, config.cycle.enabled, config.sceneIDs.count > 1 else { cycleDeadline = nil; return }
        cycleDeadline = date().addingTimeInterval(config.cycle.intervalSeconds)
    }
    private func restart() {
        task?.cancel(); task = nil
        guard automaticTicks, !stopped, !sleeping, sessionActive, configuration?.active == true else { return }
        guard screensAwake || configuration?.effectiveRules.isEmpty == false else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                evaluate()
                guard !Task.isCancelled, let config = configuration, config.active else { return }
                var delay = !config.effectiveRules.isEmpty ? 30.0 : 3600.0
                let now = date()
                if let cycleDeadline { delay = min(delay, cycleDeadline.timeIntervalSince(now)) }
                if let manualOverrideUntil { delay = min(delay, manualOverrideUntil.timeIntervalSince(now)) }
                do { try await Task.sleep(for: .seconds(max(0.1, delay))) } catch { return }
            }
        }
    }

    private static func currentPowerState() -> AutomationPowerState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return nil }
        if type == kIOPSACPowerValue { return .external }
        if type == kIOPSBatteryPowerValue { return .battery }
        return nil
    }
}

private final class AutomationWorkspaceObservers {
    let center: NotificationCenter
    let tokens: [NSObjectProtocol]
    init(center: NotificationCenter, tokens: [NSObjectProtocol]) { self.center = center; self.tokens = tokens }
    deinit { tokens.forEach { center.removeObserver($0) } }
}
