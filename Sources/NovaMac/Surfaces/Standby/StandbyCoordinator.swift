import AppKit
import CoreGraphics
import IOKit.ps
import IOKit.pwr_mgt
import SwiftUI

/// Opens Nova's full-screen standby surface manually or after idle time, and closes it on any input.
/// Standby is a Nova window: it never locks the Mac, never claims to be a lock screen and does not
/// keep the system awake unless the user opted in for external power.
@MainActor
final class StandbyCoordinator {
    private let store: AppStore
    private let screens: ScreenManager
    private var windows: [String: StandbyWindow] = [:]
    private var idleTimer: Timer?
    private var monitors: [Any] = []
    private var openedAt = Date.distantPast
    private var pointerTravel: CGFloat = 0
    private var lastPointerMove = Date.distantPast
    /// One slideshow for every standby window, so all displays show the same page.
    private var session: StandbySession?
    /// Horizontal travel of the current two-finger gesture, in points.
    private var swipeTravel: CGFloat = 0
    /// A gesture changes at most one page; the flag clears when the fingers lift.
    private var swipeConsumed = false
    private var lastWheelEvent = Date.distantPast
    /// Opened by the user: a nudge of the mouse only shows the cursor; a click, key or real move closes.
    private var openedManually = false
    private var previousApp: NSRunningApplication?
    private var displayAssertion: IOPMAssertionID = 0
    var suspended = false { didSet { if suspended { close(restoreFocus: false) } } }
    var isVisible: Bool { !windows.isEmpty }
    /// Screen locked or the macOS screen saver running (advisory distributed notifications).
    private var locked = false
    private var distributedObservers: [NSObjectProtocol] = []
    private var powerSource: CFRunLoopSource?
    /// Keeps the idle timer on time while Nova has no visible window; idle system and display sleep still happen.
    private var idleActivity: NSObjectProtocol?
    private var displaySleepMinutes: Int?
    private var displaySleepReadAt = Date.distantPast

    init(store: AppStore, screens: ScreenManager) {
        self.store = store
        self.screens = screens
        // A short, tolerant timer: idle time comes from the window server, not from our own event taps.
        let timer = Timer(timeInterval: StandbyPreferences.idleCheckSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIdle() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
        observeLockAndScreenSaver()
        observePowerSource()
        StandbyHotKey.shared.onAvailabilityChange = { StandbyStatus.shared.hotKeyAvailable = $0 }
    }

    func stop() {
        idleTimer?.invalidate(); idleTimer = nil
        distributedObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        distributedObservers.removeAll()
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .defaultMode) }
        powerSource = nil
        updateIdleActivity(false)
        close(restoreFocus: false)
    }

    func toggle() { isVisible ? close() : open() }

    /// `preview` shows the chosen layout on every display, never the night tint.
    func open(manual: Bool = true, preview: Bool = false) {
        guard !suspended, windows.isEmpty else { return }
        // Behind the lock screen or the screen saver nobody would see it, and it could keep the display on.
        if !manual && locked { return }
        openedManually = manual
        let preferences = store.document.standby
        let targets: [(String, NSScreen)] = store.displays.compactMap { display in
            guard let screen = screens.screen(for: display.id) else { return nil }
            // The display with the menu bar, not the one that happens to hold the key window.
            // Compared by display number: `NSScreen` objects are recreated after display changes.
            if !preview && preferences.displays == .main && screen.standbyDisplayNumber != NSScreen.screens.first?.standbyDisplayNumber { return nil }
            return (display.id, screen)
        }
        guard !targets.isEmpty else { return }
        let session = StandbySession()
        session.start(store: store)
        self.session = session
        let frontmost = NSWorkspace.shared.frontmostApplication
        previousApp = frontmost?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : frontmost
        for (id, screen) in targets {
            let window = StandbyWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false, screen: screen)
            window.isReleasedWhenClosed = false
            window.becomesKeyOnlyIfNeeded = false
            window.hidesOnDeactivate = false
            window.acceptsMouseMovedEvents = true
            window.backgroundColor = .black
            window.isOpaque = true
            // Above the menu bar and Dock, like a screen saver; Mission Control and Spaces still work.
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.canBecomeVisibleWithoutLogin = false
            window.title = L("standby.title")
            window.contentView = NSHostingView(rootView: StandbyRoot(store: store, displayID: id, safeInsets: screen.safeAreaInsets,
                                                                  preview: preview, session: session).novaWindowOnScreen())
            window.alphaValue = 0
            window.orderFrontRegardless()
            windows[id] = window
        }
        openedAt = Date()
        pointerTravel = 0
        swipeTravel = 0
        swipeConsumed = false
        // A non-activating panel takes key without activating Nova, which macOS may refuse after
        // idle; Esc and the arrows then reach standby's local monitor instead of the covered app.
        let key = windows.values.first { $0.screen?.standbyDisplayNumber == NSScreen.screens.first?.standbyDisplayNumber } ?? windows.values.first
        key?.makeKeyAndOrderFront(nil)
        key?.orderFrontRegardless()
        NSCursor.setHiddenUntilMouseMoves(true)
        fade(to: 1)
        installMonitors()
        updateDisplayAssertion()
    }

    func close(restoreFocus: Bool = true) {
        guard !windows.isEmpty else { return }
        removeMonitors()
        releaseDisplayAssertion()
        session?.stop()
        session = nil
        let closing = windows
        windows.removeAll()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            closing.values.forEach { $0.animator().alphaValue = 0 }
        } completionHandler: {
            MainActor.assumeIsolated { closing.values.forEach { $0.close() } }
        }
        if restoreFocus, let previousApp, !previousApp.isTerminated { previousApp.activate() }
        previousApp = nil
    }

    /// Keeps standby windows on their screens after display changes.
    func reconcile() {
        let current = Set(store.displays.map(\.id))
        for (id, window) in windows {
            guard current.contains(id), let screen = screens.screen(for: id) else {
                windows.removeValue(forKey: id)?.close(); continue
            }
            if window.frame != screen.frame { window.setFrame(screen.frame, display: true) }
        }
        if windows.isEmpty { removeMonitors(); releaseDisplayAssertion(); session?.stop(); session = nil }
    }

    // MARK: Idle trigger

    private func checkIdle() {
        let preferences = store.document.standby
        updateIdleActivity(preferences.enabled && preferences.trigger != .manual)
        // Manual or switched-off standby never opens on idle; skip the idle and power-assertion reads entirely.
        guard preferences.enabled, preferences.trigger != .manual else { StandbyStatus.shared.update(blocker: .manual, displaySleepsFirst: false); return }
        guard windows.isEmpty else { return }
        let conditions = currentConditions()
        StandbyStatus.shared.update(blocker: preferences.blocker(conditions),
                                    displaySleepsFirst: preferences.displaySleepsFirst(systemDisplaySleepMinutes: conditions.systemDisplaySleepMinutes))
        if preferences.shouldOpen(conditions) { open(manual: false) }
    }

    /// Re-reads the status for settings without waiting for the next idle check.
    func refreshStatus() {
        displaySleepReadAt = .distantPast
        checkIdle()
    }

    private func currentConditions() -> StandbyConditions {
        let anyInput = CGEventType(rawValue: UInt32.max)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        let onPower = Self.onExternalPower
        let preferences = store.document.standby
        // Display-sleep owners are only read once the user is nearly idle enough to matter.
        let threshold = preferences.effectiveIdleSeconds(systemDisplaySleepMinutes: systemDisplaySleepMinutes())
        let frontHolds = idle >= threshold - StandbyPreferences.idleCheckSeconds && Self.frontAppHoldsDisplay
        return StandbyConditions(idleSeconds: idle, onExternalPower: onPower, frontAppHoldsDisplay: frontHolds,
                                 systemDisplaySleepMinutes: systemDisplaySleepMinutes(), suspended: suspended, locked: locked)
    }

    /// macOS "turn display off after" for the current power source, from `pmset -g`; cached for five minutes.
    private func systemDisplaySleepMinutes() -> Int? {
        guard Date().timeIntervalSince(displaySleepReadAt) > 300 else { return displaySleepMinutes }
        displaySleepReadAt = Date()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            displaySleepMinutes = PMSetOutput.displaySleepMinutes(String(decoding: data, as: UTF8.self))
        } catch {
            displaySleepMinutes = nil
        }
        return displaySleepMinutes
    }

    private func updateIdleActivity(_ needed: Bool) {
        if needed, idleActivity == nil {
            idleActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                                 reason: "Nova standby idle check")
        } else if !needed, let activity = idleActivity {
            ProcessInfo.processInfo.endActivity(activity)
            idleActivity = nil
        }
    }

    static var onExternalPower: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return true }
        return (type as String) == kIOPMACPowerKey
    }

    /// True while the app in front (a video, a presentation, a call) asks the display to stay on. Background
    /// keep-awake tools such as `caffeinate`, build tools and Nova's own Keep Awake do not count.
    static var frontAppHoldsDisplay: Bool {
        var status: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&status) == kIOReturnSuccess,
              let byProcess = status?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        let front = NSWorkspace.shared.frontmostApplication
        let frontName = front?.executableURL?.lastPathComponent ?? front?.localizedName
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let displayTypes: Set<String> = [kIOPMAssertionTypePreventUserIdleDisplaySleep as String, "NoDisplaySleepAssertion"]
        for (pid, assertions) in byProcess {
            for assertion in assertions {
                guard let type = assertion["AssertType"] as? String, displayTypes.contains(type),
                      (assertion["AssertLevel"] as? Int ?? 255) > 0 else { continue }
                let owner = StandbyAssertionOwner(pid: pid.int32Value, processName: assertion["Process Name"] as? String ?? "")
                if owner.blocksStandby(ownPID: ownPID, frontmostPID: front?.processIdentifier, frontmostName: frontName) { return true }
            }
        }
        return false
    }

    // MARK: Lock, screen saver and power

    private func observeLockAndScreenSaver() {
        // Undocumented and advisory only, as in NovaLock: they let standby step aside for the lock screen and
        // the screen saver instead of opening behind them and keeping the display on.
        let center = DistributedNotificationCenter.default()
        let events: [(String, Bool)] = [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false),
                                        ("com.apple.screensaver.didstart", true), ("com.apple.screensaver.didstop", false)]
        for (name, isLocked) in events {
            distributedObservers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.locked = isLocked
                    if isLocked { self.close(restoreFocus: false) }
                }
            })
        }
    }

    private func observePowerSource() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let coordinator = Unmanaged<StandbyCoordinator>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { coordinator.powerSourceChanged() }
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        powerSource = source
    }

    /// Plugging in or unplugging changes display-sleep time and whether "on power" and keep-awake apply.
    private func powerSourceChanged() {
        displaySleepReadAt = .distantPast
        if isVisible {
            if Self.onExternalPower { updateDisplayAssertion() } else { releaseDisplayAssertion() }
        }
        checkIdle()
    }

    // MARK: Input: page changes and dismissal

    private func installMonitors() {
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .mouseMoved, .leftMouseDragged]
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let input = StandbyInput(event)
            let consumed = MainActor.assumeIsolated { self?.handle(input) == true }
            return consumed ? nil : event
        }) { monitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let input = StandbyInput(event)
            MainActor.assumeIsolated { _ = self?.handle(input) }
        }) { monitors.append(global) }
    }

    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    /// Returns true when standby used the event (a page change, a scroll or closing) so it
    /// does not reach other views. Horizontal swipes and arrow keys page; vertical scrolling is
    /// ignored; clicks, other keys and a real pointer move close.
    private func handle(_ input: StandbyInput) -> Bool {
        // Ignore the tail of the click or keystroke that opened standby.
        guard Date().timeIntervalSince(openedAt) > (openedManually ? 1.5 : 0.8) else { return input.type == .scrollWheel }
        switch input.type {
        case .scrollWheel:
            handleScroll(input)
            return true
        case .mouseMoved, .leftMouseDragged:
            // Small nudges spread over time never add up to a close.
            if Date().timeIntervalSince(lastPointerMove) > Self.pointerRestSeconds { pointerTravel = 0 }
            lastPointerMove = Date()
            pointerTravel += input.travel
            guard pointerTravel > (openedManually ? 400 : 12) else { session?.touch(); return false }
        case .keyDown where input.keyCode == Self.leftArrow:
            session?.step(-1)
            return true
        case .keyDown where input.keyCode == Self.rightArrow:
            session?.step(1)
            return true
        default:
            break
        }
        close()
        return true
    }

    private static let pointerRestSeconds: TimeInterval = 2
    private static let leftArrow: UInt16 = 123
    private static let rightArrow: UInt16 = 124
    static let swipeThreshold: CGFloat = 60

    /// Trackpad gestures accumulate between `began` and `ended`; momentum after the fingers lift
    /// is ignored. Mouse wheels without phases accumulate until they pause.
    private func handleScroll(_ input: StandbyInput) {
        if input.momentum { return }
        if input.phase.contains(.began) || (input.phase.isEmpty && Date().timeIntervalSince(lastWheelEvent) > 0.4) {
            swipeTravel = 0
            swipeConsumed = false
        }
        lastWheelEvent = Date()
        if input.phase.contains(.ended) || input.phase.contains(.cancelled) {
            swipeTravel = 0
            swipeConsumed = false
            return
        }
        // Mostly vertical motion is not a page swipe and never closes standby.
        guard abs(input.deltaX) > abs(input.deltaY) else { return }
        swipeTravel += input.fingerDeltaX
        guard !swipeConsumed, abs(swipeTravel) >= Self.swipeThreshold else { return }
        swipeConsumed = true
        // Fingers moving left bring in the next page, as on a touch screen.
        session?.step(swipeTravel < 0 ? 1 : -1)
    }

    // MARK: Display assertion (opt-in)

    private func updateDisplayAssertion() {
        guard store.document.standby.keepDisplayAwakeOnPower, Self.onExternalPower, displayAssertion == 0 else { return }
        var id: IOPMAssertionID = 0
        if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                       IOPMAssertionLevel(kIOPMAssertionLevelOn), "Nova standby" as CFString, &id) == kIOReturnSuccess {
            displayAssertion = id
        }
    }

    private func releaseDisplayAssertion() {
        if displayAssertion != 0 { IOPMAssertionRelease(displayAssertion); displayAssertion = 0 }
    }

    private func fade(to value: CGFloat) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0 : 0.45
            windows.values.forEach { $0.animator().alphaValue = value }
        }
    }
}

/// The values of an `NSEvent` that standby needs, copied out on the main thread.
struct StandbyInput: Sendable {
    var type: NSEvent.EventType
    var travel: CGFloat = 0
    var keyCode: UInt16 = 0
    var deltaX: CGFloat = 0
    var deltaY: CGFloat = 0
    /// Horizontal motion in the direction the fingers moved, whatever the scrolling preference.
    var fingerDeltaX: CGFloat = 0
    var phase: NSEvent.Phase = []
    var momentum = false

    init(type: NSEvent.EventType, travel: CGFloat = 0, keyCode: UInt16 = 0, deltaX: CGFloat = 0, deltaY: CGFloat = 0,
         naturalScrolling: Bool = true, phase: NSEvent.Phase = [], momentum: Bool = false) {
        self.type = type; self.travel = travel; self.keyCode = keyCode
        self.deltaX = deltaX; self.deltaY = deltaY
        fingerDeltaX = naturalScrolling ? deltaX : -deltaX
        self.phase = phase; self.momentum = momentum
    }

    init(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            self.init(type: .keyDown, keyCode: event.keyCode)
        case .scrollWheel:
            let precise = event.hasPreciseScrollingDeltas
            // Line-based wheels report small deltas; scale them to points.
            let factor: CGFloat = precise ? 1 : 12
            self.init(type: .scrollWheel, deltaX: event.scrollingDeltaX * factor, deltaY: event.scrollingDeltaY * factor,
                      naturalScrolling: event.isDirectionInvertedFromDevice, phase: event.phase,
                      momentum: !event.momentumPhase.isEmpty)
        case .mouseMoved, .leftMouseDragged:
            self.init(type: event.type, travel: abs(event.deltaX) + abs(event.deltaY))
        default:
            self.init(type: event.type)
        }
    }
}

extension NSScreen {
    var standbyDisplayNumber: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

/// Short status for standby settings: why it does not open by itself, and whether ⌃⌥⌘S is ours.
@MainActor @Observable final class StandbyStatus {
    static let shared = StandbyStatus()
    private(set) var blocker: StandbyBlocker?
    private(set) var displaySleepsFirst = false
    var hotKeyAvailable = true

    func update(blocker: StandbyBlocker?, displaySleepsFirst: Bool) {
        if self.blocker != blocker { self.blocker = blocker }
        if self.displaySleepsFirst != displaySleepsFirst { self.displaySleepsFirst = displaySleepsFirst }
    }
}

/// Borderless, non-activating panel: it becomes key for standby's keys without activating Nova.
final class StandbyWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
