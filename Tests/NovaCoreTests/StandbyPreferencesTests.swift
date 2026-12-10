import Foundation
import Testing
import NovaCore

@Test func standbyManualNeverOpensByItself() {
    let preferences = StandbyPreferences(enabled: true, trigger: .manual, idleMinutes: 1)
    #expect(!preferences.shouldOpen(idleSeconds: 10_000, onExternalPower: true, displaySleepBlocked: false))
}

@Test func standbyIdleOpensAfterThresholdUnlessMediaBlocksDisplaySleep() {
    let preferences = StandbyPreferences(enabled: true, trigger: .idle, idleMinutes: 5)
    #expect(!preferences.shouldOpen(idleSeconds: 299, onExternalPower: false, displaySleepBlocked: false))
    #expect(preferences.shouldOpen(idleSeconds: 300, onExternalPower: false, displaySleepBlocked: false))
    #expect(!preferences.shouldOpen(idleSeconds: 3_000, onExternalPower: false, displaySleepBlocked: true))
}

@Test func standbyOnPowerRequiresExternalPower() {
    let preferences = StandbyPreferences(enabled: true, trigger: .idleOnPower, idleMinutes: 2)
    #expect(!preferences.shouldOpen(idleSeconds: 600, onExternalPower: false, displaySleepBlocked: false))
    #expect(preferences.shouldOpen(idleSeconds: 600, onExternalPower: true, displaySleepBlocked: false))
}

@Test func standbyNightWindowWrapsPastMidnight() {
    let preferences = StandbyPreferences(nightEnabled: true, nightStartMinute: 22 * 60, nightEndMinute: 7 * 60)
    #expect(preferences.isNight(minuteOfDay: 23 * 60))
    #expect(preferences.isNight(minuteOfDay: 3 * 60))
    #expect(!preferences.isNight(minuteOfDay: 7 * 60))
    #expect(!preferences.isNight(minuteOfDay: 12 * 60))
    let daytime = StandbyPreferences(nightEnabled: true, nightStartMinute: 13 * 60, nightEndMinute: 14 * 60)
    #expect(daytime.isNight(minuteOfDay: 13 * 60 + 30))
    #expect(!StandbyPreferences(nightEnabled: false).isNight(minuteOfDay: 23 * 60))
}

@Test func standbyDecodesMissingFieldsAndOlderDocuments() throws {
    let partial = try JSONDecoder().decode(StandbyPreferences.self, from: Data(#"{"trigger":"idle"}"#.utf8))
    #expect(partial.trigger == .idle)
    #expect(partial.idleMinutes == 5)
    #expect(partial.layout == .clockPrayer)

    var document = NovaDocument()
    document.standby.trigger = .idleOnPower
    let encoded = try JSONEncoder().encode(document)
    #expect(try JSONDecoder().decode(NovaDocument.self, from: encoded).standby.trigger == .idleOnPower)

    var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
    object.removeValue(forKey: "standby")
    let legacy = try JSONDecoder().decode(NovaDocument.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(legacy.standby == StandbyPreferences())
}

@Test func standbyValidationRejectsOutOfRangeValues() {
    #expect(throws: (any Error).self) { try StandbyPreferences(idleMinutes: 0).validate() }
    #expect(throws: (any Error).self) { try StandbyPreferences(nightStartMinute: 1440).validate() }
    #expect(throws: Never.self) { try StandbyPreferences().validate() }
}

@Test func standbyUnknownEnumValuesFallBackPerField() throws {
    let json = #"{"trigger":"onWake","idleMinutes":9,"layout":"hologram","displays":"mirrored","clockFace":"flip"}"#
    let decoded = try JSONDecoder().decode(StandbyPreferences.self, from: Data(json.utf8))
    let defaults = StandbyPreferences()
    #expect(decoded.trigger == defaults.trigger)
    #expect(decoded.layout == defaults.layout)
    #expect(decoded.displays == defaults.displays)
    #expect(decoded.idleMinutes == 9)
    #expect(decoded.clockFace == .flip)
}

@Test func standbyDefaultPlaylistIncludesPrayerScene() {
    #expect(StandbyPreferences.defaultPlaylist == [.clock, .clockPrayer, .prayerScene, .weather])
    #expect(StandbyPreferences().playlist.map(\.layout) == [.clockPrayer, .clock, .prayerScene, .weather])
}
