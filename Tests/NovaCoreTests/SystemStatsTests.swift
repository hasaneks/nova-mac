import Foundation
import Testing
import NovaCore

@Test func systemHistoryKeepsOnlyTheLastMinuteInOrder() {
    var history = SystemHistory()
    let start = Date(timeIntervalSince1970: 1_000_000)
    for second in 0..<90 { history.record(SystemSample(date: start.addingTimeInterval(TimeInterval(second)), cpu: Double(second)), interval: 1) }
    #expect(history.samples.first?.cpu == 29)
    #expect(history.samples.last?.cpu == 89)
    #expect(history.samples.count == 61)
    // A repeated timestamp never enters.
    history.record(SystemSample(date: start.addingTimeInterval(89), cpu: 0), interval: 1)
    #expect(history.samples.last?.cpu == 89)
    #expect(history.samples.count == 61)
}

@Test func systemHistoryRestartsWhenTheWallClockMovesBack() {
    var history = SystemHistory()
    let start = Date(timeIntervalSince1970: 1_500_000)
    for second in 0..<10 { history.record(SystemSample(date: start.addingTimeInterval(TimeInterval(second)), cpu: 1), interval: 1) }
    // The clock jumps back an hour: the chart restarts from the new reading instead of freezing.
    let earlier = start.addingTimeInterval(-3_600)
    history.record(SystemSample(date: earlier, cpu: 42), interval: 1)
    #expect(history.samples.count == 1)
    #expect(history.samples.first?.cpu == 42)
    history.record(SystemSample(date: earlier.addingTimeInterval(1), cpu: 43), interval: 1)
    #expect(history.samples.map(\.cpu) == [42, 43])
    #expect(history.segments(\.cpu, now: earlier.addingTimeInterval(1)).count == 1)
}

@Test func systemHistoryBreaksTheLineAcrossPauses() {
    var history = SystemHistory()
    let start = Date(timeIntervalSince1970: 1_700_000)
    for second in 0..<5 { history.record(SystemSample(date: start.addingTimeInterval(TimeInterval(second)), cpu: 10), interval: 1) }
    // Panel closed for 20 s, then reopened: a new run, no straight bridge across the gap.
    for second in 25..<28 { history.record(SystemSample(date: start.addingTimeInterval(TimeInterval(second)), cpu: 20), interval: 1) }
    let now = start.addingTimeInterval(27)
    let runs = history.segments(\.cpu, now: now)
    #expect(runs.map(\.count) == [5, 3])
    #expect(runs[1].allSatisfy { $0.value == 20 })
    #expect(history.points(\.cpu, now: now).count == 8)
}

@Test func systemHistoryKeepsOneRunAcrossACadenceChange() {
    var history = SystemHistory()
    let start = Date(timeIntervalSince1970: 1_800_000)
    // 3 s cadence, then the system tab asks for 1 s: the first fast reading lands up to 3 s later.
    history.record(SystemSample(date: start, cpu: 1), interval: 3)
    history.record(SystemSample(date: start.addingTimeInterval(3), cpu: 1), interval: 3)
    history.record(SystemSample(date: start.addingTimeInterval(6), cpu: 1), interval: 1)
    history.record(SystemSample(date: start.addingTimeInterval(7), cpu: 1), interval: 1)
    #expect(history.segments(\.cpu, now: start.addingTimeInterval(7)).count == 1)
    // A 3 s gap at 1 s cadence is a pause (more than 2.5 intervals).
    history.record(SystemSample(date: start.addingTimeInterval(10), cpu: 1), interval: 1)
    #expect(history.segments(\.cpu, now: start.addingTimeInterval(10)).count == 2)
}

@Test func systemHistoryIsBoundedEvenWithDenseSamples() {
    var history = SystemHistory()
    let start = Date(timeIntervalSince1970: 2_000_000)
    for tick in 0..<500 { history.record(SystemSample(date: start.addingTimeInterval(TimeInterval(tick) * 0.1), cpu: 1), interval: 1) }
    #expect(history.samples.count == SystemHistory.capacity)
}

@Test func systemHistoryPointsSpanTheWindowAndSkipMissingValues() {
    var history = SystemHistory()
    let now = Date(timeIntervalSince1970: 3_000_000)
    history.record(SystemSample(date: now.addingTimeInterval(-60), cpu: 10, gpu: nil), interval: 1)
    history.record(SystemSample(date: now.addingTimeInterval(-30), cpu: 20, gpu: 5), interval: 1)
    history.record(SystemSample(date: now, cpu: 30, gpu: 7), interval: 1)
    let cpu = history.points(\.cpu, now: now)
    #expect(cpu.map(\.x) == [0, 0.5, 1])
    #expect(cpu.map(\.value) == [10, 20, 30])
    #expect(history.points(\.gpu, now: now).count == 2)
    #expect(history.peak([\.cpu, \.gpu], now: now, floor: 50) == 50)
    #expect(history.peak([\.cpu], now: now, floor: 1) == 30)
}

@Test func diskRateRejectsResetsAndBadIntervals() {
    #expect(SystemRates.rate(previous: 1_000, current: 3_000, elapsed: 2) == 1_000)
    #expect(SystemRates.rate(previous: nil, current: 3_000, elapsed: 2) == nil)
    #expect(SystemRates.rate(previous: 5_000, current: 3_000, elapsed: 2) == nil)
    #expect(SystemRates.rate(previous: 1_000, current: 3_000, elapsed: 0) == nil)
    #expect(SystemRates.rate(previous: 1_000, current: 3_000, elapsed: .nan) == nil)
}

@Test func networkDeltaWrapsEachInterfaceCounter() {
    let previous: [String: UInt32] = ["en0": UInt32.max - 99, "en1": 500]
    let current: [String: UInt32] = ["en0": 100, "en1": 700, "en5": 9_999]
    // en0 wrapped: 99 + 1 + 100 = 200; en1: 200; en5 has no baseline.
    #expect(SystemRates.delta(previous: previous, current: current) == 400)
    #expect(SystemRates.delta(previous: [:], current: current) == 0)
}

@Test func diskDeltaIsTakenPerDevice() {
    let previous: [UInt64: UInt64] = [10: 1_000, 11: 5_000, 12: 9_000]
    // 10 grew by 500; 11 was ejected and 13 attached (no baseline); 12 was reset.
    let current: [UInt64: UInt64] = [10: 1_500, 12: 100, 13: 80_000_000]
    #expect(SystemRates.delta(previous: previous, current: current) == 500)
    #expect(SystemRates.delta(previous: [:], current: current) == 0)
    #expect(SystemRates.delta(previous: [10: 1], current: [10: 1]) == 0)
}

@Test func memoryUsedMatchesActivityMonitorAndClamps() {
    let used = SystemMemory.usedBytes(internalPages: 1_000, purgeablePages: 200, wiredPages: 300, compressorPages: 100,
                                      pageSize: 16_384, totalBytes: 1 << 40)
    #expect(used == 1_200 * 16_384)
    #expect(SystemMemory.usedBytes(internalPages: 100, purgeablePages: 200, wiredPages: 0, compressorPages: 0,
                                   pageSize: 4_096, totalBytes: 1 << 30) == 0)
    #expect(SystemMemory.usedBytes(internalPages: 1 << 30, purgeablePages: 0, wiredPages: 0, compressorPages: 0,
                                   pageSize: 16_384, totalBytes: 1 << 30) == 1 << 30)
    #expect(SystemMemory.usedBytes(internalPages: 1, purgeablePages: 0, wiredPages: 0, compressorPages: 0,
                                   pageSize: 0, totalBytes: 1) == nil)
}

@Test func thermalStateMapsToFourBadges() {
    #expect(ThermalLevel(.nominal) == .normal)
    #expect(ThermalLevel(.fair) == .warm)
    #expect(ThermalLevel(.serious) == .hot)
    #expect(ThermalLevel(.critical) == .critical)
    #expect(Set(ThermalLevel.allCases.map(\.localizationKey)).count == 4)
}

// MARK: - Keep awake

@Test func keepAwakePresetEndsAfterItsMinutes() throws {
    let now = Date(timeIntervalSince1970: 4_000_000)
    let session = try #require(KeepAwakeSession(.minutes(15), now: now))
    #expect(session.end == now.addingTimeInterval(900))
    #expect(session.remaining(at: now.addingTimeInterval(60)) == 840)
    #expect(session.compactRemaining(at: now) == "0:15")
    // Rounded up: the last seconds read 0:01, never 0:00.
    #expect(session.compactRemaining(at: now.addingTimeInterval(899)) == "0:01")
    #expect(!session.isExpired(at: now.addingTimeInterval(899)))
    #expect(session.isExpired(at: now.addingTimeInterval(900)))
    #expect(session.remaining(at: now.addingTimeInterval(2_000)) == 0)
    let hour = try #require(KeepAwakeSession(.minutes(65), now: now))
    #expect(hour.compactRemaining(at: now) == "1:05")
}

@Test func keepAwakeIndefiniteNeverExpires() throws {
    let now = Date(timeIntervalSince1970: 5_000_000)
    let session = try #require(KeepAwakeSession(.indefinite, now: now))
    #expect(session.end == nil)
    #expect(session.remaining(at: now.addingTimeInterval(1e6)) == nil)
    #expect(session.compactRemaining(at: now) == nil)
    #expect(!session.isExpired(at: now.addingTimeInterval(1e9)))
}

@Test func keepAwakeRejectsEmptyOrPastRequests() {
    let now = Date(timeIntervalSince1970: 6_000_000)
    #expect(KeepAwakeSession(.minutes(0), now: now) == nil)
    #expect(KeepAwakeSession(.minutes(-5), now: now) == nil)
    #expect(KeepAwakeSession(.until(now), now: now) == nil)
    #expect(KeepAwakeSession(.until(now.addingTimeInterval(-60)), now: now) == nil)
    #expect(KeepAwakeSession(.until(now.addingTimeInterval(3_600)), now: now)?.end == now.addingTimeInterval(3_600))
}

@Test func keepAwakeUntilTimeRollsToTomorrowWhenPast() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Istanbul"))
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 21, minute: 10)))
    let later = try #require(KeepAwakeSession.nextOccurrence(hour: 23, minute: 0, after: now, calendar: calendar))
    #expect(calendar.dateComponents([.day, .hour, .minute], from: later) == DateComponents(day: 18, hour: 23, minute: 0))
    let tomorrow = try #require(KeepAwakeSession.nextOccurrence(hour: 7, minute: 30, after: now, calendar: calendar))
    #expect(calendar.dateComponents([.day, .hour, .minute], from: tomorrow) == DateComponents(day: 19, hour: 7, minute: 30))
    #expect(KeepAwakeSession.nextOccurrence(hour: 24, minute: 0, after: now, calendar: calendar) == nil)
}

@Test func keepAwakeUntilChoicesAreHalfHourMarksAtLeastHalfAnHourAway() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Istanbul"))
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 21, minute: 10)))
    let choices = KeepAwakeSession.untilChoices(after: now, calendar: calendar, count: 3)
    let times = choices.map { calendar.dateComponents([.hour, .minute], from: $0) }
    #expect(times == [DateComponents(hour: 22, minute: 0), DateComponents(hour: 22, minute: 30), DateComponents(hour: 23, minute: 0)])
}

@Test func keepAwakeShowsOnlyWhenNothingElseClaimsTheWings() {
    let contents = NotchPreferences.defaultContents
    let alone = NotchCompactActivity(enabled: contents, routineRunning: false, musicPlaying: false,
                                     healthDown: false, agentAwaiting: false, keepAwake: true)
    #expect(alone.primary == .keepAwake)
    #expect(!alone.isEmpty)
    let music = NotchCompactActivity(enabled: contents, routineRunning: false, musicPlaying: true,
                                     healthDown: false, agentAwaiting: false, keepAwake: true)
    #expect(music.primary == .music)
    let alert = NotchCompactActivity(enabled: contents, routineRunning: false, musicPlaying: false,
                                     healthDown: true, agentAwaiting: false, keepAwake: true)
    #expect(alert.primary == .health)
    // A hidden system module does not hide a running hold.
    let hidden = NotchCompactActivity(enabled: [], routineRunning: false, musicPlaying: false,
                                      healthDown: false, agentAwaiting: false, keepAwake: true)
    #expect(hidden.primary == .keepAwake)
}
