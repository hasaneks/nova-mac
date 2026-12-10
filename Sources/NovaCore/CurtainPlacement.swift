import Foundation

/// Which screens Nova's app curtain covers: only those showing the curtained app's windows.
public enum CurtainPlacement {
    public struct Screen: Equatable, Sendable {
        public var id: UInt32
        /// AppKit frame: bottom-left origin, relative to the primary screen.
        public var frame: CGRect
        public init(id: UInt32, frame: CGRect) { self.id = id; self.frame = frame }
    }

    /// Windows smaller than this (palettes, status items) never pull the curtain onto a screen.
    static let minimumWindowSide: CGFloat = 40

    /// `windows` are Quartz bounds (top-left origin of the primary screen, y down); each window
    /// counts for the screen holding most of it. With no usable window the pointer's screen is
    /// covered, then the primary screen.
    public static func screens(for windows: [CGRect], screens: [Screen], pointer: CGPoint) -> [UInt32] {
        guard let primary = screens.first(where: { $0.frame.origin == .zero }) ?? screens.first else { return [] }
        var chosen: [UInt32] = []
        for window in windows where window.width >= minimumWindowSide && window.height >= minimumWindowSide {
            let flipped = CGRect(x: window.minX, y: primary.frame.height - window.maxY, width: window.width, height: window.height)
            let best = screens.max { overlap($0.frame, flipped) < overlap($1.frame, flipped) }
            if let best, overlap(best.frame, flipped) > 0, !chosen.contains(best.id) { chosen.append(best.id) }
        }
        if !chosen.isEmpty { return chosen }
        return [(screens.first { $0.frame.contains(pointer) } ?? primary).id]
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let area = a.intersection(b)
        return area.isNull ? 0 : area.width * area.height
    }
}
