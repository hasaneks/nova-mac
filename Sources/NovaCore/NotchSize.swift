import Foundation

/// The panel's size on one display. `idleWidth` is the closed notch's width on every screen (never narrower
/// than a camera housing); `idleHeight` only shapes the band on screens without one, where the housing sets it.
public struct NotchSize: Codable, Equatable, Sendable {
    /// nil: sized from the screen and the camera housing.
    public var expandedWidth: Int?
    public var maxBodyHeight: Int
    public var idleWidth: Int
    public var idleHeight: Int

    public static let expandedWidthRange = 560...1200
    public static let maxBodyHeightRange = 220...560
    public static let idleWidthRange = 60...400
    public static let idleHeightRange = 4...32
    public static let standard = NotchSize()

    public init(expandedWidth: Int? = nil, maxBodyHeight: Int = 330, idleWidth: Int = 96, idleHeight: Int = 8) {
        self.expandedWidth = expandedWidth.map { Self.clamp($0, Self.expandedWidthRange) }
        self.maxBodyHeight = Self.clamp(maxBodyHeight, Self.maxBodyHeightRange)
        self.idleWidth = Self.clamp(idleWidth, Self.idleWidthRange)
        self.idleHeight = Self.clamp(idleHeight, Self.idleHeightRange)
    }

    /// Closed band presets offered for screens without a camera housing.
    public enum IdlePreset: String, CaseIterable, Sendable {
        case small, medium, large
        public var width: Int { switch self { case .small: 96; case .medium: 150; case .large: 210 } }
        public var height: Int { switch self { case .small: 8; case .medium: 14; case .large: 22 } }
    }
    public mutating func apply(_ preset: IdlePreset) { idleWidth = preset.width; idleHeight = preset.height }
    public var idlePreset: IdlePreset? { IdlePreset.allCases.first { $0.width == idleWidth && $0.height == idleHeight } }

    private enum CodingKeys: String, CodingKey { case expandedWidth, maxBodyHeight, idleWidth, idleHeight }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = NotchSize()
        self.init(expandedWidth: try? values.decodeIfPresent(Int.self, forKey: .expandedWidth),
                  maxBodyHeight: (try? values.decodeIfPresent(Int.self, forKey: .maxBodyHeight)) ?? defaults.maxBodyHeight,
                  idleWidth: (try? values.decodeIfPresent(Int.self, forKey: .idleWidth)) ?? defaults.idleWidth,
                  idleHeight: (try? values.decodeIfPresent(Int.self, forKey: .idleHeight)) ?? defaults.idleHeight)
    }

    private static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Panel sizes from a display's camera housing and the user's `NotchSize`.
public enum NotchSizing {
    /// Space kept free at the screen's sides.
    public static let screenMargin: Double = 24
    /// Height of a closed band that shows content (wings, countdowns) on a screen without a housing.
    public static let contentBandHeight: Double = 26

    public static func expandedWidth(cutoutWidth: Double, screenWidth: Double, size: NotchSize) -> Double {
        let wanted = size.expandedWidth.map(Double.init) ?? max(700, cutoutWidth + 470)
        // Never narrower than the housing plus room for the header on both sides.
        return max(min(screenWidth - screenMargin, wanted), min(screenWidth, cutoutWidth + 120))
    }

    public static func maxBodyHeight(size: NotchSize) -> Double { Double(size.maxBodyHeight) }

    /// Width of every closed state (idle, live-activity wings, peek floor): the user's width, never narrower
    /// than the camera housing.
    public static func closedWidth(cutoutWidth: Double, size: NotchSize) -> Double {
        max(cutoutWidth, Double(size.idleWidth))
    }

    /// The closed band: the housing's height when there is one, else the user's band.
    public static func idleBand(cutoutWidth: Double, cutoutHeight: Double, size: NotchSize,
                                compactVisible: Bool) -> (width: Double, height: Double) {
        let width = closedWidth(cutoutWidth: cutoutWidth, size: size)
        if cutoutHeight > 0 { return (width, cutoutHeight) }
        let height = Double(size.idleHeight)
        return (width, compactVisible ? max(height, contentBandHeight) : height)
    }

    /// Wings widen to fill the closed width; content wider than it widens the notch instead.
    public static func compactWidth(contentWidth: Double, cutoutWidth: Double, size: NotchSize) -> Double {
        max(contentWidth, closedWidth(cutoutWidth: cutoutWidth, size: size))
    }
}
