import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

/// The launcher's key-accepting panel. Non-activating: it takes typing without bringing Nova forward,
/// so the app the user was in stays active and gets focus back on close.
@MainActor final class LauncherPanel: NSPanel {
    var onDismiss: (() -> Void)?
    var onCommandReturn: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        hidesOnDeactivate = false
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        // One step above the notch panel, so the launcher reads as the notch opening.
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 9)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == UInt16(kVK_Escape) { onDismiss?(); return }
        super.sendEvent(event)
    }

    /// ⌘⏎ is a key equivalent, so it arrives here before the field sees it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, [UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter)].contains(event.keyCode),
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            onCommandReturn?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onDismiss?() }

    override func resignKey() {
        super.resignKey()
        onDismiss?()
    }
}

/// Owns the launcher hot key and panel. The hot key follows the notch preference; the panel is built on
/// first use and every source stops while it is closed.
@MainActor @Observable final class LauncherController {
    static let shared = LauncherController()
    /// The chosen shortcut could not be registered (another app owns it).
    private(set) var hotKeyUnavailable = false
    @ObservationIgnored private weak var store: AppStore?
    @ObservationIgnored private var panel: LauncherPanel?
    @ObservationIgnored private var model: LauncherModel?
    @ObservationIgnored private var registered: LauncherHotKey?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var screen: NSScreen?
    @ObservationIgnored private var sizeGeneration = 0
    @ObservationIgnored private var preferencesGeneration = 0
    static let width: CGFloat = 640

    var isOpen: Bool { panel?.isVisible == true }

    func start(store: AppStore) {
        guard !started else { return }
        started = true
        self.store = store
        applyHotKey()
        preferencesGeneration &+= 1
        observePreferences(generation: preferencesGeneration)
    }

    func stop() {
        started = false
        preferencesGeneration &+= 1
        sizeGeneration &+= 1
        GlobalHotKeys.shared.unregister(id: NovaHotKeyID.launcher)
        registered = nil
        dismiss()
    }

    func toggle() { isOpen ? dismiss() : open() }

    func open() {
        guard let store else { return }
        let model = self.model ?? LauncherModel(store: store)
        self.model = model
        let panel = self.panel ?? makePanel(model: model)
        self.panel = panel
        guard let screen = Self.targetScreen() else { return }
        model.prepareForOpen()
        let band = NotchGeometry(screen: screen).cutoutHeight
        let width = min(Self.width, screen.frame.width - 24)
        let hosting = NSHostingView(rootView: LauncherView(model: model, band: band, width: width))
        // The controller sizes the window from the model; the hosting view must not resize it.
        hosting.sizingOptions = []
        panel.contentView = hosting
        layout(panel, model: model, screen: screen)
        panel.makeKeyAndOrderFront(nil)
        self.screen = screen
        sizeGeneration &+= 1
        observeSize(panel: panel, model: model, generation: sizeGeneration)
    }

    func dismiss() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        model?.didClose()
    }

    private func makePanel(model: LauncherModel) -> LauncherPanel {
        let panel = LauncherPanel()
        panel.onDismiss = { [weak self] in self?.dismiss() }
        panel.onCommandReturn = { [weak model] in model?.activate(reveal: true) }
        model.onDismiss = { [weak self] in self?.dismiss() }
        return panel
    }

    /// The screen under the pointer, where the user is looking.
    private static func targetScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// Top-anchored at the cutout; the window is exactly the drawn surface plus its shadow, so clicks
    /// beside it reach the apps below.
    private func layout(_ panel: LauncherPanel, model: LauncherModel, screen: NSScreen) {
        let geometry = NotchGeometry(screen: screen)
        let width = min(Self.width, screen.frame.width - 24)
        let margin = LauncherView.shadowMargin
        let height = geometry.cutoutHeight + model.bodyHeight + margin
        let frame = NSRect(x: geometry.centerX - width / 2 - margin, y: screen.frame.maxY - height,
                           width: width + 2 * margin, height: height)
        panel.setFrame(frame, display: true)
        panel.contentView?.frame = NSRect(origin: .zero, size: frame.size)
    }

    /// One live chain per open: a newer open bumps the generation and older chains end at their next change.
    private func observeSize(panel: LauncherPanel, model: LauncherModel, generation: Int) {
        withObservationTracking {
            _ = model.items
        } onChange: {
            Task { @MainActor [weak self, weak panel, weak model] in
                guard let self, generation == self.sizeGeneration,
                      let panel, let model, let screen = self.screen, panel.isVisible else { return }
                self.layout(panel, model: model, screen: screen)
                self.observeSize(panel: panel, model: model, generation: generation)
            }
        }
    }

    // MARK: Hot key

    /// One live chain per start, ended by `stop()` or a later start.
    private func observePreferences(generation: Int) {
        guard let store else { return }
        withObservationTracking {
            _ = store.document.notch.launcherHotKey
        } onChange: {
            Task { @MainActor [weak self] in
                guard let self, self.started, generation == self.preferencesGeneration else { return }
                self.applyHotKey()
                self.observePreferences(generation: generation)
            }
        }
    }

    func applyHotKey() {
        guard let store else { return }
        let choice = store.document.notch.launcherHotKey
        guard choice != registered || hotKeyUnavailable else { return }
        GlobalHotKeys.shared.unregister(id: NovaHotKeyID.launcher)
        registered = choice
        guard let combination = choice.carbon else { hotKeyUnavailable = false; dismiss(); return }
        hotKeyUnavailable = !GlobalHotKeys.shared.register(id: NovaHotKeyID.launcher, keyCode: combination.keyCode,
                                                           modifiers: combination.modifiers) { LauncherController.shared.toggle() }
    }
}

extension LauncherHotKey {
    /// Carbon key code and modifier mask for `RegisterEventHotKey`.
    var carbon: (keyCode: UInt32, modifiers: UInt32)? {
        let space = UInt32(kVK_Space)
        switch self {
        case .optionSpace: return (space, UInt32(optionKey))
        case .commandShiftSpace: return (space, UInt32(cmdKey | shiftKey))
        case .off: return nil
        }
    }
}
