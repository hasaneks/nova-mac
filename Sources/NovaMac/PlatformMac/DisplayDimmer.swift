import AppKit
import CoreGraphics
import Observation

/// Software dimming for external displays through the documented Quartz gamma table API.
/// This scales the picture toward black; it never touches backlight or DDC brightness.
/// Levels last for the session only. Quartz also restores the tables when the process exits.
@MainActor @Observable final class DisplayDimmer {
    static let shared = DisplayDimmer()

    struct Target: Identifiable, Equatable {
        let id: CGDirectDisplayID
        let name: String
        /// Global screen frame; tells two monitors of the same model apart (left / right).
        var frame: CGRect = .zero
    }

    private(set) var targets: [Target] = []
    private(set) var levels: [CGDirectDisplayID: Double] = [:]
    @ObservationIgnored private var originals: [CGDirectDisplayID: GammaTable] = [:]

    private struct GammaTable {
        var red: [CGGammaValue]
        var green: [CGGammaValue]
        var blue: [CGGammaValue]
    }

    func level(for display: CGDirectDisplayID) -> Double { levels[display] ?? 0 }

    /// Re-reads the external screens and re-applies active levels, which a display
    /// reconfiguration or wake may have reset.
    func refreshTargets() {
        targets = NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = number.uint32Value
            guard CGDisplayIsBuiltin(id) == 0 else { return nil }
            return Target(id: id, name: screen.localizedName, frame: screen.frame)
        }
        let connected = Set(targets.map(\.id))
        levels = levels.filter { connected.contains($0.key) }
        originals = originals.filter { connected.contains($0.key) }
        for display in levels.keys { applyTable(display) }
    }

    #if DEBUG
    /// Gallery renders only: fixture targets and levels, never applied to a display. Returns the real state.
    @discardableResult
    func galleryFixture(targets fixture: [Target], levels fixtureLevels: [CGDirectDisplayID: Double])
        -> ([Target], [CGDirectDisplayID: Double]) {
        let real = (targets, levels)
        targets = fixture
        levels = fixtureLevels
        return real
    }
    #endif

    func setLevel(_ value: Double, for display: CGDirectDisplayID) {
        guard targets.contains(where: { $0.id == display }) else { return }
        let level = DisplayDimming.clamped(value)
        if level < 0.01 {
            guard levels.removeValue(forKey: display) != nil else { return }
            restore(display)
        } else {
            levels[display] = level
            applyTable(display)
        }
    }

    /// Returns every display to its ColorSync profile (quit, or the last level returning to 0).
    func restoreAll() {
        let wasActive = !levels.isEmpty
        levels.removeAll()
        originals.removeAll()
        if wasActive { CGDisplayRestoreColorSyncSettings() }
    }

    private func restore(_ display: CGDirectDisplayID) {
        originals[display] = nil
        // The documented restore is global; displays that stay dimmed are re-applied.
        CGDisplayRestoreColorSyncSettings()
        for other in levels.keys { applyTable(other) }
    }

    private func applyTable(_ display: CGDirectDisplayID) {
        guard let level = levels[display] else { return }
        if originals[display] == nil { originals[display] = capture(display) }
        guard let table = originals[display] else { return }
        let red = DisplayDimming.scaled(table.red, level: level)
        let green = DisplayDimming.scaled(table.green, level: level)
        let blue = DisplayDimming.scaled(table.blue, level: level)
        _ = CGSetDisplayTransferByTable(display, UInt32(red.count), red, green, blue)
    }

    private func capture(_ display: CGDirectDisplayID) -> GammaTable? {
        let capacity = Int(CGDisplayGammaTableCapacity(display))
        guard capacity > 1 else { return nil }
        var red = [CGGammaValue](repeating: 0, count: capacity)
        var green = [CGGammaValue](repeating: 0, count: capacity)
        var blue = [CGGammaValue](repeating: 0, count: capacity)
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(display, UInt32(capacity), &red, &green, &blue, &count) == .success,
              count > 1 else { return nil }
        let used = Int(count)
        return GammaTable(red: Array(red.prefix(used)), green: Array(green.prefix(used)), blue: Array(blue.prefix(used)))
    }
}
