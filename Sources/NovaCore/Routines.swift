import Foundation

public enum RoutineError: Error, Equatable { case invalidDuration, invalidCycle }
public enum RoutineTimerState: Equatable, Sendable { case idle, running(deadline: Date), paused(remaining: TimeInterval), finished }
public struct RoutineTimer: Equatable, Sendable {
    public private(set) var duration: TimeInterval
    public private(set) var state: RoutineTimerState = .idle
    public init(duration: TimeInterval) throws {
        guard duration.isFinite, duration > 0, duration <= 86400 else { throw RoutineError.invalidDuration }
        self.duration = duration
    }
    public mutating func start(at now: Date) { state = .running(deadline: now.addingTimeInterval(duration)) }
    public func remaining(at now: Date) -> TimeInterval {
        switch state {
        case .idle: duration
        case .running(let deadline): max(0, deadline.timeIntervalSince(now))
        case .paused(let remaining): remaining
        case .finished: 0
        }
    }
    @discardableResult public mutating func refresh(at now: Date) -> Bool {
        guard case .running(let deadline) = state, now >= deadline else { return false }
        state = .finished; return true
    }
    public mutating func pause(at now: Date) {
        guard case .running = state else { return }
        let remaining = remaining(at: now)
        state = remaining > 0 ? .paused(remaining: remaining) : .finished
    }
    public mutating func resume(at now: Date) {
        guard case .paused(let remaining) = state else { return }
        state = .running(deadline: now.addingTimeInterval(remaining))
    }
    public mutating func reset() { state = .idle }
    mutating func restore(state: RoutineTimerState) { self.state = state }
}

public struct PomodoroConfiguration: Codable, Equatable, Sendable {
    public var work: TimeInterval
    public var shortBreak: TimeInterval
    public var longBreak: TimeInterval
    public var workSessionsBeforeLongBreak: Int
    public init(work: TimeInterval = 25 * 60, shortBreak: TimeInterval = 5 * 60, longBreak: TimeInterval = 15 * 60, workSessionsBeforeLongBreak: Int = 4) {
        self.work = work; self.shortBreak = shortBreak; self.longBreak = longBreak; self.workSessionsBeforeLongBreak = workSessionsBeforeLongBreak
    }
    public func validate() throws {
        guard [work, shortBreak, longBreak].allSatisfy({ $0.isFinite && (1...86400).contains($0) }),
              (1...100).contains(workSessionsBeforeLongBreak) else { throw RoutineError.invalidCycle }
    }
}
public enum PomodoroPhase: String, Codable, Sendable { case work, shortBreak, longBreak }
public struct PomodoroRoutine: Equatable, Sendable {
    public let configuration: PomodoroConfiguration
    public private(set) var phase: PomodoroPhase = .work
    public private(set) var completedWorkSessions = 0
    public private(set) var timer: RoutineTimer
    public init(configuration: PomodoroConfiguration = .init()) throws {
        try configuration.validate(); self.configuration = configuration; timer = try RoutineTimer(duration: configuration.work)
    }
    public mutating func start(at now: Date) { timer.start(at: now) }
    public mutating func pause(at now: Date) { advance(at: now); timer.pause(at: now) }
    public mutating func resume(at now: Date) { timer.resume(at: now) }
    public mutating func reset() {
        phase = .work; completedWorkSessions = 0; timer = try! RoutineTimer(duration: configuration.work)
    }
    mutating func restore(phase: PomodoroPhase, completedWorkSessions: Int, timer: RoutineTimer) {
        self.phase = phase; self.completedWorkSessions = completedWorkSessions; self.timer = timer
    }
    /// Advances from prior deadlines so sleeping does not reset or extend a cycle.
    public mutating func advance(at now: Date) {
        while case .running(let deadline) = timer.state, deadline <= now {
            var anchor = deadline
            switch phase {
            case .work:
                completedWorkSessions += 1
                phase = completedWorkSessions % configuration.workSessionsBeforeLongBreak == 0 ? .longBreak : .shortBreak
            case .shortBreak, .longBreak:
                phase = .work
                if completedWorkSessions % configuration.workSessionsBeforeLongBreak == 0 {
                    let count = configuration.workSessionsBeforeLongBreak
                    let cycleDuration = configuration.work * Double(count) + configuration.shortBreak * Double(count - 1) + configuration.longBreak
                    let cycles = Int(max(0, now.timeIntervalSince(anchor)) / cycleDuration)
                    completedWorkSessions += cycles * count
                    anchor = anchor.addingTimeInterval(Double(cycles) * cycleDuration)
                }
            }
            let duration: TimeInterval
            switch phase { case .work: duration = configuration.work; case .shortBreak: duration = configuration.shortBreak; case .longBreak: duration = configuration.longBreak }
            timer = try! RoutineTimer(duration: duration); timer.start(at: anchor)
        }
    }
}
