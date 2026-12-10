import CoreGraphics
import Foundation

/// The welcome flow's desktop step: widgets appear one after another, each with a short label beside it.
public enum WidgetTourPlan {
    public static let step: Double = 0.25
    /// The whole entrance stays short however many widgets there are.
    public static let maxTotal: Double = 2.5

    /// Seconds before the widget at `index` (in layout order) appears.
    public static func delay(index: Int, count: Int) -> Double {
        guard count > 1, index > 0 else { return 0 }
        let spacing = min(step, maxTotal / Double(count - 1))
        return Double(min(index, count - 1)) * spacing
    }

    /// Where a label of `size` goes for a widget at `widget` (AppKit coordinates, origin bottom left):
    /// centered under it, above it when there is no room below, and always inside `area`.
    public static func badgeFrame(widget: CGRect, size: CGSize, area: CGRect, gap: CGFloat = 8) -> CGRect {
        var y = widget.minY - gap - size.height
        if y < area.minY { y = widget.maxY + gap }
        if y + size.height > area.maxY { y = widget.minY + gap }
        var x = widget.midX - size.width / 2
        x = min(max(x, area.minX + gap), area.maxX - gap - size.width)
        y = min(max(y, area.minY + gap), area.maxY - gap - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
