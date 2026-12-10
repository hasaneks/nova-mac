import Foundation

/// The feature whose real data a standby page draws.
public enum StandbyDataSource: String, Sendable {
    case prayer, weather
}

/// How one page takes part in the slideshow.
public enum StandbyPageState: Equatable, Sendable {
    /// Real data is there.
    case ready
    /// The feature is on but has no data yet (no place, loading, offline): the page shows an empty state.
    case empty
    /// The feature is off: the page leaves the rotation.
    case hidden

    /// On with data, on without data, or off.
    public static func resolve(enabled: Bool, hasData: Bool) -> StandbyPageState {
        guard enabled else { return .hidden }
        return hasData ? .ready : .empty
    }
}

extension StandbyLayout {
    /// The feature this page needs; nil for pages that always have something to draw.
    public var dataSource: StandbyDataSource? {
        switch self {
        case .clockPrayer, .prayerScene: .prayer
        case .weather: .weather
        case .clock, .calendar, .stack, .photo, .scene: nil
        }
    }
}

extension StandbyPreferences {
    /// Offered page and idle times, so sliders move in steps people expect.
    public static let rotationSteps = [10, 15, 20, 30, 45, 60, 90, 120, 180, 300, 600]
    public static let idleSteps = [1, 2, 3, 5, 10, 15, 20, 30, 45, 60, 90, 120]

    /// Index of the step closest to `value`.
    public static func stepIndex(of value: Int, in steps: [Int]) -> Int {
        steps.indices.min { abs(steps[$0] - value) < abs(steps[$1] - value) } ?? 0
    }

    /// Pages standby shows: pages of features that are off leave the list, pages still waiting for
    /// data stay (they draw an honest empty state). The clock stands in when nothing is left.
    public func visiblePages(state: (StandbyLayout) -> StandbyPageState) -> [StandbyPage] {
        let shown = playlist.filter { state($0.layout) != .hidden }
        guard let first = shown.first else {
            return [StandbyPage(id: StandbyPage.stableID(for: .clock), layout: .clock)]
        }
        return rotationEnabled ? shown : [first]
    }

    /// Length of the night window in minutes, wrapping past midnight; 0 when start equals end.
    public var nightDurationMinutes: Int {
        (nightEndMinute - nightStartMinute + 1440) % 1440
    }

    /// A minute of the day moved by `delta`, wrapping around midnight.
    public static func shiftedMinute(_ minute: Int, by delta: Int) -> Int {
        ((minute + delta) % 1440 + 1440) % 1440
    }
}
