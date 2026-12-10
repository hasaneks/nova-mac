import SwiftUI

/// The sky over the prayer location right now: phase from that day's prayer times
/// (fajr as dawn, maghrib as sunset, isha as dusk), sun position and the real moon phase.
struct PrayerSky: Equatable {
    var phase: SkyPhase
    var sunProgress: Double?
    var moonPhase: Double

    init(phase: SkyPhase, sunProgress: Double?, moonPhase: Double) {
        self.phase = phase; self.sunProgress = sunProgress; self.moonPhase = moonPhase
    }

    @MainActor init(store: AppStore) { self.init(schedules: store.prayerSchedules, now: store.now) }

    init(schedules: [PrayerSchedule], now: Date) {
        let valid = schedules.filter { (try? $0.validate()) != nil }
            .sorted { ($0.times[.fajr] ?? .distantPast) < ($1.times[.fajr] ?? .distantPast) }
        let schedule = valid.last { ($0.times[.fajr] ?? .distantFuture) <= now } ?? valid.first
        moonPhase = SkyPhase.moonPhase(at: now)
        if let times = schedule.flatMap(Self.times) {
            phase = SkyPhase.at(now, times: times)
            sunProgress = SkyPhase.sunProgress(now, times: times)
        } else {
            phase = .night
            sunProgress = nil
        }
    }

    static func times(_ schedule: PrayerSchedule) -> SkyPhase.Times? {
        guard let fajr = schedule.times[.fajr], let maghrib = schedule.times[.maghrib], let isha = schedule.times[.isha] else { return nil }
        return SkyPhase.Times(dawn: fajr, sunrise: schedule.sunrise ?? fajr.addingTimeInterval(80 * 60), sunset: maghrib, dusk: isha)
    }

    /// Luminous tints of the phase for rings, highlights and rim light (the sky gradient itself is too dark at night).
    var tint: [Color] { Self.tint(phase) }

    static func tint(_ phase: SkyPhase) -> [Color] {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        switch phase {
        case .night: return [rgb(110, 124, 255), rgb(176, 150, 255)]
        case .dawn: return [rgb(126, 128, 240), rgb(246, 150, 168)]
        case .morning: return [rgb(84, 168, 246), rgb(255, 190, 140)]
        case .day: return [rgb(40, 140, 240), rgb(96, 210, 250)]
        case .golden: return [rgb(255, 176, 76), rgb(240, 110, 120)]
        case .sunset: return [rgb(255, 140, 80), rgb(214, 88, 160)]
        case .dusk: return [rgb(150, 110, 240), rgb(96, 110, 230)]
        }
    }
}

/// Next/previous prayer and the day's times in the location's own time zone.
@MainActor struct PrayerTimeline {
    struct Moment { var prayer: Prayer; var date: Date; var schedule: PrayerSchedule }
    /// One row of the day; `prayer` is nil for sunrise.
    struct Entry { var name: String; var date: Date; var isNext: Bool; var isPast: Bool; var prayer: Prayer? = nil }

    let now: Date
    let next: Moment?
    let previous: Moment?

    init(store: AppStore) {
        now = store.now
        let moments = store.prayerSchedules.filter { (try? $0.validate()) != nil }.flatMap { schedule in
            schedule.times.map { Moment(prayer: $0.key, date: $0.value, schedule: schedule) }
        }.sorted { $0.date < $1.date }
        let now = store.now
        next = moments.first { $0.date > now && $0.date.timeIntervalSince(now) < 86_400 }
        previous = moments.last { $0.date <= now }
    }

    var minutesRemaining: Int { next.map { max(0, Int($0.date.timeIntervalSince(now) / 60)) } ?? 0 }

    /// The first minute after a prayer time arrives.
    var arrived: Bool { previous.map { now.timeIntervalSince($0.date) < 60 } ?? false }

    /// Elapsed share of the interval between the previous and the next prayer.
    var progress: Double {
        guard let next, let previous else { return 0 }
        let span = next.date.timeIntervalSince(previous.date)
        return span > 0 ? min(1, max(0, now.timeIntervalSince(previous.date) / span)) : 0
    }

    /// The next prayer's day, with sunrise after fajr.
    var dayEntries: [Entry] {
        guard let next else { return [] }
        let schedule = next.schedule
        var entries: [Entry] = []
        for prayer in Prayer.allCases {
            if let date = schedule.times[prayer] {
                entries.append(.init(name: L("prayer." + prayer.rawValue), date: date, isNext: prayer == next.prayer && date == next.date,
                                     isPast: date <= now, prayer: prayer))
            }
            if prayer == .fajr, let sunrise = schedule.sunrise {
                entries.append(.init(name: L("prayer.sunrise"), date: sunrise, isNext: false, isPast: sunrise <= now))
            }
        }
        return entries
    }

    static func remainingText(minutes: Int) -> String {
        minutes >= 60
            ? String(format: "%d %@ %d %@", minutes / 60, L("unit.hours"), minutes % 60, L("unit.minutes"))
            : "\(minutes) " + L("unit.minutes")
    }

    /// "Tomorrow" / "Yarın" from the system's own relative wording; independent of the wall clock.
    static func tomorrowText(locale: Locale) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        formatter.formattingContext = .beginningOfSentence
        return formatter.localizedString(from: DateComponents(day: 1))
    }

    static func time(_ date: Date, zone: String, locale: Locale) -> String {
        ClockPreferences(format: .h24, timezoneIdentifier: zone, showDate: false, showSeconds: false)
            .time(date: date, locale: locale, deviceTimeZone: .current, defaultShowSeconds: false)
    }

    static func symbol(_ prayer: Prayer?) -> String {
        switch prayer {
        case .fajr?: "sun.horizon"
        case nil: "sunrise"
        case .dhuhr?: "sun.max"
        case .asr?: "sun.min"
        case .maghrib?: "sunset"
        case .isha?: "moon.stars"
        }
    }
}
