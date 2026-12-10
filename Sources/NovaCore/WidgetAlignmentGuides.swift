import Foundation

/// Smart guides for moving a widget: its edges and center line up with the canvas center and edges
/// and with the other widgets' edges and centers. A match within `tolerance` snaps the widget and
/// reports the guide line, so the editor can draw it. Coordinates are normalized to the canvas.
public enum WidgetAlignmentGuides {
    /// Distance (normalized) within which an edge or center snaps to a target.
    public static let tolerance = 0.012

    public struct Guide: Hashable, Sendable {
        public enum Axis: Sendable { case vertical, horizontal }
        public enum Source: Sendable { case canvas, widget }
        /// `.vertical` is a line at `position` on x; `.horizontal` on y.
        public let axis: Axis
        public let position: Double
        public let source: Source
        public init(axis: Axis, position: Double, source: Source) {
            self.axis = axis; self.position = position; self.source = source
        }
    }

    public struct Result: Sendable {
        public var widget: WidgetInstance
        public var guides: [Guide]
    }

    /// Snaps `widget`'s origin to the closest target per axis and returns the guides that now hold.
    public static func snapped(_ widget: WidgetInstance, among others: [WidgetInstance], tolerance: Double = tolerance) -> Result {
        let peers = others.filter { $0.id != widget.id }
        var result = widget
        var guides: [Guide] = []
        if let match = bestMatch(origin: widget.x, length: widget.width, targets: targets(peers, horizontal: true), tolerance: tolerance) {
            result.x = match.origin
            guides.append(contentsOf: match.lines.map { Guide(axis: .vertical, position: $0.position, source: $0.source) })
        }
        if let match = bestMatch(origin: widget.y, length: widget.height, targets: targets(peers, horizontal: false), tolerance: tolerance) {
            result.y = match.origin
            guides.append(contentsOf: match.lines.map { Guide(axis: .horizontal, position: $0.position, source: $0.source) })
        }
        result.constrain()
        // Constraining may have moved the widget off a target (canvas clamp); keep only guides that still hold.
        return Result(widget: result, guides: guides.filter { holds($0, for: result) })
    }

    private typealias Target = (position: Double, source: Guide.Source)

    /// Canvas edges and center, then every peer's leading edge, center and trailing edge on one axis.
    private static func targets(_ peers: [WidgetInstance], horizontal: Bool) -> [Target] {
        var list: [Target] = [(0, .canvas), (0.5, .canvas), (1, .canvas)]
        for peer in peers {
            let origin = horizontal ? peer.x : peer.y
            let length = horizontal ? peer.width : peer.height
            list += [(origin, .widget), (origin + length / 2, .widget), (origin + length, .widget)]
        }
        return list
    }

    /// The smallest move that puts one of the widget's three lines (leading, center, trailing) on a target.
    /// Every line that lands on a target after that move is reported.
    private static func bestMatch(origin: Double, length: Double, targets: [Target], tolerance: Double)
        -> (origin: Double, lines: [Target])? {
        let offsets = [0, length / 2, length]
        var best: (delta: Double, origin: Double)?
        for offset in offsets {
            for target in targets {
                let delta = target.position - (origin + offset)
                guard abs(delta) <= tolerance else { continue }
                if best == nil || abs(delta) < abs(best!.delta) { best = (delta, origin + delta) }
            }
        }
        guard let best else { return nil }
        var lines: [Target] = []
        for offset in offsets {
            let line = best.origin + offset
            // Canvas lines win over a peer at the same spot, so the center guide reads as the center.
            if let target = targets.first(where: { abs($0.position - line) < 1e-9 }) {
                if !lines.contains(where: { abs($0.position - target.position) < 1e-9 }) { lines.append(target) }
            }
        }
        return (best.origin, lines)
    }

    private static func holds(_ guide: Guide, for widget: WidgetInstance) -> Bool {
        let (origin, length) = guide.axis == .vertical ? (widget.x, widget.width) : (widget.y, widget.height)
        return [origin, origin + length / 2, origin + length].contains { abs($0 - guide.position) < 1e-6 }
    }
}
