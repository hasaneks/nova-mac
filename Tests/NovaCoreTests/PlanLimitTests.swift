import Foundation
import Testing
import NovaCore

private let base = Date(timeIntervalSince1970: 1_800_000_000)

private func claude(_ id: Character, usage: AgentUsage?) -> AgentSnapshot {
    AgentSnapshot(provider: .claude, sessionID: String(repeating: id, count: 64), label: "Claude Code", state: .idle,
                  event: "StatusLine", updatedAt: usage?.updatedAt ?? base, usage: usage)
}

@Test func planReadingTurnsStaleAfterFifteenMinutesAndHidesAfterAnHour() {
    #expect(PlanLimitReading.freshness(readAt: base, now: base.addingTimeInterval(14 * 60)) == .fresh)
    #expect(PlanLimitReading.freshness(readAt: base, now: base.addingTimeInterval(15 * 60)) == .stale)
    #expect(PlanLimitReading.freshness(readAt: base, now: base.addingTimeInterval(59 * 60)) == .stale)
    #expect(PlanLimitReading.freshness(readAt: base, now: base.addingTimeInterval(60 * 60)) == nil)
    // A reading from the future is not trusted.
    #expect(PlanLimitReading.freshness(readAt: base.addingTimeInterval(120), now: base) == nil)
}

@Test func passedResetReadsFullyAvailable() {
    #expect(PlanLimitReading.usedPercent(41, resetsAt: base, now: base) == 0)
    #expect(PlanLimitReading.didReset(base, now: base))
    #expect(PlanLimitReading.usedPercent(41, resetsAt: base.addingTimeInterval(1), now: base) == 41)
    #expect(!PlanLimitReading.didReset(base.addingTimeInterval(1), now: base))
    #expect(!PlanLimitReading.didReset(nil, now: base))
    #expect(PlanLimitReading.usedPercent(0, resetsAt: nil, now: base) == 0)
    #expect(PlanLimitReading.usedPercent(nil, resetsAt: nil, now: base) == nil)
    #expect(PlanLimitReading.usedPercent(.nan, resetsAt: nil, now: base) == nil)

    // The 10:59 reading (41 %, resets 13:00, no 7-day window) read after 13:00 shows 100 % left, renewed.
    let usage = AgentUsage(fiveHourUsedPercent: 41, fiveHourResetsAt: base.addingTimeInterval(600), updatedAt: base)
    #expect(usage.planWindows(at: base.addingTimeInterval(60))?.fiveHourUsedPercent == 41)
    #expect(usage.planWindows(at: base.addingTimeInterval(60))?.sevenDayUsedPercent == nil)
    let after = usage.planWindows(at: base.addingTimeInterval(600))
    #expect(after?.fiveHourUsedPercent == 0)
    #expect(PlanLimitReading.didReset(after?.fiveHourResetsAt, now: base.addingTimeInterval(600)))
    // Hidden once the reading itself is an hour old.
    #expect(usage.planWindows(at: base.addingTimeInterval(3600)) == nil)
}

@Test func planWindowsKeepBothWindowsAfterOneResets() {
    let usage = AgentUsage(fiveHourUsedPercent: 41, sevenDayUsedPercent: 70, fiveHourResetsAt: base.addingTimeInterval(300),
                           sevenDayResetsAt: base.addingTimeInterval(86400), updatedAt: base)
    let shown = usage.planWindows(at: base.addingTimeInterval(400))
    #expect(shown?.fiveHourUsedPercent == 0)
    #expect(shown?.fiveHourResetsAt == base.addingTimeInterval(300))
    #expect(shown?.sevenDayUsedPercent == 70)
    #expect(usage.planWindows(at: base.addingTimeInterval(3600)) == nil)
}

@Test func nextPlanChangeIsStaleHiddenOrReset() {
    let reset = base.addingTimeInterval(300)
    #expect(PlanLimitReading.nextChange(readAt: base, resets: [reset, nil], now: base) == reset)
    #expect(PlanLimitReading.nextChange(readAt: base, resets: [nil], now: base) == base.addingTimeInterval(900))
    #expect(PlanLimitReading.nextChange(readAt: base, resets: [], now: base.addingTimeInterval(1000)) == base.addingTimeInterval(3600))
    #expect(PlanLimitReading.nextChange(readAt: base, resets: [], now: base.addingTimeInterval(3600)) == nil)
}

@Test func freshestPlanUsageWinsAcrossSessionsNotTheHighest() {
    let now = base.addingTimeInterval(600)
    let older = AgentUsage(fiveHourUsedPercent: 90, fiveHourResetsAt: now.addingTimeInterval(3600), updatedAt: base)
    let newer = AgentUsage(fiveHourUsedPercent: 12, fiveHourResetsAt: now.addingTimeInterval(7200), updatedAt: base.addingTimeInterval(300))
    // Context share alone is not a plan reading and never replaces one.
    let contextOnly = AgentUsage(contextUsedPercent: 50, updatedAt: base.addingTimeInterval(500))
    for order in [[older, newer, contextOnly], [contextOnly, newer, older]] {
        let picked = AgentSnapshot.freshestPlanUsage(order.enumerated().map { claude(Character(String($0.offset)), usage: $0.element) }, now: now)
        #expect(picked[.claude] == newer)
    }
}

@Test func freshestPlanUsageSkipsHiddenAndInvalidReadings() {
    let now = base.addingTimeInterval(4000)
    let old = AgentUsage(fiveHourUsedPercent: 10, updatedAt: base)
    let invalid = AgentUsage(fiveHourUsedPercent: 150, updatedAt: now)
    #expect(AgentSnapshot.freshestPlanUsage([claude("1", usage: old), claude("2", usage: invalid)], now: now).isEmpty)

    // A newer reading whose window has reset still wins; it then reads as fully available rather than reviving the older value.
    let earlier = AgentUsage(fiveHourUsedPercent: 30, fiveHourResetsAt: now.addingTimeInterval(3600), updatedAt: now.addingTimeInterval(-600))
    let later = AgentUsage(fiveHourUsedPercent: 60, fiveHourResetsAt: now.addingTimeInterval(-1), updatedAt: now.addingTimeInterval(-60))
    let picked = AgentSnapshot.freshestPlanUsage([claude("3", usage: earlier), claude("4", usage: later)], now: now)
    #expect(picked[.claude] == later)
    #expect(picked[.claude]?.planWindows(at: now)?.fiveHourUsedPercent == 0)
}

@Test func claudeCardShowsLimitsWheneverAReadingExists() {
    #expect(ClaudeUsageCard.decide(hasLimits: true, hasSessions: false, hasActivity: false, statusLineMissing: false) == .limits)
    #expect(ClaudeUsageCard.decide(hasLimits: true, hasSessions: true, hasActivity: true, statusLineMissing: true) == .limits)
}

@Test func claudeCardStaysWithSessionsOrActivityButNoLimits() {
    // Desktop app use: the status line is installed but never runs, so no reading arrives.
    #expect(ClaudeUsageCard.decide(hasLimits: false, hasSessions: true, hasActivity: false, statusLineMissing: false) == .activity)
    #expect(ClaudeUsageCard.decide(hasLimits: false, hasSessions: false, hasActivity: true, statusLineMissing: false) == .activity)
    #expect(ClaudeUsageCard.decide(hasLimits: false, hasSessions: true, hasActivity: true, statusLineMissing: true) == .activity)
    // Hooks without Nova's status line keep the card for its Install action.
    #expect(ClaudeUsageCard.decide(hasLimits: false, hasSessions: false, hasActivity: false, statusLineMissing: true) == .activity)
    #expect(ClaudeUsageCard.decide(hasLimits: false, hasSessions: false, hasActivity: false, statusLineMissing: false) == nil)
}

@Test func activityLogKnowsWhichToolsWorked() {
    let log = AgentActivityLog(days: ["2026-10-18": [.claude: .init(turns: 2, minutes: 3), .codex: .init()]])
    #expect(log.hasActivity(.claude))
    #expect(!log.hasActivity(.codex))
    #expect(!log.hasActivity(.cursor))
    #expect(!AgentActivityLog().hasActivity(.claude))
}
