import Foundation

/// The open notch's tab order: swipes, wheel steps and arrow keys move one tab, number keys jump.
public struct NotchTabCarousel: Equatable, Sendable {
    public let count: Int
    public let activeIndex: Int

    public init(count: Int, activeIndex: Int) {
        self.count = max(0, count)
        self.activeIndex = self.count == 0 ? 0 : min(max(0, activeIndex), self.count - 1)
    }

    /// The tab a swipe lands on; nil at either end (no wrap-around).
    public func index(after direction: Int) -> Int? {
        let next = activeIndex + (direction >= 0 ? 1 : -1)
        return (0..<count).contains(next) ? next : nil
    }

    /// The tab a number key (1…9) selects; nil when there is no such tab.
    public func index(number: Int) -> Int? {
        guard (1...9).contains(number), number <= count else { return nil }
        return number - 1
    }
}

/// The always-visible icon row in the header half beside the camera: every tab gets an equal slot,
/// as wide as the half allows up to `maxSlot`. Only when even `minSlot` does not fit does the row scroll.
public struct NotchTabStripLayout: Equatable, Sendable {
    public static let minSlot = 22.0
    public static let maxSlot = 34.0
    /// The dock's roomier slots (see `NotchDockMetrics`).
    public static let dockMaxSlot = 38.0
    public let slot: Double
    public let scrolls: Bool

    public init(count: Int, width: Double, maxSlot: Double = Self.maxSlot) {
        let maxSlot = max(Self.minSlot, maxSlot)
        guard count > 0, width.isFinite, width > 0 else { slot = maxSlot; scrolls = false; return }
        let fair = width / Double(count)
        scrolls = fair < Self.minSlot
        slot = min(maxSlot, max(Self.minSlot, fair.rounded(.down)))
    }

    /// How far a crowded row shifts left so the active tab sits near the middle, never past either end;
    /// 0 when everything fits.
    public func shift(activeIndex: Int, count: Int, width: Double) -> Double {
        guard scrolls, width.isFinite, width > 0, count > 0 else { return 0 }
        let overflow = Double(count) * slot - width
        guard overflow > 0 else { return 0 }
        let centered = (Double(activeIndex) + 0.5) * slot - width / 2
        return min(overflow, max(0, centered))
    }
}

/// Where the open notch draws its tab icons. The user picks; the floating dock is the default.
public enum NotchTabBarPlacement: String, Codable, CaseIterable, Sendable {
    /// The icon row in the header half beside the camera.
    case header
    /// A capsule of icons inside the panel, along its bottom edge.
    case bottomDock
    /// The same capsule just below the panel, visually detached (a user-chosen exception to the single surface).
    case floatingDock
}

/// Vertical room the dock takes, shared by the drawn panel, the window envelope and the pointer regions.
public enum NotchDockMetrics {
    /// The capsule's height (icons with their selection pill and padding).
    public static let barHeight = 38.0
    /// Panel edge below a bottom dock; with the capsule's radius it follows the panel's rounded corners.
    public static let bottomInset = 10.0
    /// Gap between the panel and a floating dock.
    public static let floatingGap = 10.0
    /// Gap between a floating dock and its revealed overflow row.
    public static let overflowRowGap = 6.0

    /// Height a bottom dock adds inside the panel.
    public static func panelExtra(_ placement: NotchTabBarPlacement) -> Double {
        placement == .bottomDock ? barHeight + bottomInset : 0
    }

    /// Height a floating dock adds below the panel's shape, its revealed overflow row included.
    public static func belowPanel(_ placement: NotchTabBarPlacement, overflowRow: Bool = false) -> Double {
        guard placement == .floatingDock else { return 0 }
        return floatingGap + barHeight + (overflowRow ? overflowRowGap + barHeight : 0)
    }

    /// Extra room under the overflow row for its icons' name bubble and that bubble's shadow, which reach
    /// past the window's general shadow margin.
    public static let tooltipReserve = 12.0

    /// Room the transparent window keeps for either dock, so changing the placement never moves the window.
    public static var envelopeReserve: Double {
        max(panelExtra(.bottomDock), belowPanel(.floatingDock, overflowRow: true) + tooltipReserve)
    }

    /// Whether a point `fromTop` points below the window top lies over the tab icons, for the plain wheel.
    /// `drawnHeight` is the open surface's full height, a floating dock included.
    public static func isOverTabs(fromTop: Double, drawnHeight: Double, headerHeight: Double,
                                  placement: NotchTabBarPlacement, overflowRow: Bool = false) -> Bool {
        guard fromTop.isFinite, fromTop >= 0 else { return false }
        switch placement {
        case .header:
            return fromTop <= headerHeight
        case .bottomDock:
            return fromTop <= drawnHeight && fromTop >= drawnHeight - panelExtra(.bottomDock)
        case .floatingDock:
            let rows = belowPanel(.floatingDock, overflowRow: overflowRow) - floatingGap
            return fromTop <= drawnHeight + 4 && fromTop >= drawnHeight - rows - 4
        }
    }
}

/// A floating dock with many tabs: the first tabs by the user's order stay in the capsule, the rest wait
/// behind a "more" button in a second row. Up to `maxVisible` tabs all fit without it.
public struct NotchDockOverflow: Equatable, Sendable {
    public static let maxVisible = 9
    /// Tabs kept in the capsule beside the "more" button, which takes the last slot.
    public static let primaryCount = 8
    public let count: Int

    public init(count: Int) { self.count = max(0, count) }

    public var hasOverflow: Bool { count > Self.maxVisible }
    /// Indices shown in the capsule itself.
    public var primary: Range<Int> { 0..<(hasOverflow ? Self.primaryCount : count) }
    /// Indices behind the "more" button; empty when everything fits.
    public var overflow: Range<Int> { hasOverflow ? Self.primaryCount..<count : count..<count }
    /// Slots the capsule draws, the "more" button included.
    public var capsuleSlots: Int { hasOverflow ? Self.primaryCount + 1 : count }

    public func isOverflow(_ index: Int) -> Bool { overflow.contains(index) }
}

/// Two-finger horizontal travel turned into tab steps. The first step needs only a short stroke; a
/// longer stroke keeps stepping, each further tab needing more travel. `preview` follows the fingers
/// toward the next step (−1…1) so the content can lean before it changes.
public struct NotchSwipeTracker: Equatable, Sendable {
    public static let firstStep = 28.0
    public static let nextStep = 72.0
    public private(set) var travel = 0.0
    public private(set) var steps = 0

    public init() {}

    private var threshold: Double { steps == 0 ? Self.firstStep : Self.nextStep }

    public mutating func begin() { travel = 0; steps = 0 }

    /// Adds travel in "advance" units (positive = next tab); returns +1 / −1 when a step fires, else 0.
    public mutating func add(_ advance: Double) -> Int {
        guard advance.isFinite else { return 0 }
        travel += advance
        guard abs(travel) >= threshold else { return 0 }
        let step = travel > 0 ? 1 : -1
        steps += 1
        travel = 0
        return step
    }

    public var preview: Double {
        guard travel != 0 else { return 0 }
        return min(1, max(-1, travel / threshold))
    }
}

/// Mouse-wheel tab steps (Shift + wheel anywhere, plain wheel over the header): one tab per notch,
/// at most one per `interval`, so a fast spin does not race across every tab.
public struct NotchWheelStepper: Equatable, Sendable {
    public static let interval = 0.12
    private var last = -Double.infinity

    public init() {}

    /// `deviceDelta` is the wheel movement as the device reports it (negative = wheel turned down / toward the user).
    public mutating func step(deviceDelta: Double, at time: TimeInterval) -> Int {
        guard deviceDelta.isFinite, abs(deviceDelta) >= 0.1, time - last >= Self.interval else { return 0 }
        last = time
        return deviceDelta < 0 ? 1 : -1
    }
}

/// Which tab an opening panel shows. A moment that asks for action (a prayer to mark, an agent approval)
/// opens its own tab. Otherwise a tab the user picked comes back if the panel closed less than the
/// chosen window ago; else nil, and the panel falls back to its automatic tab.
public struct NotchTabMemory<Tab: Hashable & Sendable>: Sendable {
    /// Window choices in minutes; 0 never restores.
    public static var windowChoices: [Int] { [1, 5, 15, 0] }
    public private(set) var tab: Tab?
    public private(set) var closedAt: Date?

    public init() {}

    /// Called as the panel closes: the picked tab, or nil when the user stayed on the automatic one.
    public mutating func panelClosed(on picked: Tab?, at date: Date) {
        tab = picked
        closedAt = picked == nil ? nil : date
    }

    public mutating func forget() { tab = nil; closedAt = nil }

    public func tabToOpen(now: Date, windowMinutes: Int, available: [Tab], attention: Tab?) -> Tab? {
        if let attention, available.contains(attention) { return attention }
        guard windowMinutes > 0, let tab, let closedAt, available.contains(tab) else { return nil }
        let elapsed = now.timeIntervalSince(closedAt)
        // A clock that went backwards (or a sleep/wake jump) never revives an old tab.
        guard elapsed >= 0, elapsed <= Double(windowMinutes) * 60 else { return nil }
        return tab
    }
}
