import Foundation
import Testing
import NovaCore

private let base = Date(timeIntervalSince1970: 1_792_400_000)
private func at(_ minutes: Double) -> Date { base.addingTimeInterval(minutes * 60) }

private func prayerSection() -> WidgetSnapshot.PrayerSection {
    // Day one fajr at +0, sunrise +90, dhuhr +420, asr +640, maghrib +860, isha +960; day two fajr at +1440.
    let names = ["Fajr", "sunrise", "Dhuhr", "Asr", "Maghrib", "Isha"]
    let offsets: [Double] = [0, 90, 420, 640, 860, 960]
    var moments = zip(names, offsets).map { WidgetSnapshot.PrayerMoment(name: $0, date: at($1)) }
    moments += zip(names, offsets).map { WidgetSnapshot.PrayerMoment(name: $0, date: at($1 + 1440)) }
    return .init(placeName: "Bursa", timeZoneIdentifier: "Europe/Istanbul", moments: moments.shuffled())
}

private func sample() -> WidgetSnapshot {
    let todoID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    return WidgetSnapshot(
        generatedAt: base, language: "tr", accent: "mint",
        clock: .init(showSeconds: true, use24Hour: true, worldZones: ["Europe/London", "Asia/Tokyo"]),
        prayer: prayerSection(),
        weather: .init(city: "Bursa", temperatureCelsius: 21.4, highCelsius: 24, lowCelsius: 12, condition: "clear",
                       symbolName: "sun.max.fill", isDay: true, fahrenheit: false, updatedAt: base, expiresAt: at(30),
                       hours: (1...8).map { .init(date: at(Double($0) * 60), temperatureCelsius: 20, symbolName: "sun.max.fill") }),
        system: .init(cpuPercent: 140, memoryPercent: 52, batteryPercent: 80, charging: false, sampledAt: base),
        todos: .init(openCount: 2, items: [.init(id: todoID, title: "Rapor"), .init(id: UUID(), title: "Spor")]),
        routines: .init(pomodoro: .init(phase: "work", completedSessions: 1,
                                        timer: .init(state: .running, endDate: at(25), remaining: 0, duration: 1500)),
                        water: .init(state: .paused, endDate: at(5), remaining: 600, duration: 3600)))
}

@Test func widgetSnapshotRoundTripsAndClamps() throws {
    let snapshot = sample()
    let data = try snapshot.encoded()
    #expect(WidgetSnapshot.decode(data) == .snapshot(snapshot))
    #expect(snapshot.version == WidgetSnapshot.currentVersion)
    #expect(snapshot.system?.cpuPercent == 100)
    #expect(snapshot.weather?.hours.count == 6)
    // A paused timer carries no end date.
    #expect(snapshot.routines?.water?.endDate == nil)
}

@Test func widgetSnapshotRejectsNewerAndGarbage() throws {
    var object = try JSONSerialization.jsonObject(with: sample().encoded()) as! [String: Any]
    object["version"] = WidgetSnapshot.currentVersion + 1
    #expect(WidgetSnapshot.decode(try JSONSerialization.data(withJSONObject: object)) == .newerVersion(WidgetSnapshot.currentVersion + 1))
    object["version"] = 0
    #expect(WidgetSnapshot.decode(try JSONSerialization.data(withJSONObject: object)) == .unreadable)
    #expect(WidgetSnapshot.decode(Data("not json".utf8)) == .unreadable)
    #expect(WidgetSnapshot.decode(Data(count: WidgetSharedContainer.maxSnapshotBytes + 1)) == .unreadable)
}

@Test func widgetSnapshotDropsOnlyTheBrokenSection() throws {
    var object = try JSONSerialization.jsonObject(with: sample().encoded()) as! [String: Any]
    object["weather"] = ["city": 3]
    object["futureField"] = true
    guard case .snapshot(let decoded) = WidgetSnapshot.decode(try JSONSerialization.data(withJSONObject: object)) else {
        Issue.record("expected a snapshot"); return
    }
    #expect(decoded.weather == nil)
    #expect(decoded.prayer == sample().prayer)
    #expect(decoded.todos?.items.count == 2)
}

@Test func widgetSnapshotReportsChangedKinds() {
    let old = sample()
    var new = old
    new.generatedAt = at(10)
    #expect(new.changedKinds(from: old).isEmpty)
    new.system?.memoryPercent = 60
    new.todos?.items[0].done = true
    #expect(new.changedKinds(from: old) == [.system, .todo])
    new.language = "en"
    #expect(new.changedKinds(from: old) == Set(NativeWidgetKind.allCases))
    #expect(old.changedKinds(from: nil) == Set(NativeWidgetKind.allCases))
}

@Test func nativeWidgetKindStrings() {
    for kind in NativeWidgetKind.allCases { #expect(NativeWidgetKind(kind: kind.kind) == kind) }
    #expect(NativeWidgetKind(kind: "com.other.widget.clock") == nil)
}

@Test func prayerSectionFindsNextAndDay() {
    let prayer = prayerSection()
    #expect(prayer.next(after: at(10))?.name == "Dhuhr") // sunrise is skipped
    #expect(prayer.previous(before: at(10))?.name == "Fajr")
    #expect(prayer.next(after: at(1000))?.name == "Fajr")
    // Isha after midnight (before the next fajr) stays on its day.
    let day = prayer.day(at: at(1430))
    #expect(day.count == 6)
    #expect(day.first?.date == at(0))
    #expect(prayer.day(at: at(1450)).first?.date == at(1440))
    // Before any fajr: the first day.
    #expect(prayer.day(at: at(-30)).first?.date == at(0))
    let dates = prayer.timelineDates(from: at(500), limit: 4)
    #expect(dates == [at(500), at(640), at(860), at(960)])
}

@Test func weatherSectionUnitsAndStaleness() {
    var weather = sample().weather!
    #expect(weather.display(21.4) == 21)
    weather.fahrenheit = true
    #expect(weather.display(20) == 68)
    #expect(!weather.isStale(at: at(60)))
    #expect(weather.isStale(at: at(95)))
}

@Test func routineTimerTogglesLikeTheApp() {
    let running = WidgetSnapshot.RoutineTimer(state: .running, endDate: at(25), remaining: 0, duration: 1500)
    #expect(running.remaining(at: at(5)) == 1200)
    let paused = running.toggled(at: at(5))
    #expect(paused.state == .paused && paused.remaining == 1200 && paused.endDate == nil)
    let resumed = paused.toggled(at: at(10))
    #expect(resumed.state == .running && resumed.endDate == at(30))
    let idle = WidgetSnapshot.RoutineTimer(state: .idle, endDate: nil, remaining: 0, duration: 600)
    #expect(idle.toggled(at: base).endDate == at(10))
}

@Test func queuedTapsShowBeforeTheAppAppliesThem() {
    let snapshot = sample()
    let id = snapshot.todos!.items[0].id
    let toggle = WidgetCommand(action: .toggleTodo(id), issuedAt: at(1))
    let pomodoro = WidgetCommand(action: .toggleRoutine(.pomodoro), issuedAt: at(2))
    let water = WidgetCommand(action: .toggleRoutine(.water), issuedAt: at(3))
    let shown = snapshot.applying([water, toggle, pomodoro])
    #expect(shown.todos?.items[0].done == true)
    #expect(shown.todos?.openCount == 1)
    #expect(shown.routines?.pomodoro?.timer.state == .paused)
    #expect(abs((shown.routines?.pomodoro?.timer.remaining ?? 0) - 23 * 60) < 0.001)
    #expect(shown.routines?.water?.state == .running)
    // Two taps cancel out; taps older than the snapshot are already in it.
    #expect(snapshot.applying([toggle, WidgetCommand(action: .toggleTodo(id), issuedAt: at(2))]).todos == snapshot.todos)
    #expect(snapshot.applying([WidgetCommand(action: .toggleTodo(id), issuedAt: at(-1))]) == snapshot)
    // Unknown ids and disabled routines are ignored.
    var off = snapshot; off.routines = .init(pomodoro: nil, water: nil)
    #expect(off.applying([pomodoro, WidgetCommand(action: .toggleTodo(UUID()), issuedAt: at(1))]) == off)
}

@Test func barStepsEndOnTheEndAndWidenInsteadOfOverflowing() {
    let now = Date(timeIntervalSinceReferenceDate: 1_000)
    let short = WidgetBarSteps.dates(from: now, to: now.addingTimeInterval(900), every: 300, limit: 72)
    #expect(short == [300, 600, 900].map { now.addingTimeInterval($0) })

    let long = WidgetBarSteps.dates(from: now, to: now.addingTimeInterval(36_000), every: 300, limit: 72)
    #expect(long.count == 72)
    #expect(long.last == now.addingTimeInterval(36_000))
    #expect(long.first == now.addingTimeInterval(500))

    #expect(WidgetBarSteps.dates(from: now, to: now, every: 300, limit: 72).isEmpty)
    #expect(WidgetBarSteps.dates(from: now, to: now.addingTimeInterval(10), every: 300, limit: 72) == [now.addingTimeInterval(10)])
}

@Test func mergedBarTimelineIsAscendingWithoutRepeats() {
    let now = Date(timeIntervalSinceReferenceDate: 1_000)
    let at = { (seconds: TimeInterval) in now.addingTimeInterval(seconds) }
    #expect(WidgetBarSteps.merged([at(0), at(600)], [at(300), at(600), at(600.4)]) == [at(0), at(300), at(600)])
}
