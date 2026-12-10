import Foundation
import Testing
import NovaCore

private func instant(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

/// A schedule from wall-clock "HH:mm" times in the location's zone (hours ≥ 24 cross midnight).
private func schedule(_ day: PrayerDay, zone: String, fajr: String = "05:30", sunrise: String = "06:55", dhuhr: String = "12:55",
                      asr: String = "16:15", maghrib: String = "18:45", isha: String = "20:00") throws -> PrayerSchedule {
    let timeZone = TimeZone(identifier: zone)!
    var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
    let start = try day.start(in: timeZone)
    func at(_ text: String) -> Date {
        let parts = text.split(separator: ":").map { Int($0)! }
        let base = calendar.date(byAdding: .day, value: parts[0] / 24, to: start)!
        return calendar.date(bySettingHour: parts[0] % 24, minute: parts[1], second: 0, of: base)!
    }
    let value = PrayerSchedule(day: day, timeZoneIdentifier: zone,
                               times: [.fajr: at(fajr), .dhuhr: at(dhuhr), .asr: at(asr), .maghrib: at(maghrib), .isha: at(isha)],
                               sunrise: at(sunrise))
    try value.validate()
    return value
}

private let october3 = PrayerDay(year: 2026, month: 10, day: 3)

private func followUpPreferences(zone: String = "Europe/Istanbul", minutes: Int = 20) throws -> PrayerPreferences {
    var preferences = PrayerPreferences(timeZoneIdentifier: zone, enabled: true)
    try preferences.applyToAll(.init(enabled: false, followUpEnabled: true, followUpMinutesBeforeEnd: minutes))
    return preferences
}

private func followUps(_ plan: PrayerReminderPlan) -> [PrayerReminder] { plan.reminders.filter { $0.kind == .followUp } }

@Test func followUpWindowsEndAtTheNextPrayerAndIshaAtTomorrowsFajr() throws {
    let today = try schedule(october3, zone: "Europe/Istanbul")
    let tomorrow = try schedule(october3.adding(days: 1), zone: "Europe/Istanbul", fajr: "05:31")
    let preferences = try followUpPreferences()
    let now = instant("2026-10-03T00:00:00Z")
    let plan = try PrayerReminderPlanner.plan(schedules: [today, tomorrow], preferences: preferences, log: PrayerLog(), now: now)
    #expect(!plan.hasInvalidSchedule)
    let todays = followUps(plan).filter { $0.day == october3 }
    let fire = Dictionary(uniqueKeysWithValues: todays.map { ($0.prayer, $0.fireDate) })
    // Istanbul is UTC+3: fajr ends at sunrise 06:55, isha at tomorrow's fajr 05:31.
    #expect(fire[.fajr] == instant("2026-10-03T03:35:00Z"))
    #expect(fire[.dhuhr] == instant("2026-10-03T12:55:00Z"))
    #expect(fire[.asr] == instant("2026-10-03T15:25:00Z"))
    #expect(fire[.maghrib] == instant("2026-10-03T16:40:00Z"))
    #expect(fire[.isha] == instant("2026-10-04T02:11:00Z"))
    #expect(todays.first { $0.prayer == .isha }?.windowEnd == tomorrow.times[.fajr])
    #expect(todays.allSatisfy { $0.minutesLeft == 20 })
    // Tomorrow's isha has no loaded end, so it has no follow-up.
    #expect(!followUps(plan).contains { $0.day == october3.adding(days: 1) && $0.prayer == .isha })
    // Without the next day loaded, today's isha has none either.
    let alone = try PrayerReminderPlanner.plan(schedules: [today], preferences: preferences, log: PrayerLog(), now: now)
    #expect(followUps(alone).map(\.prayer) == [.fajr, .dhuhr, .asr, .maghrib])
}

@Test func markedPrayersAndDisabledTrackingHaveNoFollowUp() throws {
    let today = try schedule(october3, zone: "Europe/Istanbul")
    let tomorrow = try schedule(october3.adding(days: 1), zone: "Europe/Istanbul")
    var preferences = try followUpPreferences()
    let now = instant("2026-10-03T00:00:00Z")
    var log = PrayerLog()
    log.set(.prayed, day: october3, prayer: .asr, at: now)
    log.set(.qada, day: october3, prayer: .dhuhr, at: now)
    log.set(.missed, day: october3, prayer: .fajr, at: now)
    let plan = try PrayerReminderPlanner.plan(schedules: [today, tomorrow], preferences: preferences, log: log, now: now)
    #expect(followUps(plan).filter { $0.day == october3 }.map(\.prayer) == [.maghrib, .isha])
    // The same prayer of the next day is unaffected by today's mark.
    #expect(followUps(plan).contains { $0.day == october3.adding(days: 1) && $0.prayer == .asr })
    preferences.trackingEnabled = false
    #expect(followUps(try PrayerReminderPlanner.plan(schedules: [today, tomorrow], preferences: preferences, log: log, now: now)).isEmpty)
    preferences.trackingEnabled = true; preferences.enabled = false
    #expect(try PrayerReminderPlanner.plan(schedules: [today, tomorrow], preferences: preferences, log: log, now: now).reminders.isEmpty)
}

@Test func followUpNeverFiresAtOrBeforeThePrayerOrInThePast() throws {
    // Maghrib 18:45 → isha 19:30 is a 45-minute window; 60 minutes before its end would precede maghrib.
    let today = try schedule(october3, zone: "Europe/Istanbul", isha: "19:30")
    let preferences = try followUpPreferences(minutes: 60)
    let plan = try PrayerReminderPlanner.plan(schedules: [today], preferences: preferences, log: PrayerLog(), now: instant("2026-10-03T00:00:00Z"))
    #expect(!followUps(plan).contains { $0.prayer == .maghrib })
    #expect(followUps(plan).allSatisfy { $0.fireDate > $0.prayerDate })
    // Past follow-ups are not replayed after wake.
    let late = try PrayerReminderPlanner.plan(schedules: [today], preferences: preferences, log: PrayerLog(), now: instant("2026-10-03T16:00:00Z"))
    #expect(followUps(late).isEmpty)
}

@Test func yesterdaysIshaFollowUpSurvivesTheMidnightRefetch() throws {
    let yesterday = try schedule(october3, zone: "Europe/Istanbul")
    let today = try schedule(october3.adding(days: 1), zone: "Europe/Istanbul", fajr: "05:31")
    let preferences = try followUpPreferences()
    // 01:00 in Istanbul: every time of yesterday is past, but its isha window runs until 05:31.
    let now = instant("2026-10-03T22:00:00Z")
    let plan = try PrayerReminderPlanner.plan(schedules: [yesterday, today], preferences: preferences, log: PrayerLog(), now: now)
    #expect(!plan.hasInvalidSchedule)
    let isha = followUps(plan).first { $0.day == october3 && $0.prayer == .isha }
    #expect(isha?.fireDate == instant("2026-10-04T02:11:00Z"))
}

@Test func followUpAcrossSpringDSTUsesAbsoluteInstants() throws {
    // Berlin moves from UTC+1 to UTC+2 at 02:00 on 29 March 2026, between isha and the next fajr.
    let saturday = PrayerDay(year: 2026, month: 3, day: 28)
    let before = try schedule(saturday, zone: "Europe/Berlin", fajr: "04:55", sunrise: "06:50", dhuhr: "12:25",
                              asr: "15:50", maghrib: "18:55", isha: "20:30")
    let after = try schedule(saturday.adding(days: 1), zone: "Europe/Berlin", fajr: "05:50", sunrise: "07:48", dhuhr: "13:25",
                             asr: "16:51", maghrib: "19:57", isha: "21:32")
    #expect(before.times[.isha] == instant("2026-03-28T19:30:00Z"))
    #expect(after.times[.fajr] == instant("2026-03-29T03:50:00Z"))
    let preferences = try followUpPreferences(zone: "Europe/Berlin", minutes: 30)
    let plan = try PrayerReminderPlanner.plan(schedules: [before, after], preferences: preferences, log: PrayerLog(),
                                              now: instant("2026-03-28T19:00:00Z"))
    let isha = followUps(plan).first { $0.day == saturday && $0.prayer == .isha }
    #expect(isha?.fireDate == instant("2026-03-29T03:20:00Z"))
    #expect(isha?.minutesLeft == 30)
}

@Test func remoteLocationDaysComeFromTheLocationNotTheDevice() throws {
    // Tokyo's isha (18:30 JST) and the next fajr (04:30 JST) fall on the same UTC day.
    let day = PrayerDay(year: 2026, month: 10, day: 3)
    let today = try schedule(day, zone: "Asia/Tokyo", fajr: "04:29", sunrise: "05:40", dhuhr: "11:30", asr: "14:50", maghrib: "17:20", isha: "18:30")
    let tomorrow = try schedule(day.adding(days: 1), zone: "Asia/Tokyo", fajr: "04:30", sunrise: "05:41", dhuhr: "11:30", asr: "14:49", maghrib: "17:19", isha: "18:29")
    #expect(today.times[.isha] == instant("2026-10-03T09:30:00Z"))
    #expect(tomorrow.times[.fajr] == instant("2026-10-03T19:30:00Z"))
    let preferences = try followUpPreferences(zone: "Asia/Tokyo")
    let plan = try PrayerReminderPlanner.plan(schedules: [today, tomorrow], preferences: preferences, log: PrayerLog(),
                                              now: instant("2026-10-03T09:00:00Z"))
    let isha = followUps(plan).first { $0.prayer == .isha }
    #expect(isha?.day == day)
    #expect(isha?.fireDate == instant("2026-10-03T19:10:00Z"))
    // A schedule from another zone is rejected, never mixed in.
    let elsewhere = try schedule(day.adding(days: 1), zone: "America/New_York")
    let mixed = try PrayerReminderPlanner.plan(schedules: [today, elsewhere], preferences: preferences, log: PrayerLog(),
                                               now: instant("2026-10-03T09:00:00Z"))
    #expect(mixed.hasInvalidSchedule)
    #expect(!followUps(mixed).contains { $0.prayer == .isha })
}

@Test func followUpIDsAreUniqueStableAndDistinctFromBeforeReminders() throws {
    let today = try schedule(october3, zone: "Europe/Istanbul")
    let tomorrow = try schedule(october3.adding(days: 1), zone: "Europe/Istanbul")
    var preferences = try followUpPreferences()
    try preferences.applyToAll(.init(enabled: true, minutesBefore: 20, followUpEnabled: true, followUpMinutesBeforeEnd: 20))
    let now = instant("2026-10-03T00:00:00Z")
    let first = try PrayerReminderPlanner.plan(schedules: [today, tomorrow], preferences: preferences, log: PrayerLog(), now: now)
    let second = try PrayerReminderPlanner.plan(schedules: [today, tomorrow], preferences: preferences, log: PrayerLog(), now: now)
    #expect(first == second)
    #expect(Set(first.reminders.map(\.id)).count == first.reminders.count)
    #expect(first.reminders.filter { $0.kind == .before }.count == 10)
    #expect(followUps(first).count == 9)
    #expect(followUps(first).allSatisfy { $0.id.hasSuffix("|followUp") })
    #expect(first.reminders.filter { $0.kind == .before }.allSatisfy { !$0.id.contains("|") })
    #expect(first.reminders == first.reminders.sorted { $0.fireDate < $1.fireDate || ($0.fireDate == $1.fireDate && $0.id < $1.id) })
    // The old per-schedule API still returns only before-reminders.
    #expect(try PrayerReminderPlanner.plan(schedule: today, preferences: preferences, now: now).allSatisfy { $0.kind == .before && $0.day == october3 })
}

@Test func snoozeFiresInsideTheWindowOnly() throws {
    let today = try schedule(october3, zone: "Europe/Istanbul")
    let preferences = try followUpPreferences()
    // Asr 16:15 → maghrib 18:45 (13:15Z → 15:45Z); snoozed at 15:25Z.
    let now = instant("2026-10-03T15:25:00Z")
    let snooze = PrayerSnooze(prayer: .asr, day: october3, requestedAt: now)
    #expect(snooze.fireDate == instant("2026-10-03T15:35:00Z"))
    let plan = try PrayerReminderPlanner.plan(schedules: [today], preferences: preferences, log: PrayerLog(), snoozes: [snooze], now: now)
    let snoozed = followUps(plan).first { $0.prayer == .asr }
    #expect(snoozed?.fireDate == snooze.fireDate && snoozed?.minutesLeft == 10)
    #expect(snoozed?.id.contains("|followUp|snooze|") == true)
    // At the window's end it is dropped; a mark drops it too.
    let tooLate = PrayerSnooze(prayer: .asr, day: october3, requestedAt: instant("2026-10-03T15:36:00Z"))
    #expect(followUps(try PrayerReminderPlanner.plan(schedules: [today], preferences: preferences, log: PrayerLog(),
                                                     snoozes: [tooLate], now: instant("2026-10-03T15:36:00Z"))).allSatisfy { $0.prayer != .asr })
    var log = PrayerLog(); log.set(.prayed, day: october3, prayer: .asr, at: now)
    #expect(followUps(try PrayerReminderPlanner.plan(schedules: [today], preferences: preferences, log: log, snoozes: [snooze], now: now))
        .allSatisfy { $0.prayer != .asr })
}

@Test func followUpRulesDecodeFromOlderDocumentsAndValidate() throws {
    let old = Data(#"{"enabled":true,"minutesBefore":45}"#.utf8)
    let rule = try JSONDecoder().decode(PrayerReminderRule.self, from: old)
    #expect(rule == PrayerReminderRule(enabled: true, minutesBefore: 45, followUpEnabled: false, followUpMinutesBeforeEnd: 20))
    let roundTrip = PrayerReminderRule(enabled: false, minutesBefore: 5, followUpEnabled: true, followUpMinutesBeforeEnd: 90)
    #expect(try JSONDecoder().decode(PrayerReminderRule.self, from: JSONEncoder().encode(roundTrip)) == roundTrip)
    // An out-of-range stored value is clamped, so the document keeps loading.
    let wild = try JSONDecoder().decode(PrayerReminderRule.self, from: Data(#"{"enabled":true,"minutesBefore":15,"followUpMinutesBeforeEnd":500}"#.utf8))
    #expect(wild.followUpMinutesBeforeEnd == 120)
    #expect(throws: PrayerError.invalidRule) { try PrayerReminderRule(followUpMinutesBeforeEnd: 0).validate() }
    #expect(throws: PrayerError.invalidRule) { try PrayerReminderRule(followUpMinutesBeforeEnd: 121).validate() }
    // Older preference documents keep their rules and get follow-ups off.
    let preferences = Data(#"{"city":"Bursa","country":"Turkey","enabled":true,"remindersConfigured":true,"rules":["Asr",{"enabled":true,"minutesBefore":45}]}"#.utf8)
    let decoded = try JSONDecoder().decode(PrayerPreferences.self, from: preferences)
    #expect(decoded.rules[.asr] == PrayerReminderRule(enabled: true, minutesBefore: 45))
    #expect(Prayer.allCases.allSatisfy { decoded.rules[$0]?.followUpEnabled == false })
    var all = PrayerPreferences()
    try all.applyToAll(.init(followUpEnabled: true, followUpMinutesBeforeEnd: 30))
    #expect(Prayer.allCases.allSatisfy { all.rules[$0]?.followUpEnabled == true && all.rules[$0]?.followUpMinutesBeforeEnd == 30 })
}
