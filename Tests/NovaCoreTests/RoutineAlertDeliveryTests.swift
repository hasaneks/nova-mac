import CoreGraphics
import Foundation
import Testing
import NovaCore

@Test func sessionWaitsWhileTypingThenShowsAnyway() {
    func decide(idle: TimeInterval, waited: TimeInterval, typing: Bool = true) -> RoutineAlertDecision {
        RoutineAlertGate.decide(style: .session, secondsSinceKeyDown: idle, waited: waited,
                                frontmostFullScreen: false, deferWhileTyping: typing, deferInFullScreen: true)
    }
    #expect(decide(idle: 1, waited: 0) == .wait)
    #expect(decide(idle: 4.9, waited: 55) == .wait)
    #expect(decide(idle: 1, waited: 60) == .deliver(.session))
    #expect(decide(idle: 5, waited: 0) == .deliver(.session))
    #expect(decide(idle: 1, waited: 0, typing: false) == .deliver(.session))
    #expect(decide(idle: .nan, waited: 0) == .deliver(.session))
    #expect(decide(idle: 1, waited: .infinity) == .deliver(.session))
}

@Test func fullScreenTurnsSessionIntoNotch() {
    #expect(RoutineAlertGate.decide(style: .session, secondsSinceKeyDown: 1, waited: 0, frontmostFullScreen: true,
                                    deferWhileTyping: true, deferInFullScreen: true) == .deliver(.notch))
    #expect(RoutineAlertGate.decide(style: .session, secondsSinceKeyDown: 30, waited: 0, frontmostFullScreen: true,
                                    deferWhileTyping: true, deferInFullScreen: false) == .deliver(.session))
}

@Test func onlySessionsDefer() {
    for style in [RoutineAlertStyle.card, .notch, .notification, .silent] {
        #expect(RoutineAlertGate.decide(style: style, secondsSinceKeyDown: 0, waited: 0, frontmostFullScreen: true,
                                        deferWhileTyping: true, deferInFullScreen: true) == .deliver(style))
    }
}

@Test func alertSurfacePerNotice() {
    #expect(RoutineAlertGate.surface(for: .eyeRest, style: .session) == .session)
    #expect(RoutineAlertGate.surface(for: .waterReminder, style: .session) == .session)
    #expect(RoutineAlertGate.surface(for: .pomodoroShortBreak, style: .session) == .session)
    #expect(RoutineAlertGate.surface(for: .pomodoroWork, style: .session) == .card)
    #expect(RoutineAlertGate.surface(for: .breathingCompleted, style: .session) == .none)
    // A finished notch countdown is a card, never a break session.
    #expect(RoutineAlertGate.surface(for: .focusFinished, style: .session) == .card)
    #expect(RoutineNoticeKind.focusFinished.routine == .focus)
    #expect(RoutineAlertGate.surface(for: .waterReminder, style: .card) == .card)
    #expect(RoutineAlertGate.surface(for: .eyeRest, style: .notch) == .none)
    #expect(RoutineAlertGate.surface(for: .eyeRest, style: .silent) == .none)
}

@Test func deliveryChannelsFollowAlertStyle() {
    var preferences = RoutinePreferences()
    preferences.waterChannels = .init(notificationEnabled: false, notchEnabled: true, soundEnabled: true)
    preferences.setAlertStyle(.session, for: .water)
    #expect(preferences.deliveryChannels(for: .water) == .init(notificationEnabled: false, notchEnabled: false, soundEnabled: true))
    preferences.setAlertStyle(.notification, for: .water)
    #expect(preferences.deliveryChannels(for: .water) == .init(notificationEnabled: true, notchEnabled: false, soundEnabled: true))
    preferences.setAlertStyle(.silent, for: .water)
    #expect(preferences.deliveryChannels(for: .water) == .init(notificationEnabled: false, notchEnabled: false, soundEnabled: true))
    preferences.waterChannels = .init(notificationEnabled: true, notchEnabled: false, soundEnabled: false)
    preferences.setAlertStyle(.notch, for: .water)
    #expect(preferences.deliveryChannels(for: .water) == .init(notificationEnabled: true, notchEnabled: true, soundEnabled: false))
    #expect(preferences.deliveryChannels(for: .water, style: .silent).anyEnabled == false)
}

@Test func fullScreenWindowMatchesADisplay() {
    let screens = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: -200, width: 2560, height: 1440)]
    #expect(RoutineAlertGate.coversDisplay(windows: [CGRect(x: 1512, y: -200, width: 2560, height: 1440)], screens: screens))
    #expect(RoutineAlertGate.coversDisplay(windows: [CGRect(x: 0.5, y: 0, width: 1511.5, height: 982)], screens: screens))
    // A maximized window below the menu bar is not full screen.
    #expect(!RoutineAlertGate.coversDisplay(windows: [CGRect(x: 0, y: 37, width: 1512, height: 945)], screens: screens))
    #expect(!RoutineAlertGate.coversDisplay(windows: [], screens: screens))
    #expect(!RoutineAlertGate.coversDisplay(windows: [.zero], screens: [.zero]))
}

@Test func fullScreenWindowMatchesBelowTheNotch() {
    // Notched 14-inch display: full screen leaves the 32 pt camera strip empty.
    let notched = CGRect(x: 0, y: 0, width: 1512, height: 982)
    #expect(FullScreenWindowMatch.isFullScreen(windowBounds: CGRect(x: 0, y: 32, width: 1512, height: 950), screenFrame: notched, topInset: 32))
    #expect(FullScreenWindowMatch.isFullScreen(windowBounds: notched, screenFrame: notched, topInset: 32))
    #expect(!FullScreenWindowMatch.isFullScreen(windowBounds: CGRect(x: 0, y: 32, width: 1512, height: 900), screenFrame: notched, topInset: 32))
    // AppKit's bottom-left space keeps the window at the screen's bottom edge.
    #expect(FullScreenWindowMatch.isFullScreen(windowBounds: CGRect(x: 0, y: 0, width: 1512, height: 950), screenFrame: notched,
                                               topInset: 32, yAxisDown: false))
    // Without a notch only the whole frame counts.
    let plain = CGRect(x: 1512, y: -200, width: 2560, height: 1440)
    #expect(FullScreenWindowMatch.isFullScreen(windowBounds: plain, screenFrame: plain, topInset: 0))
    #expect(!FullScreenWindowMatch.isFullScreen(windowBounds: CGRect(x: 1512, y: -175, width: 2560, height: 1415), screenFrame: plain, topInset: 0))
    // Insets follow their screen in `coversDisplay`.
    let screens = [notched, plain]
    #expect(RoutineAlertGate.coversDisplay(windows: [CGRect(x: 0, y: 32, width: 1512, height: 950)], screens: screens, topInsets: [32, 0]))
    #expect(!RoutineAlertGate.coversDisplay(windows: [CGRect(x: 0, y: 32, width: 1512, height: 950)], screens: screens, topInsets: [0, 32]))
    #expect(!RoutineAlertGate.coversDisplay(windows: [CGRect(x: 1512, y: -168, width: 2560, height: 1408)], screens: screens, topInsets: [32, 0]))
}

@Test func focusTimerHasItsOwnAlwaysOnFamilyThatFollowsPomodoroStyle() throws {
    // Its own key: pending alerts, cards and notifications never collide with Pomodoro's.
    #expect(RoutineNoticeKind.focusFinished.routine != RoutineNoticeKind.pomodoroWork.routine)
    #expect(!RoutineKind.configurable.contains(.focus))
    #expect(Set(RoutineKind.configurable + [.focus]) == Set(RoutineKind.allCases))
    var preferences = RoutinePreferences()
    #expect(preferences.alertStyle(for: .focus) == .card)
    preferences.setAlertStyle(.notification, for: .pomodoro)
    preferences.pomodoroChannels = .init(notificationEnabled: false, notchEnabled: false, soundEnabled: true)
    #expect(preferences.alertStyle(for: .focus) == .notification)
    #expect(preferences.deliveryChannels(for: .focus) == preferences.deliveryChannels(for: .pomodoro))
    #expect(preferences.deliveryChannels(for: .focus).soundEnabled)
    // A style stored for the focus timer wins and round-trips.
    preferences.setAlertStyle(.notch, for: .focus)
    #expect(preferences.alertStyle(for: .focus) == .notch)
    let decoded = try JSONDecoder().decode(RoutinePreferences.self, from: JSONEncoder().encode(preferences))
    #expect(decoded.alertStyle(for: .focus) == .notch && decoded.alertStyle(for: .pomodoro) == .notification)
    // Earlier documents gain no stored focus entry; it follows Pomodoro.
    let legacy = try JSONDecoder().decode(RoutinePreferences.self, from: Data("{}".utf8))
    #expect(legacy.alertStyles["focus"] == nil && legacy.alertStyle(for: .focus) == legacy.alertStyle(for: .pomodoro))
    // The notch timer is user-started and short: it keeps the wings in pulse mode like Pomodoro.
    let salience = NotchRoutineSalience(kind: .focus, remainingSeconds: 3_000, now: Date(timeIntervalSince1970: 1_000_100))
    #expect(salience.showsWings(.pulse))
    #expect(salience.nextWingsChange(.pulse) == nil)
}
