import Foundation

/// Running routine timers saved across app launches. Breathing is a short guided session and is not kept.
/// Deadlines are absolute, so time spent while Nova was closed counts; overdue intervals never replay reminders.
public struct RoutineRuntimeState: Codable, Equatable, Sendable {
    /// A timer that is either running toward `deadline` or paused with `remaining` seconds left.
    public struct Interval: Codable, Equatable, Sendable {
        public var deadline: Date?
        public var remaining: TimeInterval
        public init(deadline: Date?, remaining: TimeInterval) { self.deadline = deadline; self.remaining = remaining }
        public var isRunning: Bool { deadline != nil }
    }

    public var pomodoroConfiguration: PomodoroConfiguration
    public var pomodoroPhase: PomodoroPhase
    public var pomodoroCompletedSessions: Int
    /// nil when the Pomodoro timer is idle.
    public var pomodoro: Interval?
    public var eye: Interval?
    public var eyeResting: Bool
    public var water: Interval?
    /// A running or paused notch countdown or stopwatch; idle and finished timers are not kept.
    public var focus: FocusTimer?

    public init(pomodoroConfiguration: PomodoroConfiguration, pomodoroPhase: PomodoroPhase = .work, pomodoroCompletedSessions: Int = 0,
                pomodoro: Interval? = nil, eye: Interval? = nil, eyeResting: Bool = false, water: Interval? = nil,
                focus: FocusTimer? = nil) {
        self.pomodoroConfiguration = pomodoroConfiguration; self.pomodoroPhase = pomodoroPhase
        self.pomodoroCompletedSessions = pomodoroCompletedSessions; self.pomodoro = pomodoro
        self.eye = eye; self.eyeResting = eyeResting; self.water = water; self.focus = focus
    }

    private enum CodingKeys: String, CodingKey {
        case pomodoroConfiguration, pomodoroPhase, pomodoroCompletedSessions, pomodoro, eye, eyeResting, water, focus
    }

    public init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        pomodoroConfiguration = try v.decode(PomodoroConfiguration.self, forKey: .pomodoroConfiguration)
        pomodoroPhase = try v.decode(PomodoroPhase.self, forKey: .pomodoroPhase)
        pomodoroCompletedSessions = try v.decode(Int.self, forKey: .pomodoroCompletedSessions)
        pomodoro = try v.decodeIfPresent(Interval.self, forKey: .pomodoro)
        eye = try v.decodeIfPresent(Interval.self, forKey: .eye)
        eyeResting = try v.decode(Bool.self, forKey: .eyeResting)
        water = try v.decodeIfPresent(Interval.self, forKey: .water)
        // A damaged or newer focus entry is dropped without losing the other timers.
        focus = (try? v.decodeIfPresent(FocusTimer.self, forKey: .focus)).flatMap { $0.isValid ? $0 : nil }
    }

    public var isEmpty: Bool { pomodoro == nil && eye == nil && water == nil && focus == nil }

    /// The saved focus timer; nil (idle) when its time ran out while Nova was closed, so no stale end state returns.
    public func restoredFocus(at now: Date) -> FocusTimer? {
        guard var timer = focus, timer.isValid, timer.phase == .running || timer.phase == .paused else { return nil }
        if timer.refresh(at: now) { return nil }
        return timer
    }

    /// Rebuilds the Pomodoro cycle and advances it to `now`; nil when the saved cycle no longer matches settings.
    public func restoredPomodoro(configuration: PomodoroConfiguration, at now: Date) -> PomodoroRoutine? {
        guard configuration == pomodoroConfiguration, let interval = pomodoro,
              interval.remaining.isFinite, interval.remaining >= 0, pomodoroCompletedSessions >= 0 else { return nil }
        let state: RoutineTimerState = interval.deadline.map { .running(deadline: $0) } ?? .paused(remaining: interval.remaining)
        guard var routine = try? PomodoroRoutine(configuration: configuration, phase: pomodoroPhase,
                                                 completedWorkSessions: pomodoroCompletedSessions, state: state) else { return nil }
        routine.advance(at: now)
        return routine
    }
}

extension PomodoroRoutine {
    /// Restores a saved cycle position; the timer length follows the phase.
    public init(configuration: PomodoroConfiguration, phase: PomodoroPhase, completedWorkSessions: Int, state: RoutineTimerState) throws {
        try self.init(configuration: configuration)
        let duration: TimeInterval
        switch phase {
        case .work: duration = configuration.work
        case .shortBreak: duration = configuration.shortBreak
        case .longBreak: duration = configuration.longBreak
        }
        self.restore(phase: phase, completedWorkSessions: completedWorkSessions, timer: try RoutineTimer(duration: duration, state: state))
    }
}

extension RoutineTimer {
    public init(duration: TimeInterval, state: RoutineTimerState) throws {
        try self.init(duration: duration)
        self.restore(state: state)
    }
}
