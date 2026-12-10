import Foundation

/// Settings of the to-do list. The items themselves live in their own file (`TodoStore`), not in the document.
public struct TodoPreferences: Codable, Equatable, Sendable {
    /// Reminders go out as macOS notifications as well as notch notices.
    public var notificationsEnabled: Bool = true
    public var soundEnabled: Bool = true
    /// Finished items leave the list this many hours after they were checked; 0 keeps them.
    public var archiveAfterHours: Int = 24
    public var hideCompleted: Bool = false
    /// Hour of day used when a quick entry names a day without a time ("tomorrow report").
    public var defaultReminderHour: Int = 9
    /// Minutes a "snooze" pushes a reminder.
    public var snoozeMinutes: Int = 10

    public static let archiveChoices = [0, 1, 12, 24, 72]
    public static let snoozeRange = 1...120

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case notificationsEnabled, soundEnabled, archiveAfterHours, hideCompleted, defaultReminderHour, snoozeMinutes
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = TodoPreferences()
        notificationsEnabled = (try? values.decodeIfPresent(Bool.self, forKey: .notificationsEnabled)) ?? defaults.notificationsEnabled
        soundEnabled = (try? values.decodeIfPresent(Bool.self, forKey: .soundEnabled)) ?? defaults.soundEnabled
        archiveAfterHours = (try? values.decodeIfPresent(Int.self, forKey: .archiveAfterHours)) ?? defaults.archiveAfterHours
        hideCompleted = (try? values.decodeIfPresent(Bool.self, forKey: .hideCompleted)) ?? defaults.hideCompleted
        defaultReminderHour = (try? values.decodeIfPresent(Int.self, forKey: .defaultReminderHour)) ?? defaults.defaultReminderHour
        snoozeMinutes = (try? values.decodeIfPresent(Int.self, forKey: .snoozeMinutes)) ?? defaults.snoozeMinutes
        normalize()
    }

    /// Out-of-range values (hand-edited file, newer build) fall back to the defaults instead of failing the document.
    public mutating func normalize() {
        let defaults = TodoPreferences()
        if !Self.archiveChoices.contains(archiveAfterHours) { archiveAfterHours = defaults.archiveAfterHours }
        if !(0...23).contains(defaultReminderHour) { defaultReminderHour = defaults.defaultReminderHour }
        if !Self.snoozeRange.contains(snoozeMinutes) { snoozeMinutes = defaults.snoozeMinutes }
    }
}
