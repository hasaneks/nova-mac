import Foundation

/// A queued notch moment as the queue sees it.
public protocol MomentQueueItem: Identifiable where ID: Equatable {
    /// Moments with the same slot replace each other (one AI session, one routine, one endpoint).
    var slot: String { get }
    /// Higher shows first.
    var priority: Int { get }
}

/// Pure queue logic for notch moments: one visible at a time, by priority. A higher-priority
/// moment interrupts the visible one, which resumes afterwards; a moment replaces the visible
/// or pending moment of its own slot, never another slot's.
public struct MomentQueueState<Item: MomentQueueItem> {
    public private(set) var current: Item?
    public private(set) var pending: [Item] = []

    public init() {}

    public mutating func enqueue(_ item: Item) {
        pending.removeAll { $0.slot == item.slot }
        guard let visible = current else { current = item; return }
        if visible.slot == item.slot {
            current = item
        } else if item.priority > visible.priority {
            insertPending(visible, atFront: true)
            current = item
        } else {
            insertPending(item, atFront: false)
        }
    }

    /// Changes the visible or pending moment of `slot` in place, keeping its identity and its place
    /// (a late battery reading fills the ring of the connection moment already on screen).
    /// False when no moment of that slot is queued.
    @discardableResult
    public mutating func update(slot: String, _ change: (inout Item) -> Void) -> Bool {
        if var item = current, item.slot == slot {
            change(&item)
            current = item
            return true
        }
        guard let index = pending.firstIndex(where: { $0.slot == slot }) else { return false }
        change(&pending[index])
        return true
    }

    /// Ends the visible moment and shows the next one.
    public mutating func advance() {
        current = pending.isEmpty ? nil : pending.removeFirst()
    }

    /// Withdraws matching moments; a matching visible moment yields to the next at once.
    public mutating func removeAll(where predicate: (Item) -> Bool) {
        pending.removeAll(where: predicate)
        if let current, predicate(current) { advance() }
    }

    public mutating func removeAll() {
        pending.removeAll()
        current = nil
    }

    private mutating func insertPending(_ item: Item, atFront: Bool) {
        // Stable by priority: earlier arrivals of the same priority keep their place.
        let index = atFront
            ? pending.firstIndex { $0.priority <= item.priority } ?? pending.endIndex
            : pending.firstIndex { $0.priority < item.priority } ?? pending.endIndex
        pending.insert(item, at: index)
    }
}

/// A moment's on-screen time that stops while it is held (an open notch panel shows it as a strip)
/// and continues with what was left once released. Seconds on a monotonic clock.
public struct MomentCountdown: Sendable, Equatable {
    public private(set) var remaining: TimeInterval
    /// When the running stretch began; nil while held.
    public private(set) var runningSince: TimeInterval?

    public init(duration: TimeInterval, now: TimeInterval, held: Bool) {
        remaining = max(0, duration)
        runningSince = held ? nil : now
    }

    public var isHeld: Bool { runningSince == nil }

    /// Time left at `now`.
    public func remaining(at now: TimeInterval) -> TimeInterval {
        guard let runningSince else { return remaining }
        return max(0, remaining - max(0, now - runningSince))
    }

    public mutating func hold(at now: TimeInterval) {
        guard runningSince != nil else { return }
        remaining = remaining(at: now)
        runningSince = nil
    }

    public mutating func release(at now: TimeInterval) {
        guard runningSince == nil else { return }
        runningSince = now
    }
}
