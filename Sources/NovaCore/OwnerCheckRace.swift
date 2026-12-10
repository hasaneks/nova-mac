import Foundation

/// Nova's lock asks the face scan and the system prompt (Touch ID, Watch or password) at the same time.
/// The first success wins and the other is cancelled; the race is lost once every check that ran has
/// failed, or as soon as the user dismisses the system prompt themselves.
public struct OwnerCheckRace: Sendable, Equatable {
    public enum Source: Sendable, Hashable { case face, system }
    public enum Decision: Sendable, Equatable { case waiting, granted(Source), denied }

    public private(set) var decision: Decision = .waiting
    private var pending: Set<Source>

    /// `face` and `system` say which checks were started.
    public init(face: Bool, system: Bool) {
        pending = []
        if face { pending.insert(.face) }
        if system { pending.insert(.system) }
        if pending.isEmpty { decision = .denied }
    }

    /// Records one check's result. `userEnded` marks a system prompt the user cancelled (or left for the
    /// password fallback), which ends the race even while the face is still being looked for.
    @discardableResult
    public mutating func record(_ source: Source, success: Bool, userEnded: Bool = false) -> Decision {
        guard decision == .waiting else { return decision }
        guard pending.remove(source) != nil else { return decision }
        if success { decision = .granted(source) }
        else if source == .system && userEnded { decision = .denied }
        else if pending.isEmpty { decision = .denied }
        return decision
    }

    /// Ends the race from outside (Nova relocked while it ran): nothing can grant after this.
    public mutating func abandon() {
        if decision == .waiting { decision = .denied }
        pending.removeAll()
    }

    public var isSettled: Bool { decision != .waiting }
}
