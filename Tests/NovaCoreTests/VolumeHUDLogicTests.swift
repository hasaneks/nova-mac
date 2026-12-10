import CoreGraphics
import Testing
@testable import NovaCore

// Notched 14-inch display in top-left global coordinates, 32 pt camera strip, menu level 24.
private let notched = CGRect(x: 0, y: 0, width: 1512, height: 982)
private let external = CGRect(x: 1512, y: -200, width: 2560, height: 1440)
private let menuLayer = 24
private let menuBar = MenuBarStrip.Window(layer: menuLayer, bounds: CGRect(x: 0, y: 0, width: 1512, height: 32))

@Test func zoomedWindowUnderAVisibleMenuBarIsNotFullScreen() {
    // A "Fill"-tiled or zoomed window with a hidden Dock is exactly the area below the notch strip.
    let zoomed = CGRect(x: 0, y: 32, width: 1512, height: 950)
    #expect(!FullScreenWindowMatch.isFullScreen(windowBounds: zoomed, screenFrame: notched, topInset: 32, menuBarVisible: true))
    #expect(!FullScreenWindowMatch.isFullScreen(windowBounds: notched, screenFrame: notched, topInset: 32, menuBarVisible: true))
    // In a full-screen Space the bar is gone and the same frame is full screen.
    #expect(FullScreenWindowMatch.isFullScreen(windowBounds: zoomed, screenFrame: notched, topInset: 32, menuBarVisible: false))
    #expect(!RoutineAlertGate.coversDisplay(windows: [zoomed], screens: [notched, external], topInsets: [32, 0],
                                            menuBarVisible: [true, true]))
    #expect(RoutineAlertGate.coversDisplay(windows: [zoomed], screens: [notched, external], topInsets: [32, 0],
                                           menuBarVisible: [false, true]))
}

@Test func menuBarStripIsFoundPerDisplay() {
    #expect(MenuBarStrip.isVisible(on: notched, windows: [menuBar], menuLayer: menuLayer))
    #expect(!MenuBarStrip.isVisible(on: external, windows: [menuBar], menuLayer: menuLayer))
    let externalBar = MenuBarStrip.Window(layer: menuLayer, bounds: CGRect(x: 1512, y: -200, width: 2560, height: 24))
    #expect(MenuBarStrip.isVisible(on: external, windows: [externalBar], menuLayer: menuLayer))
    // Slid up out of the display (full-screen Space), transparent, another layer, or a small status window.
    let slidAway = MenuBarStrip.Window(layer: menuLayer, bounds: CGRect(x: 0, y: -32, width: 1512, height: 32))
    #expect(!MenuBarStrip.isVisible(on: notched, windows: [slidAway], menuLayer: menuLayer))
    let clear = MenuBarStrip.Window(layer: menuLayer, bounds: menuBar.bounds, alpha: 0)
    #expect(!MenuBarStrip.isVisible(on: notched, windows: [clear], menuLayer: menuLayer))
    let status = MenuBarStrip.Window(layer: 25, bounds: menuBar.bounds)
    #expect(!MenuBarStrip.isVisible(on: notched, windows: [status], menuLayer: menuLayer))
    let item = MenuBarStrip.Window(layer: menuLayer, bounds: CGRect(x: 1200, y: 0, width: 40, height: 32))
    #expect(!MenuBarStrip.isVisible(on: notched, windows: [item], menuLayer: menuLayer))
    #expect(!MenuBarStrip.isVisible(on: .zero, windows: [menuBar], menuLayer: menuLayer))
}

@Test func volumeKeysFollowThePointersDisplay() {
    let all = [notched, external]
    #expect(VolumeHUDTarget.notchAvailable(pointer: CGPoint(x: 700, y: 500), notchScreens: [notched], allScreens: all))
    #expect(!VolumeHUDTarget.notchAvailable(pointer: CGPoint(x: 2000, y: 300), notchScreens: [notched], allScreens: all))
    // The bottom edge of the display still belongs to it.
    #expect(VolumeHUDTarget.notchAvailable(pointer: CGPoint(x: 700, y: 982), notchScreens: [notched], allScreens: all))
    // No panel (notch off, or hidden for a full-screen app): the system keeps the keys.
    #expect(!VolumeHUDTarget.notchAvailable(pointer: CGPoint(x: 700, y: 500), notchScreens: [], allScreens: all))
    // A pointer outside every display counts only with a single display.
    #expect(VolumeHUDTarget.notchAvailable(pointer: CGPoint(x: -50, y: -50), notchScreens: [notched], allScreens: [notched]))
    #expect(!VolumeHUDTarget.notchAvailable(pointer: CGPoint(x: -50, y: -50), notchScreens: [notched], allScreens: all))
}

@Test func rapidPressesStepFromTheLastWrite() {
    var tracker = VolumeChangeTracker()
    tracker.deviceIs(7, at: 0)
    // The device still reports 0.5 while two writes are in flight: each press steps from Nova's last value.
    var level = 0.5
    for step in 1...4 {
        let now = 10 + Double(step) * 0.05
        level = VolumeStep.next(tracker.stepBase(reading: 0.5, device: 7, at: now), up: true, fine: false)
        tracker.wrote(level, device: 7, at: now)
    }
    #expect(abs(level - 0.75) < 1e-9)
    // An older echo keeps the pending value; the matching one settles it.
    #expect(tracker.observe(volume: 0.5625, muted: false, previousVolume: 0.5, previousMuted: false, device: 7, at: 10.25)
            == .inFlight(pending: 0.75))
    #expect(tracker.observe(volume: 0.75, muted: false, previousVolume: 0.75, previousMuted: false, device: 7, at: 10.3) == .settled)
    #expect(tracker.pending == nil)
    #expect(tracker.stepBase(reading: 0.75, device: 7, at: 10.35) == 0.75)
}

@Test func pendingWriteExpiresAndIgnoresOtherDevices() {
    var tracker = VolumeChangeTracker()
    tracker.deviceIs(7, at: 0)
    tracker.wrote(0.5, device: 7, at: 10)
    #expect(tracker.stepBase(reading: 0.3, device: 7, at: 10.2) == 0.5)
    // Another device, or a write whose echo never came, steps from the reading.
    #expect(tracker.stepBase(reading: 0.3, device: 9, at: 10.2) == 0.3)
    #expect(tracker.stepBase(reading: 0.3, device: 7, at: 10 + VolumeChangeTracker.pendingLifetime + 0.1) == 0.3)
    // A device switch drops it.
    tracker.deviceIs(9, at: 10.3)
    #expect(tracker.pending == nil)
}

@Test func onlyChangesNobodyPressedAKeyForShowTheHUD() {
    var tracker = VolumeChangeTracker()
    tracker.deviceIs(7, at: 0)
    // Control Center long after any key: external.
    #expect(tracker.observe(volume: 0.4, muted: false, previousVolume: 0.5, previousMuted: false, device: 7, at: 5) == .external)
    // Headphone mute button.
    #expect(tracker.observe(volume: 0.4, muted: true, previousVolume: 0.4, previousMuted: false, device: 7, at: 6) == .external)
    // No change at all (a data-source or duplicate notification).
    #expect(tracker.observe(volume: 0.4, muted: true, previousVolume: 0.4, previousMuted: true, device: 7, at: 7) == .settled)
    // A key the system handled (pointer on a display without a notch) changes the level right after.
    tracker.keyPressed(at: 8)
    #expect(tracker.observe(volume: 0.5, muted: false, previousVolume: 0.4, previousMuted: false, device: 7, at: 8.1) == .expected)
    #expect(tracker.observe(volume: 0.6, muted: false, previousVolume: 0.5, previousMuted: false, device: 7,
                            at: 8 + VolumeChangeTracker.keyQuiet + 0.05) == .external)
    // Nova's own slider.
    tracker.internalChange(at: 20)
    #expect(tracker.observe(volume: 0.3, muted: false, previousVolume: 0.6, previousMuted: false, device: 7, at: 20.1) == .expected)
}

@Test func deviceSwitchReadingsNeverShowTheHUD() {
    var tracker = VolumeChangeTracker()
    tracker.deviceIs(7, at: 0)
    // AirPods become the default output: their first readings describe the new device.
    tracker.deviceIs(9, at: 30)
    #expect(tracker.observe(volume: 0.8, muted: false, previousVolume: 0.4, previousMuted: false, device: 9, at: 30.2) == .expected)
    // A late reading of the old device.
    #expect(tracker.observe(volume: 0.1, muted: false, previousVolume: 0.8, previousMuted: false, device: 7, at: 35) == .expected)
    // Once settled, a button press on the AirPods is external again.
    #expect(tracker.observe(volume: 0.7, muted: false, previousVolume: 0.8, previousMuted: false, device: 9,
                            at: 30 + VolumeChangeTracker.deviceSettle + 0.1) == .external)
}
