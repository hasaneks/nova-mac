import CoreGraphics
import Foundation
import Testing
import NovaCore

private let housing = DisplayInfo(id: "builtin", name: "Built-in", width: 1512, height: 982, notchWidth: 185, notchHeight: 32, isBuiltIn: true)
private let external = DisplayInfo(id: "ext", name: "Studio Display", width: 2560, height: 1440)

@Test func notchTrialOnAHousingAddsNoDisplay() {
    var enabled = false, preferences = NotchPreferences(), trial = OnboardingNotchTrial()
    trial.turnOn(notchEnabled: &enabled, preferences: &preferences, showOn: housing)
    #expect(enabled)
    #expect(preferences.additionalDisplayIDs.isEmpty)
    #expect(trial.addedDisplayID == nil)
    trial.turnOff(notchEnabled: &enabled, preferences: &preferences)
    #expect(!enabled)
}

@Test func notchTrialAddsAndUndoesOnlyItsOwnDisplay() {
    #expect(!OnboardingNotchTrial.panelShows(on: external, preferences: NotchPreferences()))
    var enabled = false, preferences = NotchPreferences(additionalDisplayIDs: ["other"]), trial = OnboardingNotchTrial()
    trial.turnOn(notchEnabled: &enabled, preferences: &preferences, showOn: external)
    #expect(preferences.additionalDisplayIDs == ["ext", "other"])
    #expect(OnboardingNotchTrial.panelShows(on: external, preferences: preferences))
    trial.turnOff(notchEnabled: &enabled, preferences: &preferences)
    #expect(preferences.additionalDisplayIDs == ["other"])
    #expect(!enabled)
}

@Test func notchTrialKeepsWhatTheUserHadBefore() {
    var enabled = true, preferences = NotchPreferences(additionalDisplayIDs: ["ext"]), trial = OnboardingNotchTrial()
    trial.turnOn(notchEnabled: &enabled, preferences: &preferences, showOn: external)
    #expect(trial.addedDisplayID == nil && !trial.enabledNotch)
    trial.turnOff(notchEnabled: &enabled, preferences: &preferences)
    #expect(enabled)
    #expect(preferences.additionalDisplayIDs == ["ext"])
    // Without the user's go-ahead for this screen nothing is added.
    var fresh = OnboardingNotchTrial(), off = false, plain = NotchPreferences()
    fresh.turnOn(notchEnabled: &off, preferences: &plain, showOn: nil)
    #expect(off && plain.additionalDisplayIDs.isEmpty)
}

@Test func notchEngagementOpeningCountsAsHovering() {
    var engagement = NotchEngagement()
    engagement.record(opened: true)
    #expect(engagement == NotchEngagement(hovered: true, opened: true))
    var hover = NotchEngagement()
    hover.record(hovered: true)
    #expect(hover.hovered && !hover.opened)
}

@Test func widgetTourStaggersWithinAShortEntrance() {
    #expect(WidgetTourPlan.delay(index: 0, count: 5) == 0)
    #expect(WidgetTourPlan.delay(index: 2, count: 5) == 0.5)
    #expect(WidgetTourPlan.delay(index: 39, count: 40) <= WidgetTourPlan.maxTotal + 0.0001)
    let delays = (0..<12).map { WidgetTourPlan.delay(index: $0, count: 12) }
    #expect(delays == delays.sorted())
}

@Test func widgetTourBadgeStaysOnScreen() {
    let area = CGRect(x: 0, y: 0, width: 1440, height: 875)
    let size = CGSize(width: 160, height: 30)
    let below = WidgetTourPlan.badgeFrame(widget: CGRect(x: 600, y: 400, width: 200, height: 150), size: size, area: area)
    #expect(below.maxY <= 400 && below.midX == 700)
    // At the bottom edge the label moves above the widget.
    let above = WidgetTourPlan.badgeFrame(widget: CGRect(x: 600, y: 10, width: 200, height: 150), size: size, area: area)
    #expect(above.minY >= 160)
    // At a side it slides inside the screen.
    let side = WidgetTourPlan.badgeFrame(widget: CGRect(x: 1400, y: 400, width: 40, height: 40), size: size, area: area)
    #expect(area.contains(side))
    // A widget filling the screen keeps its label inside it.
    let full = WidgetTourPlan.badgeFrame(widget: area, size: size, area: area)
    #expect(area.contains(full))
}

@Test func onboardingHintsAreSeenOnceAndOldDocumentsHaveNone() throws {
    let old = try JSONDecoder().decode(OnboardingState.self, from: Data(#"{"completedVersion": 3}"#.utf8))
    #expect(old.seenHints.isEmpty)
    var state = old
    let first = state.markSeen(OnboardingState.Hint.notch)
    let again = state.markSeen(OnboardingState.Hint.notch)
    #expect(first && !again)
    #expect(state.hasSeen(OnboardingState.Hint.notch) && !state.hasSeen(OnboardingState.Hint.widget))
    let loaded = try JSONDecoder().decode(OnboardingState.self, from: JSONEncoder().encode(state))
    #expect(loaded == state)
    let messy = try JSONDecoder().decode(OnboardingState.self, from: Data(#"{"seenHints": ["notch", "", "notch", 4]}"#.utf8))
    // A malformed list from a newer build is dropped whole rather than failing the state.
    #expect(messy.seenHints.isEmpty)
    let repeated = try JSONDecoder().decode(OnboardingState.self, from: Data(#"{"seenHints": ["notch", "", "notch"]}"#.utf8))
    #expect(repeated.seenHints == ["notch"])
}
