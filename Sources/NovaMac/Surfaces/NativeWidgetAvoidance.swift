import AppKit
import CoreGraphics

/// Finds macOS's own desktop widgets and shows Nova's widgets beside them. The move is only where the panels
/// are drawn: the saved layout, undo history and Studio keep the user's own positions, and widgets return
/// once the macOS widget is gone.
///
/// macOS draws its widgets in Notification Center's windows, one level above Nova's panels, so an overlap hides
/// Nova's card. The documented window list gives each window's owner, layer and bounds (no Screen Recording
/// access, titles are never read); only Notification Center windows at the desktop widget level count.
@MainActor final class NativeWidgetAvoidance {
    private weak var store: AppStore?
    private let screens: ScreenManager
    private var timer: Timer?
    private var running = false
    private var lastInput: [String: [WidgetCollisionResolver.Box]] = [:]
    /// Display ID → widget ID → displaced top-left origin, normalized like `WidgetInstance.x/y`.
    private(set) var displaced: [String: [UUID: CGPoint]] = [:]
    /// Called when `displaced` changes, so the desktop panels move.
    var onChange: () -> Void = {}

    /// Window bounds include a few points of shadow around the visible widget.
    nonisolated private static let shadowInset: CGFloat = 5
    nonisolated private static let queue = DispatchQueue(label: "com.nova.mac.native-widgets", qos: .utility)

    init(store: AppStore, screens: ScreenManager) {
        self.store = store
        self.screens = screens
    }

    /// Checks every few seconds while the desktop shows widgets: macOS widgets move when the user edits them.
    func setActive(_ active: Bool) {
        if active, timer == nil {
            let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            check()
        } else if !active {
            timer?.invalidate(); timer = nil
            lastInput.removeAll()
            if !displaced.isEmpty { displaced.removeAll(); onChange() }
        }
    }

    func check() {
        guard !running, let store, store.document.preferences.desktopEnabled, !store.desktopEditing,
              store.document.preferences.avoidNativeWidgets else { return }
        running = true
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        Self.queue.async { [weak self] in
            let rects = Self.nativeWidgetRects(primaryHeight: primaryHeight)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.running = false
                    self.apply(rects)
                }
            }
        }
    }

    /// Native widget frames in AppKit (bottom-left) global coordinates.
    nonisolated private static func nativeWidgetRects(primaryHeight: CGFloat) -> [CGRect] {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").map(\.processIdentifier))
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return [] }
        // macOS widgets sit just above the desktop icons; Nova's panels one level lower.
        let widgetLayer = Int(CGWindowLevelForKey(.desktopIconWindow)) + 2
        var rects: [CGRect] = []
        for info in list {
            guard let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pids.contains(pid),
                  (info[kCGWindowLayer as String] as? NSNumber)?.intValue == widgetLayer,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary),
                  bounds.width >= 60, bounds.height >= 60 else { continue }
            let flipped = CGRect(x: bounds.minX, y: primaryHeight - bounds.maxY, width: bounds.width, height: bounds.height)
            rects.append(flipped.insetBy(dx: shadowInset, dy: shadowInset))
        }
        return rects
    }

    private func apply(_ rects: [CGRect]) {
        guard let store, !store.desktopEditing else { return }
        var changed = false
        for display in store.displays {
            guard let screen = screens.screen(for: display.id) else { continue }
            let area = screen.visibleFrame
            guard area.width > 0, area.height > 0 else { continue }
            let obstacles = rects.filter { $0.intersects(area) }.map { rect in
                WidgetCollisionResolver.Box(x: (rect.minX - area.minX) / area.width, y: (area.maxY - rect.maxY) / area.height,
                                            width: rect.width / area.width, height: rect.height / area.height)
            }
            let widgets = store.layout(for: display.id).widgets.filter { $0.kind.isAvailable(in: store.document.preferences) }
            let boxes = widgets.map { WidgetCollisionResolver.Box(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
            // Nothing changed since the last pass: the widgets were already placed around these.
            let input = obstacles + [WidgetCollisionResolver.Box(x: -1, y: -1, width: 0, height: 0)] + boxes
            guard input != lastInput[display.id] else { continue }
            lastInput[display.id] = input
            var origins: [UUID: CGPoint] = [:]
            if !obstacles.isEmpty {
                let moves = WidgetCollisionResolver.resolve(widgets: boxes, obstacles: obstacles, step: WidgetGrid.step)
                for (index, origin) in moves { origins[widgets[index].id] = CGPoint(x: origin.x, y: origin.y) }
            }
            if (displaced[display.id] ?? [:]) != origins {
                displaced[display.id] = origins.isEmpty ? nil : origins
                changed = true
            }
        }
        if changed { onChange() }
    }
}
