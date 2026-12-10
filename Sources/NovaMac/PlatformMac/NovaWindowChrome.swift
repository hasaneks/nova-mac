import AppKit
import SwiftUI

/// Edge-to-edge window chrome for Settings and Studio: transparent title bar, no title, no toolbar, traffic
/// lights over the sidebar. SwiftUI rebuilds a scene window's toolbar and title (navigation titles, scene
/// updates), which once left an opaque title strip over the page; the chrome is therefore re-applied whenever
/// the window updates, not only once when the view joins it.
struct NovaWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ChromeView() }
    func updateNSView(_ view: NSView, context: Context) { (view as? ChromeView)?.apply() }

    final class ChromeView: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
            guard let window else { return }
            apply()
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification,
                         NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.apply() }
                })
            }
            // SwiftUI may install its toolbar right after the first layout pass.
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }

        func apply() {
            guard let window, window.styleMask.contains(.titled) else { return }
            if !window.styleMask.contains(.fullSizeContentView) { window.styleMask.insert(.fullSizeContentView) }
            if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
            if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
            if window.toolbar != nil { window.toolbar = nil }
            if window.titlebarSeparatorStyle != .none { window.titlebarSeparatorStyle = .none }
            if window.isMovableByWindowBackground { window.isMovableByWindowBackground = false }
        }
    }
}

extension View {
    /// Transparent, title-less window chrome that stays that way (see `NovaWindowChrome`).
    func novaWindowChrome() -> some View {
        self
            .background(NovaWindowChrome())
            .toolbar(removing: .title)
            .toolbarBackground(.hidden, for: .windowToolbar)
    }
}
