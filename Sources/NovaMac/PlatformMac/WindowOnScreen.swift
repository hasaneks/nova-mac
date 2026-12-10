import AppKit
import SwiftUI

private struct SurfaceOnScreenKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False while the hosting window shows no pixels: ordered out, minimized, on another Space,
    /// fully covered, or its app hidden. Time-driven content (slideshows, page timers) holds still.
    var surfaceOnScreen: Bool {
        get { self[SurfaceOnScreenKey.self] }
        set { self[SurfaceOnScreenKey.self] = newValue }
    }
}

private struct WidgetLivePreviewKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False for a widget drawn as a still preview (settings sheet, style gallery, Studio while editing):
    /// it shows what is already known but starts no polling of its own.
    var widgetLivePreview: Bool {
        get { self[WidgetLivePreviewKey.self] }
        set { self[WidgetLivePreviewKey.self] = newValue }
    }
}

/// Attach once at a window's root. Turns `ambientAnimation` and `surfaceOnScreen` off for the content
/// while the window is not visible, so continuous animation stops instead of rendering for nobody.
private struct NovaWindowOnScreenModifier: ViewModifier {
    @Environment(\.ambientAnimation) private var inheritedAmbient
    @Environment(\.surfaceOnScreen) private var inheritedOnScreen
    /// Starts off: the first report arrives once the window is ordered in.
    @State private var onScreen = false

    func body(content: Content) -> some View {
        content
            .environment(\.surfaceOnScreen, inheritedOnScreen && onScreen)
            .environment(\.ambientAnimation, inheritedAmbient && onScreen)
            .background {
                WindowOnScreenReader { visible in
                    if onScreen != visible { onScreen = visible }
                }
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            }
    }
}

extension View {
    func novaWindowOnScreen() -> some View { modifier(NovaWindowOnScreenModifier()) }
}

/// Reports the hosting window's visibility from public AppKit state: `occlusionState` (covered,
/// other Space, off every display), minimization and app hiding. Event-driven, no polling.
private struct WindowOnScreenReader: NSViewRepresentable {
    var onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) { view.onChange = onChange }

    static func dismantleNSView(_ view: ReaderView, coordinator: ()) { view.stop() }

    @MainActor final class ReaderView: NSView {
        var onChange: ((Bool) -> Void)?
        private var tokens: [NSObjectProtocol] = []
        private weak var observedWindow: NSWindow?
        private var last: Bool?
        private var pending: Task<Void, Never>?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observe(window)
        }

        func stop() {
            pending?.cancel(); pending = nil
            tokens.forEach { NotificationCenter.default.removeObserver($0) }
            tokens = []
            observedWindow = nil
            onChange = nil
        }

        private func observe(_ window: NSWindow?) {
            guard window !== observedWindow || tokens.isEmpty else { schedule(); return }
            tokens.forEach { NotificationCenter.default.removeObserver($0) }
            tokens = []
            observedWindow = window
            let center = NotificationCenter.default
            if let window {
                for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                             NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification] {
                    tokens.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                        let closing = note.name == NSWindow.willCloseNotification
                        MainActor.assumeIsolated { self?.schedule(closing: closing) }
                    })
                }
            }
            for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
                tokens.append(center.addObserver(forName: name, object: NSApplication.shared, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.schedule() }
                })
            }
            schedule()
        }

        /// Deferred past the current view update; repeated notifications collapse into one report.
        private func schedule(closing: Bool = false) {
            pending?.cancel()
            pending = Task { @MainActor [weak self] in
                guard !Task.isCancelled, let self else { return }
                self.pending = nil
                let window = self.observedWindow
                let visible = !closing && window.map { window in
                    window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
                } == true && !NSApplication.shared.isHidden
                guard self.last != visible else { return }
                self.last = visible
                self.onChange?(visible)
            }
        }
    }
}
