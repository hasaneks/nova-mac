import Foundation

/// How a prayer was kept. No entry means it has not been marked.
public enum PrayerMark: String, Codable, CaseIterable, Sendable {
    case prayed, missed, qada

    /// Tap order on a row: none → prayed → qada → missed → none.
    public static func next(after mark: PrayerMark?) -> PrayerMark? {
        switch mark {
        case nil: .prayed
        case .prayed?: .qada
        case .qada?: .missed
        case .missed?: nil
        }
    }

    /// Prayed on time or made up later.
    public var isKept: Bool { self != .missed }
}

public struct PrayerLogEntry: Codable, Equatable, Sendable {
    public var mark: PrayerMark
    public var markedAt: Date
    public init(mark: PrayerMark, markedAt: Date) { self.mark = mark; self.markedAt = markedAt }
}

extension PrayerDay: Comparable {
    public static func < (lhs: PrayerDay, rhs: PrayerDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    /// Civil-day arithmetic; independent of any time zone or DST.
    public func adding(days: Int) -> PrayerDay {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let start = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              let moved = calendar.date(byAdding: .day, value: days, to: start) else { return self }
        return PrayerDay(date: moved, timeZone: calendar.timeZone)
    }

    /// Sortable key, `yyyy-MM-dd`.
    public var logKey: String { String(format: "%04d-%02d-%02d", year, month, day) }
}

/// Per-day, per-prayer marks. Days are civil days of the prayer location, never the device's day.
public struct PrayerLog: Codable, Equatable, Sendable {
    public static let retainedDays = 400
    public static let maximumFileSize = 1_000_000

    private var entries: [String: PrayerLogEntry]

    public init() { entries = [:] }

    private static func key(_ day: PrayerDay, _ prayer: Prayer) -> String { day.logKey + "|" + prayer.rawValue }

    public var isEmpty: Bool { entries.isEmpty }
    public var count: Int { entries.count }

    public func entry(day: PrayerDay, prayer: Prayer) -> PrayerLogEntry? { entries[Self.key(day, prayer)] }
    public func mark(day: PrayerDay, prayer: Prayer) -> PrayerMark? { entry(day: day, prayer: prayer)?.mark }

    public mutating func set(_ mark: PrayerMark?, day: PrayerDay, prayer: Prayer, at date: Date) {
        let key = Self.key(day, prayer)
        if let mark { entries[key] = PrayerLogEntry(mark: mark, markedAt: date) } else { entries.removeValue(forKey: key) }
    }

    /// Advances the row's mark one step and returns the new one.
    @discardableResult public mutating func cycle(day: PrayerDay, prayer: Prayer, at date: Date) -> PrayerMark? {
        let next = PrayerMark.next(after: mark(day: day, prayer: prayer))
        set(next, day: day, prayer: prayer, at: date)
        return next
    }

    /// Drops days older than `retainedDays` before `today`.
    public mutating func prune(today: PrayerDay, keepingDays days: Int = PrayerLog.retainedDays) {
        let cutoff = today.adding(days: -(days - 1)).logKey
        entries = entries.filter { String($0.key.prefix(10)) >= cutoff }
    }

    /// The seven days ending with `today`, oldest first.
    public static func week(endingAt today: PrayerDay) -> [PrayerDay] { (0..<7).map { today.adding(days: $0 - 6) } }

    /// Kept (prayed or qada) prayers over `days`, and the number of slots.
    public func kept(in days: [PrayerDay]) -> (kept: Int, total: Int) {
        let kept = days.reduce(0) { sum, day in sum + Prayer.allCases.filter { mark(day: day, prayer: $0)?.isKept == true }.count }
        return (kept, days.count * Prayer.allCases.count)
    }

    public func isComplete(_ day: PrayerDay) -> Bool {
        Prayer.allCases.allSatisfy { mark(day: day, prayer: $0)?.isKept == true }
    }

    /// Consecutive complete days ending today, or yesterday while today is still unfinished.
    public func streak(today: PrayerDay) -> Int {
        var day = isComplete(today) ? today : today.adding(days: -1)
        var count = 0
        while isComplete(day), count < Self.retainedDays {
            count += 1
            day = day.adding(days: -1)
        }
        return count
    }

    // MARK: Coding (a flat, versioned list; malformed rows are skipped)

    private struct Row: Codable {
        var day: String
        var prayer: Prayer
        var mark: PrayerMark
        var markedAt: Date
    }
    private enum CodingKeys: String, CodingKey { case version, entries }
    private struct Lenient<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? decoder.singleValueContainer().decode(Value.self) }
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let rows = try values.decodeIfPresent([Lenient<Row>].self, forKey: .entries) ?? []
        entries = [:]
        for row in rows.compactMap(\.value) {
            guard let day = Self.day(row.day), row.markedAt.timeIntervalSince1970.isFinite else { continue }
            entries[Self.key(day, row.prayer)] = PrayerLogEntry(mark: row.mark, markedAt: row.markedAt)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(1, forKey: .version)
        let rows = entries.sorted { $0.key < $1.key }.compactMap { key, entry -> Row? in
            let parts = key.split(separator: "|")
            guard parts.count == 2, let prayer = Prayer(rawValue: String(parts[1])) else { return nil }
            return Row(day: String(parts[0]), prayer: prayer, mark: entry.mark, markedAt: entry.markedAt)
        }
        try values.encode(rows, forKey: .entries)
    }

    private static func day(_ text: String) -> PrayerDay? { PrayerDay(logKey: text) }
}

extension PrayerDay {
    /// Parses `logKey` (`yyyy-MM-dd`); nil for malformed or impossible days.
    public init?(logKey text: String) {
        let parts = text.split(separator: "-")
        guard text.count == 10, parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let value = PrayerDay(year: year, month: month, day: day)
        guard (try? value.start(in: TimeZone(secondsFromGMT: 0)!)) != nil else { return nil }
        self = value
    }
}

/// Moments the minute tick may show: a prayer's time arriving, and its window closing unmarked.
public enum PrayerMomentEvent: Equatable, Hashable, Sendable {
    case arrived(Prayer, PrayerDay)
    case unmarked(Prayer, PrayerDay)

    /// Stable identity, so each event is shown once.
    public var id: String {
        switch self {
        case let .arrived(prayer, day): "arrived|" + day.logKey + "|" + prayer.rawValue
        case let .unmarked(prayer, day): "unmarked|" + day.logKey + "|" + prayer.rawValue
        }
    }
    public var day: PrayerDay { switch self { case let .arrived(_, day), let .unmarked(_, day): day } }
}

public enum PrayerMoments {
    /// Events that became due within the last `window` seconds. A prayer's window closes when the next
    /// prayer begins (isha's at the next day's fajr), so a closed window needs the following schedule loaded.
    /// Older events are never replayed after sleep.
    public static func due(schedules: [PrayerSchedule], log: PrayerLog, now: Date, arrivals: Bool, tracking: Bool,
                           window: TimeInterval = 90) -> [PrayerMomentEvent] {
        let moments = schedules.filter { (try? $0.validate()) != nil }.flatMap { schedule in
            schedule.times.map { (prayer: $0.key, date: $0.value, day: schedule.day) }
        }.sorted { $0.date < $1.date }
        var events: [PrayerMomentEvent] = []
        for (index, moment) in moments.enumerated() {
            if arrivals, (0..<window).contains(now.timeIntervalSince(moment.date)) {
                events.append(.arrived(moment.prayer, moment.day))
            }
            guard tracking, index + 1 < moments.count,
                  (0..<window).contains(now.timeIntervalSince(moments[index + 1].date)),
                  log.mark(day: moment.day, prayer: moment.prayer) == nil else { continue }
            events.append(.unmarked(moment.prayer, moment.day))
        }
        return events
    }
}

/// `prayer-log.json`: atomic writes, owner-only permissions, size-capped reads.
public struct PrayerLogFile: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    /// Empty when the file is missing; throws when it exists but is unreadable or too large.
    public func load() throws -> PrayerLog {
        guard FileManager.default.fileExists(atPath: url.path) else { return PrayerLog() }
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size <= PrayerLog.maximumFileSize else { throw DocumentError.invalid }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(PrayerLog.self, from: data)
    }

    public func save(_ log: PrayerLog, today: PrayerDay) throws {
        var log = log
        log.prune(today: today)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(log)
        guard data.count <= PrayerLog.maximumFileSize else { throw DocumentError.tooLarge }
        let manager = FileManager.default
        let folder = url.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        // The temporary file is owner-only from its first byte; the rename makes the write atomic.
        let temporary = folder.appendingPathComponent(".prayer-log-\(UUID().uuidString).tmp")
        guard manager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw DocumentError.invalid
        }
        do { _ = try manager.replaceItemAt(url, withItemAt: temporary) }
        catch { try? manager.removeItem(at: temporary); throw error }
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
