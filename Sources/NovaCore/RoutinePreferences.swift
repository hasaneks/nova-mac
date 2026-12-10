import Foundation

/// How a routine interrupts when it is due.
public enum RoutineAlertStyle: String, Codable, CaseIterable, Sendable {
    /// Blurred full-screen session on every display.
    case session
    /// Small card in the corner.
    case card
    /// Notch peek only.
    case notch
    /// System notification.
    case notification
    /// Timer only, no interruption.
    case silent

    public static func defaultStyle(for routine: RoutineKind) -> RoutineAlertStyle {
        switch routine {
        case .eye, .breathing: .session
        case .water: .notch
        case .pomodoro, .focus: .card
        }
    }
}

public struct RoutinePreferences: Codable, Equatable, Sendable {
    public var pomodoro: PomodoroConfiguration = .init()
    public var eyeIntervalMinutes: Int = 20
    public var eyeRestSeconds: Int = 20
    public var eyeSnoozeMinutes: Int = 5
    public var breathingInhaleSeconds: Int = 4
    public var breathingExhaleSeconds: Int = 6
    public var breathingDurationMinutes: Int = 2
    public var waterIntervalMinutes: Int = 60
    public var waterSnoozeMinutes: Int = 10
    public var pomodoroChannels: RoutineReminderChannels = .init()
    public var eyeChannels: RoutineReminderChannels = .init()
    public var breathingChannels: RoutineReminderChannels = .init()
    public var waterChannels: RoutineReminderChannels = .init()
    public var quietHours: RoutineQuietHours = .init()
    public var eyeBreakOverlayEnabled = false
    public var breathingBreakOverlayEnabled = false
    public var inAppRemindersEnabled = true
    /// Per routine (keyed by `RoutineKind.rawValue`); missing entries use the routine's default.
    public var alertStyles: [String: RoutineAlertStyle] = [:]
    /// A due session waits while the user is typing.
    public var deferWhileTyping = true
    /// A due session falls back to the notch while a full-screen app is in front.
    public var deferInFullScreen = true
    public init() {}
    /// The focus timer has no settings page of its own and follows Pomodoro unless a style was stored for it.
    public func alertStyle(for routine: RoutineKind) -> RoutineAlertStyle {
        if let stored = alertStyles[routine.rawValue] { return stored }
        if routine == .focus { return alertStyle(for: .pomodoro) }
        return RoutineAlertStyle.defaultStyle(for: routine)
    }
    public mutating func setAlertStyle(_ style: RoutineAlertStyle, for routine: RoutineKind) {
        alertStyles[routine.rawValue] = style
    }
    private enum CodingKeys: String, CodingKey {
        case pomodoro, eyeIntervalMinutes, eyeRestSeconds, eyeSnoozeMinutes
        case breathingInhaleSeconds, breathingExhaleSeconds, breathingDurationMinutes
        case pomodoroChannels, eyeChannels, breathingChannels
        case waterIntervalMinutes, waterSnoozeMinutes, waterChannels
        case quietHours, eyeBreakOverlayEnabled, breathingBreakOverlayEnabled, inAppRemindersEnabled
        case alertStyles, deferWhileTyping, deferInFullScreen
    }
    public init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        pomodoro = try v.decodeIfPresent(PomodoroConfiguration.self, forKey: .pomodoro) ?? .init()
        eyeIntervalMinutes = try v.decodeIfPresent(Int.self, forKey: .eyeIntervalMinutes) ?? 20
        eyeRestSeconds = try v.decodeIfPresent(Int.self, forKey: .eyeRestSeconds) ?? 20
        eyeSnoozeMinutes = try v.decodeIfPresent(Int.self, forKey: .eyeSnoozeMinutes) ?? 5
        breathingInhaleSeconds = try v.decodeIfPresent(Int.self, forKey: .breathingInhaleSeconds) ?? 4
        breathingExhaleSeconds = try v.decodeIfPresent(Int.self, forKey: .breathingExhaleSeconds) ?? 6
        breathingDurationMinutes = try v.decodeIfPresent(Int.self, forKey: .breathingDurationMinutes) ?? 2
        pomodoroChannels = try v.decodeIfPresent(RoutineReminderChannels.self, forKey: .pomodoroChannels) ?? .init()
        eyeChannels = try v.decodeIfPresent(RoutineReminderChannels.self, forKey: .eyeChannels) ?? .init()
        breathingChannels = try v.decodeIfPresent(RoutineReminderChannels.self, forKey: .breathingChannels) ?? .init()
        waterIntervalMinutes = v.contains(.waterIntervalMinutes) ? try v.decode(Int.self, forKey: .waterIntervalMinutes) : 60
        waterSnoozeMinutes = v.contains(.waterSnoozeMinutes) ? try v.decode(Int.self, forKey: .waterSnoozeMinutes) : 10
        waterChannels = v.contains(.waterChannels) ? try v.decode(RoutineReminderChannels.self, forKey: .waterChannels) : .init()
        quietHours = try v.decodeIfPresent(RoutineQuietHours.self, forKey: .quietHours) ?? .init()
        eyeBreakOverlayEnabled = try v.decodeIfPresent(Bool.self, forKey: .eyeBreakOverlayEnabled) ?? false
        breathingBreakOverlayEnabled = try v.decodeIfPresent(Bool.self, forKey: .breathingBreakOverlayEnabled) ?? false
        inAppRemindersEnabled = try v.decodeIfPresent(Bool.self, forKey: .inAppRemindersEnabled) ?? true
        if let stored = try v.decodeIfPresent([String: String].self, forKey: .alertStyles) {
            // Unknown routines or styles from a newer version are dropped, not fatal.
            alertStyles = stored.reduce(into: [:]) { result, entry in
                if RoutineKind(rawValue: entry.key) != nil, let style = RoutineAlertStyle(rawValue: entry.value) { result[entry.key] = style }
            }
        } else {
            // Earlier documents keep what the user saw before: only an opted-in overlay becomes a session.
            for routine in RoutineKind.configurable { alertStyles[routine.rawValue] = legacyAlertStyle(for: routine) }
        }
        deferWhileTyping = try v.decodeIfPresent(Bool.self, forKey: .deferWhileTyping) ?? true
        deferInFullScreen = try v.decodeIfPresent(Bool.self, forKey: .deferInFullScreen) ?? true
        try validate()
    }
    /// Pre-alert-style behaviour: overlay, then corner card (in-app reminders), then notch, then notification.
    private func legacyAlertStyle(for routine: RoutineKind) -> RoutineAlertStyle {
        switch routine {
        // The eye reminder's corner card becomes the rest session it was standing in for.
        case .eye: if eyeBreakOverlayEnabled || inAppRemindersEnabled { return .session }
        case .breathing: if breathingBreakOverlayEnabled { return .session }
        case .water, .pomodoro, .focus: break
        }
        if inAppRemindersEnabled { return .card }
        let channels = channels(for: routine)
        if channels.notchEnabled { return .notch }
        if channels.notificationEnabled { return .notification }
        return .silent
    }
    public func channels(for routine: RoutineKind) -> RoutineReminderChannels {
        switch routine { case .pomodoro, .focus: pomodoroChannels; case .eye: eyeChannels; case .breathing: breathingChannels; case .water: waterChannels }
    }
    public func validate() throws {
        try quietHours.validate()
        try pomodoro.validate()
        guard (1...180).contains(eyeIntervalMinutes), (5...300).contains(eyeRestSeconds), (1...180).contains(eyeSnoozeMinutes),
              (2...15).contains(breathingInhaleSeconds), (2...15).contains(breathingExhaleSeconds),
              (1...30).contains(breathingDurationMinutes), (5...360).contains(waterIntervalMinutes),
              (1...180).contains(waterSnoozeMinutes) else { throw RoutineError.invalidDuration }
    }
}
