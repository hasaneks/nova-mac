import Foundation
import Observation
import AppKit

@MainActor @Observable final class RoutineCoordinator {
    private(set) var pomodoro: PomodoroRoutine = try! .init()
    private(set) var eyeRemaining: TimeInterval = 20 * 60
    private(set) var eyeResting = false
    private(set) var eyeRunning = false
    private(set) var breathingRemaining: TimeInterval = 2 * 60
    private(set) var breathingRunning = false
    private(set) var breathingInhaling = true
    private(set) var breathingProgress = 0.0
    private(set) var pomodoroRemaining: TimeInterval = 25 * 60
    private(set) var waterRemaining: TimeInterval = 60 * 60
    private(set) var waterRunning = false
    private(set) var quietHoursActive = false
    /// Countdown or stopwatch set in the notch (independent of the Pomodoro cycle).
    private(set) var focus = FocusTimer(minutes: FocusTimer.pomodoroMinutes)
    /// The focus readout (time left, or time counted), refreshed on every tick.
    private(set) var focusDisplay: TimeInterval = Double(FocusTimer.pomodoroMinutes * 60)
    /// Minutes on the notch ruler; shared so every display's panel shows the same value.
    var focusDraftMinutes = FocusTimer.pomodoroMinutes
    /// The ruler is open over a running or finished timer to change its time.
    var focusEditing = false
    private(set) var presentationTheme: Theme = .system
    private(set) var presentationAccent: SceneAccent = .mint
    @ObservationIgnored private var presentationSuspended = false
    var breakPresentationSuspended: Bool { stopped || sleeping || presentationSuspended }

    func setPresentationSuspended(_ suspended: Bool) {
        presentationSuspended = suspended
        breakPresenter?.setSuspended(breakPresentationSuspended)
    }

    func configurePresentation(theme: Theme, accent: SceneAccent) {
        if presentationTheme != theme { presentationTheme = theme }
        if presentationAccent != accent { presentationAccent = accent }
    }
    var onNotice: ((String) -> Void)?
    var onEvent: ((RoutineNotice) -> Void)?
    var onCancelNotices: ((RoutineKind) -> Void)?
    @ObservationIgnored private var preferences = RoutinePreferences()
    @ObservationIgnored private var enabled = AppearancePreferences()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var eyeDeadline: Date?
    @ObservationIgnored private var breathingStart: Date?
    @ObservationIgnored private var breathingDeadline: Date?
    @ObservationIgnored private var waterDeadline: Date?
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let automaticallySchedules: Bool
    @ObservationIgnored private var sleeping = false
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var workspaceObservers: RoutineWorkspaceObservers?
    @ObservationIgnored private var noticeGenerations = Dictionary(uniqueKeysWithValues: RoutineKind.allCases.map { ($0, UUID()) })
    @ObservationIgnored private var breakPresenter: RoutineBreakPresenter?
    /// Sessions waiting for typing to stop; checked every few seconds and never longer than a minute.
    @ObservationIgnored private var pendingAlerts: [RoutineKind: PendingAlert] = [:]
    private struct PendingAlert { var notice: RoutineNoticeKind; var since: Date; var lastCheck: Date }
    /// Running timers survive quitting Nova; only the live app (automatic scheduling) persists them.
    @ObservationIgnored private let stateStore: UserDefaults?
    @ObservationIgnored private var restoredSavedState = false
    private static let stateKey = "NovaRoutineState"

    init(now: @escaping @MainActor () -> Date = { Date() }, automaticallySchedules: Bool = true,
         observeWorkspace: Bool = true) {
        clock = now; self.automaticallySchedules = automaticallySchedules
        stateStore = automaticallySchedules ? .standard : nil
        if observeWorkspace {
            let center = NSWorkspace.shared.notificationCenter
            let sleep = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pauseForSystemSleep() }
            }
            let wake = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resumeAfterSystemSleep() }
            }
            workspaceObservers = RoutineWorkspaceObservers(center: center, tokens: [sleep, wake])
        }
    }

    var pomodoroRunning: Bool { if case .running = pomodoro.timer.state { true } else { false } }
    var pomodoroPhase: PomodoroPhase { pomodoro.phase }
    /// When the running water reminder is due (native widget countdown); nil while paused or off.
    var waterDueDate: Date? { waterRunning ? waterDeadline : nil }
    var focusRunning: Bool { focus.isRunning }
    var anyRunning: Bool { pomodoroRunning || eyeRunning || breathingRunning || waterRunning || focusRunning }
    func noticeGeneration(for kind: RoutineKind) -> UUID { noticeGenerations[kind]! }

    func configure(_ value: RoutinePreferences, enabled: AppearancePreferences) {
        guard (try? value.validate()) != nil else { return }
        let wasStopped = stopped
        stopped = false
        breakPresenter?.setSuspended(breakPresentationSuspended)
        // The first configuration always runs in full so saved timers are restored after it.
        guard !restoredSavedState || wasStopped || preferences != value || self.enabled != enabled else { return }
        let previous = preferences
        preferences = value; self.enabled = enabled
        refreshQuietHours(at: clock())
        if previous.quietHours != value.quietHours {
            for kind in RoutineKind.allCases { cancelNotices(kind) }
        }
        for kind in RoutineKind.allCases where previous.alertStyle(for: kind) != value.alertStyle(for: kind) {
            breakPresenter?.dismiss(kind: kind); pendingAlerts[kind] = nil
        }
        if previous.pomodoro != value.pomodoro || !enabled.pomodoroEnabled { resetPomodoro() }
        else if previous.pomodoroChannels != value.pomodoroChannels { cancelNotices(.pomodoro) }
        if previous.eyeIntervalMinutes != value.eyeIntervalMinutes || previous.eyeRestSeconds != value.eyeRestSeconds || !enabled.eyeEnabled { resetEye() }
        else if previous.eyeChannels != value.eyeChannels { cancelNotices(.eye) }
        if previous.breathingInhaleSeconds != value.breathingInhaleSeconds || previous.breathingExhaleSeconds != value.breathingExhaleSeconds || previous.breathingDurationMinutes != value.breathingDurationMinutes || !enabled.breathingEnabled { resetBreathing() }
        else if previous.breathingChannels != value.breathingChannels { cancelNotices(.breathing) }
        if !enabled.waterEnabled { resetWater() }
        else if previous.waterIntervalMinutes != value.waterIntervalMinutes {
            let wasRunning = waterRunning
            resetWater()
            if wasRunning { restartWater(after: value.waterIntervalMinutes) }
        } else if previous.waterChannels != value.waterChannels { cancelNotices(.water) }
        if !restoredSavedState {
            restoredSavedState = true
            restoreSavedState()
        }
        schedule()
    }

    private func restoreSavedState() {
        guard let stateStore, let data = stateStore.data(forKey: Self.stateKey),
              let saved = try? JSONDecoder().decode(RoutineRuntimeState.self, from: data) else { return }
        let date = clock()
        if enabled.pomodoroEnabled, let routine = saved.restoredPomodoro(configuration: preferences.pomodoro, at: date) {
            pomodoro = routine
            pomodoroRemaining = routine.timer.remaining(at: date)
        }
        if enabled.eyeEnabled, let eye = saved.eye, eye.remaining.isFinite, eye.remaining >= 0 {
            eyeRunning = eye.isRunning; eyeDeadline = eye.deadline
            eyeResting = saved.eyeResting && eye.isRunning
            eyeRemaining = eye.deadline.map { max(0, $0.timeIntervalSince(date)) } ?? eye.remaining
        }
        if enabled.waterEnabled, let water = saved.water, water.remaining.isFinite, water.remaining >= 0 {
            waterRunning = water.isRunning; waterDeadline = water.deadline
            waterRemaining = water.deadline.map { max(0, $0.timeIntervalSince(date)) } ?? water.remaining
        }
        if let timer = saved.restoredFocus(at: date) {
            focus = timer
            if timer.mode == .countdown { focusDraftMinutes = FocusTimer.clampedMinutes(Int((timer.duration / 60).rounded())) }
        }
        // Overdue deadlines roll forward silently; reminders missed while closed are not replayed.
        tick(at: date, allowNotices: false)
    }

    private func saveState() {
        guard let stateStore, restoredSavedState else { return }
        let pomodoroInterval: RoutineRuntimeState.Interval?
        switch pomodoro.timer.state {
        case .running(let deadline): pomodoroInterval = .init(deadline: deadline, remaining: pomodoro.timer.remaining(at: clock()))
        case .paused(let remaining): pomodoroInterval = .init(deadline: nil, remaining: remaining)
        case .idle, .finished: pomodoroInterval = nil
        }
        let initialEye = Double(preferences.eyeIntervalMinutes * 60)
        let initialWater = Double(preferences.waterIntervalMinutes * 60)
        let state = RoutineRuntimeState(
            pomodoroConfiguration: preferences.pomodoro, pomodoroPhase: pomodoro.phase,
            pomodoroCompletedSessions: pomodoro.completedWorkSessions, pomodoro: pomodoroInterval,
            eye: eyeRunning || abs(eyeRemaining - initialEye) > 0.5 ? .init(deadline: eyeRunning ? eyeDeadline : nil, remaining: eyeRemaining) : nil,
            eyeResting: eyeResting,
            water: waterRunning || abs(waterRemaining - initialWater) > 0.5 ? .init(deadline: waterRunning ? waterDeadline : nil, remaining: waterRemaining) : nil,
            focus: focus.phase == .running || focus.phase == .paused ? focus : nil)
        if state.isEmpty { stateStore.removeObject(forKey: Self.stateKey) }
        else if let data = try? JSONEncoder().encode(state) { stateStore.set(data, forKey: Self.stateKey) }
    }
    // MARK: Focus timer

    private var focusAllowed: Bool { !sleeping && !stopped }

    /// Starts a countdown of `minutes` (the ruler or a quick chip), replacing any focus timer.
    func startFocus(minutes: Int, purpose: FocusTimer.Purpose = .focus) {
        guard focusAllowed else { return }
        let date = clock()
        cancelNotices(.focus)
        focus = FocusTimer(minutes: minutes, purpose: purpose)
        focus.start(at: date)
        focusDraftMinutes = FocusTimer.clampedMinutes(minutes)
        focusEditing = false
        focusDisplay = focus.display(at: date)
        schedule()
    }
    func startStopwatch() {
        guard focusAllowed else { return }
        let date = clock()
        cancelNotices(.focus)
        focus = .stopwatch()
        focus.start(at: date)
        focusEditing = false
        focusDisplay = 0
        schedule()
    }
    /// Pause, resume, or start again after the end. A press that lands after the deadline but before
    /// the next tick only finishes the countdown (with its notice); it does not restart it.
    func toggleFocus() {
        guard focusAllowed else { return }
        let date = clock()
        if settleFocus(at: date) { schedule(); return }
        if focus.phase == .finished { cancelNotices(.focus) }
        if focus.phase == .idle, focus.mode == .countdown { focus.setMinutes(focusDraftMinutes) }
        focus.toggle(at: date)
        focusDisplay = focus.display(at: date)
        schedule()
    }
    /// Adds (or with a negative value removes) time from the running or finished countdown.
    func extendFocus(minutes: Int) {
        guard focusAllowed, focus.mode == .countdown, focus.phase != .idle else { return }
        let date = clock()
        // More time in the gap after the deadline simply keeps the countdown going; no end notice.
        cancelNotices(.focus)
        focus.extend(by: Double(minutes * 60), at: date)
        focusDisplay = focus.display(at: date)
        schedule()
    }
    /// Applies the ruler to a timer that is already under way: the countdown keeps going with this much left.
    func applyFocusDraft() {
        guard focusAllowed else { return }
        focusEditing = false
        guard focus.mode == .countdown, focus.phase != .idle else { startFocus(minutes: focusDraftMinutes); return }
        let date = clock()
        cancelNotices(.focus)
        focus.setRemaining(Double(focusDraftMinutes * 60), at: date)
        focusDisplay = focus.display(at: date)
        schedule()
    }
    /// The five-minute rest offered when a Pomodoro-length focus ends.
    func startFocusBreak() { startFocus(minutes: FocusTimer.breakMinutes, purpose: .rest) }
    func resetFocus() {
        cancelNotices(.focus)
        let mode = focus.mode
        focus = mode == .stopwatch ? .stopwatch() : FocusTimer(minutes: focusDraftMinutes)
        focusEditing = false
        focusDisplay = focus.display(at: clock())
        schedule()
    }

    /// Finishes a countdown whose deadline has passed but which no tick has caught yet, emitting its notice
    /// and saving the end state. Returns true when it finished now.
    @discardableResult private func settleFocus(at date: Date, allowNotices: Bool = true) -> Bool {
        guard focus.isRunning else { return false }
        let deadline = focus.deadline
        guard focus.refresh(at: date), let deadline else {
            // A stopwatch that reached its maximum stops without a notice.
            if !focus.isRunning { focusDisplay = focus.display(at: date); saveState() }
            return false
        }
        focusEditing = false
        focusDisplay = focus.display(at: date)
        if allowNotices { emit(.focusFinished, at: deadline, now: date) }
        saveState()
        return true
    }

    #if DEBUG
    /// Gallery only: shows `timer` as it reads at `date`; never saved, and the tick is not started.
    func galleryFocusFixture(_ timer: FocusTimer, at date: Date, editing: Bool = false, draft: Int? = nil) {
        focus = timer; focusDisplay = timer.display(at: date); focusEditing = editing
        if let draft { focusDraftMinutes = draft }
    }
    #endif

    func togglePomodoro() {
        guard enabled.pomodoroEnabled, !sleeping, !stopped else { return }
        let date = clock()
        if pomodoroRunning { cancelNotices(.pomodoro) }
        switch pomodoro.timer.state {
        case .running: pomodoro.pause(at: date)
        case .paused: pomodoro.resume(at: date)
        default: pomodoro.start(at: date)
        }
        tick(at: date); schedule()
    }
    func resetPomodoro() {
        cancelNotices(.pomodoro)
        pomodoro = try! PomodoroRoutine(configuration: preferences.pomodoro)
        pomodoroRemaining = preferences.pomodoro.work
        schedule()
    }
    func toggleEye() {
        guard enabled.eyeEnabled, !sleeping, !stopped else { return }
        let date = clock()
        tick(at: date, suppressFor: [.eye])
        if eyeRunning {
            cancelNotices(.eye)
            eyeRemaining = max(0, eyeDeadline?.timeIntervalSince(date) ?? eyeRemaining)
            eyeDeadline = nil; eyeRunning = false
        } else {
            eyeDeadline = date.addingTimeInterval(eyeRemaining > 0 ? eyeRemaining : Double(preferences.eyeIntervalMinutes * 60))
            eyeRunning = true
        }
        schedule()
    }
    func resetEye() {
        cancelNotices(.eye)
        eyeDeadline = nil; eyeRunning = false; eyeResting = false
        eyeRemaining = Double(preferences.eyeIntervalMinutes * 60); schedule()
    }
    func snoozeEye() {
        guard enabled.eyeEnabled, eyeRunning, !stopped, !sleeping else { return }
        cancelNotices(.eye)
        eyeResting = false
        eyeRemaining = Double(preferences.eyeSnoozeMinutes * 60)
        eyeDeadline = clock().addingTimeInterval(eyeRemaining)
        schedule()
    }
    func skipEyeBreak() {
        guard enabled.eyeEnabled, eyeRunning, !stopped, !sleeping else { return }
        cancelNotices(.eye); eyeResting = false
        eyeRemaining = Double(preferences.eyeIntervalMinutes * 60)
        eyeDeadline = clock().addingTimeInterval(eyeRemaining); schedule()
    }
    /// Shows a session or card once with sample timing; it never changes a routine's timer.
    func previewAlert(_ kind: RoutineKind, style: RoutineAlertStyle) {
        guard !breakPresentationSuspended, automaticallySchedules else { return }
        let date = clock()
        switch style {
        case .session:
            let end: Date
            switch kind {
            case .eye: end = date.addingTimeInterval(Double(preferences.eyeRestSeconds))
            case .water: end = date.addingTimeInterval(Self.waterSessionSeconds)
            case .breathing: end = date.addingTimeInterval(2 * Double(preferences.breathingInhaleSeconds + preferences.breathingExhaleSeconds))
            case .pomodoro, .focus: end = date.addingTimeInterval(preferences.pomodoro.shortBreak)
            }
            let close = RoutineSessionActions(skip: {}, snooze: kind == .eye || kind == .water ? {} : nil, acknowledge: kind == .water ? {} : nil)
            presenter.showSession(sessionModel(kind, start: date, end: end), actions: close, theme: presentationTheme)
        case .card:
            presenter.showCard(kind: kind, notice: nil, coordinator: self)
        case .notch, .notification, .silent:
            break
        }
    }
    func toggleBreathing() {
        guard enabled.breathingEnabled, !sleeping, !stopped else { return }
        let date = clock()
        refreshQuietHours(at: date)
        if breathingRunning {
            breathingRemaining = max(0, breathingDeadline?.timeIntervalSince(date) ?? breathingRemaining)
            cancelNotices(.breathing); breathingRunning = false; breathingDeadline = nil; schedule(); return
        }
        let duration = Double(preferences.breathingDurationMinutes * 60)
        if breathingStart != nil, breathingRemaining > 0 {
            breathingStart = date.addingTimeInterval(-(duration - breathingRemaining))
        } else {
            breathingStart = date; breathingRemaining = duration
            breathingInhaling = true; breathingProgress = 0
        }
        breathingDeadline = date.addingTimeInterval(breathingRemaining); breathingRunning = true
        schedule()
        if preferences.alertStyle(for: .breathing) == .session, !quietHoursActive, automaticallySchedules, !breakPresentationSuspended,
           let start = breathingStart, let end = breathingDeadline {
            showSession(sessionModel(.breathing, start: start, end: end))
        }
    }
    func resetBreathing() {
        cancelNotices(.breathing)
        breathingDeadline = nil; breathingStart = nil; breathingRunning = false
        breathingInhaling = true; breathingProgress = 0
        breathingRemaining = Double(preferences.breathingDurationMinutes * 60); schedule()
    }
    func toggleWater() {
        guard enabled.waterEnabled, !sleeping, !stopped else { return }
        let date = clock()
        if waterRunning {
            cancelNotices(.water)
            waterRemaining = max(0, waterDeadline?.timeIntervalSince(date) ?? waterRemaining)
            waterDeadline = nil; waterRunning = false
        } else {
            waterRemaining = waterRemaining > 0 ? waterRemaining : Double(preferences.waterIntervalMinutes * 60)
            waterDeadline = date.addingTimeInterval(waterRemaining); waterRunning = true
        }
        schedule()
    }
    func resetWater() {
        cancelNotices(.water)
        waterDeadline = nil; waterRunning = false
        waterRemaining = Double(preferences.waterIntervalMinutes * 60); schedule()
    }
    func acknowledgeWater() {
        guard enabled.waterEnabled, waterRunning, !sleeping, !stopped else { return }
        cancelNotices(.water)
        restartWater(after: preferences.waterIntervalMinutes)
    }
    func snoozeWater() {
        guard enabled.waterEnabled, waterRunning, !sleeping, !stopped else { return }
        cancelNotices(.water)
        restartWater(after: preferences.waterSnoozeMinutes)
    }
    private func restartWater(after minutes: Int) {
        waterRemaining = Double(minutes * 60)
        waterDeadline = clock().addingTimeInterval(waterRemaining); waterRunning = true
        schedule()
    }
    func stop() {
        stopped = true; task?.cancel(); task = nil
        breakPresenter?.setSuspended(true)
        for kind in RoutineKind.allCases { cancelNotices(kind) }
    }
    func refresh(at date: Date? = nil) {
        guard !stopped, !sleeping else { return }
        tick(at: date ?? clock())
    }
    func pauseForSystemSleep() {
        sleeping = true; task?.cancel(); task = nil
        breakPresenter?.setSuspended(true)
        for kind in RoutineKind.allCases { cancelNotices(kind) }
    }
    func resumeAfterSystemSleep() {
        guard sleeping else { return }
        sleeping = false
        guard !stopped else { return }
        breakPresenter?.setSuspended(breakPresentationSuspended)
        tick(at: clock(), allowNotices: false)
        schedule()
    }
    /// One-second tick while any routine runs. It also drives every visible countdown (widgets, notch, menu bar),
    /// so it cannot sleep to the next deadline until those surfaces report whether they show seconds; the notch's
    /// own pulse clock already wakes only at pulse edges and stops while the notch is hidden.
    private func schedule() {
        saveState()
        task?.cancel(); task = nil
        guard anyRunning, automaticallySchedules, !sleeping, !stopped else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                tick(at: clock())
                if !anyRunning { break }
            }
        }
    }
    private func refreshQuietHours(at date: Date) {
        let wasQuiet = quietHoursActive
        quietHoursActive = preferences.quietHours.contains(date)
        if quietHoursActive && !wasQuiet {
            for kind in RoutineKind.allCases { cancelNotices(kind) }
        }
    }
    private func tick(at date: Date, allowNotices: Bool = true, suppressFor: Set<RoutineKind> = []) {
        guard date.timeIntervalSince1970.isFinite, (0...253402300799).contains(date.timeIntervalSince1970) else { return }
        refreshQuietHours(at: date)
        if allowNotices { processPendingAlerts(at: date, suppressFor: suppressFor) }
        if pomodoroRunning {
            let deadline: Date? = { if case .running(let value) = pomodoro.timer.state { value } else { nil } }()
            pomodoro.advance(at: date)
            pomodoroRemaining = pomodoro.timer.remaining(at: date)
            if let deadline, date >= deadline, case .running(let nextDeadline) = pomodoro.timer.state {
                let duration: TimeInterval
                switch pomodoro.phase {
                case .work: duration = preferences.pomodoro.work
                case .shortBreak: duration = preferences.pomodoro.shortBreak
                case .longBreak: duration = preferences.pomodoro.longBreak
                }
                let phaseStart = nextDeadline.addingTimeInterval(-duration)
                let kind: RoutineNoticeKind
                switch pomodoro.phase {
                case .work: kind = .pomodoroWork
                case .shortBreak: kind = .pomodoroShortBreak
                case .longBreak: kind = .pomodoroLongBreak
                }
                if allowNotices && !suppressFor.contains(.pomodoro) { emit(kind, at: phaseStart, now: date) }
            }
        } else { pomodoroRemaining = pomodoro.timer.remaining(at: date) }
        settleFocus(at: date, allowNotices: allowNotices && !suppressFor.contains(.focus))
        if focus.phase != .idle { focusDisplay = focus.display(at: date) }
        if eyeRunning, let deadline = eyeDeadline {
            if date >= deadline, pendingAlerts[.eye] == nil {
                if !eyeResting && allowNotices && !quietHoursActive && !preferences.quietHours.contains(deadline)
                    && !suppressFor.contains(.eye) && date.timeIntervalSince(deadline) <= 60 {
                    switch alertDecision(for: .eyeRest, waited: 0) {
                    case .wait:
                        // The rest starts only when the session can appear; the timer holds at zero meanwhile.
                        pendingAlerts[.eye] = PendingAlert(notice: .eyeRest, since: date, lastCheck: date)
                    case .deliver(let style):
                        beginEyeRest(at: date)
                        emit(.eyeRest, at: deadline, now: date, style: style)
                    }
                } else {
                    breakPresenter?.dismiss(kind: .eye)
                    eyeResting = false
                    eyeDeadline = date.addingTimeInterval(Double(preferences.eyeIntervalMinutes * 60))
                }
            }
            eyeRemaining = max(0, eyeDeadline?.timeIntervalSince(date) ?? 0)
        }
        if waterRunning, let deadline = waterDeadline {
            if date >= deadline {
                // Move forward once from the current time; overdue intervals never generate a reminder burst.
                waterDeadline = date.addingTimeInterval(Double(preferences.waterIntervalMinutes * 60))
                if allowNotices && !suppressFor.contains(.water) { emit(.waterReminder, at: deadline, now: date) }
            }
            waterRemaining = max(0, waterDeadline?.timeIntervalSince(date) ?? 0)
        }
        if breathingRunning, let deadline = breathingDeadline, let start = breathingStart {
            breathingRemaining = max(0, deadline.timeIntervalSince(date))
            if breathingRemaining == 0 {
                // Finish state first; emitting after reset keeps its completion notice from being cancelled.
                resetBreathing()
                if allowNotices && !suppressFor.contains(.breathing) { emit(.breathingCompleted, at: deadline, now: date) }
                return
            }
            let inhale = Double(preferences.breathingInhaleSeconds)
            let exhale = Double(preferences.breathingExhaleSeconds)
            let phase = max(0, date.timeIntervalSince(start)).truncatingRemainder(dividingBy: inhale + exhale)
            breathingInhaling = phase < inhale
            breathingProgress = breathingInhaling ? phase / inhale : 1 - (phase - inhale) / exhale
        }
    }
    private func cancelNotices(_ kind: RoutineKind) {
        pendingAlerts[kind] = nil
        breakPresenter?.dismiss(kind: kind)
        noticeGenerations[kind] = UUID()
        onCancelNotices?(kind)
    }
    private func beginEyeRest(at date: Date) {
        eyeResting = true
        eyeDeadline = date.addingTimeInterval(Double(preferences.eyeRestSeconds))
    }
    /// Retries waiting sessions every few seconds; quiet hours or a stale wait drop them.
    private func processPendingAlerts(at date: Date, suppressFor: Set<RoutineKind>) {
        for (kind, pending) in pendingAlerts where !suppressFor.contains(kind) {
            guard date.timeIntervalSince(pending.lastCheck) >= RoutineAlertGate.retryInterval || date < pending.lastCheck else { continue }
            let waited = date.timeIntervalSince(pending.since)
            if quietHoursActive || !waited.isFinite || waited < 0 || waited > RoutineAlertGate.maximumWait + 30 {
                pendingAlerts[kind] = nil; continue
            }
            switch alertDecision(for: pending.notice, waited: waited) {
            case .wait:
                pendingAlerts[kind]?.lastCheck = date
            case .deliver(let style):
                pendingAlerts[kind] = nil
                if kind == .eye {
                    guard eyeRunning else { continue }
                    beginEyeRest(at: date)
                    eyeRemaining = Double(preferences.eyeRestSeconds)
                }
                emit(pending.notice, at: date, now: date, style: style)
            }
        }
    }
    /// Only a session checks typing and full screen; other styles deliver as chosen.
    /// While Standby or Ambient suspends the presenter, a session or card becomes a notch notice
    /// instead of being dropped; it is not replayed after Standby closes, since the moment has passed.
    private func alertDecision(for notice: RoutineNoticeKind, waited: TimeInterval) -> RoutineAlertDecision {
        let style = preferences.alertStyle(for: notice.routine)
        guard automaticallySchedules else { return .deliver(style) }
        let surface = RoutineAlertGate.surface(for: notice, style: style)
        if breakPresentationSuspended && surface != .none { return .deliver(.notch) }
        guard surface == .session else { return .deliver(style) }
        return RoutineAlertGate.decide(style: style,
            secondsSinceKeyDown: preferences.deferWhileTyping ? RoutineAlertContext.secondsSinceKeyDown() : .infinity,
            waited: waited,
            frontmostFullScreen: preferences.deferInFullScreen && RoutineAlertContext.frontmostIsFullScreen(),
            deferWhileTyping: preferences.deferWhileTyping, deferInFullScreen: preferences.deferInFullScreen)
    }
    /// Delivers a due notice by its alert style. A session may first wait for typing to stop (see `processPendingAlerts`).
    private func emit(_ kind: RoutineNoticeKind, at date: Date, now: Date, style resolved: RoutineAlertStyle? = nil) {
        let routine = kind.routine
        guard !preferences.quietHours.contains(now), !preferences.quietHours.contains(date),
              RoutineNotice(kind: kind, date: date, channels: .init()).isFresh(at: now) else { return }
        pendingAlerts[routine] = nil
        let style: RoutineAlertStyle
        if let resolved { style = resolved }
        else {
            switch alertDecision(for: kind, waited: 0) {
            case .wait: pendingAlerts[routine] = PendingAlert(notice: kind, since: now, lastCheck: now); return
            case .deliver(let value): style = value
            }
        }
        let event = RoutineNotice(kind: kind, date: date, channels: preferences.deliveryChannels(for: routine, style: style),
            sourceGeneration: noticeGeneration(for: routine))
        if automaticallySchedules, !breakPresentationSuspended {
            switch RoutineAlertGate.surface(for: kind, style: style) {
            case .session:
                if let model = dueSessionModel(for: kind, at: now) { showSession(model) }
            case .card:
                // A work-start card follows the break session it ends.
                if kind == .pomodoroWork { breakPresenter?.dismiss(kind: .pomodoro) }
                presenter.showCard(kind: routine, notice: kind, coordinator: self)
            case .none:
                break
            }
        }
        guard event.channels.anyEnabled else { return }
        if let onEvent { onEvent(event) }
        else if event.channels.notchEnabled { onNotice?(L(kind.localizationKey)) }
    }
    static let waterSessionSeconds: TimeInterval = 30
    private func sessionModel(_ kind: RoutineKind, start: Date, end: Date) -> RoutineSessionModel {
        let modelKind: RoutineSessionModel.Kind
        switch kind {
        case .eye: modelKind = .eye
        case .water: modelKind = .water
        case .breathing: modelKind = .breathing
        case .pomodoro, .focus: modelKind = .pomodoroBreak(pomodoro.phase == .work ? .shortBreak : pomodoro.phase)
        }
        return RoutineSessionModel(kind: modelKind, start: start, end: end,
            inhaleSeconds: Double(preferences.breathingInhaleSeconds), exhaleSeconds: Double(preferences.breathingExhaleSeconds),
            breathOrigin: start, snoozeMinutes: kind == .water ? preferences.waterSnoozeMinutes : preferences.eyeSnoozeMinutes,
            restSeconds: preferences.eyeRestSeconds)
    }
    private func dueSessionModel(for notice: RoutineNoticeKind, at date: Date) -> RoutineSessionModel? {
        switch notice {
        case .eyeRest:
            guard eyeResting, let end = eyeDeadline else { return nil }
            return sessionModel(.eye, start: end.addingTimeInterval(-Double(preferences.eyeRestSeconds)), end: end)
        case .waterReminder:
            return sessionModel(.water, start: date, end: date.addingTimeInterval(Self.waterSessionSeconds))
        case .pomodoroShortBreak, .pomodoroLongBreak:
            guard case .running(let end) = pomodoro.timer.state else { return nil }
            let duration = notice == .pomodoroLongBreak ? preferences.pomodoro.longBreak : preferences.pomodoro.shortBreak
            return sessionModel(.pomodoro, start: end.addingTimeInterval(-duration), end: end)
        case .pomodoroWork, .breathingCompleted, .focusFinished:
            return nil
        }
    }
    private func showSession(_ model: RoutineSessionModel) {
        let actions: RoutineSessionActions
        switch model.kind {
        case .eye: actions = .init(skip: { [weak self] in self?.skipEyeBreak() }, snooze: { [weak self] in self?.snoozeEye() })
        // Dismissing water keeps the full interval the reminder already re-armed; only snooze shortens it.
        case .water: actions = .init(skip: {}, snooze: { [weak self] in self?.snoozeWater() }, acknowledge: { [weak self] in self?.acknowledgeWater() })
        case .breathing: actions = .init(skip: { [weak self] in self?.resetBreathing() })
        // Leaving a Pomodoro break session keeps the break timer running.
        case .pomodoroBreak: actions = .init(skip: {})
        }
        presenter.showSession(model, actions: actions, theme: presentationTheme)
    }
    private var presenter: RoutineBreakPresenter {
        if let breakPresenter { return breakPresenter }
        let value = RoutineBreakPresenter()
        value.setSuspended(breakPresentationSuspended)
        breakPresenter = value
        return value
    }
}

private final class RoutineWorkspaceObservers {
    let center: NotificationCenter
    let tokens: [NSObjectProtocol]
    init(center: NotificationCenter, tokens: [NSObjectProtocol]) { self.center = center; self.tokens = tokens }
    deinit { tokens.forEach(center.removeObserver) }
}
