import Foundation

/// The welcome flow's live notch step. It remembers what the step itself turned on, so switching the notch
/// back off in that step undoes only that and never a display the user had added before.
public struct OnboardingNotchTrial: Equatable, Sendable {
    /// The display the step added as a top panel.
    public private(set) var addedDisplayID: String?
    /// The notch was off before the step turned it on.
    public private(set) var enabledNotch = false

    public init() {}

    /// A panel already shows on the display: a camera housing, or a top panel the user turned on.
    public static func panelShows(on display: DisplayInfo, preferences: NotchPreferences) -> Bool {
        display.notchHeight > 0 || preferences.additionalDisplayIDs.contains(display.id)
    }

    /// Turns the notch on; `display` is the screen the welcome window is on, given only after the user agreed
    /// to show the top panel there.
    public mutating func turnOn(notchEnabled: inout Bool, preferences: inout NotchPreferences, showOn display: DisplayInfo?) {
        if !notchEnabled { notchEnabled = true; enabledNotch = true }
        guard let display, !display.id.isEmpty, display.id.count <= 200,
              !Self.panelShows(on: display, preferences: preferences) else { return }
        preferences.additionalDisplayIDs = (preferences.additionalDisplayIDs + [display.id]).sorted()
        addedDisplayID = display.id
    }

    /// Undoes what `turnOn` changed.
    public mutating func turnOff(notchEnabled: inout Bool, preferences: inout NotchPreferences) {
        if let addedDisplayID { preferences.additionalDisplayIDs.removeAll { $0 == addedDisplayID } }
        if enabledNotch { notchEnabled = false }
        addedDisplayID = nil; enabledNotch = false
    }
}

/// What the user has done with a live notch since the welcome flow asked (in memory only).
public struct NotchEngagement: Equatable, Sendable {
    public var hovered = false
    public var opened = false
    public init(hovered: Bool = false, opened: Bool = false) { self.hovered = hovered; self.opened = opened }
    public mutating func record(hovered: Bool = false, opened: Bool = false) {
        // Opening always passes the pointer over the notch.
        if hovered || opened { self.hovered = true }
        if opened { self.opened = true }
    }
}
