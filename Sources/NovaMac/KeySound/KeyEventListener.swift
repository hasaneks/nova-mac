import AppKit
import ApplicationServices
import OSLog

/// Listens to key presses for the keyboard sound only. With Input Monitoring a listen-only Quartz event tap
/// is used; with Accessibility alone a global `NSEvent` key monitor (which that grant allows), because a tap
/// created without Input Monitoring can be listed as enabled and still never be called. The key code is
/// classified inside the callback and dropped there: only the class, the phase and the auto-repeat flag
/// leave it. Characters are never read. Password fields turn on secure input, and macOS then delivers no key
/// events at all.
@MainActor final class KeyEventListener {
    static let shared = KeyEventListener()

    static let inputMonitoringSettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!

    private static let log = Logger(subsystem: "com.limoncreatif.nova", category: "KeySound")

    /// The path the current grants allow.
    static var preferredMode: KeyListenMode {
        .preferred(inputMonitoring: CGPreflightListenEventAccess(), accessibility: AXIsProcessTrusted())
    }

    /// Either grant lets a listener in.
    static var hasAccess: Bool { preferredMode != .none }

    /// Shows the system Input Monitoring prompt (once per app) and opens the pane.
    static func requestAccess() {
        if !CGRequestListenEventAccess() { NSWorkspace.shared.open(inputMonitoringSettingsURL) }
    }

    var onKey: ((KeyClass, KeyPhase, Bool) -> Void)?
    /// Called when the grant was revoked while listening.
    var onRevoked: (() -> Void)?
    /// The path in use; `.none` when nothing is installed.
    private(set) var mode: KeyListenMode = .none
    var isInstalled: Bool { mode != .none }

    /// The grants the current listener was installed for; a refused tap does not retry until they change.
    private var installedFor: KeyListenMode = .none
    /// Modifier changes (`flagsChanged`) are in the current listener's mask.
    private(set) var listensToModifiers = false
    /// Key releases (`keyUp`) are in the current listener's mask.
    private(set) var listensToReleases = false
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var monitor: Any?

    /// Installs the listener for the current grants, or reinstalls it when they, `modifiers` or `releases`
    /// changed. With `modifiers` off, modifier changes are not in the mask at all; with `releases` off, key
    /// releases are not. Returns the path in use.
    @discardableResult func install(modifiers: Bool, releases: Bool) -> KeyListenMode {
        let wanted = Self.preferredMode
        guard wanted != installedFor
                || (wanted != .none && (modifiers != listensToModifiers || releases != listensToReleases)) else { return mode }
        uninstall()
        installedFor = wanted
        listensToModifiers = modifiers
        listensToReleases = releases
        switch wanted {
        case .inputMonitoring:
            if installTap(modifiers: modifiers, releases: releases) { mode = .inputMonitoring }
            else if AXIsProcessTrusted(), installMonitor(modifiers: modifiers, releases: releases) { mode = .accessibility }
        case .accessibility:
            if installMonitor(modifiers: modifiers, releases: releases) { mode = .accessibility }
        case .none:
            break
        }
        Self.log.notice("Key listener: \(self.mode.rawValue, privacy: .public) (wanted \(wanted.rawValue, privacy: .public))")
        return mode
    }

    static func tapMask(modifiers: Bool, releases: Bool) -> CGEventMask {
        CGEventMask(1 << CGEventType.keyDown.rawValue)
            | (releases ? CGEventMask(1 << CGEventType.keyUp.rawValue) : 0)
            | (modifiers ? CGEventMask(1 << CGEventType.flagsChanged.rawValue) : 0)
    }

    static func monitorMask(modifiers: Bool, releases: Bool) -> NSEvent.EventTypeMask {
        var mask: NSEvent.EventTypeMask = [.keyDown]
        if releases { mask.insert(.keyUp) }
        if modifiers { mask.insert(.flagsChanged) }
        return mask
    }

    private func installTap(modifiers: Bool, releases: Bool) -> Bool {
        let mask = Self.tapMask(modifiers: modifiers, releases: releases)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: keySoundTapCallback, userInfo: nil) else {
            Self.log.notice("Key listener: event tap was refused")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        port = tap
        self.source = source
        return true
    }

    private func installMonitor(modifiers: Bool, releases: Bool) -> Bool {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: Self.monitorMask(modifiers: modifiers, releases: releases)) { event in
            guard let decoded = Self.decode(event) else { return }
            KeyEventListener.enqueue(decoded.0, decoded.1, decoded.2)
        }
        if monitor == nil { Self.log.notice("Key listener: global key monitor was refused") }
        return monitor != nil
    }

    func uninstall() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            CFMachPortInvalidate(port)
        }
        port = nil; source = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        mode = .none
        installedFor = .none
        listensToModifiers = false
        listensToReleases = false
    }

    /// The callback returns at once: the sound (which may start the audio device) is played on a later
    /// main-queue turn, so a slow device start never holds the tap or the key event.
    nonisolated fileprivate static func enqueue(_ key: KeyClass, _ phase: KeyPhase, _ isRepeat: Bool) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { KeyEventListener.shared.onKey?(key, phase, isRepeat) }
        }
    }

    fileprivate func tapDisabled(byUser: Bool) {
        // A revoked grant also disables the tap; remove it instead of re-arming.
        if byUser, !CGPreflightListenEventAccess() {
            Self.log.notice("Key listener: event tap disabled, Input Monitoring revoked")
            uninstall()
            onRevoked?()
            return
        }
        if let port { CGEvent.tapEnable(tap: port, enable: true) }
    }

    nonisolated private static func decode(_ event: NSEvent) -> (KeyClass, KeyPhase, Bool)? {
        switch event.type {
        case .keyDown: (KeyClassifier.classify(keyCode: Int(event.keyCode)), .down, event.isARepeat)
        case .keyUp: (KeyClassifier.classify(keyCode: Int(event.keyCode)), .up, false)
        case .flagsChanged:
            KeyClassifier.modifierPhase(keyCode: Int(event.keyCode), flags: UInt64(event.modifierFlags.rawValue)).map { (.modifier, $0, false) }
        default: nil
        }
    }
}

/// The tap's run loop source is on the main run loop, so the callback runs on the main thread.
/// Listen-only: the event always passes through unchanged, and the callback only classifies and enqueues.
private func keySoundTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                 refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        let byUser = type == .tapDisabledByUserInput
        MainActor.assumeIsolated { KeyEventListener.shared.tapDisabled(byUser: byUser) }
    case .keyDown, .keyUp:
        let key = KeyClassifier.classify(keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)))
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let phase: KeyPhase = type == .keyDown ? .down : .up
        KeyEventListener.enqueue(key, phase, isRepeat)
    case .flagsChanged:
        if let phase = KeyClassifier.modifierPhase(keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)),
                                                   flags: event.flags.rawValue) {
            KeyEventListener.enqueue(.modifier, phase, false)
        }
    default:
        break
    }
    return Unmanaged.passUnretained(event)
}
