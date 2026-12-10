import AppKit
import SwiftUI

/// Owns the welcome window. It opens on first launch (and once after a new welcome version) and
/// from Settings › General; closing it at any step counts as finished so it never nags.
@MainActor final class OnboardingController {
    static let shared = OnboardingController()
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    func showIfNeeded(store: AppStore) {
        guard store.document.onboarding.needsWelcome else { return }
        show(store: store)
    }

    func show(store: AppStore) {
        if let window { window.makeKeyAndOrderFront(nil); NSApp.activate(); return }
        let view = OnboardingView(store: store) { [weak self] in self?.close() }
            .environment(\.locale, store.locale)
        let hosting = NSHostingController(rootView: view)
        // The controller sizes the window itself (see `setCompact`).
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = L("onboarding.title")
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.setContentSize(Self.size)
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.center()
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated {
                // Closing with the red button is the same as skipping: the welcome does not come back on its own.
                if store.document.onboarding.needsWelcome {
                    store.document.onboarding.completedVersion = OnboardingState.current
                }
                let controller = OnboardingController.shared
                // A tour left open puts the widgets back on the desktop.
                WidgetCoachMarks.shared.hide()
                AppRuntime.shared.endWidgetTour()
                controller.compact = false
                controller.window = nil
                if let token = controller.closeObserver { NotificationCenter.default.removeObserver(token) }
                controller.closeObserver = nil
            }
        }
        self.window = window
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func close() { window?.close() }
    var isOpen: Bool { window != nil }

    static let size = NSSize(width: 760, height: 600)
    static let compactSize = NSSize(width: 760, height: 150)
    private var compact = false

    /// The display the welcome window is on.
    var display: DisplayInfo? { AppRuntime.shared.display(for: window?.screen ?? NSScreen.main) }

    /// The desktop tour shrinks the window to a bar at the bottom of its screen, above the lifted widgets,
    /// so the desktop stays visible; leaving the tour puts it back.
    func setCompact(_ value: Bool) {
        guard let window, value != compact, let screen = window.screen ?? NSScreen.main else { return }
        compact = value
        let area = screen.visibleFrame
        let size = value ? Self.compactSize : Self.size
        let origin = value ? CGPoint(x: area.midX - size.width / 2, y: area.minY + 24)
            : CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        window.level = value ? NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1) : .normal
        let frame = window.frameRect(forContentRect: CGRect(origin: origin, size: size))
        window.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}
