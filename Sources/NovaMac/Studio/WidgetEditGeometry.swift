import Foundation

/// Computes gesture drafts from the captured origin, never from a previous draft.
/// Coordinates are normalized to the canvas; persistence happens at gesture end.
enum WidgetEditGeometry {
    static func moved(_ origin: WidgetInstance, translation: CGSize, canvas: CGSize) -> WidgetInstance {
        var result = origin
        result.x += Double(translation.width / max(1, canvas.width))
        result.y += Double(translation.height / max(1, canvas.height))
        result.constrain()
        return result
    }

    static func resized(_ origin: WidgetInstance, translation: CGSize, canvas: CGSize, preserveAspectRatio: Bool) -> WidgetInstance {
        let dx = Double(translation.width / max(1, canvas.width))
        let dy = Double(translation.height / max(1, canvas.height))
        var result = origin
        if preserveAspectRatio {
            let relativeX = dx / origin.width
            let relativeY = dy / origin.height
            let requestedScale = 1 + (abs(relativeX) >= abs(relativeY) ? relativeX : relativeY)
            let minimumScale = max(0.12 / origin.width, 0.12 / origin.height)
            let maximumScale = min((1 - origin.x) / origin.width, (1 - origin.y) / origin.height)
            let scale = min(maximumScale, max(minimumScale, requestedScale))
            result.width = origin.width * scale
            result.height = origin.height * scale
        } else {
            result.width = min(1 - origin.x, max(0.12, origin.width + dx))
            result.height = min(1 - origin.y, max(0.12, origin.height + dy))
        }
        result.constrain()
        return result
    }
}
