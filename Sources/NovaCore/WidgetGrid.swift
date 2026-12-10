import Foundation

/// Layout grid shared by Studio and the desktop editor. Widgets come in system-widget sizes
/// measured in grid cells, and moves/resizes snap to a fine step so edges line up.
public enum WidgetGrid {
    public static let cellWidth = 0.135
    public static let cellHeight = 0.2
    public static let gap = 0.015
    /// Fine snapping step for positions and free sizes.
    public static let step = 0.0125
    /// Free sizes this close to a preset snap to it.
    public static let presetTolerance = 0.02

    public enum Preset: String, CaseIterable, Sendable {
        case small, medium, large, wide
        public var cells: (columns: Int, rows: Int) {
            switch self {
            case .small: (1, 1)
            case .medium: (2, 1)
            case .large: (2, 2)
            case .wide: (4, 2)
            }
        }
        public var size: (width: Double, height: Double) {
            let cells = cells
            return (Double(cells.columns) * cellWidth + Double(cells.columns - 1) * gap,
                    Double(cells.rows) * cellHeight + Double(cells.rows - 1) * gap)
        }
    }

    public static func preset(matching width: Double, _ height: Double) -> Preset? {
        Preset.allCases.first { abs($0.size.width - width) < 0.005 && abs($0.size.height - height) < 0.005 }
    }

    public static func snap(_ value: Double) -> Double { (value / step).rounded() * step }

    /// Snaps origin to the step; keeps size.
    public static func snappedPosition(_ widget: WidgetInstance) -> WidgetInstance {
        var result = widget
        result.x = snap(widget.x); result.y = snap(widget.y)
        result.constrain()
        return result
    }

    /// Snaps size to a nearby preset, otherwise to the step.
    public static func snappedSize(_ widget: WidgetInstance) -> WidgetInstance {
        var result = widget
        if let preset = Preset.allCases.first(where: {
            abs($0.size.width - widget.width) < presetTolerance && abs($0.size.height - widget.height) < presetTolerance
        }), widget.x + preset.size.width <= 1, widget.y + preset.size.height <= 1 {
            result.width = preset.size.width; result.height = preset.size.height
        } else {
            result.width = snap(widget.width); result.height = snap(widget.height)
        }
        result.constrain()
        return result
    }

    /// Top-left origin for a widget of `size` centred on a normalized point, kept on the canvas.
    public static func origin(centeredAt point: (x: Double, y: Double), size: (width: Double, height: Double)) -> (x: Double, y: Double) {
        (snap(min(max(0, point.x - size.width / 2), 1 - size.width)),
         snap(min(max(0, point.y - size.height / 2), 1 - size.height)))
    }
}
