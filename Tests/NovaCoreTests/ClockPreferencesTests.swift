import Foundation
import Testing
@testable import NovaCore

private let clockUTC = TimeZone(secondsFromGMT: 0)!
private let clockEnglish = Locale(identifier: "en_US")
private let clockTurkish = Locale(identifier: "tr_TR")
private func clockDate(_ string: String) -> Date { ISO8601DateFormatter().date(from: string)! }
private func clockText(_ preferences: ClockPreferences, _ instant: String, locale: Locale = clockEnglish,
                       zone: TimeZone = clockUTC, seconds: Bool = false) -> String {
    preferences.time(date: clockDate(instant), locale: locale, deviceTimeZone: zone, defaultShowSeconds: seconds)
}

@Test func clockLegacyEmptyObjectDefaultsAndNewSettingsRoundTrip() throws {
    let defaults = try JSONDecoder().decode(ClockPreferences.self, from: Data("{}".utf8))
    #expect(defaults == ClockPreferences())
    #expect(defaults.format == .system && defaults.showDate && defaults.showSeconds == nil)
    let settings = ClockPreferences(format: .h24, timezoneIdentifier: "Asia/Tokyo", showDate: false, showSeconds: true,
                                    typography: .monospaced, weight: .semibold, sizeScale: 1.5)
    #expect(try JSONDecoder().decode(ClockPreferences.self, from: JSONEncoder().encode(settings)) == settings)
    let optionalNulls = try JSONDecoder().decode(ClockPreferences.self, from: Data("{\"timezoneIdentifier\":null,\"showSeconds\":null}".utf8))
    #expect(optionalNulls == defaults)
}
@Test func clockRequiredNullsWrongTypesUnknownEnumsAndInvalidBoundsAreRejected() {
    for field in ["format", "showDate", "typography", "weight", "sizeScale"] {
        #expect(throws: (any Error).self) { try JSONDecoder().decode(ClockPreferences.self, from: Data("{\"\(field)\":null}".utf8)) }
    }
    for json in ["{\"format\":\"h13\"}", "{\"typography\":\"serif\"}", "{\"weight\":\"heavy\"}", "{\"showSeconds\":1}",
                 "{\"timezoneIdentifier\":1}", "{\"showDate\":\"true\"}", "{\"sizeScale\":0.69}", "{\"sizeScale\":1.51}"] {
        #expect(throws: (any Error).self) { try JSONDecoder().decode(ClockPreferences.self, from: Data(json.utf8)) }
    }
    for scale in [Double.nan, .infinity, -.infinity, 0.69, 1.51] {
        #expect(throws: ClockPreferencesError.invalidScale) { try ClockPreferences(sizeScale: scale).validate() }
    }
}
@Test func clockTimeZoneIdentifiersAndBoundarySizesAreValidated() throws {
    for zone in ["UTC", "Europe/Istanbul", "America/New_York", "Asia/Tokyo"] { try ClockPreferences(timezoneIdentifier: zone).validate() }
    for zone in ["", "Not/AZone", "Europe/Istanbul\n", String(repeating: "x", count: 257)] {
        #expect(throws: ClockPreferencesError.invalidTimeZone) { try ClockPreferences(timezoneIdentifier: zone).validate() }
    }
    try ClockPreferences(sizeScale: 0.7).validate(); try ClockPreferences(sizeScale: 1.5).validate()
}
@Test func clockExplicitHourCyclesHandleMidnightNoonAndSeconds() {
    #expect(clockText(.init(format: .h24), "2024-01-01T00:00:00Z") == "00:00")
    #expect(clockText(.init(format: .h24), "2024-01-01T12:00:00Z") == "12:00")
    #expect(clockText(.init(format: .h12), "2024-01-01T00:00:00Z") == "12:00 AM")
    #expect(clockText(.init(format: .h12), "2024-01-01T12:00:00Z") == "12:00 PM")
    #expect(clockText(.init(format: .h24, showSeconds: true), "2024-01-01T14:07:09Z") == "14:07:09")
    #expect(clockText(.init(format: .h12, showSeconds: true), "2024-01-01T14:07:09Z") == "2:07:09 PM")
}
@Test func clockSecondsOverrideInheritsOnlyWhenUnset() {
    let instant = "2024-01-01T00:00:09Z"
    #expect(clockText(.init(format: .h24), instant, seconds: false) == "00:00")
    #expect(clockText(.init(format: .h24), instant, seconds: true) == "00:00:09")
    #expect(clockText(.init(format: .h24, showSeconds: false), instant, seconds: true) == "00:00")
    #expect(clockText(.init(format: .h24, showSeconds: true), instant, seconds: false) == "00:00:09")
}
@Test func clockLanguageAndDeviceZoneAreIndependentAndAMPMIsLocalized() {
    let tokyo = ClockPreferences(format: .h24, timezoneIdentifier: "Asia/Tokyo")
    let date = "2024-01-01T00:00:00Z", losAngeles = TimeZone(identifier: "America/Los_Angeles")!
    #expect(clockText(tokyo, date, locale: clockEnglish, zone: losAngeles) == "09:00")
    #expect(clockText(tokyo, date, locale: clockTurkish, zone: clockUTC) == "09:00")
    #expect(clockText(.init(format: .h24), date, locale: clockTurkish, zone: losAngeles) == "16:00")
    #expect(clockText(.init(format: .h12), date, locale: clockTurkish) == "12:00 ÖÖ")
    #expect(clockText(.init(format: .h12), "2024-01-01T12:00:00Z", locale: clockTurkish) == "12:00 ÖS")
}
@Test func clockDSTUsesTheSelectedZoneAtEachInstant() {
    let newYork = ClockPreferences(format: .h24, timezoneIdentifier: "America/New_York")
    #expect(clockText(newYork, "2024-03-10T06:59:00Z") == "01:59")
    #expect(clockText(newYork, "2024-03-10T07:00:00Z") == "03:00")
    #expect(clockText(newYork, "2024-11-03T05:30:00Z") == "01:30")
    #expect(clockText(newYork, "2024-11-03T06:30:00Z") == "01:30")
    #expect(clockText(newYork, "2024-11-03T07:00:00Z") == "02:00")
}
@Test func clockSystemStyleFollowsLocaleAndDateUsesSameSelectedTimeZone() {
    let midnight = "2024-01-01T00:00:00Z"
    let us = clockText(.init(format: .system), midnight, locale: Locale(identifier: "en_US@hours=h12"))
    #expect(us.hasPrefix("12:00") && us.contains("AM"))
    #expect(clockText(.init(format: .system), midnight, locale: Locale(identifier: "tr_TR@hours=h23")) == "0:00")
    let instant = clockDate("2024-01-01T23:30:00Z")
    let tokyo = ClockPreferences(timezoneIdentifier: "Asia/Tokyo")
    #expect(tokyo.date(date: instant, locale: clockEnglish, deviceTimeZone: clockUTC) == "Jan 2, 2024")
    #expect(tokyo.date(date: instant, locale: clockTurkish, deviceTimeZone: clockUTC) == "2 Oca 2024")
    #expect(ClockPreferences(showDate: false).date(date: instant, locale: clockEnglish, deviceTimeZone: clockUTC).isEmpty)
}
