import Foundation
import Testing
import NovaCore

private func prayerFixture(day: String = "03-10-2026", zone: String = "Europe/Istanbul", fajr: String = "05:30", isha: String = "20:00") -> Data {
    Data("""
    {"code":200,"data":{"timings":{"Fajr":"\(fajr)","Sunrise":"06:55 (+03)","Dhuhr":"12:55","Asr":"16:15","Maghrib":"18:45","Isha":"\(isha)"},"date":{"gregorian":{"date":"\(day)"}},"meta":{"timezone":"\(zone)"}}}
    """.utf8)
}
private func prayerDate(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
private let prayerDay = PrayerDay(year: 2026, month: 10, day: 3)

@Test func prayerDefaultsAreOptInAndConfigurable() throws {
    let preferences = PrayerPreferences()
    #expect(!preferences.enabled)
    #expect(Prayer.allCases.allSatisfy { preferences.rules[$0] == .init() })
    let decoded = try JSONDecoder().decode(PrayerPreferences.self, from: JSONEncoder().encode(preferences))
    #expect(decoded == preferences)
    #expect(throws: PrayerError.invalidRule) { try PrayerReminderRule(minutesBefore: 181).validate() }
    #expect(throws: PrayerError.invalidRule) { try PrayerReminderRule(minutesBefore: -1).validate() }
}

@Test func parserUsesLocationZoneAndNeverSchedulesSunrise() throws {
    let schedule = try AlAdhanParser.parse(prayerFixture(), expectedDay: prayerDay)
    #expect(schedule.times[.fajr] == prayerDate("2026-10-03T02:30:00Z"))
    #expect(schedule.sunrise == prayerDate("2026-10-03T03:55:00Z"))
    var preferences = PrayerPreferences(enabled: true, notchEnabled: false)
    try preferences.applyToAll(.init(enabled: true))
    preferences.rules[.asr] = .init(enabled: true, minutesBefore: 15)
    let reminders = try PrayerReminderPlanner.plan(schedule: schedule, preferences: preferences, now: prayerDate("2026-10-03T08:00:00Z"))
    #expect(reminders.count == 4)
    #expect(reminders.first?.prayer == .dhuhr)
    #expect(reminders.first { $0.prayer == .asr }?.fireDate == prayerDate("2026-10-03T13:00:00Z"))
    #expect(reminders.allSatisfy { $0.notificationEnabled && !$0.notchEnabled && !$0.soundEnabled })
}

@Test func wakingNeverReplaysMissedRemindersAndIDsAreStable() throws {
    let schedule = try AlAdhanParser.parse(prayerFixture(), expectedDay: prayerDay)
    var preferences = PrayerPreferences(enabled: true, notificationEnabled: false, notchEnabled: true, soundEnabled: true)
    try preferences.applyToAll(.init(enabled: true, minutesBefore: 0))
    let now = prayerDate("2026-10-03T13:15:00Z")
    let first = try PrayerReminderPlanner.plan(schedule: schedule, preferences: preferences, now: now)
    let second = try PrayerReminderPlanner.plan(schedule: schedule, preferences: preferences, now: now)
    #expect(first.map(\.prayer) == [.maghrib, .isha])
    #expect(first == second)
    #expect(first.allSatisfy { !$0.notificationEnabled && $0.notchEnabled && $0.soundEnabled })
    preferences.enabled = false
    #expect(try PrayerReminderPlanner.plan(schedule: schedule, preferences: preferences, now: now).isEmpty)
}

@Test func malformedStaleAndUnsupportedPrayerDataFail() throws {
    #expect(throws: PrayerError.mismatchedDay) { try AlAdhanParser.parse(prayerFixture(day: "02-10-2026"), expectedDay: prayerDay) }
    #expect(throws: PrayerError.invalidTimeZone) { try AlAdhanParser.parse(prayerFixture(zone: "Unknown/Zone"), expectedDay: prayerDay) }
    #expect(throws: PrayerError.invalidTiming) { try AlAdhanParser.parse(prayerFixture(fajr: "--:--"), expectedDay: prayerDay) }
    #expect(throws: PrayerError.invalidTiming) { try AlAdhanParser.parse(prayerFixture(isha: "18:00"), expectedDay: prayerDay) }
    #expect(throws: PrayerError.invalidResponse) { try AlAdhanParser.parse(Data("{}".utf8), expectedDay: prayerDay) }
    let schedule = try AlAdhanParser.parse(prayerFixture(), expectedDay: prayerDay)
    #expect(throws: PrayerError.mismatchedDay) { try PrayerReminderPlanner.plan(schedule: schedule, preferences: .init(enabled: true), now: prayerDate("2026-10-04T10:00:00Z")) }
    #expect(throws: PrayerError.invalidTimeZone) { try PrayerReminderPlanner.plan(schedule: schedule, preferences: .init(timeZoneIdentifier: "America/New_York"), now: prayerDate("2026-10-03T08:00:00Z")) }
    #expect(throws: PrayerError.invalidDay) { try PrayerDay(year: 2026, month: 2, day: 30).start(in: TimeZone(identifier: "Europe/Istanbul")!) }
}

@Test func crossMidnightPrayerUsesNextCivilDay() throws {
    let schedule = try AlAdhanParser.parse(prayerFixture(isha: "24:30 (+03)"), expectedDay: prayerDay)
    #expect(schedule.times[.isha] == prayerDate("2026-10-03T21:30:00Z"))
    var preferences = PrayerPreferences(enabled: true)
    try preferences.applyToAll(.init(enabled: false))
    preferences.rules[.isha] = .init(enabled: true, minutesBefore: 60)
    let reminders = try PrayerReminderPlanner.plan(schedule: schedule, preferences: preferences, now: prayerDate("2026-10-03T20:00:00Z"))
    #expect(reminders.count == 1)
    #expect(reminders[0].fireDate == prayerDate("2026-10-03T20:30:00Z"))
    preferences.rules[.isha] = .init(enabled: true, minutesBefore: 0)
    let afterMidnight = try PrayerReminderPlanner.plan(schedule: schedule, preferences: preferences, now: prayerDate("2026-10-03T21:10:00Z"))
    #expect(afterMidnight.map(\.prayer) == [.isha])
    #expect(throws: PrayerError.mismatchedDay) { try PrayerReminderPlanner.plan(schedule: schedule, preferences: preferences, now: prayerDate("2026-10-03T21:31:00Z")) }
}

@Test func dstDateUsesOffsetOnThatDay() throws {
    let day = PrayerDay(year: 2026, month: 3, day: 29)
    let schedule = try AlAdhanParser.parse(prayerFixture(day: day.apiValue, zone: "Europe/Berlin"), expectedDay: day)
    #expect(schedule.times[.fajr] == prayerDate("2026-03-29T03:30:00Z"))
    #expect(throws: PrayerError.invalidTiming) { try AlAdhanParser.parse(prayerFixture(day: day.apiValue, zone: "Europe/Berlin", fajr: "02:30"), expectedDay: day) }
    let autumnDay = PrayerDay(year: 2026, month: 10, day: 25)
    let autumn = try AlAdhanParser.parse(prayerFixture(day: autumnDay.apiValue, zone: "Europe/Berlin", fajr: "02:30"), expectedDay: autumnDay)
    #expect(autumn.times[.fajr] == prayerDate("2026-10-25T00:30:00Z"))
    // New York is still on the previous day even if the device's UTC day has changed.
    #expect(PrayerDay(date: prayerDate("2026-10-03T01:00:00Z"), timeZone: TimeZone(identifier: "America/New_York")!) == PrayerDay(year: 2026, month: 10, day: 2))
}

@Test func alAdhanRequestUsesGlobalLocationWithoutMethodOverride() async throws {
    let client = AlAdhanClient { request in
        #expect(request.url?.scheme == "https")
        #expect(request.url?.path == "/v1/timingsByCity/03-10-2026")
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(query.contains(.init(name: "city", value: "New York")))
        #expect(query.contains(.init(name: "country", value: "United States")))
        #expect(!query.contains { $0.name == "method" })
        return HTTPResult(data: prayerFixture(zone: "America/New_York"), statusCode: 200, url: request.url!)
    }
    let schedule = try await client.fetch(day: prayerDay, preferences: .init(city: "New York", country: "United States"))
    #expect(schedule.timeZoneIdentifier == "America/New_York")
    let rejected = AlAdhanClient { request in HTTPResult(data: prayerFixture(), statusCode: 503, url: request.url!) }
    await #expect(throws: PrayerError.invalidHTTP) { try await rejected.fetch(day: prayerDay, preferences: .init()) }
}

@Test func reminderMigrationKeepsRulesTheUserChanged() throws {
    let legacy = Data("""
    {"city":"Bursa","country":"Turkey","rules":["Fajr",{"enabled":false,"minutesBefore":10},
     "Dhuhr",{"enabled":true,"minutesBefore":10},"Asr",{"enabled":false,"minutesBefore":30},"Isha",{"enabled":true,"minutesBefore":5}]}
    """.utf8)
    let migrated = try JSONDecoder().decode(PrayerPreferences.self, from: legacy)
    let fresh = PrayerReminderRule()
    #expect(migrated.rules[.fajr] == fresh)       // the old default
    #expect(migrated.rules[.maghrib] == fresh)    // never stored
    #expect(migrated.rules[.dhuhr] == PrayerReminderRule(enabled: true, minutesBefore: 10))
    #expect(migrated.rules[.asr] == PrayerReminderRule(enabled: false, minutesBefore: 30))
    #expect(migrated.rules[.isha] == PrayerReminderRule(enabled: true, minutesBefore: 5))
    // No stored notch key: the upgrade turns the notch on.
    #expect(migrated.notchEnabled && migrated.remindersConfigured)
}

@Test func legacyPreferencesGetReminderDefaultsOnce() throws {
    // Saved before coordinates, tracking and the reminder defaults existed.
    let legacy = Data("""
    {"city":"Bursa","country":"Turkey","timeZoneIdentifier":"Europe/Istanbul","enabled":false,"notificationEnabled":false,
     "notchEnabled":false,"soundEnabled":false,"rules":["Fajr",{"enabled":false,"minutesBefore":10}]}
    """.utf8)
    let migrated = try JSONDecoder().decode(PrayerPreferences.self, from: legacy)
    #expect(migrated.remindersConfigured)
    // A stored notch choice is the user's: the migration keeps it.
    #expect(migrated.enabled && !migrated.notchEnabled && migrated.notificationEnabled && !migrated.soundEnabled)
    #expect(Prayer.allCases.allSatisfy { migrated.rules[$0] == PrayerReminderRule(enabled: true, minutesBefore: 15) })
    #expect(migrated.trackingEnabled && migrated.latitude == nil && migrated.placeName == "Bursa")
    // Once configured, the user's own choices survive a round trip.
    var chosen = migrated
    chosen.notchEnabled = false; chosen.rules[.isha] = .init(enabled: false, minutesBefore: 5); chosen.trackingEnabled = false
    let again = try JSONDecoder().decode(PrayerPreferences.self, from: JSONEncoder().encode(chosen))
    #expect(again == chosen)
    // The untouched default city stays opt-in.
    let untouched = try JSONDecoder().decode(PrayerPreferences.self, from: Data(#"{"city":"Istanbul","country":"Turkey","enabled":false}"#.utf8))
    #expect(!untouched.enabled && untouched.notchEnabled && untouched.rules[.fajr]?.enabled == true)
    #expect(try JSONDecoder().decode(PrayerPreferences.self, from: Data("{}".utf8)).city == "Istanbul")
}

@Test func coordinatesAreQueriedFirstWithCityFallback() async throws {
    let nilufer = PrayerPreferences(city: "Nilüfer", country: "Türkiye", timeZoneIdentifier: "Europe/Istanbul",
                                    latitude: 40.21, longitude: 28.98, displayName: "Nilüfer, Bursa")
    #expect(nilufer.placeName == "Nilüfer, Bursa")
    let requests = try AlAdhanClient.requests(day: prayerDay, preferences: nilufer)
    #expect(requests.count == 2)
    let first = URLComponents(url: requests[0].url!, resolvingAgainstBaseURL: false)!
    #expect(first.host == "api.aladhan.com" && first.path == "/v1/timings/03-10-2026")
    #expect(first.queryItems == [.init(name: "latitude", value: "40.2100"), .init(name: "longitude", value: "28.9800"), .init(name: "method", value: "13")])
    #expect(requests[1].url?.path == "/v1/timingsByCity/03-10-2026")
    #expect(throws: PrayerError.invalidLocation) {
        try AlAdhanClient.requests(day: prayerDay, preferences: .init(latitude: 91, longitude: 0))
    }
    #expect(throws: PrayerError.invalidLocation) { try PrayerPreferences(latitude: 40).validate() }

    // The provider cannot geocode the district: coordinates answer, so the city query is never needed.
    let seen = PrayerRequestLog()
    let client = AlAdhanClient { request in
        await seen.append(request.url!.path)
        let ok = request.url!.path.hasPrefix("/v1/timings/")
        return HTTPResult(data: prayerFixture(), statusCode: ok ? 200 : 503, url: request.url!)
    }
    let schedule = try await client.fetch(day: prayerDay, preferences: nilufer)
    #expect(schedule.timeZoneIdentifier == "Europe/Istanbul")
    #expect(await seen.paths == ["/v1/timings/03-10-2026"])

    // A failing coordinate request falls back to the city endpoint.
    let fallbackSeen = PrayerRequestLog()
    let fallback = AlAdhanClient { request in
        await fallbackSeen.append(request.url!.path)
        let ok = request.url!.path.hasPrefix("/v1/timingsByCity/")
        return HTTPResult(data: prayerFixture(), statusCode: ok ? 200 : 503, url: request.url!)
    }
    _ = try await fallback.fetch(day: prayerDay, preferences: nilufer)
    #expect(await fallbackSeen.paths == ["/v1/timings/03-10-2026", "/v1/timingsByCity/03-10-2026"])

    // An answer in another zone than the chosen place is rejected.
    let elsewhere = AlAdhanClient { request in HTTPResult(data: prayerFixture(zone: "Europe/Berlin"), statusCode: 200, url: request.url!) }
    await #expect(throws: PrayerError.invalidTimeZone) { try await elsewhere.fetch(day: prayerDay, preferences: nilufer) }
}

/// Real AlAdhan answer for Nilüfer, Bursa (40.21, 28.98, method 13) on 18-10-2026, trimmed to the fields Nova reads.
@Test func realNiluferResponseParses() throws {
    let data = Data("""
    {"code":200,"status":"OK","data":{"timings":{"Fajr":"05:47","Sunrise":"07:11","Dhuhr":"12:54","Asr":"15:57","Sunset":"18:27","Maghrib":"18:27","Isha":"19:45","Imsak":"05:37","Midnight":"00:49"},
     "date":{"gregorian":{"date":"18-10-2026"}},"meta":{"latitude":40.21,"longitude":28.98,"timezone":"Europe/Istanbul","method":{"id":13}}}}
    """.utf8)
    let schedule = try AlAdhanParser.parse(data, expectedDay: PrayerDay(year: 2026, month: 10, day: 18))
    #expect(schedule.times[.fajr] == prayerDate("2026-10-18T02:47:00Z"))
    #expect(schedule.times[.isha] == prayerDate("2026-10-18T16:45:00Z"))
}

private actor PrayerRequestLog {
    var paths: [String] = []
    func append(_ path: String) { paths.append(path) }
}
