import Foundation
import Testing
import NovaCore

private let logDay = PrayerDay(year: 2026, month: 10, day: 18)
private let stamp = Date(timeIntervalSince1970: 1_792_000_000)

@Test func prayerMarksCycleAndRoundTrip() throws {
    var log = PrayerLog()
    #expect(log.mark(day: logDay, prayer: .dhuhr) == nil)
    #expect(log.cycle(day: logDay, prayer: .dhuhr, at: stamp) == .prayed)
    #expect(log.cycle(day: logDay, prayer: .dhuhr, at: stamp) == .qada)
    #expect(log.cycle(day: logDay, prayer: .dhuhr, at: stamp) == .missed)
    #expect(log.cycle(day: logDay, prayer: .dhuhr, at: stamp) == nil)
    #expect(log.isEmpty)
    log.set(.prayed, day: logDay, prayer: .fajr, at: stamp)
    log.set(.qada, day: logDay.adding(days: -1), prayer: .isha, at: stamp)
    #expect(log.entry(day: logDay, prayer: .fajr) == PrayerLogEntry(mark: .prayed, markedAt: stamp))
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
    #expect(try decoder.decode(PrayerLog.self, from: encoder.encode(log)) == log)
    // Unknown prayers, impossible days and bad marks are skipped, not fatal.
    let messy = Data("""
    {"version":1,"entries":[{"day":"2026-10-18","prayer":"Asr","mark":"prayed","markedAt":"2026-10-18T12:00:00Z"},
     {"day":"2026-02-30","prayer":"Asr","mark":"prayed","markedAt":"2026-10-18T12:00:00Z"},
     {"day":"2026-10-18","prayer":"Witr","mark":"prayed","markedAt":"2026-10-18T12:00:00Z"},
     {"day":"2026-10-18","prayer":"Fajr","mark":"maybe","markedAt":"2026-10-18T12:00:00Z"}]}
    """.utf8)
    let decoded = try decoder.decode(PrayerLog.self, from: messy)
    #expect(decoded.count == 1 && decoded.mark(day: logDay, prayer: .asr) == .prayed)
}

@Test func prayerLogDaysAreCivilDaysOfTheLocation() {
    #expect(PrayerDay(year: 2026, month: 3, day: 1).adding(days: -1) == PrayerDay(year: 2026, month: 2, day: 28))
    #expect(PrayerDay(year: 2026, month: 12, day: 31).adding(days: 1) == PrayerDay(year: 2027, month: 1, day: 1))
    #expect(PrayerDay(year: 2026, month: 3, day: 29).adding(days: 1) == PrayerDay(year: 2026, month: 3, day: 30))
    // 01:30 in Istanbul is already the 19th there while it is still the 18th in New York.
    let instant = ISO8601DateFormatter().date(from: "2026-10-18T22:30:00Z")!
    #expect(PrayerDay(date: instant, timeZone: TimeZone(identifier: "Europe/Istanbul")!) == logDay.adding(days: 1))
    #expect(PrayerDay(date: instant, timeZone: TimeZone(identifier: "America/New_York")!) == logDay)
    // Notification payloads carry the day as its log key.
    #expect(PrayerDay(logKey: logDay.logKey) == logDay)
    #expect(PrayerDay(logKey: "2026-02-30") == nil)
    #expect(PrayerDay(logKey: "18-10-2026") == nil)
    #expect(PrayerLog.week(endingAt: logDay).first == PrayerDay(year: 2026, month: 10, day: 12))
    #expect(PrayerLog.week(endingAt: logDay).count == 7)
}

@Test func prayerWeekSummaryAndStreak() {
    var log = PrayerLog()
    for offset in 1...3 { for prayer in Prayer.allCases { log.set(.prayed, day: logDay.adding(days: -offset), prayer: prayer, at: stamp) } }
    log.set(.qada, day: logDay.adding(days: -2), prayer: .asr, at: stamp)
    log.set(.missed, day: logDay.adding(days: -5), prayer: .fajr, at: stamp)
    log.set(.prayed, day: logDay, prayer: .fajr, at: stamp)
    // Today is unfinished, so the streak counts back from yesterday; qada keeps it.
    #expect(log.streak(today: logDay) == 3)
    let week = log.kept(in: PrayerLog.week(endingAt: logDay))
    #expect(week.kept == 16 && week.total == 35)
    for prayer in Prayer.allCases { log.set(.prayed, day: logDay, prayer: prayer, at: stamp) }
    #expect(log.streak(today: logDay) == 4)
    log.set(.missed, day: logDay.adding(days: -2), prayer: .asr, at: stamp)
    #expect(log.streak(today: logDay) == 2)
}

@Test func prayerMomentsFireOnceInTheirMinuteAndNeverReplay() throws {
    func fixture(_ day: String) -> Data {
        Data("""
        {"code":200,"data":{"timings":{"Fajr":"05:47","Sunrise":"07:11","Dhuhr":"12:54","Asr":"15:57","Maghrib":"18:27","Isha":"19:45"},"date":{"gregorian":{"date":"\(day)"}},"meta":{"timezone":"Europe/Istanbul"}}}
        """.utf8)
    }
    let today = try AlAdhanParser.parse(fixture("18-10-2026"), expectedDay: logDay)
    let tomorrow = try AlAdhanParser.parse(fixture("19-10-2026"), expectedDay: logDay.adding(days: 1))
    let at = { (iso: String) in ISO8601DateFormatter().date(from: iso)! }
    var log = PrayerLog()
    // Asr arrives at 15:57 Istanbul (12:57Z): asr arrived, and dhuhr's window closed unmarked.
    let asr = PrayerMoments.due(schedules: [today, tomorrow], log: log, now: at("2026-10-18T12:57:20Z"), arrivals: true, tracking: true)
    #expect(asr == [.unmarked(.dhuhr, logDay), .arrived(.asr, logDay)])
    #expect(asr.map(\.id) == ["unmarked|2026-10-18|Dhuhr", "arrived|2026-10-18|Asr"])
    // A marked prayer is not nudged; channels can be off independently.
    log.set(.prayed, day: logDay, prayer: .dhuhr, at: stamp)
    #expect(PrayerMoments.due(schedules: [today, tomorrow], log: log, now: at("2026-10-18T12:57:20Z"), arrivals: false, tracking: true).isEmpty)
    #expect(PrayerMoments.due(schedules: [today], log: PrayerLog(), now: at("2026-10-18T12:57:20Z"), arrivals: true, tracking: false) == [.arrived(.asr, logDay)])
    // Waking an hour later replays nothing.
    #expect(PrayerMoments.due(schedules: [today, tomorrow], log: PrayerLog(), now: at("2026-10-18T13:57:00Z"), arrivals: true, tracking: true).isEmpty)
    // Isha's window closes at the next day's fajr, and only when that day is loaded.
    let fajr = at("2026-10-19T02:47:10Z")
    #expect(PrayerMoments.due(schedules: [today, tomorrow], log: PrayerLog(), now: fajr, arrivals: false, tracking: true) == [.unmarked(.isha, logDay)])
    #expect(PrayerMoments.due(schedules: [today], log: PrayerLog(), now: fajr, arrivals: false, tracking: true).isEmpty)
}

@Test func prayerLogFileIsPrivatePrunedAndCapped() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PrayerLog-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = PrayerLogFile(url: folder.appendingPathComponent("NovaMac/prayer-log.json"))
    #expect(try file.load().isEmpty)
    var log = PrayerLog()
    log.set(.prayed, day: logDay, prayer: .maghrib, at: stamp)
    log.set(.prayed, day: logDay.adding(days: -399), prayer: .fajr, at: stamp)
    log.set(.prayed, day: logDay.adding(days: -400), prayer: .fajr, at: stamp)
    try file.save(log, today: logDay)
    let attributes = try FileManager.default.attributesOfItem(atPath: file.url.path)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    let loaded = try file.load()
    #expect(loaded.count == 2)
    #expect(loaded.mark(day: logDay.adding(days: -400), prayer: .fajr) == nil)
    try file.save(loaded, today: logDay)
    #expect(try file.load() == loaded)
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: file.url.deletingLastPathComponent().path)
    #expect(leftovers == ["prayer-log.json"])
    try Data(count: PrayerLog.maximumFileSize + 1).write(to: file.url)
    #expect(throws: DocumentError.self) { try file.load() }
}
