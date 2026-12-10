import AppKit
import SwiftUI

/// Attach once to the root of a Studio, Settings, or Ambient window.
///
/// This reports backdrop demand, not unobscured pixels: `NSWindow.isVisible`
/// intentionally retains a covered window's wallpaper for a quick return.
/// Hidden, minimized, closed, and detached windows do not retain a backdrop.
/// Callbacks are deduplicated and deferred until after SwiftUI's view update.
@MainActor
struct NovaBackdropWindowVisibility: NSViewRepresentable {
    var onVisibility: (Bool) -> Void

    func makeNSView(context: Context) -> VisibilityNSView {
        let view = VisibilityNSView()
        view.start(onVisibility: onVisibility)
        return view
    }

    func updateNSView(_ view: VisibilityNSView, context: Context) {
        view.update(onVisibility: onVisibility)
    }

    static func dismantleNSView(_ view: VisibilityNSView, coordinator: ()) {
        view.stop()
    }

    @MainActor
    final class VisibilityNSView: NSView {
        private weak var observedWindow: NSWindow?
        private var observers: BackdropVisibilityObservers?
        private var active = false
        private var closing = false
        private var minimizing = false
        private var generation: UInt64 = 0
        private var reportTask: Task<Void, Never>?
        /// Order state seen by the last `didUpdate`; that notification fires on every event-loop pass,
        /// so it only reports when the window was ordered in or out since.
        private var sampledOrder: Bool?
        private let delivery = BackdropVisibilityDelivery()

        // A background reader must never intercept controls or canvas gestures.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func start(onVisibility: @escaping (Bool) -> Void) {
            delivery.onVisibility = onVisibility
            guard !active else { return }
            active = true
            observeWindow()
        }

        func update(onVisibility: @escaping (Bool) -> Void) {
            delivery.onVisibility = onVisibility
        }

        func stop() {
            active = false
            generation &+= 1
            reportTask?.cancel()
            reportTask = nil
            observers = nil
            observedWindow = nil
            closing = false
            minimizing = false
            // Delivery outlives the reader for this one deferred release, so a
            // dismantled/deallocated NSView cannot strand its consumer in store.
            delivery.schedule(false)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observeWindow()
        }

        override func viewDidHide() {
            super.viewDidHide()
            scheduleReport()
        }

        override func viewDidUnhide() {
            super.viewDidUnhide()
            scheduleReport()
        }

        private func observeWindow() {
            generation &+= 1
            reportTask?.cancel()
            reportTask = nil
            delivery.invalidate()
            observers = nil
            observedWindow = window
            closing = false
            minimizing = false
            sampledOrder = nil
            guard active, let window else {
                delivery.schedule(false)
                return
            }

            let observerGeneration = generation
            let center = NotificationCenter.default
            let tokens = [
                NSWindow.willCloseNotification,
                NSWindow.willMiniaturizeNotification,
                NSWindow.didMiniaturizeNotification,
                NSWindow.didDeminiaturizeNotification,
                NSWindow.didChangeOcclusionStateNotification,
                NSWindow.didBecomeKeyNotification,
                NSWindow.didBecomeMainNotification
            ].map { name in
                center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, self.active, self.generation == observerGeneration else { return }
                        self.windowChanged(name)
                    }
                }
            } + [center.addObserver(forName: NSWindow.didUpdateNotification, object: window, queue: .main) { [weak self] _ in
                // Synchronous and allocation-free: most passes change nothing.
                MainActor.assumeIsolated {
                    guard let self, self.active, self.generation == observerGeneration,
                          let window = self.observedWindow else { return }
                    let ordered = window.isVisible
                    guard ordered != self.sampledOrder else { return }
                    self.sampledOrder = ordered
                    self.windowChanged(NSWindow.didUpdateNotification)
                }
            }] + [NSApplication.didHideNotification, NSApplication.didUnhideNotification].map { name in
                center.addObserver(forName: name, object: NSApplication.shared, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, self.active, self.generation == observerGeneration else { return }
                        self.scheduleReport()
                    }
                }
            }
            observers = BackdropVisibilityObservers(center: center, tokens: tokens)
            scheduleReport()
        }

        private func windowChanged(_ name: Notification.Name) {
            switch name {
            case NSWindow.willCloseNotification:
                closing = true
            case NSWindow.willMiniaturizeNotification, NSWindow.didMiniaturizeNotification:
                minimizing = true
            case NSWindow.didDeminiaturizeNotification:
                minimizing = false
                closing = false
            case NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification:
                closing = false
            case NSWindow.didChangeOcclusionStateNotification:
                // An ordered-in closed window may be restored without taking key.
                if observedWindow?.occlusionState.contains(.visible) == true {
                    closing = false
                }
            default:
                break
            }
            scheduleReport()
        }

        private func scheduleReport() {
            guard active else { return }
            reportTask?.cancel()
            delivery.invalidate()
            let reportGeneration = generation
            reportTask = Task { @MainActor [weak self] in
                guard !Task.isCancelled, let self, self.active,
                      self.generation == reportGeneration else { return }
                self.reportTask = nil
                guard let window = self.observedWindow, self.window === window else {
                    self.delivery.schedule(false)
                    return
                }
                if !window.isVisible { self.closing = false }
                // Occlusion is a refresh signal, not a cache-release condition.
                // didUpdate also samples orderOut/orderFront using public state;
                // AppKit exposes no documented order-on/off notification.
                self.delivery.schedule(window.isVisible && !window.isMiniaturized
                    && !self.closing && !self.minimizing
                    && !NSApplication.shared.isHidden && !self.isHiddenOrHasHiddenAncestor)
            }
        }
    }
}

/// Owns notification tokens without retaining the observed window or NSView.
private final class BackdropVisibilityObservers {
    private let center: NotificationCenter
    private let tokens: [NSObjectProtocol]

    init(center: NotificationCenter, tokens: [NSObjectProtocol]) {
        self.center = center
        self.tokens = tokens
    }

    deinit { tokens.forEach { center.removeObserver($0) } }
}

/// Keeping this delivery state alive until the queued callback finishes also
/// guarantees that dismantling can release demand after its NSView disappears.
@MainActor
private final class BackdropVisibilityDelivery {
    var onVisibility: ((Bool) -> Void)?
    private var last: Bool?
    private var generation: UInt64 = 0
    private var task: Task<Void, Never>?

    func invalidate() {
        generation &+= 1
        task?.cancel()
        task = nil
    }

    func schedule(_ visible: Bool) {
        invalidate()
        guard last != visible else { return }
        let reportGeneration = generation
        task = Task { @MainActor [self] in
            guard !Task.isCancelled, generation == reportGeneration else { return }
            task = nil
            guard last != visible else { return }
            last = visible
            onVisibility?(visible)
        }
    }
}
