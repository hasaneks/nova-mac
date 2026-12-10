import AppKit
import CoreGraphics
import SwiftUI

@MainActor
final class SurfaceCoordinator {
    private let store: AppStore
    private let screens: ScreenManager
    private var notchPanels: [String: NotchPanel] = [:]
    private var desktopWindows: [String: [UUID: DesktopWidgetPanel]] = [:]
    let standby: StandbyCoordinator
    private let nativeAvoidance: NativeWidgetAvoidance
    private var observers: [NSObjectProtocol] = []
    private var inactiveSession = false
    private var systemSleeping = false
    private var screensSleeping = false
    private var suspended: Bool { inactiveSession || systemSleeping || screensSleeping }
    private let desktopPresentationID = UUID()
    private var desktopRequested = false
    private var lastDesktopDemand: PresentationProviderDemand?
    private var occlusionObserver: NSObjectProtocol?
    private var stopped = false
    /// Widgets the welcome flow's desktop tour keeps hidden until it reveals them.
    private var tourHidden: Set<UUID> = []
    /// The tour lifted widgets above other apps' windows.
    private var tourRaised = false

    init(store: AppStore, screens: ScreenManager) {
        self.store = store
        self.screens = screens
        standby = StandbyCoordinator(store: store, screens: screens)
        nativeAvoidance = NativeWidgetAvoidance(store: store, screens: screens)
        observeEnvironment()
        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil,
                                                                   queue: .main) { [weak self] note in
            guard note.object is DesktopWidgetPanel else { return }
            MainActor.assumeIsolated {
                guard let self, !self.stopped, !self.suspended else { return }
                self.updateDesktopDemand()
            }
        }
        nativeAvoidance.onChange = { [weak self] in
            guard let self, !self.stopped, !self.suspended, self.desktopRequested else { return }
            self.reconcileDesktop()
        }
    }

    func update(desktopEnabled: Bool? = nil) {
        guard !stopped else { return }
        store.setPresentationSuspended(suspended)
        standby.suspended = suspended
        // Keep the request in sync even while the session or its screens are suspended.
        if let desktopEnabled {
            if desktopEnabled { desktopRequested = true }
            else { hideDesktop() }
        }
        guard !suspended else { return }
        let currentIDs = Set(store.displays.map(\.id))
        for id in Array(notchPanels.keys) where !currentIDs.contains(id) {
            notchPanels.removeValue(forKey: id)?.close()
        }
        for id in Array(desktopWindows.keys) where !currentIDs.contains(id) {
            desktopWindows.removeValue(forKey: id)?.values.forEach { $0.close() }
        }
        if store.document.preferences.notchEnabled {
            for display in store.displays {
                guard let screen = screens.screen(for: display.id) else { continue }
                let physicalNotch = NotchGeometry(screen: screen).cutoutHeight > 0
                guard physicalNotch || store.document.notch.additionalDisplayIDs.contains(display.id) else {
                    notchPanels.removeValue(forKey: display.id)?.close()
                    continue
                }
                if let panel = notchPanels[display.id] {
                    panel.configure(store: store, screen: screen, displayID: display.id)
                } else {
                    notchPanels[display.id] = NotchPanel(store: store, screen: screen, displayID: display.id)
                }
                if let panel = notchPanels[display.id] {
                    if !panel.isVisible { panel.orderFrontRegardless() }
                    panel.updatePresentationDemand()
                }
            }
        } else {
            notchPanels.values.forEach { $0.close() }
            notchPanels.removeAll()
        }
        if desktopRequested { reconcileDesktop() }
        standby.reconcile()
    }

    /// Holds the display's notch open while its size is adjusted in settings (nil display: every notch).
    func holdNotchOpen(displayID: String?, _ hold: Bool) {
        // Releasing always goes through, so a hold never outlives the slider.
        if hold { guard !stopped, !suspended, store.document.preferences.notchEnabled else { return } }
        let panels = displayID.map { id in notchPanels[id].map { [$0] } ?? [] } ?? Array(notchPanels.values)
        panels.forEach { $0.holdOpenForSizePreview(hold) }
    }

    func focusNotch(displayID: String, module: NotchContent? = nil) {
        guard !stopped, !suspended, store.document.preferences.notchEnabled else { return }
        // Prefer the selected eligible screen; otherwise use the first visible notch surface.
        let panel = notchPanels[displayID] ?? store.displays.compactMap { notchPanels[$0.id] }.first
        panel?.focusForKeyboard(module: module)
    }

    func showDesktop() {
        guard !stopped else { return }
        desktopRequested = true
        if !suspended { reconcileDesktop() }
    }

    func hideDesktop() {
        desktopRequested = false
        desktopWindows.values.forEach { $0.values.forEach { $0.close() } }
        desktopWindows.removeAll()
        nativeAvoidance.setActive(false)
        lastDesktopDemand = nil
        store.setPresentationConsumer(desktopPresentationID, demand: nil)
    }

    func stop() {
        stopped = true
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        standby.stop()
        hideDesktop()
        notchPanels.values.forEach { $0.close() }
        notchPanels.removeAll()
    }

    private func reconcileDesktop() {
        for display in store.displays {
            guard let screen = screens.screen(for: display.id) else { continue }
            let widgets = store.layout(for: display.id).widgets.filter { $0.kind.isAvailable(in: store.document.preferences) }
            let ids = Set(widgets.map(\.id))
            var windows = desktopWindows[display.id] ?? [:]
            for id in Array(windows.keys) where !ids.contains(id) { windows.removeValue(forKey: id)?.close() }
            // While editing, widgets sit where the layout says; otherwise beside any macOS widget in the way.
            let displaced = store.desktopEditing ? [:] : nativeAvoidance.displaced[display.id] ?? [:]
            for widget in widgets {
                let area = screen.visibleFrame
                let origin = displaced[widget.id] ?? CGPoint(x: widget.x, y: widget.y)
                let rect = CGRect(x: area.minX + origin.x * area.width,
                                  y: area.maxY - (origin.y + widget.height) * area.height,
                                  width: widget.width * area.width, height: widget.height * area.height)
                let window: DesktopWidgetPanel
                if let existing = windows[widget.id] { window = existing }
                else {
                    window = DesktopWidgetPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false, screen: screen)
                    window.isReleasedWhenClosed = false; window.isOpaque = false
                    window.backgroundColor = .clear; window.hasShadow = false
                    window.hidesOnDeactivate = false
                    window.ignoresMouseEvents = false
                    // Only widget rectangles receive events; the uncovered desktop stays available to Finder.
                    window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
                    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
                    window.canBecomeVisibleWithoutLogin = false
                    window.prepareKeyboard()
                    window.contentView = DesktopWidgetHostingView(rootView: DesktopWidgetRoot(store: store, displayID: display.id, widgetID: widget.id,
                                                                                              keyboard: window.keyboard))
                    if tourHidden.contains(widget.id) { window.alphaValue = 0 }
                    if tourRaised { window.level = .floating }
                    windows[widget.id] = window
                }
                window.editing = store.desktopEditing
                if store.desktopEditing { window.keyboard.end() }
                // A floating widget is only glyphs on the wallpaper; its panel still covers the whole rectangle.
                // Unless it has controls, clicks there belong to Finder's icons below (layout editing still moves it).
                let passThrough = widget.presentation == .floating && !store.desktopEditing && !widget.kind.hasDesktopControls
                if window.ignoresMouseEvents != passThrough { window.ignoresMouseEvents = passThrough }
                let displayID = display.id, widgetID = widget.id
                window.onCommit = { [weak self] frame in self?.commitDesktopFrame(frame, displayID: displayID, widgetID: widgetID) }
                // The window server shadows the card's rounded alpha shape; a floating widget has no card to shadow.
                let shadowed = widget.presentation != .floating || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                    || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                if window.hasShadow != shadowed { window.hasShadow = shadowed }
                if window.frame != rect {
                    window.setFrame(rect, display: true, animate: store.desktopEditing)
                    if shadowed { DispatchQueue.main.async { [weak window] in window?.invalidateShadow() } }
                }
                let title = widget.kind.localizedName
                if window.title != title { window.title = title }
                if !window.isVisible { window.orderFrontRegardless() }
            }
            desktopWindows[display.id] = windows
        }
        updateDesktopDemand()
    }

    /// Live sampling follows the widgets people can see: a display whose widgets are all covered (a full-screen
    /// app, a maximized window) stops asking for system, music and clock updates until one shows again.
    private func updateDesktopDemand() {
        let visible = Set(desktopWindows.filter { _, windows in
            windows.values.contains { $0.isVisible && $0.occlusionState.contains(.visible) }
        }.keys)
        // The macOS widget check (a window-list read every 3 s) also rests while nothing of Nova's shows.
        nativeAvoidance.setActive(!visible.isEmpty && store.document.preferences.avoidNativeWidgets)
        let demand: PresentationProviderDemand? = visible.isEmpty ? nil : .init(displayIDs: visible)
        if demand != lastDesktopDemand {
            lastDesktopDemand = demand
            store.setPresentationConsumer(desktopPresentationID, demand: demand)
        }
    }

    // MARK: Welcome tour

    /// Hides every widget in the current layouts until `revealForTour` shows them one by one.
    func holdForTour() {
        tourHidden = Set(store.displays.flatMap { store.layout(for: $0.id).widgets.map(\.id) })
        for windows in desktopWindows.values { for (id, window) in windows where tourHidden.contains(id) { window.alphaValue = 0 } }
    }

    /// Visible widget panels in layout order with the area they sit in; the tour labels these.
    func tourWidgets() -> [(widget: WidgetInstance, frame: CGRect, area: CGRect)] {
        store.displays.flatMap { display -> [(widget: WidgetInstance, frame: CGRect, area: CGRect)] in
            guard let screen = screens.screen(for: display.id), let windows = desktopWindows[display.id] else { return [] }
            return store.layout(for: display.id).widgets.compactMap { widget in
                windows[widget.id].map { (widget, $0.frame, screen.visibleFrame) }
            }
        }
    }

    /// Lifts the widgets above other windows and fades the held ones in, staggered.
    func revealForTour() {
        tourRaised = true
        let ordered = tourWidgets()
        for (index, item) in ordered.enumerated() {
            guard let window = desktopWindows.values.lazy.compactMap({ $0[item.widget.id] }).first else { continue }
            window.level = .floating
            window.orderFrontRegardless()
            guard tourHidden.contains(item.widget.id) else { continue }
            let delay = WidgetTourPlan.delay(index: index, count: ordered.count)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak window] in
                MainActor.assumeIsolated {
                    guard let self, let window, self.tourHidden.remove(item.widget.id) != nil else { return }
                    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { window.alphaValue = 1; return }
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.35
                        window.animator().alphaValue = 1
                    }
                }
            }
        }
    }

    /// Puts every widget back on the desktop at full opacity.
    func endTour() {
        tourHidden.removeAll()
        tourRaised = false
        let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        for windows in desktopWindows.values {
            for window in windows.values { window.alphaValue = 1; window.level = level }
        }
    }

    /// Converts a panel frame moved or resized on the desktop back to normalized, grid-snapped geometry.
    private func commitDesktopFrame(_ frame: NSRect, displayID: String, widgetID: UUID) {
        guard let screen = screens.screen(for: displayID),
              var widget = store.layout(for: displayID).widgets.first(where: { $0.id == widgetID }) else { return }
        let area = screen.visibleFrame
        guard area.width > 0, area.height > 0 else { return }
        widget.width = frame.width / area.width
        widget.height = frame.height / area.height
        widget.x = (frame.minX - area.minX) / area.width
        widget.y = (area.maxY - frame.maxY) / area.height
        widget = WidgetGrid.snappedPosition(WidgetGrid.snappedSize(widget))
        store.updateWidget(widget, displayID: displayID, coalesce: false)
        reconcileDesktop()
    }

    /// A manual standby request means the user is here: clear sleep flags whose wake notification was missed.
    func resyncEnvironment() {
        guard !stopped, suspended else { return }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let onConsole = session?[kCGSessionOnConsoleKey as String] as? Bool ?? true
        systemSleeping = false
        screensSleeping = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        inactiveSession = !onConsole
        update()
    }

    private func observeEnvironment() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.stopped else { return }
                    if name == NSWorkspace.sessionDidResignActiveNotification { self.inactiveSession = true }
                    if name == NSWorkspace.willSleepNotification { self.systemSleeping = true }
                    if name == NSWorkspace.screensDidSleepNotification { self.screensSleeping = true }
                    self.store.setPresentationSuspended(self.suspended)
                    self.standby.suspended = true
                    self.notchPanels.values.forEach { $0.orderOut(nil); $0.updatePresentationDemand() }
                    self.desktopWindows.values.forEach { $0.values.forEach { $0.orderOut(nil) } }
                    self.lastDesktopDemand = nil
                    self.store.setPresentationConsumer(self.desktopPresentationID, demand: nil)
                }
            })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.stopped else { return }
                    if name == NSWorkspace.sessionDidBecomeActiveNotification { self.inactiveSession = false }
                    if name == NSWorkspace.didWakeNotification { self.systemSleeping = false }
                    if name == NSWorkspace.screensDidWakeNotification { self.screensSleeping = false }
                    self.store.setPresentationSuspended(self.suspended)
                    self.screens.refresh()
                    self.update()
                }
            })
        }
    }
}

private final class DesktopWidgetPanel: NSPanel {
    /// Key only while a widget in it takes typing (an in-place note). The panel stays non-activating, so the
    /// app in front keeps the menu bar and Nova is not brought forward, like the launcher.
    override var canBecomeKey: Bool { acceptsKeyboard }
    override var canBecomeMain: Bool { false }
    var editing = false
    var onCommit: ((NSRect) -> Void)?
    let keyboard = DesktopKeyboardSession()
    private var acceptsKeyboard = false
    /// Bottom-right corner that resizes instead of moving.
    private let handle: CGFloat = 30
    /// Leaves the top corners to the SwiftUI remove and done buttons.
    private let buttonZone: CGFloat = 40

    /// Called once after creation: connects the panel's keyboard session.
    func prepareKeyboard() {
        becomesKeyOnlyIfNeeded = false
        keyboard.onRequest = { [weak self] wants in self?.setKeyboard(wants) ?? false }
    }

    /// Becomes key for typing, or hands key status back. Returns whether the panel takes keys.
    private func setKeyboard(_ wants: Bool) -> Bool {
        if wants {
            acceptsKeyboard = true
            makeKey()
            if !isKeyWindow { acceptsKeyboard = false }
            return acceptsKeyboard
        }
        acceptsKeyboard = false
        guard isKeyWindow else { return false }
        makeFirstResponder(nil)
        // Ordering the panel out passes key status back to the app in front, as the launcher does on close;
        // it returns at once without animation and, no longer accepting keys, without taking key again.
        let behavior = animationBehavior
        animationBehavior = .none
        orderOut(nil)
        orderFrontRegardless()
        animationBehavior = behavior
        return false
    }

    override func resignKey() {
        super.resignKey()
        guard acceptsKeyboard else { return }
        acceptsKeyboard = false
        keyboard.panelResigned()
    }

    override func cancelOperation(_ sender: Any?) { keyboard.end() }

    /// ⌘Z and ⇧⌘Z undo the document, so typing still on screen is written first.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if acceptsKeyboard, event.charactersIgnoringModifiers?.lowercased() == "z",
           event.modifierFlags.contains(.command) { NoteDraftModel.flushAll() }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        // Esc ends typing; the text view would otherwise take it as word completion.
        if acceptsKeyboard, event.type == .keyDown, event.keyCode == 53 { return keyboard.end() }
        guard editing, event.type == .leftMouseDown else { return super.sendEvent(event) }
        let point = event.locationInWindow
        let size = frame.size
        if point.y > size.height - buttonZone && (point.x < buttonZone || point.x > size.width - buttonZone) {
            return super.sendEvent(event)
        }
        if point.x > size.width - handle && point.y < handle { trackResize(from: event) } else { trackMove(from: event) }
    }

    private func trackMove(from event: NSEvent) {
        let start = NSEvent.mouseLocation
        let origin = frame.origin
        var moved = false
        while let next = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let location = NSEvent.mouseLocation
            setFrameOrigin(NSPoint(x: origin.x + location.x - start.x, y: origin.y + location.y - start.y))
            moved = moved || abs(location.x - start.x) + abs(location.y - start.y) > 2
            if next.type == .leftMouseUp { break }
        }
        if moved { onCommit?(frame) }
    }

    private func trackResize(from event: NSEvent) {
        let start = NSEvent.mouseLocation
        let initial = frame
        // The same floor `WidgetInstance.constrain()` applies on commit, so the card does not jump when released.
        let area = screen?.visibleFrame.size ?? CGSize(width: 1000, height: 750)
        let minimum = CGSize(width: area.width * 0.12, height: area.height * 0.12)
        let aspect = initial.width / max(1, initial.height)
        while let next = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let location = NSEvent.mouseLocation
            var width = max(minimum.width, initial.width + location.x - start.x)
            var height = max(minimum.height, initial.height - (location.y - start.y))
            // Shift keeps the proportions, as in Studio.
            if next.modifierFlags.contains(.shift) {
                if width / aspect >= height { height = width / aspect } else { width = height * aspect }
            }
            // The top edge stays put; the panel grows down and right.
            setFrame(NSRect(x: initial.minX, y: initial.maxY - height, width: width, height: height), display: true)
            if next.type == .leftMouseUp { break }
        }
        onCommit?(frame)
        if hasShadow { DispatchQueue.main.async { [weak self] in self?.invalidateShadow() } }
    }
}

private final class DesktopWidgetHostingView: NSHostingView<DesktopWidgetRoot> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct DesktopWidgetRoot: View {
    var store: AppStore
    var displayID: String
    var widgetID: UUID
    var keyboard: DesktopKeyboardSession? = nil
    var body: some View {
        if let widget = store.layout(for: displayID).widgets.first(where: { $0.id == widgetID }) {
            WidgetCard(widget: widget, store: store, displayID: displayID)
                .overlay { if store.desktopEditing { DesktopEditOverlay(store: store, widget: widget, displayID: displayID) } }
                .animation(NovaMotion.snappy, value: store.desktopEditing)
                .environment(\.novaGlassBackdrop, .desktop)
                .environment(\.desktopKeyboard, keyboard)
                .environment(\.locale, store.locale)
                .novaWindowOnScreen()
        }
    }
}

/// Edit chrome on a desktop widget: outline, remove, done and the resize corner.
private struct DesktopEditOverlay: View {
    var store: AppStore
    var widget: WidgetInstance
    var displayID: String
    private var accent: Color { store.sceneAppearance.accent.color }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: CGFloat(store.sceneAppearance.cornerRadius), style: .continuous)
                .strokeBorder(accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .allowsHitTesting(false)
            VStack {
                HStack {
                    Button { store.removeWidget(widget.id, displayID: displayID) } label: {
                        Image(systemName: "minus").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 22, height: 22).background(Color(white: 0.25), in: Circle())
                            // A 28 pt target around the small circle.
                            .frame(width: 28, height: 28).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("widget.remove") + ", " + widget.kind.localizedName).help(L("widget.remove"))
                    Spacer()
                    Button { store.desktopEditing = false } label: {
                        Text(L("action.done")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 9).frame(height: 22).background(accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                HStack {
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white).frame(width: 22, height: 22).background(accent, in: Circle())
                        .accessibilityHidden(true)
                }
            }
            .padding(6)
        }
        .transition(.opacity)
    }
}

extension WidgetKind {
    /// Widgets whose desktop card has buttons, rows or text editing; the rest only display.
    var hasDesktopControls: Bool {
        switch self {
        case .note, .music, .pomodoro, .eye, .breathing, .water, .home: true
        case .clock, .system, .health, .prayer, .weather, .ai: false
        }
    }
}
