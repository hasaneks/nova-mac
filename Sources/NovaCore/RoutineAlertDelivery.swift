import Foundation
import CoreGraphics

/// What a due routine puts on screen once its alert style and the current context are known.
public enum RoutineAlertSurface: Equatable, Sendable {
    /// Blurred session on every display.
    case session
    /// Corner card.
    case card
    /// Nothing from the break presenter; notch, notification and sound follow the delivery channels.
    case none
}

/// Outcome of checking a due alert against what the user is doing right now.
public enum RoutineAlertDecision: Equatable, Sendable {
    /// Deliver now with this style (a session may fall back to the notch).
    case deliver(RoutineAlertStyle)
    /// Check again after `RoutineAlertGate.retryInterval`.
    case wait
}

public enum RoutineAlertGate {
    /// A key press this recent counts as typing.
    public static let typingWindow: TimeInterval = 5
    public static let retryInterval: TimeInterval = 5
    /// A session never waits longer than this for typing to stop.
    public static let maximumWait: TimeInterval = 60

    /// Only a session defers. Full screen wins over typing: the session becomes a notch notice right away.
    public static func decide(style: RoutineAlertStyle, secondsSinceKeyDown: TimeInterval, waited: TimeInterval,
                              frontmostFullScreen: Bool, deferWhileTyping: Bool, deferInFullScreen: Bool) -> RoutineAlertDecision {
        guard style == .session else { return .deliver(style) }
        if deferInFullScreen && frontmostFullScreen { return .deliver(.notch) }
        let typing = secondsSinceKeyDown.isFinite && secondsSinceKeyDown >= 0 && secondsSinceKeyDown < typingWindow
        if deferWhileTyping && typing && waited.isFinite && waited < maximumWait { return .wait }
        return .deliver(.session)
    }

    /// The presenter surface for a notice. A Pomodoro work start is never a session, and breathing
    /// completion ends its own session instead of opening a new one.
    public static func surface(for notice: RoutineNoticeKind, style: RoutineAlertStyle) -> RoutineAlertSurface {
        switch style {
        case .session:
            switch notice {
            case .eyeRest, .waterReminder, .pomodoroShortBreak, .pomodoroLongBreak: .session
            case .pomodoroWork, .focusFinished: .card
            case .breathingCompleted: .none
            }
        case .card: .card
        case .notch, .notification, .silent: .none
        }
    }

    /// True when one of the frontmost app's normal-level windows covers a whole display.
    /// Rectangles use top-left global coordinates (as `CGWindowListCopyWindowInfo` reports them);
    /// `topInsets[i]` is screen `i`'s `safeAreaInsets.top` (0 or missing without a notch).
    /// `menuBarVisible[i]` is true while screen `i` draws its menu bar (missing counts as hidden).
    public static func coversDisplay(windows: [CGRect], screens: [CGRect], topInsets: [CGFloat] = [],
                                     menuBarVisible: [Bool] = [], tolerance: CGFloat = 2) -> Bool {
        windows.contains { window in
            screens.indices.contains { index in
                FullScreenWindowMatch.isFullScreen(windowBounds: window, screenFrame: screens[index],
                    topInset: index < topInsets.count ? topInsets[index] : 0, tolerance: tolerance,
                    menuBarVisible: index < menuBarVisible.count && menuBarVisible[index])
            }
        }
    }
}

/// Whether a window fills a display the way a full-screen window does.
public enum FullScreenWindowMatch {
    /// A full-screen window covers the whole frame, or on a notched display only the part below the camera
    /// housing (the frame minus `topInset`, the screen's `safeAreaInsets.top`).
    /// `yAxisDown` is true for top-left global coordinates (CGWindow, CGDisplay) and false for AppKit's bottom-left space.
    /// `menuBarVisible`: the display still draws its menu bar (see `MenuBarStrip`). A full-screen Space hides it, so a
    /// window sized like full screen under a visible bar is a zoomed or tiled one and never counts.
    public static func isFullScreen(windowBounds window: CGRect, screenFrame screen: CGRect, topInset: CGFloat,
                                    yAxisDown: Bool = true, tolerance: CGFloat = 2, menuBarVisible: Bool = false) -> Bool {
        guard !menuBarVisible else { return false }
        guard screen.width > 0, screen.height > 0, window.width.isFinite, window.height.isFinite else { return false }
        if matches(window, screen, tolerance) { return true }
        guard topInset.isFinite, topInset > tolerance, topInset < screen.height else { return false }
        let belowNotch = yAxisDown
            ? CGRect(x: screen.minX, y: screen.minY + topInset, width: screen.width, height: screen.height - topInset)
            : CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: screen.height - topInset)
        return matches(window, belowNotch, tolerance)
    }

    private static func matches(_ a: CGRect, _ b: CGRect, _ tolerance: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }
}

extension RoutinePreferences {
    /// Channels actually used for a routine: the alert style picks the main surface, sound always follows its toggle,
    /// and an enabled notification channel stays an extra unless the style is silent.
    public func deliveryChannels(for routine: RoutineKind) -> RoutineReminderChannels {
        deliveryChannels(for: routine, style: alertStyle(for: routine))
    }

    public func deliveryChannels(for routine: RoutineKind, style: RoutineAlertStyle) -> RoutineReminderChannels {
        let configured = channels(for: routine)
        switch style {
        case .session, .card:
            return .init(notificationEnabled: configured.notificationEnabled, notchEnabled: false, soundEnabled: configured.soundEnabled)
        case .notch:
            return .init(notificationEnabled: configured.notificationEnabled, notchEnabled: true, soundEnabled: configured.soundEnabled)
        case .notification:
            return .init(notificationEnabled: true, notchEnabled: false, soundEnabled: configured.soundEnabled)
        case .silent:
            return .init(notificationEnabled: false, notchEnabled: false, soundEnabled: configured.soundEnabled)
        }
    }
}
