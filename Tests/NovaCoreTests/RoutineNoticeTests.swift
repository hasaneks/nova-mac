import Foundation
import Testing
import NovaCore

@Test func routineLegacyPreferencesPreserveTimingAndNotchDefaults() throws {
    let old = Data("""
    {"pomodoro":{"work":1800,"shortBreak":300,"longBreak":900,"workSessionsBeforeLongBreak":4},
     "eyeIntervalMinutes":30,"eyeRestSeconds":25,"breathingInhaleSeconds":5,"breathingExhaleSeconds":7,"breathingDurationMinutes":3}
    """.utf8)
    let value = try JSONDecoder().decode(RoutinePreferences.self, from: old)
    #expect(value.pomodoro.work == 1800)
    #expect(value.eyeIntervalMinutes == 30)
    #expect(value.eyeSnoozeMinutes == 5)
    #expect(value.breathingDurationMinutes == 3)
    for routine in RoutineKind.allCases {
        #expect(value.channels(for: routine) == RoutineReminderChannels(notificationEnabled: false, notchEnabled: true, soundEnabled: false))
    }
}

@Test func routineSnoozeRejectsInvalidMinutesAndRoundTripsIndependentChannels() throws {
    var value = RoutinePreferences()
    value.eyeSnoozeMinutes = 17
    value.eyeChannels = .init(notificationEnabled: true, notchEnabled: false, soundEnabled: true)
    value.breathingChannels = .init(notificationEnabled: false, notchEnabled: false, soundEnabled: true)
    let decoded = try JSONDecoder().decode(RoutinePreferences.self, from: JSONEncoder().encode(value))
    #expect(decoded == value)
    #expect(decoded.pomodoroChannels == .init())
    for minutes in [0, -1, 181, Int.max] {
        value.eyeSnoozeMinutes = minutes
        #expect(throws: (any Error).self) { try value.validate() }
        #expect(throws: (any Error).self) { try JSONDecoder().decode(RoutinePreferences.self, from: JSONEncoder().encode(value)) }
    }
}

@Test func routineEventsAreFreshOnlyForCurrentTransitionAndKeepStableIdentity() {
    let date = Date(timeIntervalSince1970: 1000)
    let value = RoutineNotice(kind: .eyeRest, date: date, channels: .init())
    let copy = value
    #expect(value.id == copy.id)
    #expect(value.isFresh(at: date))
    #expect(value.isFresh(at: date.addingTimeInterval(60)))
    #expect(!value.isFresh(at: date.addingTimeInterval(60.01)))
    #expect(!value.isFresh(at: date.addingTimeInterval(-1)))
    #expect(!value.isFresh(at: Date(timeIntervalSince1970: .nan)))
    #expect(!RoutineNotice(kind: .eyeRest, date: Date(timeIntervalSince1970: 1e300), channels: .init())
        .isFresh(at: Date(timeIntervalSince1970: 1e300)))
    #expect(RoutineNoticeKind.pomodoroLongBreak.routine == .pomodoro)
    #expect(RoutineNoticeKind.breathingCompleted.localizationKey == "routine.breathingCompleted")
}
