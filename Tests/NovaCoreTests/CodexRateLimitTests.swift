import Foundation
import Testing
import NovaCore

private let now = Date(timeIntervalSince1970: 1_792_400_000)

private func result(_ json: String) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
}

// Shape captured from `codex app-server` 0.154 (`account/rateLimits/read`), identifiers removed.
private let weeklyOnly = """
{"ordinaryUsageAllowed": true,
 "rateLimits": {"limitId": "codex", "limitName": null, "normalModelSlug": null,
   "primary": {"usedPercent": 2, "windowDurationMins": 10080, "resetsAt": 1792900595}, "secondary": null,
   "credits": {"hasCredits": true, "unlimited": false, "balance": "60466.2442545000"},
   "individualLimit": null, "spendControlReached": false, "planType": "pro", "rateLimitReachedType": null},
 "rateLimitsByLimitId": {"codex": {"limitId": "codex", "limitName": null,
   "primary": {"usedPercent": 2, "windowDurationMins": 10080, "resetsAt": 1792900595}, "secondary": null,
   "credits": {"hasCredits": true, "unlimited": false, "balance": "60466.2442545000"}, "planType": "pro"}},
 "rateLimitResetCredits": {"availableCount": 1, "credits": []},
 "rateLimitUpsell": null}
"""

@Test func codexWeeklyOnlyPayloadIsLabelledByLength() throws {
    let limits = try #require(CodexRateLimits.parse(try result(weeklyOnly), readAt: now))
    #expect(limits.windows.count == 1)
    #expect(limits.windows.first?.windowMinutes == 10080)
    #expect(PlanWindowLength(minutes: limits.windows.first?.windowMinutes) == .days(7))
    #expect(limits.windows.first?.usedPercent == 2)
    #expect(limits.windows.first?.resetsAt == Date(timeIntervalSince1970: 1_792_900_595))
    #expect(limits.planName == "Pro")
    #expect(limits.creditBalance == 60466.2442545)
    #expect(!limits.unlimitedCredits)
    #expect(limits.resetCreditsAvailable == 1)
    #expect(!limits.limitReached)
    #expect(limits.extraBuckets.isEmpty)
}

@Test func codexWindowsAreOrderedByLengthNotPosition() throws {
    // Weekly in `primary`, five hours in `secondary`: still 5 h first.
    let json = """
    {"rateLimits": {"primary": {"usedPercent": 64, "windowDurationMins": 10080, "resetsAt": 1792900595},
                    "secondary": {"usedPercent": 91.5, "windowDurationMins": 300, "resetsAt": 1792410000},
                    "planType": "plus"}}
    """
    let limits = try #require(CodexRateLimits.parse(try result(json), readAt: now))
    #expect(limits.windows.map(\.windowMinutes) == [300, 10080])
    #expect(PlanWindowLength(minutes: 300) == .hours(5))
    #expect(limits.windows.first?.usedPercent == 91.5)
    #expect(limits.planName == "Plus")
    #expect(limits.creditBalance == nil)
}

@Test func codexPartialAndInvalidWindowsAreSkippedIndependently() throws {
    let json = """
    {"rateLimits": {"primary": {"usedPercent": null, "windowDurationMins": 300},
                    "secondary": {"usedPercent": 140, "resetsAt": null},
                    "credits": {"hasCredits": false, "unlimited": true, "balance": null},
                    "planType": "prolite", "rateLimitReachedType": "rate_limit_reached"}}
    """
    let limits = try #require(CodexRateLimits.parse(try result(json), readAt: now))
    // A null primary does not drop the secondary; out-of-range values clamp; an unknown length stays unknown.
    #expect(limits.windows.count == 1)
    #expect(limits.windows.first?.usedPercent == 100)
    #expect(limits.windows.first?.windowMinutes == nil)
    #expect(limits.windows.first?.resetsAt == nil)
    #expect(limits.unlimitedCredits)
    #expect(limits.planName == "Pro Lite")
    #expect(limits.limitReached)
}

@Test func codexPerLimitIdMapFillsMissingPlanBucketAndAddsNamedQuotas() throws {
    let json = """
    {"rateLimitsByLimitId": {
        "codex": {"limitId": "codex", "primary": {"usedPercent": 10, "windowDurationMins": 300, "resetsAt": 1792410000}},
        "codex_spark": {"limitId": "codex_spark", "limitName": "Spark",
                        "primary": {"usedPercent": 30, "windowDurationMins": 10080, "resetsAt": 1792900595}},
        "codex_empty": {"limitId": "codex_empty", "primary": null, "secondary": null}},
     "ordinaryUsageAllowed": false}
    """
    let limits = try #require(CodexRateLimits.parse(try result(json), readAt: now))
    #expect(limits.windows.map(\.windowMinutes) == [300])
    #expect(limits.extraBuckets.count == 1)
    #expect(limits.extraBuckets.first?.name == "Spark")
    #expect(limits.extraBuckets.first?.windows.first?.usedPercent == 30)
    #expect(limits.limitReached)
    #expect(limits.planName == nil)
}

@Test func codexMissingQuotaIsNil() throws {
    #expect(CodexRateLimits.parse(nil, readAt: now) == nil)
    #expect(CodexRateLimits.parse(try result(#"{"rateLimits": null, "rateLimitsByLimitId": null}"#), readAt: now) == nil)
    let empty = try #require(CodexRateLimits.parse(try result(#"{"rateLimits": {"primary": null, "secondary": null}}"#), readAt: now))
    #expect(empty.windows.isEmpty)
}

@Test func codexResetWindowLeftOutByTheServerComesBackFullyAvailable() throws {
    let earlier = CodexRateLimits(windows: [.init(usedPercent: 73, windowMinutes: 300, resetsAt: now.addingTimeInterval(-600)),
                                            .init(usedPercent: 1, windowMinutes: 10080, resetsAt: now.addingTimeInterval(86400))],
                                  readAt: now.addingTimeInterval(-7200))
    var memory = CodexWindowMemory()
    memory.record(earlier, now: earlier.readAt)
    let latest = try #require(CodexRateLimits.parse(try result(weeklyOnly), readAt: now))
    let shown = latest.addingResetWindows(memory, now: now)
    #expect(shown.windows.map(\.windowMinutes) == [300, 10080])
    #expect(shown.windows.first?.usedPercent == 0)
    #expect(PlanLimitReading.didReset(shown.windows.first?.resetsAt, now: now))
    // A window whose remembered reset is still ahead is not invented.
    var ahead = CodexWindowMemory()
    ahead.record(CodexRateLimits(windows: [.init(usedPercent: 5, windowMinutes: 300, resetsAt: now.addingTimeInterval(60))],
                                 readAt: now), now: now)
    #expect(latest.addingResetWindows(ahead, now: now).windows.count == 1)
    // Old memories are forgotten.
    memory.record(latest, now: now.addingTimeInterval(CodexWindowMemory.lifetime))
    #expect(memory.resets[300] == nil)
    #expect(CodexWindowMemory().resets.isEmpty)
}

@Test func codexRememberedWindowNeedsAReadingAfterItsResetOnTheSamePlan() throws {
    let earlier = CodexRateLimits(plan: "plus", windows: [.init(usedPercent: 40, windowMinutes: 300, resetsAt: now.addingTimeInterval(-600)),
                                                          .init(usedPercent: 2, windowMinutes: 10080, resetsAt: now.addingTimeInterval(86400))],
                                  readAt: now.addingTimeInterval(-3600))
    var memory = CodexWindowMemory()
    memory.record(earlier, now: earlier.readAt)
    #expect(memory.plan == "plus")
    let weekly = CodexRateLimits.Window(usedPercent: 3, windowMinutes: 10080, resetsAt: now.addingTimeInterval(86400))
    // Read before the 5 h reset: the window's absence is not a reset, nothing is added even though `now` is past it.
    let before = CodexRateLimits(plan: "plus", windows: [weekly], readAt: now.addingTimeInterval(-1200))
    #expect(before.addingResetWindows(memory, now: now).windows.map(\.windowMinutes) == [10080])
    // Read after the reset on the same plan: it comes back.
    let after = CodexRateLimits(plan: "plus", windows: [weekly], readAt: now)
    #expect(after.addingResetWindows(memory, now: now).windows.map(\.windowMinutes) == [300, 10080])
    // Another plan: the remembered window is not shown, and recording that plan forgets it.
    let upgraded = CodexRateLimits(plan: "pro", windows: [weekly], readAt: now)
    #expect(upgraded.addingResetWindows(memory, now: now).windows.map(\.windowMinutes) == [10080])
    memory.record(upgraded, now: now)
    #expect(memory.plan == "pro")
    #expect(memory.resets[300] == nil)
    #expect(memory.resets[10080] != nil)
    // A reading without a plan keeps what is known.
    memory.record(CodexRateLimits(windows: [weekly], readAt: now), now: now)
    #expect(memory.plan == "pro" && memory.resets[10080] != nil)
    // Older saved memory without a plan still decodes.
    let legacy = try JSONDecoder().decode(CodexWindowMemory.self, from: Data(#"{"resets":{"300":0}}"#.utf8))
    #expect(legacy.plan == nil && legacy.resets[300] != nil)
}

@Test func reachedBadgeClearsOnlyWhenEveryExhaustedWindowReset() {
    let read = now
    let fiveHour = CodexRateLimits.Window(usedPercent: 40, windowMinutes: 300, resetsAt: read.addingTimeInterval(600))
    let weekExhausted = CodexRateLimits.Window(usedPercent: 100, windowMinutes: 10080, resetsAt: read.addingTimeInterval(86400))
    let limits = CodexRateLimits(windows: [fiveHour, weekExhausted], limitReached: true, readAt: read)
    // The 5 h window resetting does not free the exhausted weekly window.
    #expect(limits.limitReachedShown(at: read.addingTimeInterval(700)))
    #expect(!limits.limitReachedShown(at: read.addingTimeInterval(86400)))
    // Two exhausted windows: both must reset.
    let shortExhausted = CodexRateLimits.Window(usedPercent: 100, windowMinutes: 300, resetsAt: read.addingTimeInterval(600))
    let both = CodexRateLimits(windows: [shortExhausted, weekExhausted], limitReached: true, readAt: read)
    #expect(both.limitReachedShown(at: read.addingTimeInterval(700)))
    #expect(!both.limitReachedShown(at: read.addingTimeInterval(90000)))
    // An exhausted window with no reset time keeps the badge.
    let unknown = CodexRateLimits(windows: [.init(usedPercent: 100, windowMinutes: 300, resetsAt: nil)], limitReached: true, readAt: read)
    #expect(unknown.limitReachedShown(at: read.addingTimeInterval(90000)))
    // No exhausted window: any window resetting after the reading clears it.
    let none = CodexRateLimits(windows: [fiveHour], limitReached: true, readAt: read)
    #expect(none.limitReachedShown(at: read.addingTimeInterval(100)))
    #expect(!none.limitReachedShown(at: read.addingTimeInterval(700)))
    #expect(!CodexRateLimits(windows: [weekExhausted], limitReached: false, readAt: read).limitReachedShown(at: read))
}

@Test func shellReplyCompletesAfterBothMarkedLines() {
    let banner = "Welcome\n@@NOVA@@ is not a marker here?\n"
    #expect(!CodexShellReply.isComplete(Data("Welcome\n".utf8)))
    #expect(!CodexShellReply.isComplete(Data("\n@@NOVA@@/opt/homebrew/bin/codex\n@@NOVA@@/usr/bin:/bin".utf8)))
    let full = Data("Welcome\n\n@@NOVA@@/opt/homebrew/bin/codex\n@@NOVA@@/usr/bin:/bin\n".utf8)
    #expect(CodexShellReply.isComplete(full))
    let parsed = CodexShellReply.parse(full)
    #expect(parsed.codex == "/opt/homebrew/bin/codex" && parsed.path == "/usr/bin:/bin")
    let missing = CodexShellReply.parse(Data("\n@@NOVA@@\n@@NOVA@@/usr/bin\n".utf8))
    #expect(missing.codex == nil && missing.path == "/usr/bin")
    // A third marked line (a startup file printing the marker) makes the reply untrusted.
    let extra = CodexShellReply.parse(Data((banner + "@@NOVA@@/a\n@@NOVA@@/b\n").utf8))
    #expect(extra.codex == nil && extra.path == nil)
}
