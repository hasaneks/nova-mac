import Foundation

/// One tool's work on one local day, counted by Nova's own observer from hook events: no prompts, paths or content.
public struct AgentDayTotals: Codable, Equatable, Sendable {
    public var turns = 0
    public var steps = 0
    /// Distinct clock minutes with at least one event.
    public var minutes = 0
    public var failures = 0
    /// Growth of the status line's session cost during the day (Claude only).
    public var costUSD: Double?
    /// Growth of the status line's input + output token totals during the day (Claude only).
    public var tokens: Int?

    public init(turns: Int = 0, steps: Int = 0, minutes: Int = 0, failures: Int = 0, costUSD: Double? = nil, tokens: Int? = nil) {
        self.turns = turns; self.steps = steps; self.minutes = minutes; self.failures = failures
        self.costUSD = costUSD; self.tokens = tokens
    }

    public var isActive: Bool { turns > 0 || steps > 0 || minutes > 0 }

    public static func + (lhs: Self, rhs: Self) -> Self {
        func add<T: AdditiveArithmetic>(_ a: T?, _ b: T?) -> T? { a == nil && b == nil ? nil : (a ?? .zero) + (b ?? .zero) }
        return .init(turns: lhs.turns + rhs.turns, steps: lhs.steps + rhs.steps, minutes: lhs.minutes + rhs.minutes,
                     failures: lhs.failures + rhs.failures, costUSD: add(lhs.costUSD, rhs.costUSD), tokens: add(lhs.tokens, rhs.tokens))
    }

    static let maximumCount = 10_000_000
    static let allowedKeys: Set<String> = ["turns", "steps", "minutes", "failures", "costUSD", "tokens"]

    func isValid() -> Bool {
        [turns, steps, failures].allSatisfy { (0...Self.maximumCount).contains($0) } && (0...1440).contains(minutes)
            && (costUSD.map { $0.isFinite && (0...100_000).contains($0) } ?? true)
            && (tokens.map { (0...10_000_000_000).contains($0) } ?? true)
    }
}

/// The observer's daily aggregate (`activity.json` beside the session records), keyed by local `yyyy-MM-dd`.
public struct AgentActivityLog: Equatable, Sendable {
    public static let filename = "activity.json"
    public static let maximumBytes = 262_144
    /// The observer keeps about thirteen months.
    public static let maximumDays = 400

    public var days: [String: [AgentProviderKind: AgentDayTotals]]

    public init(days: [String: [AgentProviderKind: AgentDayTotals]] = [:]) { self.days = days }

    public var isEmpty: Bool { !days.values.contains { $0.values.contains(where: \.isActive) } }
    /// Whether a tool has any active day in the log.
    public func hasActivity(_ provider: AgentProviderKind) -> Bool { days.values.contains { $0[provider]?.isActive == true } }

    /// Lenient per entry: an unknown tool, a malformed day or invalid counts are skipped; a wrong schema or oversize file is rejected.
    public static func decode(_ data: Data) throws -> AgentActivityLog {
        guard data.count <= maximumBytes,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["schemaVersion"] as? Int == 1, let rawDays = json["days"] as? [String: Any] else { throw AgentEventError.invalid }
        var days: [String: [AgentProviderKind: AgentDayTotals]] = [:]
        for (key, value) in rawDays where isDayKey(key) {
            guard let providers = value as? [String: Any] else { continue }
            var entry: [AgentProviderKind: AgentDayTotals] = [:]
            for (name, totals) in providers {
                guard let provider = AgentProviderKind(rawValue: name), let fields = totals as? [String: Any],
                      Set(fields.keys).isSubset(of: AgentDayTotals.allowedKeys),
                      let encoded = try? JSONSerialization.data(withJSONObject: fields),
                      let decoded = try? JSONDecoder().decode(AgentDayTotals.self, from: encoded), decoded.isValid() else { continue }
                entry[provider] = decoded
            }
            if !entry.isEmpty { days[key] = entry }
        }
        // Newest days win when an edited file holds more than the observer keeps.
        if days.count > maximumDays {
            for key in days.keys.sorted().dropLast(maximumDays) { days[key] = nil }
        }
        return AgentActivityLog(days: days)
    }

    /// `yyyy-MM-dd` with a plausible month and day.
    public static func isDayKey(_ key: String) -> Bool {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard key.count == 10, parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let month = Int(parts[1]), let day = Int(parts[2]) else { return false }
        return (1...12).contains(month) && (1...31).contains(day)
    }

    /// The observer's keys are Gregorian dates in the Mac's time zone, whatever calendar the user picked (Buddhist,
    /// Japanese, Islamic…). Day arithmetic uses this; the user's calendar only gives the first weekday and month labels.
    public static func dayCalendar(_ calendar: Calendar) -> Calendar {
        guard calendar.identifier != .gregorian else { return calendar }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        gregorian.firstWeekday = calendar.firstWeekday
        gregorian.minimumDaysInFirstWeek = calendar.minimumDaysInFirstWeek
        return gregorian
    }

    /// The local day key the observer writes for `date` (Gregorian, the calendar's time zone).
    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = dayCalendar(calendar).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// All tools on one day, or one tool.
    public func totals(on date: Date, provider: AgentProviderKind? = nil, calendar: Calendar = .current) -> AgentDayTotals {
        totals(onKey: Self.dayKey(date, calendar: calendar), provider: provider)
    }
    public func totals(onKey key: String, provider: AgentProviderKind? = nil) -> AgentDayTotals {
        guard let entry = days[key] else { return .init() }
        if let provider { return entry[provider] ?? .init() }
        return entry.values.reduce(AgentDayTotals(), +)
    }

    /// The last `count` days ending with `date`'s day, summed.
    public func totals(lastDays count: Int, endingAt date: Date, provider: AgentProviderKind? = nil, calendar: Calendar = .current) -> AgentDayTotals {
        guard count > 0 else { return .init() }
        let calendar = Self.dayCalendar(calendar)
        let today = calendar.startOfDay(for: date)
        return (0..<count).reduce(AgentDayTotals()) { sum, offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return sum }
            return sum + totals(on: day, provider: provider, calendar: calendar)
        }
    }

    /// Tools active in the last `count` days, most minutes first.
    public func providers(lastDays count: Int, endingAt date: Date, calendar: Calendar = .current) -> [(AgentProviderKind, AgentDayTotals)] {
        AgentProviderKind.allCases.map { ($0, totals(lastDays: count, endingAt: date, provider: $0, calendar: calendar)) }
            .filter { $0.1.isActive }
            .sorted { $0.1.minutes == $1.1.minutes ? $0.1.steps > $1.1.steps : $0.1.minutes > $1.1.minutes }
    }

    /// Consecutive active days ending today; a day without work yet keeps yesterday's run alive.
    public func currentStreak(at date: Date, calendar: Calendar = .current) -> Int {
        let calendar = Self.dayCalendar(calendar)
        var day = calendar.startOfDay(for: date)
        if !totals(on: day, calendar: calendar).isActive {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        var count = 0
        while count <= Self.maximumDays, totals(on: day, calendar: calendar).isActive {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }

    /// The longest run of consecutive active days in the log.
    public func longestStreak(calendar: Calendar = .current) -> Int {
        let calendar = Self.dayCalendar(calendar)
        let active = days.keys.filter { totals(onKey: $0).isActive }.compactMap { key -> Date? in
            let parts = key.split(separator: "-").compactMap { Int($0) }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        }.sorted()
        var best = 0, run = 0
        var previous: Date?
        for day in active {
            if let previous, let next = calendar.date(byAdding: .day, value: 1, to: previous), calendar.isDate(next, inSameDayAs: day) {
                run += 1
            } else { run = 1 }
            best = max(best, run)
            previous = day
        }
        return best
    }
}

/// A GitHub-style calendar grid: one column per week, rows in the calendar's weekday order, newest week last.
public struct AgentHeatmap: Equatable, Sendable {
    public struct Cell: Equatable, Sendable {
        public var date: Date
        public var key: String
        /// Active minutes (at least 1 on a day with any turn or step).
        public var value: Int
        /// 0 (none) … 4 (busiest), relative to the busiest day shown.
        public var level: Int
        public var isFuture: Bool
    }
    public var weeks: [[Cell]]
    public var maximum: Int
    /// Column index where each month starts, for labels.
    public func monthStarts(calendar: Calendar = .current) -> [(column: Int, date: Date)] {
        var result: [(Int, Date)] = []
        for (index, week) in weeks.enumerated() {
            guard let first = week.first(where: { calendar.component(.day, from: $0.date) == 1 }) else { continue }
            result.append((index, first.date))
        }
        return result
    }
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.weeks == rhs.weeks && lhs.maximum == rhs.maximum }

    public static func value(_ totals: AgentDayTotals) -> Int {
        totals.minutes > 0 ? totals.minutes : (totals.isActive ? 1 : 0)
    }
    public static func level(_ value: Int, maximum: Int) -> Int {
        guard value > 0, maximum > 0 else { return 0 }
        return min(4, max(1, Int((4 * Double(value) / Double(maximum)).rounded(.up))))
    }

    public init(log: AgentActivityLog, endingAt date: Date, weeks count: Int, provider: AgentProviderKind? = nil, calendar: Calendar = .current) {
        let calendar = AgentActivityLog.dayCalendar(calendar)
        let today = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: today)
        let offset = (weekday - calendar.firstWeekday + 7) % 7
        let thisWeek = calendar.date(byAdding: .day, value: -offset, to: today) ?? today
        let first = calendar.date(byAdding: .day, value: -7 * (max(1, count) - 1), to: thisWeek) ?? thisWeek
        var columns: [[Cell]] = []
        var maximum = 0
        for week in 0..<max(1, count) {
            var cells: [Cell] = []
            for day in 0..<7 {
                guard let cellDate = calendar.date(byAdding: .day, value: week * 7 + day, to: first) else { continue }
                let key = AgentActivityLog.dayKey(cellDate, calendar: calendar)
                let future = cellDate > today
                let value = future ? 0 : Self.value(log.totals(onKey: key, provider: provider))
                maximum = max(maximum, value)
                cells.append(Cell(date: cellDate, key: key, value: value, level: 0, isFuture: future))
            }
            columns.append(cells)
        }
        for column in columns.indices {
            for row in columns[column].indices {
                columns[column][row].level = Self.level(columns[column][row].value, maximum: maximum)
            }
        }
        self.weeks = columns
        self.maximum = maximum
    }
}
