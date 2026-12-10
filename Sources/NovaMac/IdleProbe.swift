import AppKit
import SwiftUI
import Synchronization

/// Debug render counter for continuously animated views; a no-op in release builds.
enum RenderProbe {
    #if DEBUG
    private static let counts = Mutex<[String: Int]>([:])
    #endif

    @inline(__always) static func tick(_ key: StaticString) {
        #if DEBUG
        counts.withLock { $0["\(key)", default: 0] += 1 }
        #endif
    }

    #if DEBUG
    static func reset() { counts.withLock { $0.removeAll() } }
    static func snapshot() -> [String: Int] { counts.withLock { $0 } }
    #endif
}

#if DEBUG
/// Debug-only idle check: `Nova --idle-probe` hosts the collapsed notch (music playing), the default desktop
/// widgets plus weather and music, and the Studio standby page in off-screen windows that are never visible,
/// then counts render passes for five seconds. Nothing should redraw while no pixel of them is visible.
@MainActor enum IdleProbe {
    static var requested: Bool { CommandLine.arguments.contains("--idle-probe") }

    static func run() {
        Task { @MainActor in
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("NovaIdleProbe-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let store = AppStore(repository: DocumentRepository(url: scratch.appendingPathComponent("layouts.json")))
            store.document.preferences.notchEnabled = true
            ShelfStore.shared = ShelfStore(url: scratch.appendingPathComponent("shelf.json"))
            WeatherGallery.prepare(store)
            store.addWidget(.weather)
            store.addWidget(.music)
            var standby = store.document.standby
            standby.rotationSeconds = 5
            store.document.standby = standby
            guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { exit(1) }

            var windows: [(name: String, window: NSWindow)] = []
            let notch = NotchPanel(store: store, screen: screen)
            windows.append(("notch", notch))
            let displayID = store.selectedDisplayID
            for widget in store.layout(for: displayID).widgets {
                let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 340), styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
                panel.isReleasedWhenClosed = false
                panel.contentView = ProbeHostingView(key: "layout.desktop.\(widget.kind.rawValue)",
                                                     rootView: DesktopWidgetRoot(store: store, displayID: displayID, widgetID: widget.id))
                windows.append(("desktop.\(widget.kind.rawValue)", panel))
            }
            let studio = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            studio.isReleasedWhenClosed = false
            studio.contentView = ProbeHostingView(key: "layout.studio.standby", rootView: StudioView(store: store, initialSurface: .standby))
            windows.append(("studio.standby", studio))
            // Never on a display: the window server reports them occluded, like a covered or minimized window.
            for (index, entry) in windows.enumerated() {
                entry.window.setFrameOrigin(NSPoint(x: -30000 - Double(index) * 1600, y: -30000))
                entry.window.orderFrontRegardless()
            }
            @MainActor func playing() {
                store.music.galleryFixture(MusicSnapshot(title: "Probe", artist: "Nova", album: "", isPlaying: true, artworkData: nil,
                                                         artworkURL: nil, position: 10, duration: 200), artwork: nil)
            }
            playing()
            try? await Task.sleep(for: .milliseconds(1500))
            // Presentation demand reconfigures the real music source, which resets the fixture; set it again.
            playing()
            try? await Task.sleep(for: .milliseconds(500))
            for entry in windows {
                print("IDLE window \(entry.name) occlusionVisible=\(entry.window.occlusionState.contains(.visible))")
            }
            RenderProbe.reset()
            let seconds = Double(ProcessInfo.processInfo.environment["NOVA_PROBE_SECONDS"] ?? "") ?? 5
            // Per-second totals tell a one-off settle from a steady animation.
            var previous = 0
            var perSecond: [Int] = []
            for _ in 0..<Int(seconds.rounded(.up)) {
                try? await Task.sleep(for: .seconds(1))
                let now = RenderProbe.snapshot().values.reduce(0, +)
                perSecond.append(now - previous)
                previous = now
            }
            print("IDLE per-second \(perSecond.map(String.init).joined(separator: " "))")
            let counts = RenderProbe.snapshot()
            var total = 0
            for (key, value) in counts.sorted(by: { $0.key < $1.key }) {
                total += value
                print(String(format: "IDLE %@ %d passes (%.1f/s)", key, value, Double(value) / seconds))
            }
            print(String(format: "IDLE total %d passes (%.1f/s) over %.0f s", total, Double(total) / seconds, seconds))
            windows.forEach { $0.window.close() }
            store.stopProviders()
            try? FileManager.default.removeItem(at: scratch)
            exit(0)
        }
    }
}

/// Counts every SwiftUI render pass of its root (each one runs through `layout()`).
private final class ProbeHostingView<Content: View>: NSHostingView<Content> {
    private var key = ""
    convenience init(key: String, rootView: Content) {
        self.init(rootView: rootView)
        self.key = key
    }
    override func layout() {
        if !key.isEmpty { RenderProbe.count(key) }
        super.layout()
    }
}

extension RenderProbe {
    static func count(_ key: String) { counts.withLock { $0[key, default: 0] += 1 } }
}
#endif
