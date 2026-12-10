import AppKit
import SwiftUI
import Observation

/// One interaction state drives the drawn shape and AppKit's mouse acceptance.
@MainActor @Observable
final class NotchInteraction {
    var hovered = false
    /// Set after a sustained hover with the "full panel" hover action; the peek row then grows into the panel.
    var hoverMatured = false
    /// Sticky: stays open until closed (pin button, pin click action, keyboard entry).
    var pinned = false
    /// Opened by a click; closes after the idle timeout once the pointer has left.
    var clickOpened = false
    var suppressHoverUntilExit = false
    var noticeDismissed = false
    var measuredBodyHeight: CGFloat = 0
    var surfaceHeight: CGFloat = 0
    var surfaceWidth: CGFloat = 0
    var keyboardEntryActive = false
    var keyboardFocusRequest = 0
    /// The tab an explicit keyboard command asked for (the clipboard hot key); it takes keyboard focus.
    var requestedModule: NotchContent?
    /// Counted so each content request to close the panel is observed once.
    var collapseRequest = 0
    /// Commands contents send to the panel (see `NotchControlContext`).
    @ObservationIgnored let actions = NotchControlActions()

    /// A type-to-filter view (the clipboard search) has keyboard focus: number and arrow keys are its input,
    /// not tab switches.
    @ObservationIgnored var typingClaimed = false
    /// The tab the open panel shows, for the window's key handling.
    @ObservationIgnored var shownTab: NotchTab?

    init() {
        actions.collapse = { [weak self] in self?.collapseRequest += 1 }
        actions.claimTyping = { [weak self] claimed in self?.typingClaimed = claimed }
    }
    var previewModule: NotchContent?
    /// Tab steps from swipes and the wheel, counted so each one is observed once; direction is +1 next, -1 previous.
    var swipeRequest = 0
    var swipeDirection = 1
    /// The step's place in its stroke (1 = first) and whether the wheel sent it; tracks skip once per stroke.
    var swipeStrokeStep = 1
    var swipeFromWheel = false
    /// Fingers' progress toward the next swipe step (−1…1); only the body's lean reads it.
    var swipePreview: CGFloat = 0
    /// Number keys 1…9 while the panel has keyboard focus, counted like swipes.
    var tabNumberRequest = 0
    var tabNumber = 0
    /// The tab picked before the panel last closed (in memory only; one per notch panel).
    @ObservationIgnored var tabMemory = NotchTabMemory<NotchTab>()
    /// Fixed clock for gallery renders of the routine pulse.
    var clockOverride: Date?
    /// Gallery renders draw notch moments through the real surface.
    var showsNoticeInPreview = false
    /// Gallery stills draw every entrance at its final state.
    var stillFrame = false
    /// The pointer rests on the closed notch before the hover delay opens it.
    var hoverIntent = false
    /// Files are being dragged near the notch; the panel opens as a drop zone.
    var fileDragActive = false
    /// The panel is on screen (not hidden for full screen, not occluded); clocks stop otherwise.
    var surfaceVisible = true
    /// The floating dock's second row (the tabs past the first eight) is revealed; closing the panel hides it.
    var dockOverflowOpen = false
    /// Gallery stills draw this dock icon as hovered, with its name above the dock.
    var previewHoveredTab: NotchTab?
    var expanded: Bool { hovered || pinned || clickOpened || fileDragActive }
    /// System readings the drawn panel needs: none, the 3 s cadence, or the system tab's 1 s charts.
    private(set) var systemDemand: NotchSystemDemand = .none
    @ObservationIgnored var onSystemDemandChange: (() -> Void)?
    func setSystemDemand(_ demand: NotchSystemDemand) {
        guard systemDemand != demand else { return }
        systemDemand = demand
        onSystemDemandChange?()
    }
}

enum NotchSystemDemand: Equatable { case none, live, fast }

/// Which notch panels are on screen (not hidden for full screen, not occluded). The volume key tap
/// reads it so a key never gets swallowed while no Nova HUD can appear.
@MainActor enum NotchVisibility {
    private static var visibleScreens: [ObjectIdentifier: NSRect] = [:]

    private static var openPanels: Set<ObjectIdentifier> = []

    static var isAnyPanelVisible: Bool { !visibleScreens.isEmpty }
    /// A full panel is open somewhere; passive moments (a new track) stay out of its way.
    static var isAnyPanelOpen: Bool { !openPanels.isEmpty }

    fileprivate static func setOpen(_ panel: NotchPanel, _ open: Bool) {
        if open { openPanels.insert(ObjectIdentifier(panel)) } else { openPanels.remove(ObjectIdentifier(panel)) }
    }

    /// Screens whose notch panel can show the volume HUD: present and not hidden for a full-screen app.
    /// Occlusion, hover and a collapsed notch do not count, so a momentary flicker never hands the keys back.
    private static var hudScreens: [ObjectIdentifier: NSRect] = [:]

    fileprivate static func setHUDAvailable(_ panel: NotchPanel, _ available: Bool, screenFrame: NSRect) {
        let id = ObjectIdentifier(panel)
        let value: NSRect? = available ? screenFrame : nil
        guard hudScreens[id] != value else { return }
        hudScreens[id] = value
        VolumeKeyTap.shared.notchScreensChanged(Array(hudScreens.values))
    }

    fileprivate static func update(_ panel: NotchPanel, visible: Bool, screenFrame: NSRect) {
        let id = ObjectIdentifier(panel)
        if visible { visibleScreens[id] = screenFrame } else { visibleScreens[id] = nil }
    }
}

@MainActor
final class NotchPanel: NSPanel {
    private let presentationID = UUID()
    private var currentGeometry: NotchGeometry?
    private var currentDisplayID: String?
    private let interaction = NotchInteraction()
    private weak var store: AppStore?
    private var collapseTask: Task<Void, Never>?
    /// The app in front when keyboard entry began (not Nova); cleared when keyboard entry ends.
    private var returnApp: NSRunningApplication?
    private var intentTask: Task<Void, Never>?
    /// Closes a click-opened panel after the idle timeout away from it.
    private var idleTask: Task<Void, Never>?
    private var scrollMonitor: Any?
    private var swipeTracker = NotchSwipeTracker()
    /// The current two-finger stroke began over a scroll area that takes it.
    private var strokeClaimed = false
    private var wheelStepper = NotchWheelStepper()
    private var screenFrame: NSRect = .zero
    /// Hidden while the frontmost app fills this screen.
    private var hiddenForFullScreen = false
    /// The pointer reached the camera housing over a hiding full-screen app; the notch stays until it folds.
    private var fullScreenPeek = false
    private var fullScreenCheck: Task<Void, Never>?
    /// Each window-list probe runs off the main thread; only the newest result applies.
    private var fullScreenProbeGeneration = 0
    /// A slow re-check while a zoomed window could turn full screen (or the panel is hidden for one), since
    /// that change may come without a Space or activation notification.
    private var fullScreenRecheck: Timer?
    private static let fullScreenProbeQueue = DispatchQueue(label: "com.limoncreatif.nova.fullscreen-probe", qos: .userInitiated)
    /// Pointer moves update the hit region at most this often.
    private static let acceptanceInterval: TimeInterval = 1.0 / 60
    private var lastAcceptanceAt: TimeInterval = 0
    private var acceptancePending = false
    private var isClosed = false
    private var expandedWidth: CGFloat = 0
    /// The user's size for this panel's display.
    private var size: NotchSize = .standard
    /// The settings window holds this panel open while a size slider moves.
    private var heldForSizePreview = false
    /// Largest drawn height while open; the hover region never shrinks under the pointer mid-animation.
    private var openHeight: CGFloat = 0
    private var exitWatch: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var occlusionObserver: NSObjectProtocol?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private weak var previousKeyWindow: NSWindow?
    override var canBecomeKey: Bool { interaction.keyboardEntryActive }
    override var canBecomeMain: Bool { false }

    init(store: AppStore, screen: NSScreen, displayID: String? = nil) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        hidesOnDeactivate = false
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        // Above the menu bar and other status items, below menus and alerts.
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 8)
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        canBecomeVisibleWithoutLogin = false
        acceptsMouseMovedEvents = true
        configure(store: store, screen: screen, displayID: displayID)
        interaction.actions.returnFocus = { [weak self] in self?.returnToPreviousApp() }
        interaction.actions.focusKeyboard = { [weak self] module in self?.focusForKeyboard(module: module) }
        // AppKit documents monitor handlers on the main thread.
        // A physical camera cutout cannot receive view events. Documented mouse-location
        // observation makes its safe-area envelope the hover target without an input grant.
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.trackFileDrag(event)
                self?.mouseAcceptance(for: event)
            }
        }
        // Nova's own windows (shelf drag-out, settings) deliver their presses here, not to the global monitor.
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated {
                switch event.type {
                case .leftMouseDown:
                    self?.beginPointerPress(event)
                    if let self { self.pressStartedInside = event.window === self && !self.ignoresMouseEvents }
                case .leftMouseUp:
                    self?.pressStartedInside = false
                    self?.endFileDrag()
                default: break
                }
                self?.mouseAcceptance(for: event)
            }
            return event
        }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated { self?.handleScroll(event) }
            return event
        }
        updateMouseAcceptance()
        // Space, full-screen and app switches can reorder status-level windows; stay in front.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateFullScreenVisibility(reassert: true)
                    // The window list settles after the space animation; look once more.
                    self?.scheduleFullScreenCheck()
                }
            })
        }
        // Display sleep, a locked session or a covering window stop the notch clocks.
        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                                   object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMouseAcceptance() }
        }
        observeNotchPreferences()
        updateFullScreenVisibility()
    }

    private func reassertFront() {
        guard isVisible, !hiddenForFullScreen else { return }
        orderFrontRegardless()
    }

    override func orderFrontRegardless() {
        guard !hiddenForFullScreen else { return }
        super.orderFrontRegardless()
    }

    override func orderFront(_ sender: Any?) {
        guard !hiddenForFullScreen else { return }
        super.orderFront(sender)
    }

    private var preferences: NotchPreferences { store?.document.notch ?? NotchPreferences() }

    /// Behavior settings apply live; re-registers after every change.
    private func observeNotchPreferences() {
        guard let store, !isClosed else { return }
        withObservationTracking {
            _ = store.document.notch.hideInFullScreen
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.updateFullScreenVisibility()
                self?.observeNotchPreferences()
            }
        }
    }

    // MARK: Full screen

    private func scheduleFullScreenCheck() {
        fullScreenCheck?.cancel()
        fullScreenCheck = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.updateFullScreenVisibility()
        }
    }

    /// Reads the window list off the main thread, then applies the newest result. `reassert` orders the panel
    /// back in front when it stays shown (space and app switches can reorder status-level windows).
    private func updateFullScreenVisibility(reassert: Bool = false) {
        guard currentGeometry != nil, !isClosed else { return }
        fullScreenProbeGeneration &+= 1
        let generation = fullScreenProbeGeneration
        guard preferences.hideInFullScreen, !interaction.keyboardEntryActive, screenFrame.width > 0,
              NotchFullScreenFocus.hides(bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier),
              let pid = FullScreenProbe.frontmostOtherApp() else {
            applyFullScreen(false, candidate: false, reassert: reassert)
            return
        }
        let screens = FullScreenProbe.screens()
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let own = CGRect(x: screenFrame.minX, y: primaryHeight - screenFrame.maxY, width: screenFrame.width, height: screenFrame.height)
        guard let index = screens.firstIndex(where: { $0.frame == own }) else {
            applyFullScreen(false, candidate: false, reassert: reassert)
            return
        }
        Self.fullScreenProbeQueue.async { [weak self] in
            let result = FullScreenProbe.probe(pid: pid, screens: screens)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, generation == self.fullScreenProbeGeneration else { return }
                    self.applyFullScreen(result.fullScreen[index], candidate: result.candidate, reassert: reassert)
                }
            }
        }
    }

    private func applyFullScreen(_ fills: Bool, candidate: Bool, reassert: Bool) {
        guard currentGeometry != nil, !isClosed else { return }
        // A peek ends once the panel folds and the pointer has left it.
        if fullScreenPeek && !interaction.expanded && !interaction.hoverIntent && ignoresMouseEvents { fullScreenPeek = false }
        let hide = fills && preferences.hideInFullScreen && !interaction.keyboardEntryActive && !fullScreenPeek
        setFullScreenRecheck(fills || candidate)
        defer { if reassert { reassertFront() } }
        guard hide != hiddenForFullScreen else { return }
        if hide {
            hiddenForFullScreen = true
            idleTask?.cancel(); idleTask = nil
            // A pinned panel closes too, so it does not hold the moment queue while nobody can see it.
            interaction.hovered = false; interaction.clickOpened = false; interaction.pinned = false
            orderOut(nil)
        } else {
            hiddenForFullScreen = false
            orderFrontRegardless()
        }
        updateMouseAcceptance()
    }

    private func setFullScreenRecheck(_ needed: Bool) {
        if needed {
            guard fullScreenRecheck == nil else { return }
            let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateFullScreenVisibility() }
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            fullScreenRecheck = timer
        } else {
            fullScreenRecheck?.invalidate(); fullScreenRecheck = nil
        }
    }

    // MARK: File drag

    /// Drag pasteboard generation when the current press began (or the last drag ended); only a drag
    /// that wrote files after the press bumps it. Stale file URLs from an earlier drag never count.
    private var dragBaseline = NSPasteboard(name: .drag).changeCount
    /// The left button went down on the panel itself (a slider, a tile); it stays open until release.
    private var pressStartedInside = false

    /// A new press starts a new drag generation. A press handled late (a busy main thread) may already
    /// see its own drag's write, so it keeps the last mouse-up baseline instead.
    private func beginPointerPress(_ event: NSEvent) {
        guard ProcessInfo.processInfo.systemUptime - event.timestamp < 0.15 else { return }
        dragBaseline = NSPasteboard(name: .drag).changeCount
    }

    /// Another app's file drag near the notch opens the drop zone. Only `.leftMouseDragged`
    /// events near the notch read the drag pasteboard, and only its change count and types.
    private func trackFileDrag(_ event: NSEvent) {
        // Global events come from other apps: a press there never started on the panel.
        if event.type == .leftMouseDown { pressStartedInside = false; beginPointerPress(event); return }
        if event.type == .leftMouseUp { pressStartedInside = false; endFileDrag(); return }
        guard let store, store.document.notch.enabledContents.contains(.shelf), !hiddenForFullScreen else { return }
        guard event.type == .leftMouseDragged, currentGeometry != nil else { return }
        let mouse = NSEvent.mouseLocation
        let width = max(expandedWidth * 0.6, 360)
        let near = NSRect(x: frame.midX - width / 2, y: frame.maxY - 90, width: width, height: 90).contains(mouse)
        if interaction.fileDragActive {
            let height = max(openHeight, 160) + NotchMetrics.hoverMargin * 2
            let open = NSRect(x: frame.midX - expandedWidth / 2 - NotchMetrics.hoverMargin, y: frame.maxY - height,
                              width: expandedWidth + 2 * NotchMetrics.hoverMargin, height: height)
            if !near && !open.contains(mouse) { endFileDrag(resetBaseline: false) }
            return
        }
        guard near else { return }
        let board = NSPasteboard(name: .drag)
        guard board.changeCount != dragBaseline,
              board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else { return }
        withAnimation(NovaMotion.island) { interaction.fileDragActive = true }
    }

    private func endFileDrag(resetBaseline: Bool = true) {
        if resetBaseline { dragBaseline = NSPasteboard(name: .drag).changeCount }
        guard interaction.fileDragActive else { return }
        withAnimation(NovaMotion.island) { interaction.fileDragActive = false }
    }

    // MARK: Gestures

    /// Two-finger horizontal swipes step through tabs (a short stroke for one, a longer one keeps going);
    /// Shift + wheel anywhere and the plain wheel over the header step one tab per notch. Momentum is ignored.
    private func handleScroll(_ event: NSEvent) {
        guard event.window === self, !ignoresMouseEvents, preferences.gesturesEnabled,
              event.momentumPhase.isEmpty else { return }
        let claimed = NotchScrollCapture.claims(event)
        guard event.hasPreciseScrollingDeltas else {
            if !claimed { handleWheel(event) }
            return
        }
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            swipeTracker.begin()
            setSwipePreview(0)
            // A stroke that starts over a scroll area (a timeline, an overflowing strip) belongs to it to the end.
            strokeClaimed = claimed
        }
        if event.phase.contains(.changed), !strokeClaimed, !claimed {
            // Horizontal intent only; vertical scrolling stays with lists.
            guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return }
            // Physical finger travel, independent of the natural-scrolling setting.
            let finger = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
            // Fingers moving left advance, like turning a page.
            let advance = preferences.reverseSwipe ? finger : -finger
            let step = swipeTracker.add(Double(advance))
            if step != 0 { requestTabStep(step, strokeStep: swipeTracker.steps) }
            setSwipePreview(CGFloat(swipeTracker.preview))
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            swipeTracker.begin()
            setSwipePreview(0)
            strokeClaimed = false
        }
    }

    private func handleWheel(_ event: NSEvent) {
        guard interaction.expanded, event.phase.isEmpty else { return }
        // Shift turns the wheel horizontal (deltaX) anywhere; the plain wheel only over the tab icons
        // (the header row, or the dock at the bottom of the drawn surface).
        let delta: CGFloat
        if event.scrollingDeltaX != 0 {
            delta = event.scrollingDeltaX
        } else {
            guard let geometry = currentGeometry else { return }
            let fromTop = frame.height - event.locationInWindow.y
            guard NotchDockMetrics.isOverTabs(fromTop: Double(fromTop), drawnHeight: Double(interaction.surfaceHeight),
                                              headerHeight: Double(NotchMetrics.headerHeight(band: geometry.cutoutHeight)),
                                              placement: preferences.tabBarPlacement,
                                              overflowRow: interaction.dockOverflowOpen
                                                && preferences.tabBarPlacement == .floatingDock) else { return }
            delta = event.scrollingDeltaY
        }
        let device = event.isDirectionInvertedFromDevice ? -delta : delta
        let step = wheelStepper.step(deviceDelta: Double(device), at: event.timestamp)
        if step != 0 { requestTabStep(step, wheel: true) }
    }

    private func requestTabStep(_ direction: Int, strokeStep: Int = 1, wheel: Bool = false) {
        interaction.swipeDirection = direction
        interaction.swipeStrokeStep = strokeStep
        interaction.swipeFromWheel = wheel
        interaction.swipeRequest &+= 1
        idleTask?.cancel(); idleTask = nil
    }

    private func setSwipePreview(_ value: CGFloat) {
        guard interaction.swipePreview != value else { return }
        interaction.swipePreview = value
    }

    func configure(store: AppStore, screen: NSScreen, displayID: String? = nil) {
        self.store = store
        let geometry = NotchGeometry(screen: screen)
        let resolvedDisplayID = displayID ?? store.selectedDisplayID
        let size = store.document.notch.size(for: resolvedDisplayID)
        let expandedWidth = NotchMetrics.expandedWidth(cutoutWidth: geometry.cutoutWidth, screenWidth: screen.frame.width, size: size)
        // The transparent envelope leaves room for the expanded panel's shadow.
        let width = min(screen.frame.width, expandedWidth + 2 * NotchMetrics.shadowMargin)
        // A moment's strip sits above a full-height body, so the envelope leaves room for both, and for
        // either tab dock (inside the panel or floating below it) so a placement change never moves the window.
        let height = NotchMetrics.headerHeight(band: geometry.cutoutHeight) + NotchMetrics.noticeStripHeight
            + NotchMetrics.maxBodyHeight(size) + CGFloat(NotchDockMetrics.envelopeReserve) + NotchMetrics.shadowMargin
        let target = NSRect(x: geometry.centerX - width / 2, y: screen.frame.maxY - height,
                            width: width, height: height)
        // Preference, mode and notice updates call this too; only a new screen, cutout or display rebuilds the
        // surface. Rebuilding would drop an open panel (hover, click, pin) the user is working in.
        if currentGeometry == geometry, currentDisplayID == resolvedDisplayID,
           let hosting = contentView as? NotchHostingView {
            // A new size (width, body height, closed band) reaches the same surface: an open panel stays open
            // and shows it live.
            if self.expandedWidth != expandedWidth || self.size != size {
                self.expandedWidth = expandedWidth
                self.size = size
                hosting.rootView = makeSurface(store: store, geometry: geometry, displayID: resolvedDisplayID)
            }
            if !NotchPanelFrame.same(frame, target) {
                screenFrame = screen.frame
                setFrame(target, display: true)
            }
            updateMouseAcceptance()
            return
        }
        self.expandedWidth = expandedWidth
        self.size = size
        heldForSizePreview = false
        finishKeyboardEntry(restorePreviousWindow: true)
        currentGeometry = geometry
        currentDisplayID = resolvedDisplayID
        screenFrame = screen.frame
        idleTask?.cancel(); idleTask = nil
        interaction.hovered = false; interaction.pinned = false; interaction.clickOpened = false
        interaction.suppressHoverUntilExit = false
        interaction.noticeDismissed = false
        interaction.measuredBodyHeight = 0; interaction.surfaceHeight = 0; interaction.surfaceWidth = 0
        // A fixed transparent envelope preserves the screen-top anchor during animation.
        setFrame(target, display: true)
        let hosting = NotchHostingView(rootView: makeSurface(store: store, geometry: geometry, displayID: resolvedDisplayID))
        hosting.wantsLayer = true
        interaction.onSystemDemandChange = { [weak self] in self?.updatePresentationDemand() }
        contentView = hosting
        updateFullScreenVisibility()
        updateMouseAcceptance()
    }

    private func makeSurface(store: AppStore, geometry: NotchGeometry, displayID: String) -> NotchSurface {
        NotchSurface(store: store, geometry: geometry, displayID: displayID, expandedWidth: expandedWidth, size: size,
            onExpansion: { [weak self] expanded in
                if let self {
                    NotchVisibility.setOpen(self, expanded)
                    // An open panel shows the moment as a header strip; its time waits until the panel closes.
                    self.store?.moments.setHeld(NotchVisibility.isAnyPanelOpen)
                }
                if !expanded { self?.finishKeyboardEntry(restorePreviousWindow: true) }
                self?.updateMouseAcceptance()
                Task { @MainActor [weak self] in self?.updatePresentationDemand() }
            }, interaction: interaction)
    }

    /// Keeps the panel open while a size slider in settings moves, without keyboard focus or activation.
    /// Releasing folds it unless the user pinned it meanwhile.
    func holdOpenForSizePreview(_ hold: Bool) {
        guard currentGeometry != nil, !isClosed else { return }
        if hold {
            guard !interaction.pinned else { return }
            heldForSizePreview = true
            if hiddenForFullScreen { hiddenForFullScreen = false; orderFrontRegardless() }
            withAnimation(NovaMotion.island) { interaction.pinned = true }
        } else {
            guard heldForSizePreview else { return }
            heldForSizePreview = false
            if !interaction.keyboardEntryActive {
                withAnimation(NovaMotion.island) { interaction.pinned = false }
                interaction.measuredBodyHeight = 0
            }
            scheduleFullScreenCheck()
        }
        updateMouseAcceptance()
    }

    func updatePresentationDemand() {
        guard let store else { return }
        guard isVisible else {
            store.setPresentationConsumer(presentationID, demand: nil)
            return
        }
        var kinds: Set<WidgetKind> = []
        // The collapsed wings show playback, so music is sampled whenever its module is on.
        if store.document.notch.enabledContents.contains(.music), store.document.integrations.musicSource != .none {
            kinds.insert(.music)
        }
        // Readings only while the panel shows them (the system tab or its overview card); 1 s only on the tab.
        let system = interaction.expanded ? interaction.systemDemand : .none
        if system != .none { kinds.insert(.system) }
        store.setPresentationConsumer(presentationID, demand: kinds.isEmpty ? nil
            : .init(kinds: kinds, systemFast: system == .fast))
    }

    /// Only an explicit app command grants this otherwise passive panel keyboard focus.
    public func focusForKeyboard(module: NotchContent? = nil) {
        guard currentGeometry != nil, let contentView else { return }
        // An explicit command shows the notch even over a full-screen app.
        hiddenForFullScreen = false
        if !interaction.keyboardEntryActive {
            previousKeyWindow = keyboardReturnWindow()
        }
        // Every entry remembers the app in front, unless Nova already is (a repeat command keeps the first).
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            returnApp = front
        }
        collapseTask?.cancel(); collapseTask = nil
        interaction.keyboardEntryActive = true
        interaction.pinned = true
        interaction.suppressHoverUntilExit = false
        // Keyboard entry is an explicit user command, including from MenuBarExtra.
        // Activating here leaves passive hover and pointer interaction nonactivating.
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        guard isKeyWindow else {
            finishKeyboardEntry(restorePreviousWindow: false)
            return
        }
        makeFirstResponder(contentView)
        interaction.requestedModule = module
        interaction.keyboardFocusRequest += 1
        updateMouseAcceptance()
    }

    /// Hands activation back to the app that was in front before keyboard entry (copy, Escape); ⌘V then
    /// pastes there. Once only.
    private func returnToPreviousApp() {
        guard let app = returnApp else { return }
        returnApp = nil
        guard !app.isTerminated else { return }
        NSApp.yieldActivation(to: app)
        app.activate(from: .current, options: [])
    }

    private func finishKeyboardEntry(restorePreviousWindow: Bool) {
        guard interaction.keyboardEntryActive else { returnApp = nil; return }
        // Another app in front before entry gets focus back instead of a Nova window.
        let returningToApp = restorePreviousWindow && returnApp != nil
        if returningToApp { returnToPreviousApp() }
        returnApp = nil
        let previous = restorePreviousWindow && !returningToApp ? keyboardReturnWindow(preferred: previousKeyWindow) : nil
        let wasKey = isKeyWindow
        let wasVisible = isVisible
        interaction.keyboardEntryActive = false
        interaction.requestedModule = nil; interaction.typingClaimed = false
        collapseTask?.cancel(); collapseTask = nil
        idleTask?.cancel(); idleTask = nil
        interaction.pinned = false
        interaction.clickOpened = false
        interaction.hovered = false
        interaction.suppressHoverUntilExit = true
        interaction.noticeDismissed = store?.notchNotice != nil
        interaction.measuredBodyHeight = 0
        previousKeyWindow = nil
        defer { scheduleFullScreenCheck() }
        if restorePreviousWindow {
            // orderOut transfers key ownership; resignKey is an AppKit callback,
            // not a public request to select another key window. Restore the passive
            // surface within this event so Escape never closes its mouse monitors.
            if wasKey { orderOut(nil) }
            previous?.makeKeyAndOrderFront(nil)
            if wasKey, wasVisible { orderFront(nil) }
        }
        updateMouseAcceptance()
    }

    #if DEBUG
    /// Hover probe: one synthetic mouse-moved event, and a click on the notch.
    func probePointerMoved() { updateMouseAcceptance() }
    func probeClick() { withAnimation(NovaMotion.island) { interaction.clickOpened = true } }
    /// Keyboard-beep probe: keyboard entry without activating the app or taking key status.
    func probeBeginKeyboardEntry() {
        interaction.keyboardEntryActive = true
        interaction.pinned = true
        if let contentView { makeFirstResponder(contentView) }
    }
    func probeClaimTyping(_ claimed: Bool) { interaction.typingClaimed = claimed }
    var probeKeyboardEntryActive: Bool { interaction.keyboardEntryActive }
    #endif

    private func keyboardReturnWindow(preferred: NSWindow? = nil) -> NSWindow? {
        func eligible(_ window: NSWindow) -> Bool {
            !(window is NotchPanel) && window.isVisible && !window.isMiniaturized && window.canBecomeKey
        }
        if let preferred, eligible(preferred) { return preferred }
        if let key = NSApp.keyWindow, eligible(key) { return key }
        if let main = NSApp.mainWindow, eligible(main) { return main }
        return NSApp.orderedWindows.first(where: eligible)
    }

    override func sendEvent(_ event: NSEvent) {
        if interaction.keyboardEntryActive, event.type == .keyDown, event.keyCode == 53 {
            escapeKeyboardEntry()
            return
        }
        // 1…9 jump to a tab, unless a text field or the clipboard search is typing them.
        if interaction.keyboardEntryActive, interaction.expanded, event.type == .keyDown,
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty, !(firstResponder is NSText),
           !interaction.typingClaimed, interaction.shownTab != .module(.clipboard),
           let number = event.charactersIgnoringModifiers.flatMap(Int.init), (1...9).contains(number) {
            interaction.tabNumber = number
            interaction.tabNumberRequest &+= 1
            return
        }
        // A plain letter no control takes would fall through to AppKit's alert beep; the clipboard search and
        // text fields still get every key.
        if interaction.keyboardEntryActive, event.type == .keyDown,
           KeyBeepPolicy.swallows(keyCode: Int(event.keyCode), characters: event.charactersIgnoringModifiers,
                                  command: event.modifierFlags.contains(.command), control: event.modifierFlags.contains(.control),
                                  textInputFocused: KeyBeepGuard.isTextInput(firstResponder), typingClaimed: interaction.typingClaimed) {
            #if DEBUG
            KeyBeepGuard.probeSwallowed &+= 1
            #endif
            return
        }
        super.sendEvent(event)
    }

    /// Any other key nothing handled ends silently instead of with the alert beep.
    override func noResponder(for eventSelector: Selector) {
        if eventSelector == #selector(NSResponder.keyDown(with:)) {
            #if DEBUG
            KeyBeepGuard.probeNoResponder &+= 1
            #endif
            return
        }
        super.noResponder(for: eventSelector)
    }

    override func cancelOperation(_ sender: Any?) {
        if interaction.keyboardEntryActive { escapeKeyboardEntry() }
        else { super.cancelOperation(sender) }
    }

    /// Escape closes like the close button: a moment shown on the strip counts as seen, so the queue moves on.
    private func escapeKeyboardEntry() {
        if let store, interaction.expanded, store.moments.current != nil, !NotchPeekRow.showsHUD(store) {
            store.moments.dismissCurrent()
        }
        finishKeyboardEntry(restorePreviousWindow: true)
    }

    override func resignKey() {
        super.resignKey()
        finishKeyboardEntry(restorePreviousWindow: false)
    }

    /// Pointer moves are coalesced to `acceptanceInterval`; presses and releases update at once.
    private func mouseAcceptance(for event: NSEvent) {
        guard event.type == .mouseMoved || event.type == .leftMouseDragged else { updateMouseAcceptance(); return }
        let wait = Self.acceptanceInterval - (ProcessInfo.processInfo.systemUptime - lastAcceptanceAt)
        guard wait > 0 else { updateMouseAcceptance(); return }
        guard !acceptancePending else { return }
        acceptancePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.acceptancePending = false
                if !self.isClosed { self.updateMouseAcceptance() }
            }
        }
    }

    private func updateMouseAcceptance() {
        defer { updatePresentationDemand() }
        lastAcceptanceAt = ProcessInfo.processInfo.systemUptime
        revealForFullScreenPeek()
        let visible = isVisible && !hiddenForFullScreen && occlusionState.contains(.visible)
        if interaction.surfaceVisible != visible { interaction.surfaceVisible = visible }
        NotchVisibility.update(self, visible: visible && !isClosed && currentGeometry != nil, screenFrame: screenFrame)
        NotchVisibility.setHUDAvailable(self, !isClosed && currentGeometry != nil && !hiddenForFullScreen, screenFrame: screenFrame)
        guard let geometry = currentGeometry else { return }
        // The surface publishes its drawn size, including live-activity wings while collapsed.
        let idle = idleBand(geometry)
        let fallbackWidth = idle.width
        let fallbackHeight = idle.height
        let drawnWidth = interaction.surfaceWidth > 0 ? min(frame.width, interaction.surfaceWidth) : fallbackWidth
        let drawnHeight = interaction.surfaceHeight > 0 ? min(frame.height, interaction.surfaceHeight) : fallbackHeight
        let region: NSRect
        if interaction.expanded {
            // While open, hit-test the full open footprint plus a margin, not the animating shape.
            openHeight = max(openHeight, drawnHeight)
            let width = min(frame.width, max(drawnWidth, expandedWidth) + 2 * NotchMetrics.hoverMargin)
            let height = min(frame.height, openHeight + NotchMetrics.hoverMargin)
            region = NSRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height)
        } else {
            openHeight = 0
            let width = drawnWidth + 2 * NotchMetrics.entryMargin
            let height = drawnHeight + NotchMetrics.entryMargin
            region = NSRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height)
        }
        // A shelf file being dragged out keeps the panel (its drag source) open until release, and so does a
        // press that began on the panel: a slider or tile drag never folds it midway.
        let pressed = NSEvent.pressedMouseButtons & 1 != 0
        if !pressed { pressStartedInside = false }
        let holding = pressed && (ShelfStore.shared.draggingOut || pressStartedInside)
        if ShelfStore.shared.draggingOut && !pressed {
            ShelfStore.shared.draggingOut = false
            // The drag-out left Nova's own file URLs on the drag pasteboard.
            dragBaseline = NSPasteboard(name: .drag).changeCount
        }
        // A file drag that ended without a mouse-up event reaching this monitor.
        if interaction.fileDragActive && NSEvent.pressedMouseButtons & 1 == 0 { endFileDrag() }
        #if DEBUG
        let pointer = HoverProbe.pointer ?? NSEvent.mouseLocation
        #else
        let pointer = NSEvent.mouseLocation
        #endif
        let inside = holding || region.contains(pointer)
        // Setting it re-registers the window's hit region with the window server; only on a change.
        if ignoresMouseEvents == inside { ignoresMouseEvents = !inside }
        updateExitWatch()
        if inside {
            collapseTask?.cancel(); collapseTask = nil
            // Any presence inside restarts the idle countdown from zero on the next exit.
            idleTask?.cancel(); idleTask = nil
            if !interaction.suppressHoverUntilExit && !interaction.hovered && intentTask == nil {
                // A short intent delay ignores the pointer just passing over the menu bar.
                let delay = preferences.hoverDelayMilliseconds
                let haptics = preferences.hapticsEnabled
                if !interaction.expanded { interaction.hoverIntent = true }
                intentTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(delay))
                    guard !Task.isCancelled, let self else { return }
                    self.intentTask = nil
                    self.interaction.hoverIntent = false
                    guard !self.ignoresMouseEvents, !self.interaction.hovered else { return }
                    self.interaction.hovered = true
                    self.store?.recordNotchEngagement(hovered: true)
                    #if DEBUG
                    if HoverProbe.pointer != nil { HoverProbe.hoverFiredAt = ProcessInfo.processInfo.systemUptime }
                    #endif
                    if haptics && !self.interaction.pinned && !self.interaction.clickOpened {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                }
            }
        } else {
            intentTask?.cancel(); intentTask = nil
            if interaction.hoverIntent { interaction.hoverIntent = false }
            interaction.suppressHoverUntilExit = false
            if interaction.clickOpened && !interaction.pinned && !interaction.keyboardEntryActive && idleTask == nil {
                // A click-opened panel waits the idle timeout away from the pointer, then folds.
                let timeout = preferences.pinTimeoutSeconds
                idleTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(timeout))
                    guard !Task.isCancelled, let self else { return }
                    self.idleTask = nil
                    guard self.ignoresMouseEvents, self.interaction.clickOpened, !self.interaction.pinned else { return }
                    self.interaction.clickOpened = false
                    self.interaction.measuredBodyHeight = 0
                    self.updateMouseAcceptance()
                }
            }
            guard interaction.hovered, collapseTask == nil else { return }
            // Small grace interval lets the pointer travel from the camera band to a control.
            collapseTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(NotchMetrics.collapseDelayMilliseconds))
                guard !Task.isCancelled, let self else { return }
                self.interaction.hovered = false
                self.collapseTask = nil
                if self.fullScreenPeek { self.updateFullScreenVisibility() }
            }
        }
    }

    /// A notch hidden for a full-screen focus app comes back when the pointer reaches the camera housing.
    private func revealForFullScreenPeek() {
        guard hiddenForFullScreen, !isClosed, let geometry = currentGeometry else { return }
        let idle = idleBand(geometry)
        let width = idle.width + 2 * NotchMetrics.entryMargin
        let height = idle.height + NotchMetrics.entryMargin
        let region = NSRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height)
        guard region.contains(NSEvent.mouseLocation) else { return }
        fullScreenPeek = true
        hiddenForFullScreen = false
        orderFrontRegardless()
    }

    /// The closed notch: the user's width (at least the camera housing) and the housing's or the band's height.
    private func idleBand(_ geometry: NotchGeometry) -> (width: CGFloat, height: CGFloat) {
        let band = NotchSizing.idleBand(cutoutWidth: Double(geometry.cutoutWidth), cutoutHeight: Double(geometry.cutoutHeight),
                                        size: size, compactVisible: false)
        return (CGFloat(band.width), CGFloat(band.height))
    }

    /// A fast exit can skip the last mouse-moved event; while a hover- or click-opened panel is on screen,
    /// re-check the pointer. A pinned or hidden panel has nothing to fold, so the timer stops.
    private func updateExitWatch() {
        let folds = interaction.hovered || interaction.clickOpened || interaction.fileDragActive
        if folds && !interaction.pinned && !interaction.keyboardEntryActive && interaction.surfaceVisible {
            guard exitWatch == nil else { return }
            let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateMouseAcceptance() }
            }
            RunLoop.main.add(timer, forMode: .common)
            exitWatch = timer
        } else {
            exitWatch?.invalidate(); exitWatch = nil
        }
    }

    override func close() {
        exitWatch?.invalidate(); exitWatch = nil
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
        store?.setPresentationConsumer(presentationID, demand: nil)
        finishKeyboardEntry(restorePreviousWindow: true)
        collapseTask?.cancel(); collapseTask = nil
        intentTask?.cancel(); intentTask = nil
        idleTask?.cancel(); idleTask = nil
        fullScreenCheck?.cancel(); fullScreenCheck = nil
        fullScreenRecheck?.invalidate(); fullScreenRecheck = nil
        fullScreenProbeGeneration &+= 1
        NotchVisibility.setOpen(self, false)
        store?.moments.setHeld(NotchVisibility.isAnyPanelOpen)
        isClosed = true
        NotchVisibility.update(self, visible: false, screenFrame: screenFrame)
        NotchVisibility.setHUDAvailable(self, false, screenFrame: screenFrame)
        NotchVisibility.setOpen(self, false)
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        globalMouseMonitor = nil
        localMouseMonitor = nil
        super.close()
    }
}

private final class NotchHostingView: NSHostingView<NotchSurface> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
}

/// Shared sizes for the panel envelope, the drawn surface and its hit region.
enum NotchMetrics {
    static let shadowMargin: CGFloat = 36
    static let expandedEar: CGFloat = 14
    static let compactEar: CGFloat = 6
    static let contentInset: CGFloat = 18
    /// Extra hit area around the open panel so small overshoots do not close it.
    static let hoverMargin: CGFloat = 16
    /// Extra hit area around the collapsed notch so it is easy to reach.
    static let entryMargin: CGFloat = 4
    static let collapseDelayMilliseconds = 280
    /// Hover time on the peek row before the full panel opens.
    static let peekMatureMilliseconds = 320
    static let noticePeekSeconds = 6
    /// The moment strip under an open panel's header, its spacing included.
    static let noticeStripHeight: CGFloat = 38

    static func expandedWidth(cutoutWidth: CGFloat, screenWidth: CGFloat, size: NotchSize) -> CGFloat {
        CGFloat(NotchSizing.expandedWidth(cutoutWidth: Double(cutoutWidth), screenWidth: Double(screenWidth), size: size))
    }
    static func maxBodyHeight(_ size: NotchSize) -> CGFloat { CGFloat(NotchSizing.maxBodyHeight(size: size)) }
    /// The header shares the camera's height band; screens without a cutout get their own row.
    static func headerHeight(band: CGFloat) -> CGFloat { max(band, 36) }
}

/// Black surface fused to the screen edge: concave top ears blend into the menu bar,
/// rounded bottom corners close it.
private struct AttachedPanelShape: Shape {
    var ear: CGFloat
    var radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, radius) }
        set { ear = newValue.first; radius = newValue.second }
    }
    func path(in rect: CGRect) -> Path {
        let e = min(ear, rect.width / 4, rect.height / 2)
        let r = min(radius, (rect.width - 2 * e) / 2, max(0, rect.height - e))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + e, y: rect.minY + e), control: CGPoint(x: rect.minX + e, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + e, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + e + r, y: rect.maxY), control: CGPoint(x: rect.minX + e, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - e - r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - e, y: rect.maxY - r), control: CGPoint(x: rect.maxX - e, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - e, y: rect.minY + e))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - e, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

private struct NotchBodyHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

enum NotchTab: Hashable, Sendable {
    case overview
    case module(NotchContent)
}

struct NotchSurface: View {
    let store: AppStore
    let cameraBand: CGSize
    let displayID: String
    let expandedWidth: CGFloat
    /// This display's size: body height and, without a camera housing, the closed band.
    let size: NotchSize
    let onExpansion: (Bool) -> Void
    var interaction: NotchInteraction
    let previewOnly: Bool
    @State private var selectedTab: NotchTab?
    /// The selected tab came from the user (tab button, swipe, wheel, keys); only such a pick is remembered.
    /// The hot key, a file drop or a prayer moment choose a tab for the user and leave the memory alone.
    @State private var userPickedTab = false
    private enum KeyboardControl: Hashable {
        case tab(NotchTab), privacy, lock, pin, collapse, dockClose, moreTabs
    }
    @FocusState private var focusedControl: KeyboardControl?
    @Namespace private var tabSelection
    @Namespace private var morph
    @State private var tabEdge: Edge = .trailing
    /// The tab icon under the pointer; its name shows in the title beside the camera, or above a floating dock.
    @State private var hoveredTab: NotchTab?
    /// The privacy shortcut stays in the header for the rest of this opening after it reveals details.
    @State private var privacyShortcutKept = false
    /// The stage last drawn; a smaller new stage retracts the shell only after its content has faded.
    @State private var drawnStage: Stage?
    /// Re-evaluates the routine pulse at its edges, only while a long-running routine runs and the notch is visible.
    @State private var pulseNow = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.novaReduceTransparencyPreview) private var reduceTransparencyPreview
    @Environment(\.ambientAnimation) private var ambientAnimation

    init(store: AppStore, geometry: NotchGeometry, displayID: String, expandedWidth: CGFloat, size: NotchSize = .standard,
         onExpansion: @escaping (Bool) -> Void, interaction: NotchInteraction = NotchInteraction()) {
        self.init(store: store, cameraBand: CGSize(width: geometry.cutoutWidth, height: geometry.cutoutHeight),
                  displayID: displayID, expandedWidth: expandedWidth, size: size, onExpansion: onExpansion,
                  interaction: interaction, previewOnly: false)
    }

    init(store: AppStore, cameraBand: CGSize, displayID: String, expandedWidth: CGFloat, size: NotchSize = .standard,
         onExpansion: @escaping (Bool) -> Void, interaction: NotchInteraction, previewOnly: Bool,
         initialTab: NotchTab? = nil) {
        self.store = store; self.cameraBand = cameraBand; self.displayID = displayID
        self.expandedWidth = expandedWidth; self.size = size; self.onExpansion = onExpansion
        self.interaction = interaction; self.previewOnly = previewOnly
        _selectedTab = State(initialValue: initialTab)
    }

    // MARK: State

    private var preferences: NotchPreferences { store.document.notch }
    private var enabled: [NotchContent] { preferences.enabledContents.filter(NotchModuleRegistry.isImplemented) }
    private var hasNotice: Bool {
        (!previewOnly || interaction.showsNoticeInPreview) && store.notchNotice != nil && !interaction.noticeDismissed
    }
    /// The drop zone replaces the tabs while files are dragged to the notch.
    private var dropping: Bool { interaction.fileDragActive && enabled.contains(.shelf) }
    private var hudPeek: Bool { faceScan == nil && hasNotice && NotchPeekRow.showsHUD(store) }
    /// Nova's face unlock scan, shown on every notch while the camera looks and for a beat after.
    private var faceScan: FaceUnlock.NotchState? { previewOnly ? nil : FaceUnlock.shared.notchState }
    private var privacy: PrivacyIndicators { PrivacyIndicators.shared }
    private var privacyDotCount: Int { (privacy.microphoneActive ? 1 : 0) + (privacy.cameraActive ? 1 : 0) }
    /// The collapsed notch draws wings for an activity or a privacy indicator.
    private var compactVisible: Bool { !activity.isEmpty || privacyDotCount > 0 }
    private enum Stage: Int, Hashable { case compact, peek, open }
    /// Compact wings, a one-row peek (hover or a notification moment), or the full panel.
    /// Hover only peeks; with the "full panel" hover action a sustained hover then opens it. Pausing from
    /// the peek keeps the paused track there, so a control tap never opens or resizes the notch.
    private var stage: Stage {
        if interaction.pinned || interaction.clickOpened || dropping { return .open }
        // A face scan takes the peek row over hover and moments until its result beat ends.
        if faceScan != nil { return .peek }
        if interaction.hovered {
            let opens = preferences.hoverAction == .open
            guard hoverPeekHasContent else { return opens ? .open : .compact }
            return opens && interaction.hoverMatured ? .open : .peek
        }
        return hasNotice ? .peek : .compact
    }
    /// A paused track has no compact wing, yet the hover peek keeps it with its play control.
    /// Keep awake is quieter than a paused track: it never takes the row under the cursor from it.
    private var pausedMusicPeek: Bool {
        activity.peeksPausedTrack(musicEnabled: enabled.contains(.music), trackLoaded: store.music.snapshot != nil)
    }
    private var hoverPeekHasContent: Bool { !activity.isEmpty || hasNotice || pausedMusicPeek }
    /// Hovering the track while a moment shows: the track keeps its row and the moment takes a second one.
    private var stackedPeek: Bool {
        isPeek && interaction.hovered && hasNotice && !hudPeek && store.moments.current?.kind != .music
            && store.music.snapshot != nil && (activity.primary == .music || pausedMusicPeek)
    }
    /// An open panel keeps its content and shows the visible moment as a strip under its header.
    private var noticeStrip: Bool { isExpanded && hasNotice && !dropping }
    private var isExpanded: Bool { stage == .open }
    private var isPeek: Bool { stage == .peek }
    private var isPrivate: Bool {
        store.document.notch.hidesSensitiveData(displayPrivacyEnabled: store.layout(for: displayID).privacyEnabled)
            || NovaLock.shared.hidesPrivateContent
    }
    private var activity: NotchCompactActivity {
        NotchCompactActivity(enabled: enabled,
                             routine: NotchLive.routineSalience(store, now: interaction.clockOverride ?? pulseNow),
                             wings: preferences.routineWings,
                             musicPlaying: NotchLive.musicPlaying(store), healthDown: NotchLive.healthDown(store),
                             agentAwaiting: NotchLive.agentAwaiting(store), keepAwake: store.keepAwake.isActive,
                           downloading: DownloadMonitor.shared.state.isActive)
    }
    /// Only a running eye or water routine in pulse mode needs the per-second clock.
    private var pulseClockNeeded: Bool {
        guard preferences.routineWings == .pulse, interaction.clockOverride == nil,
              let routine = NotchLive.activeRoutine(store) else { return false }
        return routine.kind == .eye || routine.kind == .water
    }
    /// The hover peek warms the readings the panel will open onto; only the open system tab samples every second.
    private var systemDemand: NotchSystemDemand {
        guard !previewOnly, enabled.contains(.system), !dropping else { return .none }
        switch currentTab {
        case .module(.system): return stage == .open ? .fast : .live
        case .overview: return NotchOverview.summaries(visibleModules).contains(.system) ? .live : .none
        default: return .none
        }
    }
    /// The shelf tab stays hidden while empty unless it is the open tab.
    private var visibleModules: [NotchContent] {
        enabled.filter { $0 != .shelf || !ShelfStore.shared.items.isEmpty || selectedTab == .module(.shelf) }
    }
    private var tabs: [NotchTab] {
        let modules = visibleModules
        return modules.count > 1 ? [.overview] + modules.map(NotchTab.module) : modules.map(NotchTab.module)
    }
    private var defaultTab: NotchTab {
        let preferred = store.document.notch.content
        if preferred != .automatic, enabled.contains(preferred) { return .module(preferred) }
        return tabs.first ?? .overview
    }
    private var currentTab: NotchTab {
        if let selectedTab, tabs.contains(selectedTab) { return selectedTab }
        return defaultTab
    }
    /// Where the tab icons sit; a single tab has no icons to dock, so its name stays in the header.
    private var placement: NotchTabBarPlacement { tabs.count > 1 ? preferences.tabBarPlacement : .header }
    /// Height a bottom dock adds inside the open panel.
    private var dockPanelExtra: CGFloat { CGFloat(NotchDockMetrics.panelExtra(placement)) }
    /// Height a floating dock adds below the open panel's shape, its overflow row included.
    private var floatingDockExtent: CGFloat {
        isExpanded ? CGFloat(NotchDockMetrics.belowPanel(placement, overflowRow: overflowRowShown)) : 0
    }
    /// Which tabs a floating dock keeps in its capsule and which wait behind "more".
    private var dockOverflow: NotchDockOverflow { NotchDockOverflow(count: tabs.count) }
    private var overflowRowShown: Bool {
        placement == .floatingDock && interaction.dockOverflowOpen && dockOverflow.hasOverflow
    }
    /// The icon drawn as hovered: the pointer's, or a gallery still's.
    private var shownHoveredTab: NotchTab? { hoveredTab ?? interaction.previewHoveredTab }

    // MARK: Geometry

    private var bandHeight: CGFloat { cameraBand.height }
    private var cameraGap: CGFloat { cameraBand.width > 0 ? cameraBand.width : 0 }
    /// The closed notch: the user's width (at least the camera housing); the housing's height, or the band's
    /// (taller while it shows wings).
    private var idleBand: CGSize {
        let band = NotchSizing.idleBand(cutoutWidth: Double(cameraBand.width), cutoutHeight: Double(bandHeight),
                                        size: size, compactVisible: compactVisible)
        return CGSize(width: band.width, height: band.height)
    }
    private var compactRowHeight: CGFloat { bandHeight > 0 ? bandHeight : idleBand.height }
    private var wingWidth: CGFloat {
        guard compactVisible else { return 0 }
        let dots = CGFloat(privacyDotCount) * 10
        // Privacy dots alone keep the wings narrow.
        guard !activity.isEmpty else { return 18 + dots }
        // Wide enough for the countdown text; glyph-only states stay tight to the camera.
        let texted: Set<NotchCompactActivity.Primary> = [.routine, .keepAwake, .download]
        let base: CGFloat = activity.primary.map(texted.contains) == true ? 60 : max(26, compactRowHeight) + 14
        return base + CGFloat(activity.alerts.count) * 12 + dots
    }
    private var compactWidth: CGFloat {
        if !compactVisible { return idleBand.width }
        let content = max(cameraGap, 8) + 2 * (wingWidth + NotchMetrics.compactEar)
        return CGFloat(NotchSizing.compactWidth(contentWidth: Double(content), cutoutWidth: Double(cameraGap), size: size))
    }
    /// Wings stretched to the closed width; their content keeps to the outer edges.
    private var drawnWingWidth: CGFloat {
        max(wingWidth, (compactWidth - max(cameraGap, 8)) / 2 - NotchMetrics.compactEar)
    }
    private var headerHeight: CGFloat { NotchMetrics.headerHeight(band: bandHeight) }
    /// Without a housing the peek row hangs from a strip just under the closed band's height.
    private var peekBand: CGFloat { bandHeight > 0 ? bandHeight : max(6, CGFloat(size.idleHeight) - 2) }
    private var peekWidth: CGFloat { min(expandedWidth, max(contentPeekWidth, idleBand.width)) }
    private var contentPeekWidth: CGFloat {
        if faceScan != nil { return min(expandedWidth, max(FaceNotchRow.width, cameraGap + 140)) }
        if hudPeek { return min(expandedWidth, max(NotchHUDRow.width, cameraGap + 150)) }
        if stackedPeek { return min(expandedWidth, max(NotchPeekRow.width, cameraGap + 300)) }
        // A text-only notice (no level, no controls) takes its content width within 340…460.
        if hasNotice, let notice = NotchPeekRow.textNotice(store: store, isPrivate: isPrivate,
                                                           notice: (store.notchNoticeSymbol, noticeTitle, noticeText)) {
            let content = min(NotchPeekRow.width, max(NotchPeekRow.minNoticeWidth, NotchPeekRow.textNoticeWidth(notice)))
            return min(expandedWidth, max(content, cameraGap + 150))
        }
        return min(expandedWidth, max(NotchPeekRow.width, cameraGap + 300))
    }
    private var panelWidth: CGFloat {
        switch stage {
        case .open: expandedWidth
        case .peek: peekWidth
        case .compact: compactWidth
        }
    }
    private var panelHeight: CGFloat {
        if isPeek {
            if faceScan != nil { return peekBand + FaceNotchRow.height }
            if stackedPeek { return peekBand + NotchPeekRow.stackedHeight }
            return peekBand + (hudPeek ? NotchHUDRow.height : NotchPeekRow.height)
        }
        guard isExpanded else { return compactRowHeight }
        let measured = interaction.measuredBodyHeight
        let body = measured.isFinite && measured > 0 ? measured : fallbackBodyHeight
        return headerHeight + (noticeStrip ? NotchMetrics.noticeStripHeight : 0) + min(NotchMetrics.maxBodyHeight(size), max(60, body))
            + dockPanelExtra
    }
    // First layout has no measurement yet; the content's natural height replaces this estimate.
    private var fallbackBodyHeight: CGFloat {
        switch currentTab {
        case .overview: return 230
        case .module(.music): return 184
        case .module(.system): return NotchSystemModule.pillHeight
        case .module(.audio): return 280
        case .module(.calendar): return 190
        case .module(.clipboard): return 250
        default: return 170
        }
    }
    private var ear: CGFloat { stage == .compact ? NotchMetrics.compactEar : NotchMetrics.expandedEar }
    private var panelShape: AttachedPanelShape {
        let radius: CGFloat = switch stage {
        case .open: 30
        case .peek: hudPeek ? 16 : 24
        case .compact: min(12, compactRowHeight * 0.4)
        }
        return AttachedPanelShape(ear: ear, radius: radius)
    }
    /// Header halves on either side of the camera; the tab carousel scrolls inside the left one.
    private var headerHalf: CGFloat {
        let inner = expandedWidth - 2 * (NotchMetrics.expandedEar + NotchMetrics.contentInset)
        return max(120, (inner - (cameraGap > 0 ? cameraGap + 20 : 0)) / 2)
    }
    private var tabCarousel: NotchTabCarousel {
        NotchTabCarousel(count: tabs.count, activeIndex: tabs.firstIndex(of: currentTab) ?? 0)
    }
    private var tabStripLayout: NotchTabStripLayout {
        NotchTabStripLayout(count: tabs.count, width: Double(headerHalf))
    }

    // MARK: Motion

    private var sizeSpring: Animation? { reduceMotion ? nil : NovaMotion.island }
    /// Growing starts at once; shrinking waits for the content's quick exit, then retracts with the same spring.
    private var shellSpring: Animation? {
        guard !reduceMotion else { return nil }
        guard let drawnStage, stage.rawValue < drawnStage.rawValue else { return NovaMotion.island }
        return NovaMotion.island.delay(0.07)
    }
    private var contentSpring: Animation? { reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.9) }
    /// Content enters after the shell has started growing (blur, scale, fade) and leaves quickly.
    private func stagedTransition(_ index: Int) -> AnyTransition {
        reduceMotion ? .opacity.animation(.easeInOut(duration: 0.15)) : .asymmetric(
            insertion: .modifier(active: NotchContentReveal(progress: 0), identity: NotchContentReveal(progress: 1))
                .animation(NovaMotion.reveal(index)),
            removal: .opacity.animation(NovaMotion.exit))
    }
    /// Tabs slide in the direction of travel.
    private var tabTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let distance: CGFloat = tabEdge == .trailing ? 36 : -36
        return .asymmetric(insertion: .offset(x: distance).combined(with: .opacity),
                           removal: .offset(x: -distance).combined(with: .opacity))
    }
    private var contentIdentity: String { String(describing: currentTab) }

    // MARK: Notice text

    private var noticeTitle: String {
        guard isPrivate else { return store.notchNoticeTitle ?? "Nova" }
        switch store.notchNoticeSymbol {
        case "waveform.path.ecg": return L("widget.health")
        case "sparkles": return L("widget.ai")
        case "music.note": return L("widget.music")
        case "note.text": return L("widget.note")
        case "moon.stars": return L("widget.prayer")
        case "timer", "eye", "wind", "drop": return L("settings.routines")
        case "calendar": return L("notch.content.calendar")
        default: return "Nova"
        }
    }
    private var noticeText: String {
        guard isPrivate else { return store.notchNotice ?? "" }
        return store.moments.current?.privateText ?? L("notch.privateNotice")
    }
    private var accessibilitySummary: String {
        if hasNotice && !isExpanded { return [noticeTitle, noticeText].joined(separator: ", ") }
        if isExpanded { return dropping ? L("shelf.dropHere") : tabName(currentTab) }
        let privacyText = [privacy.cameraActive ? L("privacy.camera") : nil, privacy.microphoneActive ? L("privacy.microphone") : nil]
        let parts = [NotchLive.compactSummary(store, activity: activity, isPrivate: isPrivate)] + privacyText
        let summary = parts.compactMap { $0 }.joined(separator: ", ")
        return summary.isEmpty ? L("surface.notch") : summary
    }

    private var controlContext: NotchControlContext {
        let interaction = interaction
        return NotchControlContext(keyboardActive: interaction.keyboardEntryActive, previewOnly: previewOnly,
                                   stillFrame: interaction.stillFrame,
                                   focusedModule: interaction.keyboardEntryActive ? interaction.requestedModule : nil,
                                   focusRequest: interaction.keyboardFocusRequest,
                                   actions: interaction.actions)
    }

    // MARK: Body

    var body: some View {
        surfaceStack
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("surface.notch"))
            .accessibilityValue(accessibilitySummary)
            .accessibilityAction(named: Text(L(isExpanded ? "notch.collapse" : "notch.expand"))) { setExpanded(!isExpanded) }
            .accessibilityActions {
                if hasNotice, store.moments.current?.action == .allowAccessibility {
                    Button(L("permission.allow")) { NotchDeviceHub.shared.requestHUDTrust() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Outside the centering frame: the shell's position animates with its size, so it grows
            // symmetrically from the camera instead of jumping to its new center.
            .animation(shellSpring, value: stage)
            .animation(sizeSpring, value: panelHeight)
            .animation(sizeSpring, value: panelWidth)
            .environment(\.locale, store.locale)
            .environment(\.colorScheme, .dark)
            .environment(\.widgetPalette, WidgetPalette(dark: true, matte: false))
            .environment(\.notchControls, controlContext)
            // Live marks (waveform, progress bars) hold still while the notch window shows nothing.
            .environment(\.ambientAnimation, ambientAnimation && interaction.surfaceVisible)
            .tint(store.sceneAppearance.accent.color)
            .onAppear {
                drawnStage = stage
                publishSurfaceSize()
            }
            .onChange(of: isExpanded) { _, expanded in
                expansionChanged(expanded)
                revealOverflowTab()
            }
            .onChange(of: panelHeight) { _, _ in publishSurfaceSize() }
            .onChange(of: panelWidth) { _, _ in publishSurfaceSize() }
            .onChange(of: placement) { _, new in placementChanged(new) }
            .onChange(of: currentTab, initial: true) { _, tab in
                interaction.shownTab = tab
                revealOverflowTab()
            }
            .onChange(of: currentTab) { _, tab in
                if previewOnly, case .module(let module) = tab { interaction.previewModule = module }
                else if previewOnly { interaction.previewModule = nil }
            }
            .onChange(of: interaction.keyboardFocusRequest) { _, _ in
                guard interaction.keyboardEntryActive else { return }
                // A requested tab opens and its content takes focus (the clipboard list).
                if let module = interaction.requestedModule, tabs.contains(.module(module)) {
                    userPickedTab = false
                    withAnimation(contentSpring) { selectedTab = .module(module) }
                    focusedControl = nil
                    return
                }
                focusOpenTab()
            }
            .onChange(of: interaction.keyboardEntryActive) { _, active in
                if !active { focusedControl = nil }
            }
            .onChange(of: stage) { _, new in
                drawnStage = new
                publishSurfaceSize()
                if new == .open, !previewOnly { store.recordNotchEngagement(opened: true) }
            }
            .onChange(of: systemDemand, initial: true) { _, demand in interaction.setSystemDemand(demand) }
            .onChange(of: store.moments.current?.id) { _, moment in
                // Keyed on the moment, so a repeated identical notice peeks again.
                interaction.noticeDismissed = false
                // Volume and brightness steps are direct feedback already; no haptic per step.
                // A new track is passive, too.
                if moment != nil, !NotchPeekRow.showsHUD(store), store.moments.current?.kind != .music,
                   !store.document.routines.quietHours.contains(Date()) {
                    haptic(.levelChange)
                }
                publishSurfaceSize()
            }
            .task(id: pulseClockNeeded && interaction.surfaceVisible) {
                guard pulseClockNeeded, interaction.surfaceVisible else { return }
                // Wakes only when the pulse starts or ends, or the final stretch begins.
                while !Task.isCancelled {
                    let now = Date()
                    pulseNow = now
                    let next = NotchLive.routineSalience(store, now: now)?.nextWingsChange(preferences.routineWings)
                    let wait = next.map { min(NotchRoutineSalience.pulseInterval, max(0.05, $0.timeIntervalSince(now) + 0.02)) } ?? 1
                    try? await Task.sleep(for: .seconds(wait))
                }
            }
            .task(id: interaction.hovered) {
                guard interaction.hovered else { interaction.hoverMatured = false; return }
                // The default hover action only peeks; the full panel opens on click.
                guard preferences.hoverAction == .open else { return }
                try? await Task.sleep(for: .milliseconds(NotchMetrics.peekMatureMilliseconds))
                guard !Task.isCancelled, interaction.hovered else { return }
                withAnimation(sizeSpring) { interaction.hoverMatured = true }
            }
            .task(id: NoticeTimerKey(moment: store.moments.current?.id, open: isExpanded)) {
                // A notification moment peeks briefly, then folds back to the wings. In an open panel it
                // stays as a header strip; its time starts once the panel closes.
                guard store.moments.current != nil, !previewOnly, !isExpanded else { return }
                try? await Task.sleep(for: .seconds(NotchMetrics.noticePeekSeconds))
                guard !Task.isCancelled, !interaction.hovered else { return }
                withAnimation(sizeSpring) { interaction.noticeDismissed = true }
            }
            .onDisappear {
                interaction.hovered = false; interaction.pinned = false; interaction.clickOpened = false
                onExpansion(false)
            }
    }

    // MARK: Ambient

    /// The open panel glows in its tab's colors, the peek row in its moment's; the wings stay plain black.
    private var ambient: NotchAmbient? {
        switch stage {
        case .open:
            guard !dropping else { return NotchAmbient([store.sceneAppearance.accent.color], strength: 0.24) }
            return NotchAmbientSource.panel(currentTab, store: store, isPrivate: isPrivate, enabled: visibleModules)
        case .peek:
            if let faceScan {
                let color: Color = faceScan == .recognized ? .green : faceScan == .failed ? .red : .white
                return NotchAmbient([color], strength: faceScan == .scanning ? 0.12 : 0.28)
            }
            return NotchAmbientSource.peek(store: store, activity: activity, isPrivate: isPrivate, notice: hasNotice,
                                           pausedMusic: pausedMusicPeek)
        case .compact: return nil
        }
    }
    /// The slow drift runs only while the full panel is open and on screen, never in stills.
    private var ambientDrift: Bool {
        isExpanded && interaction.surfaceVisible && !interaction.stillFrame
            && AnimationGate(environment: ambientAnimation, reduceMotion: reduceMotion).allowed
    }

    /// The panel, and under it a floating dock when the user chose one: a separate capsule in the same
    /// transparent window, so the pointer regions and timers treat it as part of the panel.
    private var surfaceStack: some View {
        VStack(spacing: CGFloat(NotchDockMetrics.floatingGap)) {
            interactiveSurface
            if isExpanded && placement == .floatingDock {
                floatingDock
                    .foregroundStyle(.white)
                    .transition(stagedTransition(2))
            }
        }
        .onChange(of: overflowRowShown) { _, _ in publishSurfaceSize() }
        .onChange(of: dockOverflow.hasOverflow) { _, has in
            // With nothing behind "more" the row is gone, so a stale open flag never widens the wheel area.
            if !has { interaction.dockOverflowOpen = false } else { revealOverflowTab() }
        }
    }

    private func placementChanged(_ new: NotchTabBarPlacement) {
        // The row belongs to the floating dock alone.
        if new != .floatingDock, !interaction.stillFrame { interaction.dockOverflowOpen = false }
        publishSurfaceSize()
        revealOverflowTab()
    }

    private var interactiveSurface: some View {
        panelLayout
            .foregroundStyle(.white)
            .frame(width: panelWidth, height: panelHeight, alignment: .top)
            .overlay(alignment: .bottom) {
                // Pinned to the panel's bottom edge, so it rides the height spring while tab content changes.
                if isExpanded && placement == .bottomDock {
                    tabDock(floating: false)
                        .foregroundStyle(.white)
                        .padding(.bottom, CGFloat(NotchDockMetrics.bottomInset))
                        .frame(width: expandedWidth)
                        .transition(stagedTransition(2))
                }
            }
            .background {
                NotchAmbientBackground(shape: panelShape, ambient: ambient,
                                       blackTop: isPeek ? peekBand : (bandHeight > 0 ? bandHeight : CGFloat(size.idleHeight)),
                                       ramp: isPeek ? 24 : 52, drift: ambientDrift)
            }
            .compositingGroup()
            .clipShape(panelShape)
            .contentShape(panelShape)
            .background {
                // Depth only while open; the collapsed envelope stays flush with the hardware.
                panelShape.fill(.black)
                    .shadow(color: .black.opacity(isExpanded ? 0.5 : 0), radius: 22, y: 12)
                    .accessibilityHidden(true)
            }
            .onHover { hovering in
                guard previewOnly else { return }
                withAnimation(sizeSpring) {
                    if !hovering { interaction.suppressHoverUntilExit = false }
                    if !interaction.suppressHoverUntilExit { interaction.hovered = hovering }
                }
            }
            .onTapGesture { handleClick() }
            .onChange(of: interaction.collapseRequest) { _, _ in setExpanded(false) }
            .onChange(of: interaction.swipeRequest) { _, _ in handleSwipe(interaction.swipeDirection) }
            .onChange(of: interaction.tabNumberRequest) { _, _ in selectTab(number: interaction.tabNumber) }
    }

    private var panelLayout: some View {
        ZStack(alignment: .top) {
            if isExpanded {
                VStack(spacing: 0) {
                    header.frame(height: headerHeight)
                        .transition(stagedTransition(0))
                    if noticeStrip {
                        noticeStripRow
                            .frame(height: NotchMetrics.noticeStripHeight, alignment: .top)
                            .transition(stagedTransition(0))
                    }
                    bodyContents
                        .padding(.horizontal, NotchMetrics.expandedEar + NotchMetrics.contentInset - 4)
                        .padding(.top, 4)
                        .padding(.bottom, placement == .bottomDock ? 8 : 16)
                        .fixedSize(horizontal: false, vertical: true)
                        .background {
                            GeometryReader { proxy in
                                Color.clear.preference(key: NotchBodyHeightKey.self, value: proxy.size.height)
                            }.accessibilityHidden(true)
                        }
                        .onPreferenceChange(NotchBodyHeightKey.self) { height in
                            updateMeasuredBodyHeight(height)
                        }
                }
                .frame(width: expandedWidth)
                .transition(stagedTransition(1))
            } else if isPeek {
                VStack(spacing: 0) {
                    Color.clear.frame(height: peekBand).accessibilityHidden(true)
                    if let faceScan {
                        FaceNotchRow(state: faceScan)
                    } else {
                        NotchPeekRow(store: store, activity: activity, isPrivate: isPrivate,
                                     notice: hasNotice ? (store.notchNoticeSymbol, noticeTitle, noticeText) : nil,
                                     pausedMusic: pausedMusicPeek, namespace: morph, stacked: stackedPeek)
                    }
                }
                .frame(width: peekWidth)
                .transition(stagedTransition(0))
            } else if compactVisible {
                compactRow
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.8)).animation(NovaMotion.reveal(0)),
                        removal: .opacity.animation(NovaMotion.exit)))
            }
        }
        .animation(contentSpring, value: stage)
        .animation(contentSpring, value: faceScan)
        .animation(contentSpring, value: activity)
        .animation(contentSpring, value: privacyDotCount)
    }

    /// A prayer moment goes to the prayer tab, where it can be marked.
    private func openPrayerFromStrip() {
        if let key = store.moments.current?.key, key == NotchMoment.Key.prayer || key == AppStore.prayerUnmarkedKey,
           tabs.contains(.module(.prayer)) { selectTab(.module(.prayer), userPicked: false) }
    }

    /// The visible moment in an open panel: one line under the header, with a close button.
    private var noticeStripRow: some View {
        NotchMomentLine(store: store, isPrivate: isPrivate, notice: (store.notchNoticeSymbol, noticeTitle, noticeText),
                        lead: 22, dismiss: { withAnimation(contentSpring) { store.moments.dismissCurrent() } })
            .padding(.leading, 6).padding(.trailing, 4)
            .frame(height: 32)
            .background(Color.white.opacity(0.08), in: Capsule())
            .contentShape(Capsule())
            .onTapGesture(perform: openPrayerFromStrip)
            .accessibilityAction(named: Text(L("notch.content.prayer"))) { openPrayerFromStrip() }
            .padding(.horizontal, NotchMetrics.expandedEar + NotchMetrics.contentInset - 4)
    }

    // MARK: Compact

    private var compactRow: some View {
        HStack(spacing: 0) {
            NotchCompactWing(store: store, activity: activity, leading: true, isPrivate: isPrivate, height: compactRowHeight, namespace: morph)
                .frame(width: drawnWingWidth, alignment: .leading)
            Color.clear.frame(width: max(cameraGap, 8)).accessibilityHidden(true)
            NotchCompactWing(store: store, activity: activity, leading: false, isPrivate: isPrivate, height: compactRowHeight, namespace: morph)
                .frame(width: drawnWingWidth, alignment: .trailing)
        }
        .padding(.horizontal, NotchMetrics.compactEar)
        .frame(height: compactRowHeight)
        .accessibilityHidden(true)
    }

    // MARK: Expanded header

    private var header: some View {
        HStack(spacing: 0) {
            Group {
                if placement == .header { tabStrip } else { Color.clear.accessibilityHidden(true) }
            }
            .frame(width: headerHalf, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                tabTitle
                if !previewOnly, NovaLock.shared.isEnabled {
                    // Locked: authenticate to show private content. Unlocked: one click locks Nova again.
                    let unlocked = NovaLock.shared.isUnlocked
                    headerButton(unlocked ? "lock.open" : NovaLock.shared.method.symbol, L(unlocked ? "lock.lockNow" : "lock.unlock"),
                                 highlighted: !unlocked, control: .lock) { toggleLock() }
                        .disabled(NovaLock.shared.isAuthenticating)
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
                if preferences.hideSensitiveData || privacyShortcutKept {
                    // Hidden details are on purpose; one click shows them again (and hides them back).
                    let hidden = preferences.hideSensitiveData
                    headerButton(hidden ? "eye.slash" : "eye", L(hidden ? "notch.showDetails" : "notch.hideSensitiveData"),
                                 highlighted: hidden, control: .privacy) { toggleSensitiveData() }
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
                headerButton(interaction.pinned ? "pin.fill" : "pin", L(interaction.pinned ? "notch.unpin" : "notch.pin"),
                             highlighted: interaction.pinned, control: .pin) { togglePinned() }
                headerButton("chevron.up", L("notch.collapse"), highlighted: false, control: .collapse) { setExpanded(false) }
            }
            .frame(width: headerHalf, alignment: .trailing)
        }
        .padding(.horizontal, NotchMetrics.expandedEar + NotchMetrics.contentInset - 4)
        .padding(.top, bandHeight > 0 ? 0 : 4)
    }

    /// Every tab as an icon in one row beside the camera, nothing hidden: click, swipe, wheel or keys switch.
    /// Only when even the smallest slots do not fit does the row slide to keep the active tab in view.
    @ViewBuilder private var tabStrip: some View {
        if tabs.count > 1 {
            let layout = tabStripLayout
            let shift = CGFloat(layout.shift(activeIndex: tabCarousel.activeIndex, count: tabs.count, width: Double(headerHalf)))
            let overflow = CGFloat(tabs.count) * CGFloat(layout.slot) - headerHalf
            HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { tab in tabButton(tab, slot: CGFloat(layout.slot)) }
            }
            .padding(.vertical, 3)
            .fixedSize()
            .offset(x: -shift)
            .animation(contentSpring, value: shift)
            .frame(width: headerHalf, height: 32, alignment: .leading)
            .clipped()
            .contentShape(Rectangle())
            .mask { tabFadeMask(leading: shift > 0.5, trailing: layout.scrolls && shift < overflow - 0.5) }
            .onHover { inside in if !inside { hoveredTab = nil } }
        } else if let tab = tabs.first {
            Label(tabName(tab), systemImage: tabSymbol(tab))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.7))
                .lineLimit(1)
        }
    }

    /// The active tab's name just past the camera; a hovered icon previews its own name, dimmed.
    @ViewBuilder private var tabTitle: some View {
        if tabs.count > 1 {
            // A floating dock names the hovered icon in its own tooltip, so the title stays on the open tab.
            let previewing = placement == .floatingDock ? false
                : hoveredTab.map { $0 != currentTab && tabs.contains($0) } ?? false
            let shown = previewing ? hoveredTab ?? currentTab : currentTab
            Text(tabShortName(shown))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(previewing ? 0.5 : 0.92))
                .lineLimit(1)
                .contentTransition(.opacity)
                .animation(contentSpring, value: shown)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 2)
                .accessibilityHidden(true)
        } else {
            Spacer(minLength: 0)
        }
    }

    /// Edges fade only where a crowded row continues out of view.
    private func tabFadeMask(leading: Bool, trailing: Bool) -> some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(leading ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 18)
            Color.black
            LinearGradient(colors: [.black, .black.opacity(trailing ? 0 : 1)], startPoint: .leading, endPoint: .trailing)
                .frame(width: 18)
        }
    }

    private func tabButton(_ tab: NotchTab, slot: CGFloat, dock: Bool = false, floating: Bool = false) -> some View {
        let selected = currentTab == tab
        let hovered = shownHoveredTab == tab
        return Button { selectTab(tab) } label: {
            Image(systemName: tabSymbol(tab))
                .font(.system(size: floating ? 16 : dock ? 14 : 13, weight: floating ? .medium : .semibold))
                .foregroundStyle(Color.white.opacity(selected ? 1 : hovered ? 0.9 : floating ? 0.62 : dock ? 0.55 : 0.5))
                .frame(width: max(20, slot - (dock ? 4 : 2)), height: dock ? 30 : 26)
                .background {
                    if selected {
                        selectionPill(floating: floating)
                    } else if hovered {
                        Capsule(style: .continuous).fill(Color.white.opacity(floating ? 0.08 : 0.07))
                    }
                }
                .overlay(alignment: .topTrailing) { tabBadge(tab, dock: dock) }
                .frame(width: slot)
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .onHover { inside in
            if inside { hoveredTab = tab } else if hoveredTab == tab { hoveredTab = nil }
        }
        .focusable(interaction.keyboardEntryActive)
        .focused($focusedControl, equals: .tab(tab))
        .onKeyPress(.space) {
            guard interaction.keyboardEntryActive else { return .ignored }
            selectTab(tab); return .handled
        }
        .onKeyPress(.leftArrow) { stepTabFromKeyboard(-1) }
        .onKeyPress(.rightArrow) { stepTabFromKeyboard(1) }
        .accessibilityLabel(tabName(tab))
        .accessibilityAddTraits(selected ? .isSelected : [])
        // A floating dock shows the name in its own bubble; the system tooltip would repeat it.
        .help(floating ? "" : tabName(tab))
    }

    /// The selected tab's lighter pill; one per panel, so it slides between icons (and the dock's rows).
    private func selectionPill(floating: Bool) -> some View {
        Capsule(style: .continuous)
            .fill(Color.white.opacity(contrast == .increased ? 0.3 : floating ? 0.2 : 0.16))
            .matchedGeometryEffect(id: "tab-selection", in: tabSelection)
    }

    // MARK: Floating dock

    private static let floatingPadding: CGFloat = 4
    private static let tooltipHeight: CGFloat = 22

    /// Roomy slots, shrinking only when a narrow screen cannot fit the capsule's nine.
    private var floatingSlot: CGFloat {
        let slots = CGFloat(max(1, dockOverflow.capsuleSlots))
        let fair = (dockMaxWidth - 2 * Self.floatingPadding) / slots
        return min(CGFloat(NotchTabStripLayout.dockMaxSlot), max(CGFloat(NotchTabStripLayout.minSlot), fair.rounded(.down)))
    }

    /// The NotchPop-style dock below the panel: a dark translucent capsule of icons, the selected one on a
    /// lighter pill, a round close button beside it, the hovered icon's name in a bubble above. Past nine
    /// tabs the last slot is "more", which reveals the rest (by the user's order) in a second row.
    private var floatingDock: some View {
        let dock = dockOverflow
        let slot = floatingSlot
        let primary = dock.primary.map { tabs[$0] }
        let extra = dock.overflow.map { tabs[$0] }
        let activeIndex = tabs.firstIndex(of: currentTab) ?? 0
        return VStack(spacing: CGFloat(NotchDockMetrics.overflowRowGap)) {
            HStack(spacing: 0) {
                ForEach(primary, id: \.self) { tab in tabButton(tab, slot: slot, dock: true, floating: true) }
                if dock.hasOverflow {
                    moreTabsButton(slot: slot, holdsSelection: dock.isOverflow(activeIndex) && !overflowRowShown, extra: extra)
                }
            }
            .padding(.horizontal, Self.floatingPadding)
            .frame(height: dockBar)
            .background { dockBackground(Capsule(style: .continuous), floating: true) }
            .overlay(alignment: .trailing) {
                dockCloseButton(floating: true)
                    .offset(x: dockBar + Self.dockCloseGap)
            }
            .overlay(alignment: .top) { dockTooltip(slot: slot, overflowRow: false) }
            .zIndex(1)
            if overflowRowShown {
                HStack(spacing: 0) {
                    ForEach(extra, id: \.self) { tab in tabButton(tab, slot: slot, dock: true, floating: true) }
                }
                .padding(.horizontal, Self.floatingPadding)
                .frame(height: dockBar)
                .background { dockBackground(Capsule(style: .continuous), floating: true) }
                .overlay(alignment: .bottom) { dockTooltip(slot: slot, overflowRow: true) }
                .transition(reduceMotion ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.92, anchor: .top)).combined(with: .offset(y: -8)))
            }
        }
        .onHover { inside in if !inside { hoveredTab = nil } }
        .animation(contentSpring, value: overflowRowShown)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("notch.tabBar"))
    }

    /// The hovered icon's short name in a small bubble centered on that icon: above the capsule, or below
    /// the overflow row for its icons, so it never covers the other row.
    @ViewBuilder private func dockTooltip(slot: CGFloat, overflowRow: Bool) -> some View {
        let dock = dockOverflow
        if let tab = shownHoveredTab, let index = tabs.firstIndex(of: tab), dock.isOverflow(index) == overflowRow {
            let row = dock.isOverflow(index) ? (index - dock.overflow.lowerBound, dock.overflow.count) : (index, dock.capsuleSlots)
            Text(tabShortName(tab))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.95))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(height: Self.tooltipHeight)
                .background { dockBackground(Capsule(style: .continuous), floating: true) }
                // Aligned to the row's edge, then moved out by its own height and a small gap.
                .offset(x: (CGFloat(row.0) + 0.5 - CGFloat(row.1) / 2) * slot,
                        y: (overflowRow ? 1 : -1) * (Self.tooltipHeight + 6))
                .id(tab)
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The capsule's last slot past nine tabs: shows or hides the second row. It carries the selection
    /// pill while the open tab waits in a hidden row, and an alert dot for any tab behind it.
    private func moreTabsButton(slot: CGFloat, holdsSelection: Bool, extra: [NotchTab]) -> some View {
        let open = overflowRowShown
        let alert = extra.lazy.compactMap(tabAlert).first
        return Button(action: toggleDockOverflow) {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.white.opacity(holdsSelection || open ? 1 : 0.62))
                .frame(width: max(20, slot - 4), height: 30)
                .background {
                    if holdsSelection {
                        selectionPill(floating: true)
                    } else if open {
                        Capsule(style: .continuous).fill(Color.white.opacity(0.1))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let alert {
                        Circle().fill(alert).frame(width: 6, height: 6).offset(x: -5, y: 4).accessibilityHidden(true)
                    }
                }
                .frame(width: slot)
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .onHover { inside in if inside { hoveredTab = nil } }
        .focusable(interaction.keyboardEntryActive)
        .focused($focusedControl, equals: .moreTabs)
        .onKeyPress(.space) {
            guard interaction.keyboardEntryActive else { return .ignored }
            toggleDockOverflow(); return .handled
        }
        .onKeyPress(.leftArrow) { stepTabFromKeyboard(-1) }
        .onKeyPress(.rightArrow) { stepTabFromKeyboard(1) }
        .accessibilityLabel(L("notch.moreTabs"))
        .accessibilityValue(open ? L("notch.moreTabs.shown") : "")
        .accessibilityAddTraits(holdsSelection ? .isSelected : [])
    }

    private func toggleDockOverflow() {
        withAnimation(contentSpring) { interaction.dockOverflowOpen.toggle() }
    }

    // MARK: Tab dock

    private static let dockCloseGap: CGFloat = 8
    private var dockBar: CGFloat { CGFloat(NotchDockMetrics.barHeight) }
    /// The widest the icon capsule may grow: the panel's content width less the close button beside it.
    private var dockMaxWidth: CGFloat {
        expandedWidth - 2 * (NotchMetrics.expandedEar + NotchMetrics.contentInset) - 2 * (dockBar + Self.dockCloseGap) - 8
    }

    /// Every tab as an icon in a centered capsule, the close button beside it (NotchPop-style dock).
    /// Inside the panel it sits on a faint tint of the black; floating, it is its own black capsule.
    private func tabDock(floating: Bool) -> some View {
        let layout = NotchTabStripLayout(count: tabs.count, width: Double(dockMaxWidth), maxSlot: NotchTabStripLayout.dockMaxSlot)
        let slot = CGFloat(layout.slot)
        let rowWidth = min(dockMaxWidth, CGFloat(tabs.count) * slot)
        let shift = CGFloat(layout.shift(activeIndex: tabCarousel.activeIndex, count: tabs.count, width: Double(dockMaxWidth)))
        let overflow = CGFloat(tabs.count) * slot - rowWidth
        return HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { tab in tabButton(tab, slot: slot, dock: true) }
        }
        .fixedSize()
        .offset(x: -shift)
        .animation(contentSpring, value: shift)
        .frame(width: rowWidth, height: dockBar, alignment: .leading)
        .clipped()
        .mask { tabFadeMask(leading: shift > 0.5, trailing: layout.scrolls && shift < overflow - 0.5) }
        .padding(.horizontal, 4)
        .contentShape(Capsule(style: .continuous))
        .background { dockBackground(Capsule(style: .continuous), floating: floating) }
        .onHover { inside in if !inside { hoveredTab = nil } }
        .overlay(alignment: .trailing) {
            dockCloseButton(floating: floating)
                .offset(x: dockBar + Self.dockCloseGap)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("notch.tabBar"))
    }

    @ViewBuilder private func dockBackground(_ shape: some InsettableShape, floating: Bool) -> some View {
        if floating {
            // Dark and slightly see-through over the desktop; opaque when transparency is reduced.
            let solid = contrast == .increased
                || NovaTransparencyStyle.reduced(system: reduceTransparency, preview: reduceTransparencyPreview)
            shape.fill(Color.black.opacity(solid ? 1 : 0.84))
                .overlay {
                    shape.fill(LinearGradient(colors: [Color.white.opacity(solid ? 0 : 0.07), .clear],
                                              startPoint: .top, endPoint: .bottom))
                }
                .overlay {
                    shape.strokeBorder(Color.white.opacity(contrast == .increased ? 0.34 : 0.16), lineWidth: contrast == .increased ? 1 : 0.5)
                }
                .shadow(color: .black.opacity(0.32), radius: 12, y: 6)
                .accessibilityHidden(true)
        } else {
            shape.fill(Color.white.opacity(contrast == .increased ? 0.12 : 0.065))
                .overlay { shape.strokeBorder(Color.white.opacity(contrast == .increased ? 0.24 : 0.06), lineWidth: 1) }
                .accessibilityHidden(true)
        }
    }

    private func dockCloseButton(floating: Bool) -> some View {
        Button { setExpanded(false) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.7))
                .frame(width: dockBar, height: dockBar)
                .background { dockBackground(Circle(), floating: floating) }
                .contentShape(Circle())
        }
        .buttonStyle(NotchControlStyle(shape: .circle))
        .focusable(interaction.keyboardEntryActive)
        .focused($focusedControl, equals: .dockClose)
        .onKeyPress(.space) {
            guard interaction.keyboardEntryActive else { return .ignored }
            setExpanded(false); return .handled
        }
        .help(L("notch.collapse"))
        // The header's collapse button stays the one VoiceOver control for this; the dock's twin is pointer-only.
        .accessibilityHidden(true)
    }

    private func stepTabFromKeyboard(_ direction: Int) -> KeyPress.Result {
        guard interaction.keyboardEntryActive, !interaction.typingClaimed else { return .ignored }
        if let index = tabCarousel.index(after: direction) { selectTab(tabs[index]) }
        return .handled
    }

    private func tabAlert(_ tab: NotchTab) -> Color? {
        switch tab {
        case .module(.health): NotchLive.healthDown(store) ? NotchLive.alertRed : nil
        case .module(.ai): NotchLive.agentAwaiting(store) ? NotchLive.awaitingYellow : nil
        // A to-do whose reminder time has passed.
        case .module(.todo): TodoStore.shared.list.items.contains { TodoReminderPlanner.isOverdue($0, now: store.now) } ? .orange : nil
        default: nil
        }
    }

    @ViewBuilder private func tabBadge(_ tab: NotchTab, dock: Bool = false) -> some View {
        if let alert = tabAlert(tab) {
            Circle().fill(alert).frame(width: 6, height: 6).offset(x: dock ? -5 : -3, y: dock ? 4 : 3).accessibilityHidden(true)
        }
    }

    private func headerButton(_ symbol: String, _ label: String, highlighted: Bool, control: KeyboardControl,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(highlighted ? Color.white : Color.white.opacity(0.5))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .focusable(interaction.keyboardEntryActive)
        .focused($focusedControl, equals: control)
        .onKeyPress(.space) {
            guard interaction.keyboardEntryActive else { return .ignored }
            action(); return .handled
        }
        .accessibilityLabel(label)
        .help(label)
    }

    // MARK: Expanded body

    /// Old and new tab content overlap while they cross; the panel height then follows the new one.
    private var bodyContents: some View {
        ZStack(alignment: .top) {
            NotchSwipeLean(interaction: interaction, canPrevious: tabCarousel.index(after: -1) != nil,
                           canNext: tabCarousel.index(after: 1) != nil, enabled: !reduceMotion && !dropping) {
                tabContents
            }
            .id(dropping ? "drop" : contentIdentity)
            .transition(tabTransition)
        }
        .animation(contentSpring, value: contentIdentity)
        .animation(contentSpring, value: dropping)
    }

    @ViewBuilder private var tabContents: some View {
        Group {
            if dropping {
                NotchDropZone(onShelf: { urls in
                    guard !previewOnly else { return }
                    ShelfStore.shared.add(urls)
                    // Show what was dropped; the panel then folds after the idle timeout.
                    selectedTab = .module(.shelf)
                    userPickedTab = false
                    interaction.clickOpened = true
                    interaction.fileDragActive = false
                }, onAirDrop: { urls in
                    guard !previewOnly else { return }
                    interaction.fileDragActive = false
                    ShelfStore.airDrop(urls)
                })
            } else {
                switch currentTab {
                case .overview:
                    NotchOverview(store: store, enabled: visibleModules, isPrivate: isPrivate) { selectTab(.module($0)) }
                case .module(let module):
                    NotchModuleView(store: store, module: module, isPrivate: isPrivate)
                }
            }
        }
    }

    // MARK: Actions

    private func selectTab(_ tab: NotchTab, userPicked: Bool = true) {
        if let from = tabs.firstIndex(of: currentTab), let to = tabs.firstIndex(of: tab) {
            tabEdge = to >= from ? .trailing : .leading
        }
        userPickedTab = userPicked
        withAnimation(contentSpring) {
            selectedTab = tab
        }
        // A tab behind "more" shows its row (onChange of the tab); its icon takes focus once it exists.
        revealOverflowTab()
        if interaction.keyboardEntryActive { focusOpenTab() }
    }

    /// Whether the open tab waits behind the floating dock's "more" button.
    private var currentTabInOverflow: Bool {
        guard placement == .floatingDock, let index = tabs.firstIndex(of: currentTab) else { return false }
        return dockOverflow.isOverflow(index)
    }

    /// Every way a tab behind "more" opens (keys, swipe, moment, restored memory, prayer click, hot key,
    /// shelf drop) shows its row. Stills keep the row as the gallery set it.
    private func revealOverflowTab() {
        guard isExpanded, !interaction.stillFrame, currentTabInOverflow, !interaction.dockOverflowOpen else { return }
        withAnimation(contentSpring) { interaction.dockOverflowOpen = true }
    }

    /// Keyboard focus on the open tab's icon, or on "more" while that icon waits in a closed row. Set on
    /// the next run loop, so an icon in a row inserted this pass exists before it is focused.
    private func focusOpenTab() {
        DispatchQueue.main.async {
            guard interaction.keyboardEntryActive else { return }
            focusedControl = currentTabInOverflow && !overflowRowShown ? .moreTabs : .tab(currentTab)
        }
    }

    private func expansionChanged(_ expanded: Bool) {
        if expanded {
            restoreTabOnOpen()
        } else {
            if !previewOnly {
                // Only a tab the user picked is remembered; the automatic one stays automatic.
                let picked = userPickedTab ? selectedTab.flatMap { tabs.contains($0) ? $0 : nil } : nil
                interaction.tabMemory.panelClosed(on: picked, at: Date())
                selectedTab = nil
                userPickedTab = false
            }
            hoveredTab = nil
            if !previewOnly || !interaction.stillFrame { interaction.dockOverflowOpen = false }
            interaction.measuredBodyHeight = 0
            privacyShortcutKept = false
        }
        publishSurfaceSize()
    }

    private func selectTab(number: Int) {
        guard isExpanded, let index = tabCarousel.index(number: number) else { return }
        selectTab(tabs[index])
    }

    /// An opening panel: an explicitly requested tab (prayer click, hot key, drop) stays; otherwise a moment
    /// asking for action opens its tab, then a tab picked within the memory window, else the automatic tab.
    private func restoreTabOnOpen() {
        guard !previewOnly, selectedTab == nil else { return }
        let restored = interaction.tabMemory.tabToOpen(now: Date(), windowMinutes: preferences.tabMemoryMinutes,
                                                       available: tabs, attention: attentionTab)
        guard let restored else { return }
        // A remembered pick stays the user's; a moment's tab does not.
        let fromAttention = attentionTab.map { tabs.contains($0) } == true
        userPickedTab = !fromAttention
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { selectedTab = restored }
    }

    /// The visible moment's tab when it asks for action: a prayer to mark, an agent awaiting approval.
    private var attentionTab: NotchTab? {
        guard hasNotice, let moment = store.moments.current else { return nil }
        if let key = moment.key, key == NotchMoment.Key.prayer || key == AppStore.prayerUnmarkedKey { return .module(.prayer) }
        if moment.kind == .ai, NotchLive.agentAwaiting(store) { return .module(.ai) }
        return nil
    }

    /// A click on the closed or peeking notch follows the chosen click action. Once the panel is open
    /// (hover, click or pin), clicks belong to its content; only the pin button pins.
    private func handleClick() {
        guard !interaction.pinned, stage != .open else { return }
        guard !previewOnly else { setExpanded(true); return }
        if hasNotice, store.moments.current?.action == .allowAccessibility {
            NotchDeviceHub.shared.requestHUDTrust()
            return
        }
        let action = preferences.clickAction
        if action == .playPause, stage != .open, store.music.status == .ready,
           let snapshot = store.music.snapshot, snapshot.canControl {
            store.music.control(.playPause)
            haptic(.generic)
            return
        }
        // A prayer moment opens straight onto the prayer tab, where it can be marked.
        if let key = store.moments.current?.key, key == NotchMoment.Key.prayer || key == AppStore.prayerUnmarkedKey,
           tabs.contains(.module(.prayer)) { selectedTab = .module(.prayer); userPickedTab = false }
        withAnimation(sizeSpring) {
            if action == .pin { interaction.pinned = true } else { interaction.clickOpened = true }
        }
        publishSurfaceSize()
    }

    /// Open panel: always the next or previous tab, on every tab (music included).
    /// Closed wings or the peek row showing music: the next or previous track.
    private func handleSwipe(_ direction: Int) {
        guard preferences.gesturesEnabled, !interaction.swipeFromWheel || stage == .open else { return }
        switch NotchSwipeTarget.resolve(open: stage == .open, peekShowsNotice: hasNotice,
                                        musicActivity: activity.primary == .music || (stage == .peek && pausedMusicPeek)) {
        case .tab:
            guard let index = tabCarousel.index(after: direction) else { return }
            selectTab(tabs[index])
            haptic(.alignment)
        case .track:
            // One track per stroke; the wheel never skips tracks.
            guard interaction.swipeStrokeStep == 1, !interaction.swipeFromWheel else { return }
            guard !previewOnly, store.music.status == .ready, store.music.snapshot?.canControl == true else { return }
            store.music.control(direction > 0 ? .next : .previous)
            haptic(.alignment)
        case nil:
            break
        }
    }

    private func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        guard !previewOnly, preferences.hapticsEnabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    private func toggleLock() {
        let lock = NovaLock.shared
        if lock.isUnlocked {
            withAnimation(contentSpring) { lock.lock() }
            haptic(.generic)
        } else {
            Task {
                if await lock.unlock() { haptic(.levelChange) }
            }
        }
    }

    private func toggleSensitiveData() {
        var notch = store.document.notch
        notch.hideSensitiveData.toggle()
        privacyShortcutKept = true
        withAnimation(contentSpring) { store.setNotchPreferences(notch) }
        haptic(.generic)
    }

    /// Pinning makes the panel sticky; unpinning hands it back to the idle timeout.
    private func togglePinned() {
        withAnimation(sizeSpring) {
            if interaction.pinned {
                interaction.pinned = false
                interaction.clickOpened = !previewOnly
            } else {
                interaction.pinned = true
            }
        }
        onExpansion(isExpanded)
    }

    private func setExpanded(_ value: Bool) {
        withAnimation(sizeSpring) {
            interaction.pinned = value
            if !value {
                interaction.clickOpened = false
                interaction.hovered = false; interaction.suppressHoverUntilExit = true
                interaction.noticeDismissed = store.notchNotice != nil
            }
        }
        // Closing on purpose with a held moment on its strip means it was seen; the queue moves on.
        if !value, store.moments.current != nil, !NotchPeekRow.showsHUD(store) { store.moments.dismissCurrent() }
        if !value { interaction.measuredBodyHeight = 0 }
        publishSurfaceSize()
    }

    private func updateMeasuredBodyHeight(_ height: CGFloat) {
        guard isExpanded, height.isFinite, height > 0 else { return }
        let rounded = ceil(height)
        guard abs(interaction.measuredBodyHeight - rounded) >= 1 else { return }
        interaction.measuredBodyHeight = rounded
        publishSurfaceSize()
    }

    private func publishSurfaceSize() {
        // A floating dock counts as drawn surface: hit-testing, hover exit and the settings preview include it.
        interaction.surfaceHeight = panelHeight + floatingDockExtent
        interaction.surfaceWidth = panelWidth
        onExpansion(isExpanded)
    }

    private func tabName(_ tab: NotchTab) -> String {
        switch tab {
        case .overview: L("notch.overview")
        case .module(let module): L("notch.content." + module.rawValue)
        }
    }

    /// The active tab's name in the carousel; long module names use their short widget name.
    private func tabShortName(_ tab: NotchTab) -> String {
        switch tab {
        case .module(.ai): L("widget.ai")
        default: tabName(tab)
        }
    }

    private func tabSymbol(_ tab: NotchTab) -> String {
        switch tab {
        case .overview: "square.grid.2x2"
        case .module(let module): NotchLive.symbol(module)
        }
    }
}

/// Panel commands for contents; one stable object per panel so the control context compares equal
/// across body passes.
@MainActor final class NotchControlActions {
    /// Closes the panel (after the clipboard puts an item on the pasteboard).
    var collapse: () -> Void = {}
    /// Gives focus back to the app that was in front before keyboard entry, if any.
    var returnFocus: () -> Void = {}
    /// Keyboard focus for this panel (not the selected display's) on the given tab.
    var focusKeyboard: (NotchContent?) -> Void = { _ in }
    /// A type-to-filter view says while it takes typed keys (see `NotchInteraction.typingClaimed`).
    var claimTyping: (Bool) -> Void = { _ in }
}

struct NotchControlContext: Equatable {
    var keyboardActive = false
    var previewOnly = false
    /// A still render (gallery): entrances draw their final state.
    var stillFrame = false
    /// The module an explicit keyboard command opened; it takes focus on every `focusRequest`.
    var focusedModule: NotchContent?
    var focusRequest = 0
    var actions: NotchControlActions?

    static func == (lhs: NotchControlContext, rhs: NotchControlContext) -> Bool {
        lhs.keyboardActive == rhs.keyboardActive && lhs.previewOnly == rhs.previewOnly && lhs.stillFrame == rhs.stillFrame
            && lhs.focusedModule == rhs.focusedModule && lhs.focusRequest == rhs.focusRequest && lhs.actions === rhs.actions
    }
}

private struct NotchControlContextKey: EnvironmentKey {
    static let defaultValue = NotchControlContext()
}

extension EnvironmentValues {
    var notchControls: NotchControlContext {
        get { self[NotchControlContextKey.self] }
        set { self[NotchControlContextKey.self] = newValue }
    }
}

/// Local, event-driven feedback: no timers, repeating effects, or offscreen work.
struct NotchControlStyle: ButtonStyle {
    enum HoverShape { case rounded, capsule, circle }
    var shape: HoverShape = .rounded
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        NotchControlBody(configuration: configuration, shape: shape, reduceMotion: reduceMotion, isEnabled: isEnabled)
    }

    private struct NotchControlBody: View {
        let configuration: ButtonStyle.Configuration
        let shape: HoverShape
        let reduceMotion: Bool
        let isEnabled: Bool
        @State private var hovered = false

        var body: some View {
            configuration.label
                .background { hover }
                .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
                .scaleEffect(!reduceMotion && configuration.isPressed ? 0.92 : 1)
                .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
                .animation(reduceMotion ? nil : .smooth(duration: 0.16), value: hovered)
                .onHover { hovered = $0 }
        }

        @ViewBuilder private var hover: some View {
            let fill = Color.white.opacity(isEnabled && hovered ? 0.09 : 0)
            switch shape {
            case .rounded: RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fill)
            case .capsule: Capsule(style: .continuous).fill(fill)
            case .circle: Circle().fill(fill)
            }
        }
    }
}

/// Blur, scale and fade driven by one value so a transition can stage them together.
private struct NotchContentReveal: ViewModifier {
    var progress: Double
    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .scaleEffect(0.94 + 0.06 * progress, anchor: .top)
            .blur(radius: 6 * (1 - progress))
    }
}

/// The notice fold-back timer restarts for each moment and whenever the panel opens or closes.
private struct NoticeTimerKey: Equatable {
    var moment: UUID?
    var open: Bool
}

/// Tab content leans with the fingers during a two-finger swipe (less at either end) and springs back.
/// Only this view reads the per-event preview, so the rest of the panel does not redraw while it moves.
private struct NotchSwipeLean<Content: View>: View {
    let interaction: NotchInteraction
    let canPrevious: Bool
    let canNext: Bool
    let enabled: Bool
    @ViewBuilder let content: Content

    var body: some View {
        let preview = enabled ? interaction.swipePreview : 0
        let reach: CGFloat = (preview > 0 ? canNext : canPrevious) ? 16 : 5
        content
            .offset(x: -preview * reach)
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: preview == 0)
    }
}
