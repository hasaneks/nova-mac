import AppKit
import CoreGraphics

/// What the user is doing when an alert is due, read only through public API.
@MainActor enum RoutineAlertContext {
    /// Seconds since the last key press in this login session; reading it needs no permission.
    static func secondsSinceKeyDown() -> TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
    }

    /// Whether the frontmost app (not Nova) fills a display in full screen (a zoomed window under a visible
    /// menu bar does not count). Window metadata only; titles are never read.
    static func frontmostIsFullScreen() -> Bool {
        guard let pid = FullScreenProbe.frontmostOtherApp() else { return false }
        return FullScreenProbe.probe(pid: pid, screens: FullScreenProbe.screens()).fullScreen.contains(true)
    }
}
