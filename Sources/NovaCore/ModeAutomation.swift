import Foundation

public enum ModeAutomationError: Error, Equatable, Sendable {
    case invalidPreferences, invalidSchedule, invalidSceneCycle
}

public enum AutomationPowerState: String, Codable, CaseIterable, Sendable { case external, battery }

public struct AutomationSchedule: Codable, Equatable, Sendable {
    public var startMinute: Int
    public var endMinute: Int
    /// ISO weekdays: Monday = 1, Sunday = 7. These are the weekdays on which the window starts.
    public var weekdays: [Int]
    /// nil follows the context's device time zone; explicit zones remain independent of device language/calendar.
    public var timeZoneIdentifier: String?
    public init(startMinute: Int, endMinute: Int, weekdays: [Int], timeZoneIdentifier: String? = nil) {
        self.startMinute = startMinute; self.endMinute = endMinute; self.weekdays = weekdays
        self.timeZoneIdentifier = timeZoneIdentifier
    }
    public func validate() throws {
        guard (0...1439).contains(startMinute), (0...1439).contains(endMinute), startMinute != endMinute,
              !weekdays.isEmpty, Set(weekdays).count == weekdays.count, weekdays.allSatisfy({ (1...7).contains($0) }),
              timeZoneIdentifier.map({ TimeZone(identifier: $0) != nil }) != false else {
            throw ModeAutomationError.invalidSchedule
        }
    }
}

public enum ModeAutomationTrigger: Codable, Equatable, Sendable {
    case schedule(AutomationSchedule)
    case power(AutomationPowerState)
}

public struct ModeAutomationRule: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var enabled: Bool
    public var targetModeID: UUID
    public var trigger: ModeAutomationTrigger
    public init(id: UUID = UUID(), enabled: Bool = true, targetModeID: UUID, trigger: ModeAutomationTrigger) {
        self.id = id; self.enabled = enabled; self.targetModeID = targetModeID; self.trigger = trigger
    }
    private enum CodingKeys: String, CodingKey { case id, enabled, targetModeID, trigger }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        enabled = values.contains(.enabled) ? try values.decode(Bool.self, forKey: .enabled) : true
        targetModeID = try values.decode(UUID.self, forKey: .targetModeID)
        trigger = try values.decode(ModeAutomationTrigger.self, forKey: .trigger)
    }
    public func validate() throws {
        if case .schedule(let schedule) = trigger { try schedule.validate() }
    }
}

public struct ModeAutomationPreferences: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var rules: [ModeAutomationRule]
    public var manualOverrideMinutes: Int
    public init(enabled: Bool = false, rules: [ModeAutomationRule] = [], manualOverrideMinutes: Int = 30) {
        self.enabled = enabled; self.rules = rules; self.manualOverrideMinutes = manualOverrideMinutes
    }
    private enum CodingKeys: String, CodingKey { case enabled, rules, manualOverrideMinutes }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = values.contains(.enabled) ? try values.decode(Bool.self, forKey: .enabled) : false
        rules = values.contains(.rules) ? try values.decode([ModeAutomationRule].self, forKey: .rules) : []
        manualOverrideMinutes = values.contains(.manualOverrideMinutes) ? try values.decode(Int.self, forKey: .manualOverrideMinutes) : 30
        try validate()
    }
    public func validate() throws {
        guard rules.count <= 32, Set(rules.map(\.id)).count == rules.count, (1...1440).contains(manualOverrideMinutes) else {
            throw ModeAutomationError.invalidPreferences
        }
        // Deleted targets are intentionally retained. The policy skips them against its current mode set.
        for rule in rules { try rule.validate() }
    }
}

public struct ModeAutomationContext: Sendable {
    public var now: Date
    public var timeZone: TimeZone
    public var powerState: AutomationPowerState?
    public init(now: Date = Date(), timeZone: TimeZone = .current, powerState: AutomationPowerState? = nil) {
        self.now = now; self.timeZone = timeZone; self.powerState = powerState
    }
}

public enum AutomationPolicy {
    public static func destination(in preferences: ModeAutomationPreferences, context: ModeAutomationContext,
                                   modeIDs: Set<UUID>, manualOverrideUntil: Date? = nil) -> UUID? {
        guard preferences.enabled, (try? preferences.validate()) != nil, validDate(context.now) else { return nil }
        if let manualOverrideUntil {
            guard manualOverrideUntil.timeIntervalSince1970.isFinite else { return nil }
            if context.now < manualOverrideUntil { return nil }
        }
        for rule in preferences.rules where rule.enabled && modeIDs.contains(rule.targetModeID) {
            switch rule.trigger {
            case .power(let state):
                if context.powerState == state { return rule.targetModeID }
            case .schedule(let schedule):
                if matches(schedule, context: context) { return rule.targetModeID }
            }
        }
        return nil
    }

    private static func validDate(_ date: Date) -> Bool {
        let seconds = date.timeIntervalSince1970
        return seconds.isFinite && (-62135596800...253402300799).contains(seconds)
    }

    private static func matches(_ schedule: AutomationSchedule, context: ModeAutomationContext) -> Bool {
        let zone: TimeZone
        if let identifier = schedule.timeZoneIdentifier {
            guard let selected = TimeZone(identifier: identifier) else { return false }
            zone = selected
        } else { zone = context.timeZone }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let today = calendar.startOfDay(for: context.now)
        var anchors = [today]
        if schedule.startMinute > schedule.endMinute,
           let yesterday = calendar.date(byAdding: .day, value: -1, to: today) { anchors.insert(yesterday, at: 0) }
        for anchor in anchors {
            let isoWeekday = (calendar.component(.weekday, from: anchor) + 5) % 7 + 1
            guard schedule.weekdays.contains(isoWeekday) else { continue }
            let endDay: Date
            if schedule.startMinute > schedule.endMinute {
                guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: anchor) else { continue }
                endDay = tomorrow
            } else { endDay = anchor }
            // One civil interval per start day: missing wall minutes advance to the next valid time;
            // repeated boundaries use the first occurrence. A fallback clock cannot re-enter a finished interval.
            guard let start = boundary(schedule.startMinute, on: anchor, calendar: calendar),
                  let end = boundary(schedule.endMinute, on: endDay, calendar: calendar), start < end else { continue }
            if context.now >= start && context.now < end { return true }
        }
        return false
    }
    private static func boundary(_ minute: Int, on day: Date, calendar: Calendar) -> Date? {
        guard let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day,
            matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward),
              calendar.isDate(date, inSameDayAs: day) else { return nil }
        return date
    }
}

public struct SceneCyclePreferences: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var intervalSeconds: TimeInterval
    public init(enabled: Bool = false, intervalSeconds: TimeInterval = 30) {
        self.enabled = enabled; self.intervalSeconds = intervalSeconds
    }
    private enum CodingKeys: String, CodingKey { case enabled, intervalSeconds }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = values.contains(.enabled) ? try values.decode(Bool.self, forKey: .enabled) : false
        intervalSeconds = values.contains(.intervalSeconds) ? try values.decode(TimeInterval.self, forKey: .intervalSeconds) : 30
        try validate()
    }
    public func validate() throws {
        guard intervalSeconds.isFinite, (15...3600).contains(intervalSeconds) else { throw ModeAutomationError.invalidSceneCycle }
    }
}

public enum SceneCyclePolicy {
    /// Selection only; the coordinator owns enabled/manual/sleep gates and resumes with one fresh deadline.
    public static func nextSceneID(in sceneIDs: [UUID], currentSceneID: UUID?) -> UUID? {
        var seen: Set<UUID> = []
        let ordered = sceneIDs.filter { seen.insert($0).inserted }
        guard ordered.count > 1 else { return nil }
        guard let currentSceneID, let index = ordered.firstIndex(of: currentSceneID) else { return ordered.first }
        return ordered[(index + 1) % ordered.count]
    }
}
