import Foundation
import Testing
import NovaCore

private func automationDate(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
private func automationTarget(_ schedule: AutomationSchedule, at date: String, deviceZone: String = "UTC") -> UUID? {
    let target = UUID()
    let preferences = ModeAutomationPreferences(enabled: true, rules: [.init(targetModeID: target, trigger: .schedule(schedule))])
    return AutomationPolicy.destination(in: preferences,
        context: .init(now: automationDate(date), timeZone: TimeZone(identifier: deviceZone)!), modeIDs: [target])
}

@Test func automationOvernightUsesStartWeekdayAndExclusiveEnd() {
    let monday = AutomationSchedule(startMinute: 22 * 60, endMinute: 2 * 60, weekdays: [1], timeZoneIdentifier: "America/New_York")
    #expect(automationTarget(monday, at: "2026-10-06T01:59:59Z") == nil)
    #expect(automationTarget(monday, at: "2026-10-06T02:00:00Z") != nil)
    #expect(automationTarget(monday, at: "2026-10-06T05:59:59Z") != nil)
    #expect(automationTarget(monday, at: "2026-10-06T06:00:00Z") == nil)
    #expect(automationTarget(monday, at: "2026-10-07T04:30:00Z") == nil)
}

@Test func automationDeviceZoneAndExplicitZoneAreIndependent() {
    var schedule = AutomationSchedule(startMinute: 22 * 60, endMinute: 23 * 60, weekdays: [1])
    #expect(automationTarget(schedule, at: "2026-10-05T19:30:00Z", deviceZone: "Europe/Istanbul") != nil)
    #expect(automationTarget(schedule, at: "2026-10-05T19:30:00Z", deviceZone: "America/New_York") == nil)
    schedule.timeZoneIdentifier = "America/New_York"
    #expect(automationTarget(schedule, at: "2026-10-06T02:30:00Z", deviceZone: "Europe/Istanbul") != nil)
}

@Test func automationSpringDSTMissingWallMinutesAdvanceToNextValidTime() {
    let schedule = AutomationSchedule(startMinute: 150, endMinute: 210, weekdays: [7], timeZoneIdentifier: "America/New_York")
    #expect(automationTarget(schedule, at: "2026-03-08T06:59:59Z") == nil)
    #expect(automationTarget(schedule, at: "2026-03-08T07:00:00Z") != nil)
    #expect(automationTarget(schedule, at: "2026-03-08T07:29:59Z") != nil)
    #expect(automationTarget(schedule, at: "2026-03-08T07:30:00Z") == nil)
    let entirelyMissing = AutomationSchedule(startMinute: 130, endMinute: 160, weekdays: [7], timeZoneIdentifier: "America/New_York")
    #expect(automationTarget(entirelyMissing, at: "2026-03-08T07:00:00Z") == nil)
    let midnightGap = AutomationSchedule(startMinute: 0, endMinute: 120, weekdays: [7], timeZoneIdentifier: "America/Sao_Paulo")
    #expect(automationTarget(midnightGap, at: "2018-11-04T03:00:00Z") != nil)
    #expect(automationTarget(midnightGap, at: "2018-11-04T04:00:00Z") == nil)
}

@Test func automationFallbackDSTIsOneContinuousWindowAndCannotReenterFinishedWindow() {
    let spanning = AutomationSchedule(startMinute: 90, endMinute: 150, weekdays: [7], timeZoneIdentifier: "America/New_York")
    #expect(automationTarget(spanning, at: "2026-11-01T05:29:59Z") == nil)
    #expect(automationTarget(spanning, at: "2026-11-01T05:30:00Z") != nil)
    #expect(automationTarget(spanning, at: "2026-11-01T06:15:00Z") != nil)
    #expect(automationTarget(spanning, at: "2026-11-01T07:30:00Z") == nil)
    let firstEnd = AutomationSchedule(startMinute: 30, endMinute: 90, weekdays: [7], timeZoneIdentifier: "America/New_York")
    #expect(automationTarget(firstEnd, at: "2026-11-01T05:29:59Z") != nil)
    #expect(automationTarget(firstEnd, at: "2026-11-01T05:30:00Z") == nil)
    #expect(automationTarget(firstEnd, at: "2026-11-01T06:15:00Z") == nil)
    let saturday = AutomationSchedule(startMinute: 22 * 60, endMinute: 150, weekdays: [6], timeZoneIdentifier: "America/New_York")
    #expect(automationTarget(saturday, at: "2026-11-01T06:15:00Z") != nil)
}

@Test func automationFirstMatchingExistingTargetWinsAndUnknownPowerDoesNotMatch() throws {
    let first = UUID(), second = UUID(), removed = UUID()
    let allDay = AutomationSchedule(startMinute: 0, endMinute: 1439, weekdays: [1, 2, 3, 4, 5, 6, 7])
    var preferences = ModeAutomationPreferences(enabled: true, rules: [
        .init(targetModeID: removed, trigger: .power(.external)),
        .init(enabled: false, targetModeID: second, trigger: .power(.external)),
        .init(targetModeID: first, trigger: .power(.external)),
        .init(targetModeID: second, trigger: .schedule(allDay))
    ])
    try preferences.validate() // Stale mode references are retained and valid.
    let now = automationDate("2026-10-05T12:00:00Z")
    let powered = ModeAutomationContext(now: now, timeZone: TimeZone(identifier: "UTC")!, powerState: .external)
    #expect(AutomationPolicy.destination(in: preferences, context: powered, modeIDs: [first, second]) == first)
    #expect(AutomationPolicy.destination(in: preferences, context: .init(now: now, powerState: nil), modeIDs: [first, second]) == second)
    preferences.rules.removeLast()
    #expect(AutomationPolicy.destination(in: preferences, context: .init(now: now, powerState: nil), modeIDs: [first, second]) == nil)
    #expect(AutomationPolicy.destination(in: preferences, context: .init(now: now, powerState: .battery), modeIDs: [first, second]) == nil)
    preferences.enabled = false
    #expect(AutomationPolicy.destination(in: preferences, context: powered, modeIDs: [first, second]) == nil)
}

@Test func automationManualOverrideExpiresAtDeadlineWithoutFallback() {
    let target = UUID()
    let preferences = ModeAutomationPreferences(enabled: true, rules: [.init(targetModeID: target, trigger: .power(.battery))])
    let now = automationDate("2026-10-05T12:00:00Z")
    let context = ModeAutomationContext(now: now, powerState: .battery)
    #expect(AutomationPolicy.destination(in: preferences, context: context, modeIDs: [target], manualOverrideUntil: now.addingTimeInterval(1)) == nil)
    #expect(AutomationPolicy.destination(in: preferences, context: context, modeIDs: [target], manualOverrideUntil: now) == target)
    #expect(AutomationPolicy.destination(in: preferences, context: context, modeIDs: [target], manualOverrideUntil: now.addingTimeInterval(-1)) == target)
    #expect(AutomationPolicy.destination(in: preferences, context: context, modeIDs: [target], manualOverrideUntil: Date(timeIntervalSince1970: .nan)) == nil)
    #expect(AutomationPolicy.destination(in: preferences, context: .init(now: Date(timeIntervalSince1970: 1e300), powerState: .battery), modeIDs: [target]) == nil)
}

@Test func automationRejectsMalformedFieldsWithoutClampingAndDecodesMissingNewPreferences() throws {
    #expect(try JSONDecoder().decode(ModeAutomationPreferences.self, from: Data("{}".utf8)) == ModeAutomationPreferences())
    #expect(try JSONDecoder().decode(SceneCyclePreferences.self, from: Data("{}".utf8)) == SceneCyclePreferences())
    #expect(throws: (any Error).self) { try JSONDecoder().decode(ModeAutomationPreferences.self, from: Data("{\"enabled\":null}".utf8)) }
    #expect(throws: (any Error).self) { try JSONDecoder().decode(SceneCyclePreferences.self, from: Data("{\"intervalSeconds\":null}".utf8)) }
    let target = UUID()
    let rule = ModeAutomationRule(targetModeID: target, trigger: .power(.external))
    let valid = ModeAutomationPreferences(enabled: true, rules: [rule], manualOverrideMinutes: 90)
    #expect(try JSONDecoder().decode(ModeAutomationPreferences.self, from: JSONEncoder().encode(valid)) == valid)
    for minute in [0, 1441, Int.max] {
        #expect(throws: ModeAutomationError.invalidPreferences) { try ModeAutomationPreferences(manualOverrideMinutes: minute).validate() }
    }
    #expect(throws: ModeAutomationError.invalidPreferences) { try ModeAutomationPreferences(rules: [rule, rule]).validate() }
    #expect(throws: ModeAutomationError.invalidPreferences) {
        try ModeAutomationPreferences(rules: (0..<33).map { _ in .init(targetModeID: target, trigger: .power(.battery)) }).validate()
    }
    let invalid = [
        AutomationSchedule(startMinute: -1, endMinute: 60, weekdays: [1]),
        .init(startMinute: 60, endMinute: 1440, weekdays: [1]),
        .init(startMinute: 60, endMinute: 60, weekdays: [1]),
        .init(startMinute: 60, endMinute: 120, weekdays: []),
        .init(startMinute: 60, endMinute: 120, weekdays: [1, 1]),
        .init(startMinute: 60, endMinute: 120, weekdays: [0, 8]),
        .init(startMinute: 60, endMinute: 120, weekdays: [1], timeZoneIdentifier: "Invalid/Fixture")
    ]
    for schedule in invalid {
        #expect(throws: ModeAutomationError.invalidSchedule) { try schedule.validate() }
        let preferences = ModeAutomationPreferences(enabled: true, rules: [.init(targetModeID: target, trigger: .schedule(schedule))])
        #expect(throws: (any Error).self) { try JSONDecoder().decode(ModeAutomationPreferences.self, from: JSONEncoder().encode(preferences)) }
        #expect(AutomationPolicy.destination(in: preferences, context: .init(), modeIDs: [target]) == nil)
    }
}

@Test func sceneCyclePreservesOrderWrapsAndDoesNotAdvanceSingleScene() throws {
    let first = UUID(), second = UUID(), third = UUID()
    #expect(SceneCyclePolicy.nextSceneID(in: [], currentSceneID: nil) == nil)
    #expect(SceneCyclePolicy.nextSceneID(in: [first], currentSceneID: first) == nil)
    #expect(SceneCyclePolicy.nextSceneID(in: [first, first], currentSceneID: nil) == nil)
    #expect(SceneCyclePolicy.nextSceneID(in: [first, second, third], currentSceneID: first) == second)
    #expect(SceneCyclePolicy.nextSceneID(in: [first, second, third], currentSceneID: third) == first)
    #expect(SceneCyclePolicy.nextSceneID(in: [first, first, second], currentSceneID: first) == second)
    #expect(SceneCyclePolicy.nextSceneID(in: [first, second], currentSceneID: UUID()) == first)
    let valid = SceneCyclePreferences(enabled: true, intervalSeconds: 3600)
    #expect(try JSONDecoder().decode(SceneCyclePreferences.self, from: JSONEncoder().encode(valid)) == valid)
    for interval in [0, 14, 3601, Double.nan, Double.infinity, 1e300] {
        #expect(throws: ModeAutomationError.invalidSceneCycle) { try SceneCyclePreferences(intervalSeconds: interval).validate() }
    }
    #expect(throws: (any Error).self) {
        try JSONDecoder().decode(SceneCyclePreferences.self, from: Data("{\"intervalSeconds\":14}".utf8))
    }
}
