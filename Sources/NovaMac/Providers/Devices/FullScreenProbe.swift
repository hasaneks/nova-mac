import AppKit
import CoreGraphics

/// Which displays an app fills in full screen, from the documented window list: bounds, layer, alpha and
/// owner PID only (no Screen Recording access; titles are never read). Safe to run off the main thread.
enum FullScreenProbe {
    /// A display in top-left global coordinates (as the window list reports bounds).
    struct Screen: Equatable, Sendable {
        let frame: CGRect
        /// `safeAreaInsets.top`: the camera housing on a notched display, otherwise 0.
        let topInset: CGFloat
    }

    struct Result: Equatable, Sendable {
        /// Per screen (same order as the input): the app is in full screen there.
        var fullScreen: [Bool]
        /// The app has a window sized like full screen under a visible menu bar (zoomed, tiled); a later
        /// change to real full screen may come without a Space or activation notification.
        var candidate: Bool
    }

    /// The displays, converted from AppKit's bottom-left space.
    @MainActor static func screens() -> [Screen] {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.map { screen in
            Screen(frame: CGRect(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY,
                                 width: screen.frame.width, height: screen.frame.height),
                   topInset: screen.safeAreaInsets.top)
        }
    }

    /// The frontmost app, unless it is Nova.
    @MainActor static func frontmostOtherApp() -> pid_t? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        return app.processIdentifier
    }

    static func probe(pid: pid_t, screens: [Screen]) -> Result {
        let none = Result(fullScreen: screens.map { _ in false }, candidate: false)
        guard !screens.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return none }
        let menuLayer = Int(CGWindowLevelForKey(.mainMenuWindow))
        var appWindows: [CGRect] = []
        var menuWindows: [MenuBarStrip.Window] = []
        for info in list {
            guard let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary) else { continue }
            if layer == menuLayer {
                let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
                menuWindows.append(MenuBarStrip.Window(layer: layer, bounds: bounds, alpha: alpha))
            } else if layer == 0, (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid {
                appWindows.append(bounds)
            }
        }
        guard !appWindows.isEmpty else { return none }
        var candidate = false
        let fullScreen = screens.map { screen in
            let barVisible = MenuBarStrip.isVisible(on: screen.frame, windows: menuWindows, menuLayer: menuLayer)
            return appWindows.contains { window in
                // Display-wide and nearly display-tall: a zoomed or tiled window that could still go full screen.
                if abs(window.width - screen.frame.width) <= 2, window.height >= screen.frame.height - 80,
                   screen.frame.intersects(window) { candidate = true }
                return FullScreenWindowMatch.isFullScreen(windowBounds: window, screenFrame: screen.frame, topInset: screen.topInset,
                                                          tolerance: 1, menuBarVisible: barVisible)
            }
        }
        return Result(fullScreen: fullScreen, candidate: candidate)
    }
}
