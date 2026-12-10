import Foundation

/// Moves Nova's desktop widgets out from under macOS's own widgets. Everything is in normalized screen space
/// (0…1, top-left origin, like `WidgetInstance.x/y`), so it is independent of the display's size.
public enum WidgetCollisionResolver {
    public struct Box: Equatable, Sendable {
        public var x: Double, y: Double, width: Double, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x; self.y = y; self.width = width; self.height = height
        }
        public func intersects(_ other: Box, margin: Double = 0) -> Bool {
            x < other.x + other.width + margin && x + width + margin > other.x &&
            y < other.y + other.height + margin && y + height + margin > other.y
        }
        var center: (Double, Double) { (x + width / 2, y + height / 2) }
    }

    /// New origins for the widgets that overlap an obstacle, keyed by widget index. A widget with no free spot
    /// within the screen stays where it is. Widgets are moved in order; each moved widget becomes an obstacle
    /// for the next, so two moved widgets never land on each other.
    public static func resolve(widgets: [Box], obstacles: [Box], step: Double = 0.0125, margin: Double = 0.006) -> [Int: (x: Double, y: Double)] {
        var taken = obstacles
        var moves: [Int: (x: Double, y: Double)] = [:]
        // Widgets that already sit clear keep their place and block others.
        let colliding = Set(widgets.indices.filter { index in obstacles.contains { widgets[index].intersects($0, margin: margin) } })
        for index in widgets.indices where !colliding.contains(index) { taken.append(widgets[index]) }
        for index in widgets.indices where colliding.contains(index) {
            let widget = widgets[index]
            guard let spot = nearestFree(widget, taken: taken, step: step, margin: margin) else {
                taken.append(widget); continue
            }
            moves[index] = spot
            taken.append(Box(x: spot.x, y: spot.y, width: widget.width, height: widget.height))
        }
        return moves
    }

    /// The closest grid position (by centre distance) where the widget fits on screen without touching anything taken.
    static func nearestFree(_ widget: Box, taken: [Box], step: Double, margin: Double) -> (x: Double, y: Double)? {
        guard widget.width <= 1, widget.height <= 1, step > 0 else { return nil }
        let columns = Int(((1 - widget.width) / step).rounded(.down))
        let rows = Int(((1 - widget.height) / step).rounded(.down))
        var best: (x: Double, y: Double, distance: Double)?
        let origin = widget.center
        for row in 0...max(0, rows) {
            for column in 0...max(0, columns) {
                let candidate = Box(x: Double(column) * step, y: Double(row) * step, width: widget.width, height: widget.height)
                guard !taken.contains(where: { candidate.intersects($0, margin: margin) }) else { continue }
                let (cx, cy) = candidate.center
                let distance = (cx - origin.0) * (cx - origin.0) + (cy - origin.1) * (cy - origin.1)
                if best == nil || distance < best!.distance { best = (candidate.x, candidate.y, distance) }
            }
        }
        return best.map { ($0.x, $0.y) }
    }
}
