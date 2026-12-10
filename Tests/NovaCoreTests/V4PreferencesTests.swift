import Foundation
import Testing
import NovaCore

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(json.utf8))
}

@Test func clockCapabilitiesOnlyOfferWhatEachStyleDraws() {
    #expect(ClockStyleCapabilities.of(style: "digital").contains(.typography))
    #expect(!ClockStyleCapabilities.of(style: "flip").contains(.typography))
    #expect(ClockStyleCapabilities.of(style: "flip").contains(.seconds))
    #expect(!ClockStyleCapabilities.of(style: "words").contains(.seconds))
    #expect(ClockStyleCapabilities.of(style: "world") == [.hourFormat, .worldZones])
}

@Test func clockWorldZonesDefaultAndValidate() throws {
    let old = try decode(ClockPreferences.self, #"{"format":"h24"}"#)
    #expect(old.worldZones == ClockPreferences.defaultWorldZones)
    #expect(throws: ClockPreferencesError.invalidWorldZones) {
        try decode(ClockPreferences.self, #"{"worldZones":["Mars/Base"]}"#)
    }
    #expect(throws: ClockPreferencesError.invalidWorldZones) {
        try decode(ClockPreferences.self, #"{"worldZones":["Asia/Tokyo","Asia/Tokyo"]}"#)
    }
}

@Test func routineAlertStylesDefaultAndMigrate() throws {
    // A fresh install has no stored document and uses the new defaults.
    let fresh = RoutinePreferences()
    #expect(fresh.alertStyle(for: .eye) == .session)
    #expect(fresh.alertStyle(for: .breathing) == .session)
    #expect(fresh.alertStyle(for: .water) == .notch)
    #expect(fresh.alertStyle(for: .pomodoro) == .card)
    // Saved by this version: an empty style map round-trips to the same defaults.
    let saved = try JSONDecoder().decode(RoutinePreferences.self, from: JSONEncoder().encode(fresh))
    #expect(saved == fresh && saved.alertStyle(for: .eye) == .session)

    // An earlier document with in-app reminders on (their default) keeps the corner card it showed,
    // except eye rest, whose card becomes the rest session.
    let legacy = try decode(RoutinePreferences.self, "{}")
    for routine in RoutineKind.allCases { #expect(legacy.alertStyle(for: routine) == (routine == .eye ? .session : .card)) }

    let overlay = try decode(RoutinePreferences.self, #"{"eyeBreakOverlayEnabled":true,"breathingBreakOverlayEnabled":false}"#)
    #expect(overlay.alertStyle(for: .eye) == .session)
    #expect(overlay.alertStyle(for: .breathing) == .card)
    #expect(overlay.alertStyle(for: .water) == .card)

    let breathingOverlay = try decode(RoutinePreferences.self, #"{"breathingBreakOverlayEnabled":true,"inAppRemindersEnabled":false}"#)
    #expect(breathingOverlay.alertStyle(for: .breathing) == .session)
    #expect(breathingOverlay.alertStyle(for: .eye) == .notch)

    let quiet = try decode(RoutinePreferences.self, #"""
        {"inAppRemindersEnabled":false,
         "waterChannels":{"notificationEnabled":false,"notchEnabled":false,"soundEnabled":false},
         "pomodoroChannels":{"notificationEnabled":true,"notchEnabled":false,"soundEnabled":false},
         "eyeChannels":{"notificationEnabled":true,"notchEnabled":true,"soundEnabled":false}}
        """#)
    #expect(quiet.alertStyle(for: .water) == .silent)
    #expect(quiet.alertStyle(for: .pomodoro) == .notification)
    #expect(quiet.alertStyle(for: .eye) == .notch)
    #expect(quiet.alertStyle(for: .breathing) == .notch)

    let stored = try decode(RoutinePreferences.self, #"{"alertStyles":{"eye":"card","water":"future","moon":"session"}}"#)
    #expect(stored.alertStyle(for: .eye) == .card)
    #expect(stored.alertStyle(for: .water) == .notch)
    #expect(stored.alertStyles.count == 1)
}

@Test func standbyPlaylistMigratesFromLayout() throws {
    let old = try decode(StandbyPreferences.self, #"{"layout":"weather"}"#)
    #expect(old.playlist.map(\.layout) == [.weather, .clock, .clockPrayer, .prayerScene])
    #expect(old.rotationEnabled && old.rotationSeconds == 30)

    let manual = try decode(StandbyPreferences.self,
        #"{"playlist":[{"layout":"clock"},{"layout":"hologram"},{"layout":"prayerScene","durationSeconds":60}],"rotationEnabled":false}"#)
    #expect(manual.playlist.map(\.layout) == [.clock, .prayerScene])
    #expect(manual.activePages.map(\.layout) == [.clock])
    #expect(manual.duration(of: manual.playlist[1]) == 60)

    var bad = StandbyPreferences()
    bad.rotationSeconds = 2
    #expect(throws: (any Error).self) { try bad.validate() }
}

@Test func notchPreferencesDefaultAndClamp() throws {
    let old = try decode(NotchPreferences.self, #"{"content":"automatic"}"#)
    #expect(old.clickAction == .open && old.pinTimeoutSeconds == 8 && old.routineWings == .pulse)
    // The HUD is on by default; an old stored `volumeHUDEnabled: false` was only the earlier default.
    #expect(old.volumeHUDEnabled && old.hoverAction == .peek)
    let legacyOff = try decode(NotchPreferences.self, #"{"volumeHUDEnabled":false}"#)
    #expect(legacyOff.volumeHUDEnabled)
    let chosenOff = try decode(NotchPreferences.self, #"{"volumeHUD":false,"hoverAction":"open"}"#)
    #expect(!chosenOff.volumeHUDEnabled && chosenOff.hoverAction == .open)
    let wild = try decode(NotchPreferences.self, #"{"pinTimeoutSeconds":9999,"hoverDelayMilliseconds":-5,"clickAction":"teleport"}"#)
    #expect(wild.pinTimeoutSeconds == 120 && wild.hoverDelayMilliseconds == 0 && wild.clickAction == .open)
}
