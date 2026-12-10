import Foundation

public enum RoutineKind: String, Codable, CaseIterable, Sendable {
    case pomodoro, eye, breathing, water
    /// The notch countdown or stopwatch. Always available and independent of the Pomodoro switch;
    /// it has its own pending alerts, card and notifications but follows the Pomodoro alert style.
    case focus
    /// Routines with their own switch and settings page.
    public static let configurable: [RoutineKind] = [.pomodoro, .eye, .breathing, .water]
}

public struct RoutineReminderChannels: Codable, Equatable, Sendable {
    public var notificationEnabled: Bool
    public var notchEnabled: Bool
    public var soundEnabled: Bool
    public init(notificationEnabled: Bool = false, notchEnabled: Bool = true, soundEnabled: Bool = false) {
        self.notificationEnabled = notificationEnabled; self.notchEnabled = notchEnabled; self.soundEnabled = soundEnabled
    }
    public var anyEnabled: Bool { notificationEnabled || notchEnabled || soundEnabled }
    private enum CodingKeys: String, CodingKey { case notificationEnabled, notchEnabled, soundEnabled }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        notificationEnabled = try values.decodeIfPresent(Bool.self, forKey: .notificationEnabled) ?? false
        notchEnabled = try values.decodeIfPresent(Bool.self, forKey: .notchEnabled) ?? true
        soundEnabled = try values.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? false
    }
}

public enum RoutineNoticeKind: String, Codable, Sendable {
    case pomodoroWork, pomodoroShortBreak, pomodoroLongBreak, eyeRest, breathingCompleted, waterReminder
    /// A countdown set in the notch reached zero; it follows the Pomodoro alert style.
    case focusFinished
    public var routine: RoutineKind {
        switch self {
        case .pomodoroWork, .pomodoroShortBreak, .pomodoroLongBreak: .pomodoro
        case .focusFinished: .focus
        case .eyeRest: .eye
        case .breathingCompleted: .breathing
        case .waterReminder: .water
        }
    }
    public var localizationKey: String {
        switch self {
        case .pomodoroWork: "routine.phase.work"
        case .pomodoroShortBreak: "routine.phase.shortBreak"
        case .pomodoroLongBreak: "routine.phase.longBreak"
        case .eyeRest: "routine.eyeRest"
        case .breathingCompleted: "routine.breathingCompleted"
        case .waterReminder: "routine.waterReminder"
        case .focusFinished: "focus.finished"
        }
    }
}

public struct RoutineNotice: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: RoutineNoticeKind
    public let date: Date
    public let channels: RoutineReminderChannels
    public let sourceGeneration: UUID?
    public init(id: UUID = UUID(), kind: RoutineNoticeKind, date: Date, channels: RoutineReminderChannels, sourceGeneration: UUID? = nil) {
        self.id = id; self.kind = kind; self.date = date; self.channels = channels
        self.sourceGeneration = sourceGeneration
    }
    public func isFresh(at now: Date) -> Bool {
        guard date.timeIntervalSince1970.isFinite, now.timeIntervalSince1970.isFinite,
              (0...253402300799).contains(date.timeIntervalSince1970),
              (0...253402300799).contains(now.timeIntervalSince1970) else { return false }
        let age = now.timeIntervalSince(date)
        return age.isFinite && (0...60).contains(age)
    }
}
