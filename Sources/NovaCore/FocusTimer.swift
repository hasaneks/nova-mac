import Foundation

/// A user-set countdown or a stopwatch started from the notch. Time is kept as an absolute anchor
/// (`runningSince`) plus the time already counted, so sleep and relaunch never stretch or reset it.
public struct FocusTimer: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable { case countdown, stopwatch }
    /// What a countdown is for; a Pomodoro-length focus offers a short break when it ends.
    public enum Purpose: String, Codable, Sendable { case focus, pomodoro, rest }
    public enum Phase: Equatable, Sendable { case idle, running, paused, finished }

    /// The ruler and quick chips set whole minutes in this range.
    public static let minuteRange = 1...120
    /// A countdown can be extended past the ruler's range up to this, and a stopwatch stops here.
    public static let maximumDuration: TimeInterval = 24 * 3600
    public static let pomodoroMinutes = 25
    public static let breakMinutes = 5

    public private(set) var mode: Mode
    public private(set) var purpose: Purpose
    /// Countdown length in seconds; a stopwatch keeps the maximum.
    public private(set) var duration: TimeInterval
    /// Seconds counted before `runningSince`.
    public private(set) var accumulated: TimeInterval
    public private(set) var runningSince: Date?
    public private(set) var finished: Bool

    public init(minutes: Int, purpose: Purpose = .focus) {
        mode = .countdown; self.purpose = purpose
        duration = Double(Self.clampedMinutes(minutes) * 60)
        accumulated = 0; runningSince = nil; finished = false
    }

    public static func stopwatch() -> FocusTimer {
        var timer = FocusTimer(minutes: 1)
        timer.mode = .stopwatch; timer.duration = maximumDuration
        return timer
    }

    public static func clampedMinutes(_ minutes: Int) -> Int {
        min(minuteRange.upperBound, max(minuteRange.lowerBound, minutes))
    }

    public var phase: Phase {
        if finished { return .finished }
        if runningSince != nil { return .running }
        return accumulated > 0 ? .paused : .idle
    }
    public var isRunning: Bool { runningSince != nil }

    public func elapsed(at now: Date) -> TimeInterval {
        let live = runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0
        return min(duration, accumulated + live)
    }
    /// Countdown seconds left; zero for a stopwatch.
    public func remaining(at now: Date) -> TimeInterval {
        mode == .countdown ? max(0, duration - elapsed(at: now)) : 0
    }
    /// What the readout shows: time left for a countdown, time counted for a stopwatch.
    public func display(at now: Date) -> TimeInterval {
        mode == .countdown ? remaining(at: now) : elapsed(at: now)
    }
    /// Countdown: share of the length already used. Stopwatch: the sweep of the current minute.
    public func progress(at now: Date) -> Double {
        let value = elapsed(at: now)
        switch mode {
        case .countdown: return duration > 0 ? min(1, max(0, value / duration)) : 0
        case .stopwatch: return value.truncatingRemainder(dividingBy: 60) / 60
        }
    }
    /// When a running countdown ends.
    public var deadline: Date? {
        guard mode == .countdown, let runningSince else { return nil }
        return runningSince.addingTimeInterval(duration - accumulated)
    }

    /// Starts from zero (idle or finished) or continues a paused timer.
    public mutating func start(at now: Date) {
        switch phase {
        case .running: return
        case .paused: runningSince = now
        case .idle, .finished: accumulated = 0; finished = false; runningSince = now
        }
    }
    public mutating func pause(at now: Date) {
        guard runningSince != nil else { return }
        if refresh(at: now) { return }
        accumulated = elapsed(at: now); runningSince = nil
    }
    public mutating func resume(at now: Date) {
        guard phase == .paused else { return }
        runningSince = now
    }
    public mutating func toggle(at now: Date) {
        if isRunning { pause(at: now) } else { start(at: now) }
    }
    public mutating func reset() { accumulated = 0; runningSince = nil; finished = false }

    /// Sets an idle countdown's length.
    public mutating func setMinutes(_ minutes: Int) {
        guard mode == .countdown, phase == .idle else { return }
        duration = Double(Self.clampedMinutes(minutes) * 60)
    }

    /// Changes how long a countdown still runs; at least one second remains. A finished countdown
    /// given more time starts running again.
    public mutating func setRemaining(_ seconds: TimeInterval, at now: Date) {
        guard mode == .countdown, seconds.isFinite else { return }
        let wasFinished = finished
        _ = refresh(at: now)
        let used = elapsed(at: now)
        let target = min(Self.maximumDuration, used + max(1, seconds))
        if runningSince != nil { accumulated = used; runningSince = now }
        duration = target
        if wasFinished || finished { finished = false; accumulated = used; runningSince = now }
    }
    public mutating func extend(by seconds: TimeInterval, at now: Date) {
        setRemaining(remaining(at: now) + seconds, at: now)
    }

    /// Marks a running countdown finished once its time is up (a stopwatch stops at the maximum).
    /// Returns true on that change.
    @discardableResult public mutating func refresh(at now: Date) -> Bool {
        guard let runningSince else { return false }
        guard accumulated + max(0, now.timeIntervalSince(runningSince)) >= duration else { return false }
        accumulated = duration; self.runningSince = nil
        if mode == .countdown { finished = true; return true }
        return false
    }

    /// Readout for the collapsed notch's fixed-width wing: MM:SS below an hour, then H:MM without seconds so the
    /// text never grows toward the camera. A countdown rounds minutes up (0:59:01 left reads 1:00), a stopwatch down.
    public static func compactClockText(_ seconds: Int, countsUp: Bool) -> String {
        let value = max(0, seconds)
        guard value >= 3600 else { return String(format: "%02d:%02d", value / 60, value % 60) }
        let minutes = countsUp ? value / 60 : (value + 59) / 60
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    /// Rejects stored values a newer or damaged file could carry.
    public var isValid: Bool {
        duration.isFinite && accumulated.isFinite && duration > 0 && duration <= Self.maximumDuration
            && accumulated >= 0 && accumulated <= duration
            && runningSince.map { $0.timeIntervalSince1970.isFinite && (0...253402300799).contains($0.timeIntervalSince1970) } != false
            && !(finished && runningSince != nil)
    }
}

/// Maps the horizontal time ruler to whole minutes. The value under the fixed centre needle is
/// `minutes`; moving the ruler left (negative travel) shows larger values.
public struct TimeRuler: Equatable, Sendable {
    public var range: ClosedRange<Int>
    /// Distance between two minute ticks.
    public var pointsPerMinute: Double
    /// Drag speed (points per second) above which the value snaps to five minutes.
    public var fastVelocity: Double
    public static let majorStep = 5

    public init(range: ClosedRange<Int> = FocusTimer.minuteRange, pointsPerMinute: Double = 9, fastVelocity: Double = 700) {
        self.range = range; self.pointsPerMinute = max(1, pointsPerMinute); self.fastVelocity = fastVelocity
    }

    public func clamped(_ minutes: Double) -> Double {
        guard minutes.isFinite else { return Double(range.lowerBound) }
        return min(Double(range.upperBound), max(Double(range.lowerBound), minutes))
    }
    public func clamped(_ minutes: Int) -> Int { min(range.upperBound, max(range.lowerBound, minutes)) }

    /// Horizontal position of a tick relative to the needle while `value` sits under it.
    public func position(of minute: Double, value: Double) -> Double { (minute - value) * pointsPerMinute }

    /// Share of `fastVelocity` a drag must slow below before five-minute snapping lets go.
    public static let releaseFactor = 0.6

    /// One minute per step when slow, five when fast. With `previous` at five minutes the drag keeps
    /// that step until it slows below `releaseFactor` of the threshold, so speed jitter does not flip modes.
    public func step(forVelocity velocity: Double, previous: Int = 1) -> Int {
        guard velocity.isFinite else { return 1 }
        let threshold = previous == Self.majorStep ? fastVelocity * Self.releaseFactor : fastVelocity
        return abs(velocity) >= threshold ? Self.majorStep : 1
    }

    public func snapped(_ minutes: Double, step: Int) -> Int {
        let step = max(1, step)
        let value = clamped(minutes)
        return clamped(Int((value / Double(step)).rounded()) * step)
    }

    /// Unsnapped value while dragging, so the ticks follow the pointer.
    public func liveValue(start: Int, translation: Double) -> Double {
        clamped(Double(start) - translation / pointsPerMinute)
    }

    public func value(start: Int, translation: Double, velocity: Double, previousStep: Int = 1) -> Int {
        snapped(liveValue(start: start, translation: translation), step: step(forVelocity: velocity, previous: previousStep))
    }

    /// Scroll travel in points (positive = content to the right, smaller values).
    public func liveValue(current: Double, scroll delta: Double) -> Double {
        clamped(current - delta / pointsPerMinute)
    }

    /// VoiceOver and arrow keys: ±1 minute, or to the next multiple of five.
    public func adjusted(_ value: Int, by delta: Int) -> Int {
        if abs(delta) == Self.majorStep {
            let next = delta > 0 ? (value / Self.majorStep + 1) * Self.majorStep
                                 : ((value - 1) / Self.majorStep) * Self.majorStep
            return clamped(next)
        }
        return clamped(value + delta)
    }

    /// True when moving from `old` to `new` reaches or passes a five-minute tick (for a haptic).
    public static func crossesMajorTick(from old: Int, to new: Int) -> Bool {
        guard old != new else { return false }
        let low = min(old, new), high = max(old, new)
        // A multiple of five in (low, high], or [low, high) when moving down.
        let candidates = new > old ? (low + 1)...high : low...(high - 1)
        return candidates.contains { $0 % majorStep == 0 }
    }

    /// Whole minutes whose ticks fall inside a ruler `width` points wide.
    public func visibleMinutes(value: Double, width: Double) -> ClosedRange<Int> {
        let half = max(0, width) / 2 / pointsPerMinute
        let low = max(range.lowerBound, Int((value - half).rounded(.down)))
        let high = min(range.upperBound, Int((value + half).rounded(.up)))
        return low...max(low, high)
    }
}
