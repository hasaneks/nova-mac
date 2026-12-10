import Foundation

/// Paces WidgetKit timeline reloads per widget kind. A request inside a kind's minimum interval is kept and
/// granted once the interval has passed (a trailing reload), so the last change always reaches the widget
/// while bursts of changes cost one reload. Pure: the writer owns the timer.
public struct WidgetReloadThrottle: Equatable, Sendable {
    /// System readings change every sample; the others only when the user or a provider changes something.
    public static let defaultIntervals: [NativeWidgetKind: TimeInterval] = [
        .clock: 5, .prayer: 5, .weather: 30, .system: 300, .todo: 1, .routines: 1,
        .home: 15, .homeDevice: 15, .homeRoom: 15, .homeScenes: 15,
    ]

    public var intervals: [NativeWidgetKind: TimeInterval]
    public private(set) var lastReload: [NativeWidgetKind: Date] = [:]
    public private(set) var pending: Set<NativeWidgetKind> = []

    public init(intervals: [NativeWidgetKind: TimeInterval] = WidgetReloadThrottle.defaultIntervals) {
        self.intervals = intervals
    }

    public struct Decision: Equatable, Sendable {
        /// Reload these now.
        public var reload: Set<NativeWidgetKind>
        /// Ask again (`due(at:)`) at this time for the kinds that had to wait.
        public var retryAt: Date?
        public init(reload: Set<NativeWidgetKind>, retryAt: Date? = nil) { self.reload = reload; self.retryAt = retryAt }
    }

    public func interval(for kind: NativeWidgetKind) -> TimeInterval { max(0, intervals[kind] ?? 5) }

    /// Whether a request for `kind` at `now` would reload at once.
    public func isDue(_ kind: NativeWidgetKind, at now: Date) -> Bool {
        guard let last = lastReload[kind] else { return true }
        return last > now || last.addingTimeInterval(interval(for: kind)) <= now
    }

    /// `immediate` kinds (a widget tap the user is waiting on) skip the interval.
    public mutating func request(_ kinds: Set<NativeWidgetKind>, at now: Date, immediate: Bool = false) -> Decision {
        pending.formUnion(kinds)
        return due(at: now, force: immediate ? kinds : [])
    }

    public mutating func due(at now: Date, force: Set<NativeWidgetKind> = []) -> Decision {
        var reload = Set<NativeWidgetKind>()
        var retry: Date?
        for kind in pending {
            let next = lastReload[kind].map { $0.addingTimeInterval(interval(for: kind)) } ?? .distantPast
            // A clock set backwards must not hold a kind for hours.
            if force.contains(kind) || next <= now || (lastReload[kind].map { $0 > now } ?? false) {
                reload.insert(kind)
            } else {
                retry = min(retry ?? next, next)
            }
        }
        for kind in reload { lastReload[kind] = now }
        pending.subtract(reload)
        return Decision(reload: reload, retryAt: retry)
    }
}

/// When the writer may sample the system again for the native system widget (at most every `interval`).
public struct WidgetSampleGate: Equatable, Sendable {
    public var interval: TimeInterval
    public private(set) var last: Date?
    public init(interval: TimeInterval = 15) { self.interval = interval }
    /// True (and remembered) when a sample may be taken at `now`.
    public mutating func take(at now: Date) -> Bool {
        if let last, now >= last, now.timeIntervalSince(last) < interval { return false }
        last = now
        return true
    }
}
