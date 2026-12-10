import AppKit
import ApplicationServices
import CoreAudio
import os
import Synchronization

/// Opt-in replacement for the system volume HUD. A documented Quartz event tap for system-defined
/// events (`NX_SYSDEFINED`) handles only the three sound keys: it changes the default output, swallows the
/// key so the system HUD stays hidden, and reports the change. Brightness, keyboard backlight and playback
/// keys pass through untouched, and so do the sound keys while the pointer's display has no notch panel
/// (notch off, no notch display, a full-screen app).
///
/// The tap runs on its own thread with its own run loop, so a busy main thread (music artwork, animations)
/// never makes the system disable it. The callback reads a snapshot the main thread publishes, re-reads the
/// default output from Core Audio on every press, queues the HAL write on `VolumeHAL.writes`, and only hops
/// to the main actor to show the moment.
/// Installed only with the Accessibility grant; nothing is installed without it.
@MainActor final class VolumeKeyTap {
    static let shared = VolumeKeyTap()

    /// Called after a key changed the level.
    var onChange: (() -> Void)?
    private(set) var isInstalled = false
    private var thread: VolumeTapThread?
    private var screenObserver: NSObjectProtocol?
    /// Notch panels that can show the HUD, in AppKit coordinates (see `NotchVisibility`).
    private var notchScreens: [NSRect] = []

    static let accessibilitySettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    static var trusted: Bool { AXIsProcessTrusted() }

    /// Shows the system Accessibility prompt (once per app) and opens the pane.
    static func requestTrust() {
        // "AXTrustedCheckOptionPrompt" is kAXTrustedCheckOptionPrompt's documented value.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        NSWorkspace.shared.open(accessibilitySettingsURL)
    }

    @discardableResult func install() -> Bool {
        guard thread == nil else { return true }
        guard Self.trusted else { return false }
        let mask = CGEventMask(1) << CGEventMask(Self.systemDefinedType)
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: volumeKeyTapCallback, userInfo: nil) else { return false }
        let port = VolumeTapPort(tap)
        Self.state.withLock { state in
            state.port = port
            state.pairing = MediaKeyPairing()
            state.enabled = true
        }
        let thread = VolumeTapThread(port: port)
        thread.startAndWait()
        CGEvent.tapEnable(tap: tap, enable: true)
        self.thread = thread
        isInstalled = true
        // Screen frames feed the pointer lookup; the panels republish on their own changes too.
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { VolumeKeyTap.shared.publishScreens() }
        }
        publishScreens()
        return true
    }

    func uninstall() {
        guard let thread else { return }
        let port = Self.state.withLock { state in
            state.enabled = false
            state.pairing = MediaKeyPairing()
            defer { state.port = nil }
            return state.port
        }
        if let port {
            CGEvent.tapEnable(tap: port.port, enable: false)
            // Invalidating removes the source from the tap thread's run loop; stopping lets the thread end.
            CFMachPortInvalidate(port.port)
        }
        thread.stop()
        self.thread = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        isInstalled = false
    }

    /// The panels that can show the HUD changed (see `NotchVisibility.setHUDAvailable`).
    func notchScreensChanged(_ frames: [NSRect]) {
        notchScreens = frames
        publishScreens()
    }

    /// Converts the notch screens and every display to top-left global coordinates (CGEvent locations).
    private func publishScreens() {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let flip: (NSRect) -> CGRect = { CGRect(x: $0.minX, y: primaryHeight - $0.maxY, width: $0.width, height: $0.height) }
        let notch = notchScreens.map(flip)
        let all = NSScreen.screens.map { flip($0.frame) }
        Self.state.withLock { state in
            state.notchScreens = notch
            state.allScreens = all
        }
    }

    // MARK: Shared state (any thread)

    /// NX_SYSDEFINED.
    nonisolated static let systemDefinedType: UInt32 = 14

    nonisolated static let state = Mutex(VolumeTapState())
    nonisolated private static let log = Logger(subsystem: "com.limoncreatif.nova", category: "VolumeKeys")

    /// Reads or updates the key/echo bookkeeping shared with the output listener.
    @discardableResult
    nonisolated static func tracker<T>(_ body: (inout VolumeChangeTracker) -> T) -> T {
        state.withLock { body(&$0.tracker) }
    }

    /// The system turns off a tap that blocked too long, or on user input; turn it straight back on.
    nonisolated fileprivate static func tapDisabled(byUser: Bool) {
        // A revoked Accessibility grant also disables the tap; remove it instead of re-arming.
        if byUser, !AXIsProcessTrusted() {
            DispatchQueue.main.async { MainActor.assumeIsolated { VolumeKeyTap.shared.uninstall() } }
            return
        }
        let (port, timeouts) = state.withLock { state in
            if !byUser { state.timeouts += 1 }
            return (state.port, state.timeouts)
        }
        if !byUser { log.debug("Volume key tap re-enabled after timeout \(timeouts, privacy: .public)") }
        if let port { CGEvent.tapEnable(tap: port.port, enable: true) }
    }

    /// Runs on the tap thread. True swallows the event.
    nonisolated fileprivate static func handle(_ key: MediaKeyEvent, fine: Bool, pointer: CGPoint) -> Bool {
        // A key-up follows its key-down: swallowed only when Nova took the down.
        guard key.isDown else { return state.withLock { $0.pairing.swallow(key) { false } } }
        let now = ProcessInfo.processInfo.systemUptime
        let available = state.withLock { state in
            // Every sound key counts, including one left to the system: its level change is not "external".
            state.tracker.keyPressed(at: now)
            return state.enabled && VolumeHUDTarget.notchAvailable(pointer: pointer, notchScreens: state.notchScreens,
                                                                  allScreens: state.allScreens)
        }
        // HAL reads happen outside the lock, so the main thread never waits on Core Audio.
        let handled = available && perform(key, fine: fine, at: now)
        return state.withLock { $0.pairing.swallow(key) { handled } }
    }

    /// Changes the level for a key-down; false leaves the key (and its HUD) to the system.
    nonisolated private static func perform(_ key: MediaKeyEvent, fine: Bool, at now: TimeInterval) -> Bool {
        // Read on every press: the default output may have just changed (AirPods connecting).
        guard let device = HAL.defaultOutputDevice else { return false }
        tracker { $0.deviceIs(device, at: now) }
        let muted = VolumeHAL.muted(device) ?? false
        switch key.key {
        case .mute:
            // A device without software mute keeps the system's own "not adjustable" feedback.
            guard VolumeHAL.canMute(device) else { return false }
            // Holding mute toggles once; auto-repeat is swallowed.
            guard !key.isRepeat else { return true }
            let level = VolumeHAL.volume(device) ?? 1
            let shown = tracker { $0.stepBase(reading: level, device: device, at: now) }
            VolumeHAL.writes.async { VolumeHAL.setMuted(device, !muted) }
            report(device: device, volume: shown, muted: !muted)
        case .volumeUp, .volumeDown:
            guard VolumeHAL.canSetVolume(device), let reading = VolumeHAL.volume(device) else { return false }
            let target = tracker { tracker in
                // Rapid presses step from Nova's last write while its echo is still in flight.
                let next = VolumeStep.next(tracker.stepBase(reading: reading, device: device, at: now),
                                           up: key.key == .volumeUp, fine: fine)
                tracker.wrote(next, device: device, at: now)
                return next
            }
            // Raising the level above zero unmutes, like the system keys.
            let unmute = muted && target > 0
            VolumeHAL.writes.async {
                VolumeHAL.setVolume(device, target)
                if unmute { VolumeHAL.setMuted(device, false) }
            }
            report(device: device, volume: target, muted: muted && !unmute)
        }
        return true
    }

    nonisolated private static func report(device: AudioObjectID, volume: Double, muted: Bool) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                OutputDeviceController.shared.noteKeyLevel(device: device, volume: volume, muted: muted)
                VolumeKeyTap.shared.onChange?()
            }
        }
    }
}

/// What the tap thread reads; the main thread publishes the screens.
struct VolumeTapState: Sendable {
    var enabled = false
    /// Top-left global coordinates.
    var notchScreens: [CGRect] = []
    var allScreens: [CGRect] = []
    var pairing = MediaKeyPairing()
    var tracker = VolumeChangeTracker()
    var port: VolumeTapPort?
    /// Times the system disabled the tap for blocking too long (debug log only).
    var timeouts = 0
}

/// The tap's Mach port; CFMachPort is a thread-safe CF object, and enabling or invalidating it from any thread is documented.
final class VolumeTapPort: @unchecked Sendable {
    let port: CFMachPort
    init(_ port: CFMachPort) { self.port = port }
}

/// A dedicated thread whose run loop serves only the tap's source.
private final class VolumeTapThread: Thread, @unchecked Sendable {
    private let port: VolumeTapPort
    private let ready = DispatchSemaphore(value: 0)
    /// Written on the thread before `ready` signals; read only after.
    private var loop: CFRunLoop?

    init(port: VolumeTapPort) {
        self.port = port
        super.init()
        name = "com.limoncreatif.nova.volume-keys"
        qualityOfService = .userInteractive
    }

    func startAndWait() {
        start()
        ready.wait()
    }

    override func main() {
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port.port, 0)
        let loop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(loop, source, .commonModes)
        self.loop = loop
        ready.signal()
        CFRunLoopRun()
    }

    func stop() {
        if let loop { CFRunLoopStop(loop) }
    }
}

/// Runs on the tap thread.
private func volumeKeyTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                  refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        VolumeKeyTap.tapDisabled(byUser: type == .tapDisabledByUserInput)
        return Unmanaged.passUnretained(event)
    }
    guard type.rawValue == VolumeKeyTap.systemDefinedType, let ns = NSEvent(cgEvent: event), ns.type == .systemDefined,
          let key = MediaKeyEvent(subtype: Int(ns.subtype.rawValue), data1: ns.data1) else {
        return Unmanaged.passUnretained(event)
    }
    let fine = event.flags.contains(.maskAlternate) && event.flags.contains(.maskShift)
    return VolumeKeyTap.handle(key, fine: fine, pointer: event.location) ? nil : Unmanaged.passUnretained(event)
}
