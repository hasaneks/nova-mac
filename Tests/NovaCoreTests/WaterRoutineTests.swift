import Foundation
import Testing
import NovaCore

@Test func waterLegacyRoutinePreferencesKeepOptInChannelDefaults() throws {
    let decoded = try JSONDecoder().decode(RoutinePreferences.self, from: Data("{}".utf8))
    #expect(decoded.waterIntervalMinutes == 60)
    #expect(decoded.waterSnoozeMinutes == 10)
    #expect(decoded.channels(for: .water) == .init(notificationEnabled: false, notchEnabled: true, soundEnabled: false))
    #expect(RoutineNoticeKind.waterReminder.routine == .water)
    #expect(RoutineNoticeKind.waterReminder.localizationKey == "routine.waterReminder")
}

@Test func waterCustomIntervalsAndChannelsRoundTripWithoutIntakeGoals() throws {
    var preferences = RoutinePreferences()
    preferences.waterIntervalMinutes = 95
    preferences.waterSnoozeMinutes = 17
    preferences.waterChannels = .init(notificationEnabled: true, notchEnabled: false, soundEnabled: true)
    let data = try JSONEncoder().encode(preferences)
    #expect(try JSONDecoder().decode(RoutinePreferences.self, from: data) == preferences)
    #expect(!String(decoding: data, as: UTF8.self).contains("intake"))
    preferences.waterIntervalMinutes = 5; preferences.waterSnoozeMinutes = 1
    try preferences.validate()
    preferences.waterIntervalMinutes = 360; preferences.waterSnoozeMinutes = 180
    try preferences.validate()
}

@Test func waterInvalidIntervalsSnoozesAndMalformedNewFieldsAreRejected() throws {
    for interval in [-1, 0, 4, 361, Int.max] {
        var preferences = RoutinePreferences(); preferences.waterIntervalMinutes = interval
        #expect(throws: RoutineError.invalidDuration) { try preferences.validate() }
        #expect(throws: (any Error).self) { try JSONDecoder().decode(RoutinePreferences.self, from: JSONEncoder().encode(preferences)) }
    }
    for snooze in [0, -1, 181, Int.max] {
        var preferences = RoutinePreferences(); preferences.waterSnoozeMinutes = snooze
        #expect(throws: RoutineError.invalidDuration) { try preferences.validate() }
    }
    for json in ["{\"waterIntervalMinutes\":null}", "{\"waterSnoozeMinutes\":\"10\"}", "{\"waterChannels\":null}"] {
        #expect(throws: (any Error).self) { try JSONDecoder().decode(RoutinePreferences.self, from: Data(json.utf8)) }
    }
}
