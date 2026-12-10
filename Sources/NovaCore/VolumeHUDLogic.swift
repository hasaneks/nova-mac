import CoreGraphics
import Foundation

/// Whether the menu bar is drawn along a display's top edge, from window-list metadata only (layer, bounds,
/// alpha; never names). In a full-screen Space the menu bar slides away, so a window that fills the area
/// below it is a zoomed window, not a full-screen one, while the bar is still there.
public enum MenuBarStrip {
    public struct Window: Equatable, Sendable {
        public var layer: Int
        public var bounds: CGRect
        public var alpha: Double
        public init(layer: Int, bounds: CGRect, alpha: Double = 1) {
            self.layer = layer; self.bounds = bounds; self.alpha = alpha
        }
    }

    /// `screen` and window bounds use top-left global coordinates (as `CGWindowListCopyWindowInfo` reports them).
    /// The bar is a short window at the menu level spanning most of the display, flush with its top edge.
    public static func isVisible(on screen: CGRect, windows: [Window], menuLayer: Int, tolerance: CGFloat = 2) -> Bool {
        guard screen.width > 0, screen.height > 0 else { return false }
        return windows.contains { window in
            let bounds = window.bounds
            return window.layer == menuLayer && window.alpha > 0.01
                && bounds.height > 0 && bounds.height <= 80
                && abs(bounds.minY - screen.minY) <= tolerance
                && bounds.width >= screen.width * 0.5
                && bounds.midX >= screen.minX && bounds.midX <= screen.maxX
        }
    }
}

/// Which notch panel the volume keys belong to. Frames use top-left global coordinates (CGEvent locations).
public enum VolumeHUDTarget {
    /// The pointer's display has a notch panel that can show the HUD (not hidden for a full-screen app).
    /// A pointer outside every display (a rounding edge) counts only when a single display has a panel.
    public static func notchAvailable(pointer: CGPoint, notchScreens: [CGRect], allScreens: [CGRect]) -> Bool {
        let contains: (CGRect) -> Bool = { $0.insetBy(dx: -1, dy: -1).contains(pointer) }
        if notchScreens.contains(where: contains) { return true }
        if allScreens.contains(where: contains) { return false }
        return notchScreens.count == 1 && allScreens.count <= 1
    }
}

/// Volume key bookkeeping shared by the key tap and the device listener (all times are uptime seconds).
/// - Rapid presses step from Nova's last written level while its echo is still in flight, so a late
///   listener reading never makes a step land on the same value twice.
/// - A level change nobody pressed a key for (Control Center, headphone buttons, another app) is reported
///   so the notch can show it; key echoes, Nova's own controls and a device switch are not.
public struct VolumeChangeTracker: Equatable, Sendable {
    /// A reading this soon after a sound key (Nova's or one the system handled) belongs to that key.
    public static let keyQuiet: TimeInterval = 0.4
    /// How long a written level waits for its echo before the device's reading wins again.
    public static let pendingLifetime: TimeInterval = 0.6
    /// Readings right after the default output changes describe the new device, not a change.
    public static let deviceSettle: TimeInterval = 1.0
    /// Below half of the finest (1/64) step.
    public static let epsilon = 0.003

    public private(set) var pending: Double?
    private var pendingDevice: UInt32 = 0
    private var pendingAt: TimeInterval = -.infinity
    private var lastKeyAt: TimeInterval = -.infinity
    private var lastInternalAt: TimeInterval = -.infinity
    private var deviceChangedAt: TimeInterval = -.infinity
    public private(set) var device: UInt32 = 0

    public init() {}

    /// Any sound key down, swallowed or passed to the system.
    public mutating func keyPressed(at now: TimeInterval) { lastKeyAt = now }

    /// Nova's own controls (a slider, an output pick) changed the level.
    public mutating func internalChange(at now: TimeInterval) { lastInternalAt = now }

    /// The default output is (now) `device`; a different one starts the settle window and drops the pending write.
    public mutating func deviceIs(_ device: UInt32, at now: TimeInterval) {
        guard device != self.device else { return }
        self.device = device
        deviceChangedAt = now
        pending = nil
    }

    /// The level the next step starts from.
    public func stepBase(reading: Double, device: UInt32, at now: TimeInterval) -> Double {
        if let pending, pendingDevice == device, now - pendingAt <= Self.pendingLifetime { return pending }
        return reading
    }

    public mutating func wrote(_ value: Double, device: UInt32, at now: TimeInterval) {
        pending = value; pendingDevice = device; pendingAt = now
        lastKeyAt = max(lastKeyAt, now)
    }

    public enum Reading: Equatable, Sendable {
        /// Nova's write landed, or nothing changed.
        case settled
        /// An older echo while Nova's newest write is still in flight: show `pending` instead of the reading.
        case inFlight(pending: Double)
        /// Belongs to a recent key, Nova's own control or a device switch.
        case expected
        /// Changed from outside; the HUD may show it.
        case external
    }

    /// A listener reading of `device`, compared with the previous one.
    public mutating func observe(volume: Double, muted: Bool, previousVolume: Double, previousMuted: Bool,
                                 device: UInt32, at now: TimeInterval) -> Reading {
        if let pending, pendingDevice == device {
            if abs(volume - pending) <= Self.epsilon { self.pending = nil; return .settled }
            if now - pendingAt <= Self.pendingLifetime { return .inFlight(pending: pending) }
            self.pending = nil
        }
        let changed = abs(volume - previousVolume) > Self.epsilon || muted != previousMuted
        guard changed else { return .settled }
        guard device == self.device, now - deviceChangedAt > Self.deviceSettle,
              now - max(lastKeyAt, lastInternalAt) > Self.keyQuiet else { return .expected }
        return .external
    }
}
