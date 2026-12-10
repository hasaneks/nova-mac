import Foundation

public enum Prayer: String, Codable, CaseIterable, Identifiable, Sendable {
    case fajr = "Fajr", dhuhr = "Dhuhr", asr = "Asr", maghrib = "Maghrib", isha = "Isha"
    public var id: String { rawValue }
}

public enum PrayerError: Error, Equatable { case invalidRule, invalidLocation, invalidDay, invalidTimeZone, invalidResponse, mismatchedDay, missingTiming, invalidTiming, invalidHTTP }

public struct PrayerReminderRule: Codable, Equatable, Sendable {
    public static let followUpMinutesRange = 1...120
    public var enabled: Bool
    public var minutesBefore: Int
    /// A second reminder before the prayer's window ends, only while the prayer is unmarked.
    public var followUpEnabled: Bool
    /// Minutes before the window ends (the next prayer time; fajr's is sunrise).
    public var followUpMinutesBeforeEnd: Int
    /// Every prayer reminds a quarter hour ahead unless the user changes it.
    public init(enabled: Bool = true, minutesBefore: Int = 15, followUpEnabled: Bool = false, followUpMinutesBeforeEnd: Int = 20) {
        self.enabled = enabled; self.minutesBefore = minutesBefore
        self.followUpEnabled = followUpEnabled; self.followUpMinutesBeforeEnd = followUpMinutesBeforeEnd
    }
    public func validate() throws {
        guard (0...180).contains(minutesBefore), Self.followUpMinutesRange.contains(followUpMinutesBeforeEnd) else { throw PrayerError.invalidRule }
    }

    private enum CodingKeys: String, CodingKey { case enabled, minutesBefore, followUpEnabled, followUpMinutesBeforeEnd }

    /// Documents saved before follow-ups existed load with the follow-up off.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PrayerReminderRule()
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        minutesBefore = try values.decodeIfPresent(Int.self, forKey: .minutesBefore) ?? defaults.minutesBefore
        followUpEnabled = try values.decodeIfPresent(Bool.self, forKey: .followUpEnabled) ?? defaults.followUpEnabled
        // An out-of-range follow-up never invalidates the before-reminders stored next to it.
        let followUp = try values.decodeIfPresent(Int.self, forKey: .followUpMinutesBeforeEnd) ?? defaults.followUpMinutesBeforeEnd
        followUpMinutesBeforeEnd = min(Self.followUpMinutesRange.upperBound, max(Self.followUpMinutesRange.lowerBound, followUp))
    }
}

public struct PrayerPreferences: Codable, Equatable, Sendable {
    public static let defaultCity = "Istanbul"
    public var city: String
    public var country: String
    public var timeZoneIdentifier: String?
    /// Coordinates of the chosen place; when present they are queried before the city name.
    public var latitude: Double?
    public var longitude: Double?
    /// Label shown for the place ("Nilüfer, Bursa"); falls back to `city`.
    public var displayName: String?
    public var enabled: Bool
    public var notificationEnabled: Bool
    public var notchEnabled: Bool
    public var soundEnabled: Bool
    public var rules: [Prayer: PrayerReminderRule]
    /// False only for documents saved before reminders defaulted to on; decoding then applies the defaults once.
    public var remindersConfigured: Bool
    /// Prayed / missed / qada log in the notch and widgets.
    public var trackingEnabled: Bool

    public init(city: String = PrayerPreferences.defaultCity, country: String = "Turkey", timeZoneIdentifier: String? = nil,
                latitude: Double? = nil, longitude: Double? = nil, displayName: String? = nil,
                enabled: Bool = false, notificationEnabled: Bool = true, notchEnabled: Bool = true,
                soundEnabled: Bool = false, rules: [Prayer: PrayerReminderRule] = [:], trackingEnabled: Bool = true) {
        self.city = city; self.country = country; self.timeZoneIdentifier = timeZoneIdentifier
        self.latitude = latitude; self.longitude = longitude; self.displayName = displayName
        self.enabled = enabled; self.notificationEnabled = notificationEnabled
        self.notchEnabled = notchEnabled; self.soundEnabled = soundEnabled
        self.rules = Dictionary(uniqueKeysWithValues: Prayer.allCases.map { ($0, rules[$0] ?? .init()) })
        self.remindersConfigured = true
        self.trackingEnabled = trackingEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case city, country, timeZoneIdentifier, latitude, longitude, displayName, enabled, notificationEnabled, notchEnabled
        case soundEnabled, rules, remindersConfigured, trackingEnabled
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PrayerPreferences()
        city = try values.decodeIfPresent(String.self, forKey: .city) ?? defaults.city
        country = try values.decodeIfPresent(String.self, forKey: .country) ?? defaults.country
        timeZoneIdentifier = try values.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
        latitude = try values.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try values.decodeIfPresent(Double.self, forKey: .longitude)
        displayName = try values.decodeIfPresent(String.self, forKey: .displayName)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        notificationEnabled = try values.decodeIfPresent(Bool.self, forKey: .notificationEnabled) ?? defaults.notificationEnabled
        notchEnabled = try values.decodeIfPresent(Bool.self, forKey: .notchEnabled) ?? defaults.notchEnabled
        soundEnabled = try values.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? defaults.soundEnabled
        let stored = try values.decodeIfPresent([Prayer: PrayerReminderRule].self, forKey: .rules) ?? [:]
        rules = Dictionary(uniqueKeysWithValues: Prayer.allCases.map { ($0, stored[$0] ?? .init()) })
        trackingEnabled = try values.decodeIfPresent(Bool.self, forKey: .trackingEnabled) ?? defaults.trackingEnabled
        remindersConfigured = try values.decodeIfPresent(Bool.self, forKey: .remindersConfigured) ?? false
        if !remindersConfigured { applyReminderDefaults(keepNotch: values.contains(.notchEnabled)) }
    }

    /// The rule older documents stored for a prayer the user never touched.
    public static let legacyDefaultRule = PrayerReminderRule(enabled: false, minutesBefore: 10)

    /// One-time upgrade: every untouched prayer reminds 15 minutes ahead on the notch and as a notification.
    /// Rules the user changed and a stored notch choice (`keepNotch`) survive. A place the user already chose
    /// turns reminders on; the untouched default city stays opt-in.
    public mutating func applyReminderDefaults(keepNotch: Bool = false) {
        rules = Dictionary(uniqueKeysWithValues: Prayer.allCases.map { prayer in
            let stored = rules[prayer]
            return (prayer, stored == nil || stored == Self.legacyDefaultRule ? PrayerReminderRule() : stored!)
        })
        if !keepNotch { notchEnabled = true }
        notificationEnabled = true
        if hasChosenLocation { enabled = true }
        remindersConfigured = true
    }

    /// True once the user picked a place (search, current location or a manual city).
    public var hasChosenLocation: Bool {
        timeZoneIdentifier != nil || hasCoordinates || city != Self.defaultCity
    }

    public var hasCoordinates: Bool { latitude != nil && longitude != nil }

    /// What the UI shows for the place.
    public var placeName: String {
        let name = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Geocoders may repeat a name whose city and province match ("Bursa, Bursa").
        return PlaceName.cleaned(name.isEmpty ? city : name)
    }

    /// The location part of the preferences; a change here needs new prayer times.
    public func sameLocation(as other: PrayerPreferences) -> Bool {
        city == other.city && country == other.country && timeZoneIdentifier == other.timeZoneIdentifier
            && latitude == other.latitude && longitude == other.longitude
    }

    public func validate() throws {
        guard !city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              city.count <= 200, country.count <= 200, (displayName?.count ?? 0) <= 200 else { throw PrayerError.invalidLocation }
        if let zone = timeZoneIdentifier, TimeZone(identifier: zone) == nil { throw PrayerError.invalidTimeZone }
        switch (latitude, longitude) {
        case (nil, nil): break
        case let (latitude?, longitude?):
            guard latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude), (-180...180).contains(longitude) else {
                throw PrayerError.invalidLocation
            }
        default: throw PrayerError.invalidLocation
        }
        for rule in rules.values { try rule.validate() }
    }
    /// Copies the whole rule, including the follow-up, to every prayer.
    public mutating func applyToAll(_ rule: PrayerReminderRule) throws {
        try rule.validate()
        rules = Dictionary(uniqueKeysWithValues: Prayer.allCases.map { ($0, rule) })
    }
}

/// A civil day in the selected location, independent of device language and time zone.
public struct PrayerDay: Codable, Equatable, Hashable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int
    public init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }
    public init(date: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        year = parts.year!; month = parts.month!; day = parts.day!
    }
    public var apiValue: String { String(format: "%02d-%02d-%04d", day, month, year) }
    public func start(in timeZone: TimeZone) throws -> Date {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        guard (1...9999).contains(year), let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              PrayerDay(date: date, timeZone: timeZone) == self else { throw PrayerError.invalidDay }
        return calendar.startOfDay(for: date)
    }
}

public struct PrayerSchedule: Codable, Equatable, Sendable {
    public let day: PrayerDay
    public let timeZoneIdentifier: String
    public let times: [Prayer: Date]
    public let sunrise: Date?
    public init(day: PrayerDay, timeZoneIdentifier: String, times: [Prayer: Date], sunrise: Date? = nil) {
        self.day = day; self.timeZoneIdentifier = timeZoneIdentifier; self.times = times; self.sunrise = sunrise
    }
    public func validate() throws {
        guard let zone = TimeZone(identifier: timeZoneIdentifier) else { throw PrayerError.invalidTimeZone }
        let start = try day.start(in: zone)
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let nextDay = calendar.date(byAdding: .day, value: 1, to: start)!
        let end = calendar.date(byAdding: .day, value: 2, to: start)!
        guard Set(times.keys) == Set(Prayer.allCases) else { throw PrayerError.missingTiming }
        let ordered = Prayer.allCases.compactMap { times[$0] }
        guard ordered.allSatisfy({ $0.timeIntervalSince1970.isFinite && $0 >= start && $0 < end }),
              times[.fajr]! < nextDay,
              zip(ordered, ordered.dropFirst()).allSatisfy({ $0 < $1 }) else { throw PrayerError.invalidTiming }
        if let sunrise {
            guard sunrise > times[.fajr]!, sunrise < times[.dhuhr]! else { throw PrayerError.invalidTiming }
        }
    }
    public func nextPrayer(after now: Date) -> Prayer? {
        times.filter { $0.value > now }.min { $0.value < $1.value }?.key
    }
}

public enum PrayerReminderKind: String, Sendable {
    /// Ahead of the prayer time.
    case before
    /// Before the prayer's window ends, while it is still unmarked.
    case followUp
}

public struct PrayerReminder: Equatable, Identifiable, Sendable {
    public let id: String
    public let prayer: Prayer
    public let prayerDate: Date
    public let fireDate: Date
    public let notificationEnabled: Bool
    public let notchEnabled: Bool
    public let soundEnabled: Bool
    public let kind: PrayerReminderKind
    /// The schedule's civil day in the prayer location (the log's day).
    public let day: PrayerDay?
    /// When the prayer's window ends; follow-ups only.
    public let windowEnd: Date?

    public init(id: String, prayer: Prayer, prayerDate: Date, fireDate: Date, notificationEnabled: Bool, notchEnabled: Bool,
                soundEnabled: Bool, kind: PrayerReminderKind = .before, day: PrayerDay? = nil, windowEnd: Date? = nil) {
        self.id = id; self.prayer = prayer; self.prayerDate = prayerDate; self.fireDate = fireDate
        self.notificationEnabled = notificationEnabled; self.notchEnabled = notchEnabled; self.soundEnabled = soundEnabled
        self.kind = kind; self.day = day; self.windowEnd = windowEnd
    }

    /// Whole minutes left in the window when a follow-up fires.
    public var minutesLeft: Int? {
        windowEnd.map { max(0, Int(($0.timeIntervalSince(fireDate) / 60).rounded())) }
    }
}

/// A follow-up the user pushed back from its notification.
public struct PrayerSnooze: Equatable, Hashable, Sendable {
    public static let defaultMinutes = 10
    public let prayer: Prayer
    public let day: PrayerDay
    public let fireDate: Date
    public init(prayer: Prayer, day: PrayerDay, fireDate: Date) { self.prayer = prayer; self.day = day; self.fireDate = fireDate }
    public init(prayer: Prayer, day: PrayerDay, requestedAt: Date, minutes: Int = PrayerSnooze.defaultMinutes) {
        self.init(prayer: prayer, day: day, fireDate: requestedAt.addingTimeInterval(Double(minutes) * 60))
    }
}

/// Every reminder for the loaded days, and whether any loaded day could not be planned.
public struct PrayerReminderPlan: Equatable, Sendable {
    public var reminders: [PrayerReminder]
    public var hasInvalidSchedule: Bool
    public init(reminders: [PrayerReminder] = [], hasInvalidSchedule: Bool = false) {
        self.reminders = reminders; self.hasInvalidSchedule = hasInvalidSchedule
    }
}

public enum PrayerReminderPlanner {
    public static func plan(schedule: PrayerSchedule, preferences: PrayerPreferences, now: Date) throws -> [PrayerReminder] {
        try preferences.validate()
        try schedule.validate()
        guard let zone = TimeZone(identifier: schedule.timeZoneIdentifier) else { throw PrayerError.invalidTimeZone }
        let scheduleStart = try schedule.day.start(in: zone)
        if let selectedZone = preferences.timeZoneIdentifier, selectedZone != schedule.timeZoneIdentifier { throw PrayerError.invalidTimeZone }
        let calendar = zoneCalendar(zone)
        let todayStart = calendar.startOfDay(for: now)
        // Yesterday is valid only while its explicit midnight-crossing prayer remains ahead.
        if scheduleStart < todayStart {
            guard calendar.date(byAdding: .day, value: 1, to: scheduleStart) == todayStart,
                  schedule.times.values.contains(where: { $0 >= todayStart && $0 > now }) else { throw PrayerError.mismatchedDay }
        }
        guard preferences.enabled, preferences.notificationEnabled || preferences.notchEnabled || preferences.soundEnabled else { return [] }
        return Prayer.allCases.compactMap { prayer in
            let rule = preferences.rules[prayer] ?? .init()
            guard rule.enabled, let prayerDate = schedule.times[prayer] else { return nil }
            let fireDate = prayerDate.addingTimeInterval(-Double(rule.minutesBefore) * 60)
            guard fireDate > now else { return nil }
            let id = "prayer.\(preferences.city).\(preferences.country).\(schedule.timeZoneIdentifier).\(schedule.day.apiValue).\(prayer.rawValue).\(rule.minutesBefore)"
            return PrayerReminder(id: id, prayer: prayer, prayerDate: prayerDate, fireDate: fireDate,
                                  notificationEnabled: preferences.notificationEnabled, notchEnabled: preferences.notchEnabled,
                                  soundEnabled: preferences.soundEnabled, day: schedule.day)
        }.sorted { $0.fireDate < $1.fireDate }
    }

    /// Before-reminders and follow-ups for all loaded days. A follow-up fires `followUpMinutesBeforeEnd` before the
    /// prayer's window ends (fajr → sunrise, dhuhr → asr, asr → maghrib, maghrib → isha, isha → the next day's fajr),
    /// never at or before the prayer time, and only while tracking is on and the prayer has no mark. A window whose end
    /// is not loaded has no follow-up. A snooze fires once more inside the same window. Every date is an absolute
    /// instant from the location's own schedules, so the device time zone never matters.
    public static func plan(schedules: [PrayerSchedule], preferences: PrayerPreferences, log: PrayerLog,
                            snoozes: [PrayerSnooze] = [], now: Date) throws -> PrayerReminderPlan {
        try preferences.validate()
        var result = PrayerReminderPlan()
        var planned: [String: PrayerReminder] = [:]
        var usable: [PrayerSchedule] = []
        for schedule in schedules {
            do {
                // A stale day must not hide a valid current day in the same batch.
                for reminder in try plan(schedule: schedule, preferences: preferences, now: now) { planned[reminder.id] = reminder }
                usable.append(schedule)
            } catch PrayerError.mismatchedDay {
                // Yesterday's times are past, but its isha window may stay open until today's fajr.
                usable.append(schedule)
            } catch {
                result.hasInvalidSchedule = true
            }
        }
        guard preferences.enabled, preferences.trackingEnabled,
              preferences.notificationEnabled || preferences.notchEnabled || preferences.soundEnabled else {
            result.reminders = planned.values.sorted(by: order); return result
        }
        for schedule in usable {
            for prayer in Prayer.allCases {
                let rule = preferences.rules[prayer] ?? .init()
                guard rule.followUpEnabled, log.mark(day: schedule.day, prayer: prayer) == nil,
                      let prayerDate = schedule.times[prayer],
                      let end = windowEnd(of: prayer, in: schedule, schedules: usable), end > prayerDate else { continue }
                let base = "prayer.\(preferences.city).\(preferences.country).\(schedule.timeZoneIdentifier).\(schedule.day.apiValue).\(prayer.rawValue)"
                func followUp(id: String, fireDate: Date) -> PrayerReminder {
                    PrayerReminder(id: id, prayer: prayer, prayerDate: prayerDate, fireDate: fireDate,
                                   notificationEnabled: preferences.notificationEnabled, notchEnabled: preferences.notchEnabled,
                                   soundEnabled: preferences.soundEnabled, kind: .followUp, day: schedule.day, windowEnd: end)
                }
                let fireDate = end.addingTimeInterval(-Double(rule.followUpMinutesBeforeEnd) * 60)
                if fireDate > prayerDate, fireDate > now {
                    let reminder = followUp(id: base + ".\(rule.followUpMinutesBeforeEnd)|followUp", fireDate: fireDate)
                    planned[reminder.id] = reminder
                }
                // Only the latest snooze of the prayer counts, and never at or after the window's end.
                if let snooze = snoozes.filter({ $0.prayer == prayer && $0.day == schedule.day }).max(by: { $0.fireDate < $1.fireDate }),
                   snooze.fireDate > now, snooze.fireDate > prayerDate, snooze.fireDate < end {
                    let reminder = followUp(id: base + "|followUp|snooze|\(Int(snooze.fireDate.timeIntervalSince1970))", fireDate: snooze.fireDate)
                    planned[reminder.id] = reminder
                }
            }
        }
        result.reminders = planned.values.sorted(by: order)
        return result
    }

    /// When the prayer's window ends; nil when that moment is not among the loaded schedules.
    public static func windowEnd(of prayer: Prayer, in schedule: PrayerSchedule, schedules: [PrayerSchedule]) -> Date? {
        switch prayer {
        case .fajr: return schedule.sunrise
        case .dhuhr: return schedule.times[.asr]
        case .asr: return schedule.times[.maghrib]
        case .maghrib: return schedule.times[.isha]
        case .isha:
            let next = schedule.day.adding(days: 1)
            return schedules.first { $0.day == next && $0.timeZoneIdentifier == schedule.timeZoneIdentifier }?.times[.fajr]
        }
    }

    private static func order(_ lhs: PrayerReminder, _ rhs: PrayerReminder) -> Bool {
        lhs.fireDate == rhs.fireDate ? lhs.id < rhs.id : lhs.fireDate < rhs.fireDate
    }
    private static func zoneCalendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone; return calendar
    }
}

public enum AlAdhanParser {
    private struct Envelope: Decodable { let code: Int; let data: Payload }
    private struct Payload: Decodable { let timings: [String: String]; let date: Dates; let meta: Metadata }
    private struct Dates: Decodable { let gregorian: Gregorian }
    private struct Gregorian: Decodable { let date: String }
    private struct Metadata: Decodable { let timezone: String }
    public static func parse(_ data: Data, expectedDay: PrayerDay) throws -> PrayerSchedule {
        let envelope: Envelope
        do { envelope = try JSONDecoder().decode(Envelope.self, from: data) } catch { throw PrayerError.invalidResponse }
        guard envelope.code == 200 else { throw PrayerError.invalidResponse }
        let payload = envelope.data
        guard payload.date.gregorian.date == expectedDay.apiValue else { throw PrayerError.mismatchedDay }
        guard let zone = TimeZone(identifier: payload.meta.timezone) else { throw PrayerError.invalidTimeZone }
        let start = try expectedDay.start(in: zone)
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        func time(_ text: String) throws -> Date {
            // Provider returns HH:mm, optionally followed by a time-zone abbreviation.
            let clock = text.split(separator: " ", omittingEmptySubsequences: true).first ?? ""
            let parts = clock.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
                  let hour = Int(parts[0]), let minute = Int(parts[1]), (0...47).contains(hour), (0...59).contains(minute),
                  let dateDay = calendar.date(byAdding: .day, value: hour / 24, to: start) else { throw PrayerError.invalidTiming }
            let dayParts = calendar.dateComponents([.year, .month, .day], from: dateDay)
            var components = dayParts; components.hour = hour % 24; components.minute = minute; components.second = 0
            // Strict match rejects nonexistent wall-clock times during a spring DST transition.
            guard let result = calendar.nextDate(after: dateDay.addingTimeInterval(-1), matching: components,
                                                 matchingPolicy: .strict, repeatedTimePolicy: .first, direction: .forward),
                  calendar.isDate(result, inSameDayAs: dateDay) else { throw PrayerError.invalidTiming }
            return result
        }
        var times: [Prayer: Date] = [:]
        for prayer in Prayer.allCases {
            guard let value = payload.timings[prayer.rawValue] else { throw PrayerError.missingTiming }
            times[prayer] = try time(value)
        }
        let ordered = Prayer.allCases.compactMap { times[$0] }
        guard zip(ordered, ordered.dropFirst()).allSatisfy({ $0 < $1 }) else { throw PrayerError.invalidTiming }
        let sunrise = try payload.timings["Sunrise"].map(time)
        let schedule = PrayerSchedule(day: expectedDay, timeZoneIdentifier: payload.meta.timezone, times: times, sunrise: sunrise)
        try schedule.validate()
        return schedule
    }
}

/// API reference: https://aladhan.com/prayer-times-api (timings by coordinates, timingsByCity).
public actor AlAdhanClient {
    private let transport: HTTPTransport
    public init(transport: @escaping HTTPTransport = HTTPClient.live) { self.transport = transport }

    /// Coordinates first (district names such as "Nilüfer" are not geocoded by the provider); the city query is the fallback.
    public static func requests(day: PrayerDay, preferences: PrayerPreferences) throws -> [URLRequest] {
        try preferences.validate()
        // Turkey follows the Diyanet method; elsewhere omitting it lets the provider pick the nearest authority.
        let method: [URLQueryItem] = preferences.timeZoneIdentifier == "Europe/Istanbul" ? [.init(name: "method", value: "13")] : []
        var urls: [URL] = []
        if let latitude = preferences.latitude, let longitude = preferences.longitude {
            var components = URLComponents(string: "https://api.aladhan.com/v1/timings/\(day.apiValue)")!
            components.queryItems = [.init(name: "latitude", value: String(format: "%.4f", latitude)),
                                     .init(name: "longitude", value: String(format: "%.4f", longitude))] + method
            if let url = components.url { urls.append(url) }
        }
        var components = URLComponents(string: "https://api.aladhan.com/v1/timingsByCity/\(day.apiValue)")!
        components.queryItems = [.init(name: "city", value: preferences.city), .init(name: "country", value: preferences.country)] + method
        if let url = components.url { urls.append(url) }
        guard !urls.isEmpty else { throw PrayerError.invalidLocation }
        return urls.map { url in var request = URLRequest(url: url); request.timeoutInterval = 15; return request }
    }

    public func fetch(day: PrayerDay, preferences: PrayerPreferences) async throws -> PrayerSchedule {
        var failure: Error = PrayerError.invalidHTTP
        for request in try Self.requests(day: day, preferences: preferences) {
            try Task.checkCancellation()
            do {
                let response = try await transport(request)
                try Task.checkCancellation()
                guard (200...299).contains(response.statusCode), response.url.scheme == "https", response.url.host == "api.aladhan.com",
                      response.data.count <= 1_000_000 else { throw PrayerError.invalidHTTP }
                let schedule = try AlAdhanParser.parse(response.data, expectedDay: day)
                // The answer must be for the zone the place was chosen in, never a same-named place elsewhere.
                if let zone = preferences.timeZoneIdentifier, schedule.timeZoneIdentifier != zone { throw PrayerError.invalidTimeZone }
                return schedule
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = error
            }
        }
        throw failure
    }
}
