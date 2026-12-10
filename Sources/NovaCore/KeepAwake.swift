import Foundation

/// How long "keep awake" holds the display awake.
public enum KeepAwakeDuration: Equatable, Sendable {
    case indefinite
    case minutes(Int)
    /// Until a wall-clock time; see `KeepAwakeSession.nextOccurrence`.
    case until(Date)

    public static let presets = [15, 30, 60]
}

/// A running keep-awake period. In memory only; a new launch starts without one.
public struct KeepAwakeSession: Equatable, Sendable {
    public let start: Date
    /// Nil while indefinite.
    public let end: Date?
    public let duration: KeepAwakeDuration

    /// Nil for a zero, negative or past request: there is nothing to hold.
    public init?(_ duration: KeepAwakeDuration, now: Date) {
        guard now.timeIntervalSince1970.isFinite else { return nil }
        switch duration {
        case .indefinite: end = nil
        case .minutes(let minutes):
            guard minutes > 0, minutes <= 24 * 60 else { return nil }
            end = now.addingTimeInterval(TimeInterval(minutes) * 60)
        case .until(let date):
            guard date.timeIntervalSince1970.isFinite, date > now else { return nil }
            end = date
        }
        start = now
        self.duration = duration
    }

    /// Seconds left; nil while indefinite, 0 once over.
    public func remaining(at now: Date) -> TimeInterval? {
        end.map { max(0, $0.timeIntervalSince(now)) }
    }

    public func isExpired(at now: Date) -> Bool { end.map { now >= $0 } ?? false }

    /// "0:15" or "1:05" (hours:minutes, rounded up so the last minute reads 0:01); nil while indefinite.
    public func compactRemaining(at now: Date) -> String? {
        guard let left = remaining(at: now) else { return nil }
        let minutes = Int((left / 60).rounded(.up))
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    /// The next time `hour:minute` occurs after `now`: today if still ahead, otherwise tomorrow.
    public static func nextOccurrence(hour: Int, minute: Int, after now: Date, calendar: Calendar) -> Date? {
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0),
                                 matchingPolicy: .nextTime, direction: .forward)
    }

    /// Half-hour marks to offer for "until": the first at least 30 minutes away, then every 30 minutes.
    public static func untilChoices(after now: Date, calendar: Calendar, count: Int = 8) -> [Date] {
        guard count > 0, let start = calendar.dateInterval(of: .hour, for: now)?.start else { return [] }
        var choices: [Date] = []
        var candidate = start
        while choices.count < count {
            candidate = candidate.addingTimeInterval(30 * 60)
            if candidate.timeIntervalSince(now) >= 30 * 60 { choices.append(candidate) }
        }
        return choices
    }
}
