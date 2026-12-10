import Foundation

/// What a quick entry line means: the task and, when the line names one, when to remind.
public struct TodoQuickEntry: Equatable, Sendable {
    public var title: String
    public var remindAt: Date?

    public init(title: String, remindAt: Date?) { self.title = title; self.remindAt = remindAt }
}

/// Reads a reminder out of a one-line entry ("yarın 15:00 rapor gönder", "tomorrow 9am call Ali",
/// "30 dk sonra çay", "in 30 min tea") and removes that phrase from the title.
///
/// Explicit Turkish and English rules come first: they use the injected `now` and calendar, so the
/// result is the same in tests and in the app. Other English date phrases fall back to `NSDataDetector`.
/// A time alone that has already passed today means tomorrow; a day without a time uses `defaultHour`.
/// A resolved time that is not in the future gives no reminder.
public enum TodoQuickParser {
    public static func parse(_ text: String, now: Date, calendar: Calendar, defaultHour: Int) -> TodoQuickEntry {
        let original = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        var tokens = original.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !tokens.isEmpty else { return .init(title: "", remindAt: nil) }
        let hour = min(max(defaultHour, 0), 23)

        if let relative = takeRelative(&tokens) {
            return finish(tokens, original: original, remindAt: now.addingTimeInterval(relative))
        }
        let day = takeDay(&tokens)
        let time = takeTime(&tokens)
        // Without a day word, a longer English date ("December 24 at 3pm") belongs to the detector.
        if day == nil, let detected = detect(original, now: now, calendar: calendar) {
            let title = TodoItem.normalizedTitle(detected.rest.split(separator: " ").joined(separator: " "))
            return .init(title: title ?? original, remindAt: detected.date)
        }
        if day != nil || time != nil {
            return finish(tokens, original: original,
                          remindAt: resolve(day: day, time: time, now: now, calendar: calendar, defaultHour: hour))
        }
        return .init(title: original, remindAt: nil)
    }

    // MARK: Pieces

    enum Day: Equatable {
        case offset(Int)
        /// 1 = Sunday … 7 = Saturday (Gregorian weekday numbers).
        case weekday(Int)
    }
    struct Time: Equatable { var hour: Int; var minute: Int }

    private static func finish(_ tokens: [String], original: String, remindAt: Date?) -> TodoQuickEntry {
        // A line that was only a date keeps its text, so nothing typed is lost.
        let title = TodoItem.normalizedTitle(tokens.joined(separator: " ")) ?? original
        return .init(title: title, remindAt: remindAt)
    }

    private static func resolve(day: Day?, time: Time?, now: Date, calendar: Calendar, defaultHour: Int) -> Date? {
        let today = calendar.startOfDay(for: now)
        let clock = time ?? Time(hour: defaultHour, minute: 0)
        func at(_ offset: Int) -> Date? {
            guard let base = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            return calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: base)
        }
        let date: Date?
        switch day {
        case nil:
            // A time alone: today if still ahead, otherwise tomorrow.
            guard let todayDate = at(0) else { return nil }
            date = todayDate > now ? todayDate : at(1)
        case .offset(let offset)?:
            date = at(offset)
        case .weekday(let weekday)?:
            let current = calendar.component(.weekday, from: now)
            let ahead = (weekday - current + 7) % 7
            if ahead == 0, let same = at(0), same > now { date = same } else { date = at(ahead == 0 ? 7 : ahead) }
        }
        guard let date, date > now else { return nil }
        return date
    }

    /// Lowercased word without surrounding punctuation or a Turkish suffix after an apostrophe ("15:00'te").
    static func word(_ token: String) -> String {
        var value = token.lowercased(with: Locale(identifier: "tr_TR"))
        if let apostrophe = value.firstIndex(where: { $0 == "'" || $0 == "’" }) { value = String(value[..<apostrophe]) }
        return value.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!?()"))
    }
    /// English words lowercased without the Turkish dotless-i rule ("In" → "in").
    static func englishWord(_ token: String) -> String {
        token.lowercased(with: Locale(identifier: "en_US_POSIX")).trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!?()"))
    }

    // "30 dk sonra", "2 saat sonra", "30dk sonra", "in 30 min", "in 2 hours", "in 30min"
    private static func takeRelative(_ tokens: inout [String]) -> TimeInterval? {
        let turkishUnits: [String: Double] = ["dk": 60, "dak": 60, "dakika": 60, "sa": 3600, "saat": 3600]
        let englishUnits: [String: Double] = ["m": 60, "min": 60, "mins": 60, "minute": 60, "minutes": 60,
                                              "h": 3600, "hr": 3600, "hrs": 3600, "hour": 3600, "hours": 3600]
        for index in tokens.indices {
            // Turkish: amount, unit, "sonra"
            if let (amount, unit, used) = amountAndUnit(tokens, at: index, units: turkishUnits, lower: word),
               index + used < tokens.count, word(tokens[index + used]) == "sonra" {
                tokens.removeSubrange(index...(index + used))
                return amount * unit
            }
            // English: "in", amount, unit
            if englishWord(tokens[index]) == "in", index + 1 < tokens.count,
               let (amount, unit, used) = amountAndUnit(tokens, at: index + 1, units: englishUnits, lower: englishWord) {
                tokens.removeSubrange(index...(index + used))
                return amount * unit
            }
        }
        return nil
    }

    /// "30 dk" (two tokens) or "30dk" (one); returns the amount, seconds per unit and tokens used.
    private static func amountAndUnit(_ tokens: [String], at index: Int, units: [String: Double],
                                      lower: (String) -> String) -> (Double, Double, Int)? {
        let first = lower(tokens[index])
        if let amount = Int(first), (1...1440).contains(amount), index + 1 < tokens.count, let unit = units[lower(tokens[index + 1])] {
            return (Double(amount), unit, 2)
        }
        let digits = first.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, let amount = Int(digits), (1...1440).contains(amount), let unit = units[String(first.dropFirst(digits.count))] {
            return (Double(amount), unit, 1)
        }
        return nil
    }

    private static let turkishWeekdays: [String: Int] = [
        "pazar": 1, "pazartesi": 2, "salı": 3, "sali": 3, "çarşamba": 4, "carsamba": 4,
        "perşembe": 5, "persembe": 5, "cuma": 6, "cumartesi": 7,
    ]
    private static let englishWeekdays: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
        "sun": 1, "mon": 2, "tue": 3, "tues": 3, "wed": 4, "thu": 5, "thurs": 5, "fri": 6, "sat": 7,
    ]

    private static func takeDay(_ tokens: inout [String]) -> Day? {
        for index in tokens.indices {
            let tr = word(tokens[index]), en = englishWord(tokens[index])
            let next = index + 1 < tokens.count ? word(tokens[index + 1]) : nil
            let nextEnglish = index + 1 < tokens.count ? englishWord(tokens[index + 1]) : nil
            // Two-word phrases first: "öbür gün", "ertesi gün", "day after tomorrow".
            if ["öbür", "ertesi"].contains(tr), next == "gün" {
                tokens.removeSubrange(index...(index + 1)); return .offset(2)
            }
            if en == "day", nextEnglish == "after", index + 2 < tokens.count, englishWord(tokens[index + 2]) == "tomorrow" {
                tokens.removeSubrange(index...(index + 2)); return .offset(2)
            }
            let single: Day? = switch tr {
            case "bugün", "bugun": .offset(0)
            case "yarın", "yarin": .offset(1)
            case "öbürgün": .offset(2)
            default:
                switch en {
                case "today": .offset(0)
                case "tomorrow": .offset(1)
                default: (turkishWeekdays[tr] ?? englishWeekdays[en]).map(Day.weekday)
                }
            }
            guard let single else { continue }
            // "on monday": the preposition goes with the day.
            if index > 0, englishWord(tokens[index - 1]) == "on", englishWeekdays[en] != nil {
                tokens.removeSubrange((index - 1)...index)
            } else {
                tokens.remove(at: index)
            }
            return single
        }
        return nil
    }

    // "15:00", "9.30", "saat 15", "saat 15:00'te", "9am", "9:30 pm", "at 9"
    private static func takeTime(_ tokens: inout [String]) -> Time? {
        // 12-hour forms first, so "at 3:30 pm" is not read as 03:30.
        for index in tokens.indices {
            let english = englishWord(tokens[index])
            let next = index + 1 < tokens.count ? englishWord(tokens[index + 1]) : nil
            if let time = twelveHour(english) {
                tokens.remove(at: index); removePreposition(&tokens, before: index); return time
            }
            if let next, ["am", "pm", "a.m.", "p.m."].contains(next),
               let time = twelveHour(english + next.replacingOccurrences(of: ".", with: "")) {
                tokens.removeSubrange(index...(index + 1)); removePreposition(&tokens, before: index); return time
            }
        }
        for index in tokens.indices {
            let token = word(tokens[index])
            // 24-hour with minutes: "15:00", "9.30".
            if let time = clock(token) {
                tokens.remove(at: index); removePreposition(&tokens, before: index); return time
            }
            // A bare hour only after "saat" or "at": "saat 15", "at 9".
            if ["saat", "at"].contains(token), index + 1 < tokens.count {
                let value = word(tokens[index + 1])
                if let time = clock(value) ?? Int(value).flatMap({ (0...23).contains($0) ? Time(hour: $0, minute: 0) : nil }) {
                    tokens.removeSubrange(index...(index + 1)); return time
                }
            }
        }
        return nil
    }

    private static func removePreposition(_ tokens: inout [String], before index: Int) {
        guard index > 0, ["saat", "at"].contains(englishWord(tokens[index - 1])) else { return }
        tokens.remove(at: index - 1)
    }

    static func clock(_ token: String) -> Time? {
        let parts = token.split(omittingEmptySubsequences: false, whereSeparator: { $0 == ":" || $0 == "." })
        guard parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return Time(hour: hour, minute: minute)
    }

    static func twelveHour(_ token: String) -> Time? {
        let suffix: String
        if token.hasSuffix("am") { suffix = "am" } else if token.hasSuffix("pm") { suffix = "pm" } else { return nil }
        let body = String(token.dropLast(2))
        let time: Time
        if let parsed = clock(body) { time = parsed }
        else if (1...2).contains(body.count), body.allSatisfy({ $0.isASCII && $0.isNumber }), let hour = Int(body) { time = Time(hour: hour, minute: 0) }
        else { return nil }
        guard (1...12).contains(time.hour) else { return nil }
        let hour = time.hour % 12 + (suffix == "pm" ? 12 : 0)
        return Time(hour: hour, minute: time.minute)
    }

    // MARK: Fallback

    /// Immutable after creation; `NSRegularExpression` matching is thread-safe.
    nonisolated(unsafe) private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)

    /// English phrases the rules do not cover ("Dec 24 at 3pm"). The detector reads wall-clock time in the
    /// system zone; the same wall-clock time is rebuilt in `calendar`, and only a future date counts.
    private static func detect(_ text: String, now: Date, calendar: Calendar) -> (date: Date, rest: String)? {
        guard let detector, text.count <= 1000 else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = detector.firstMatch(in: text, options: [], range: range), let found = match.date,
              let swiftRange = Range(match.range, in: text) else { return nil }
        // A phrase the explicit rules read completely ("tomorrow 9am", "15:00") stays with them.
        var phrase = text[swiftRange].split(separator: " ").map(String.init)
        _ = takeDay(&phrase); _ = takeTime(&phrase)
        phrase.removeAll { ["on", "at"].contains(englishWord($0)) }
        guard !phrase.isEmpty else { return nil }
        let system = Calendar.current
        var components = system.dateComponents([.year, .month, .day, .hour, .minute], from: found)
        components.second = 0
        guard let date = calendar.date(from: components), date > now else { return nil }
        // A preposition left right before the phrase ("on", "at") goes with it.
        var before = text[..<swiftRange.lowerBound].split(separator: " ").map(String.init)
        if let last = before.last, ["on", "at", "by"].contains(englishWord(last)) { before.removeLast() }
        let after = text[swiftRange.upperBound...].split(separator: " ").map(String.init)
        return (date, (before + after).joined(separator: " "))
    }
}
