import CoreGraphics

/// The notch panel's envelope as AppKit reports it back can differ from the requested rectangle by
/// a fraction of a point (backing-scale rounding). Within this tolerance it is the same frame.
public enum NotchPanelFrame {
    public static func same(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 0.5) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }
}
