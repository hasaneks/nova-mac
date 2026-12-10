import Foundation
import Testing
import NovaCore

private func agentRecord(provider: AgentProviderKind = .codex, state: AgentActivityState = .working, event: String = "PreToolUse", usage: AgentUsage? = nil) -> AgentSnapshot {
    AgentSnapshot(provider: provider, sessionID: String(repeating: "a", count: 64), label: "Codex", state: state, event: event,
                  updatedAt: Date(timeIntervalSince1970: 1000), usage: usage)
}
private func agentData(_ snapshot: AgentSnapshot) throws -> Data {
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
    return try encoder.encode(snapshot)
}

@Test func agentApprovalClearsOnActivityWithoutToolCompletion() {
    #expect(AgentSnapshot.state(for: "PermissionRequest") == .awaitingApproval)
    #expect(AgentSnapshot.state(for: "PreToolUse", previous: .awaitingApproval) == .working)
    #expect(AgentSnapshot.state(for: "UserPromptSubmit", previous: .awaitingApproval) == .working)
    #expect(AgentSnapshot.state(for: "StatusLine", previous: .awaitingApproval) == .awaitingApproval)
    #expect(AgentSnapshot.state(for: "SessionEnd") == .ended)
    #expect(AgentSnapshot.state(for: "Interrupt") == .idle)
    #expect(!AgentSnapshot.allowedEvents(for: .claude).contains("Interrupt"))
}

@Test func agentStalenessDoesNotInventCompletionOrRefreshFromUsage() {
    var snapshot = agentRecord(state: .awaitingApproval, event: "PermissionRequest")
    #expect(snapshot.effectiveState(at: Date(timeIntervalSince1970: 1299)) == .awaitingApproval)
    snapshot.updatedAt = Date(timeIntervalSince1970: 1310) // Usage event does not prove activity.
    #expect(snapshot.effectiveState(at: Date(timeIntervalSince1970: 1310)) == .awaitingApproval)
}

@Test func agentWaitingOnTheUserNeverTurnsReadyWhileListed() {
    var approval = agentRecord(state: .awaitingApproval, event: "PermissionRequest")
    approval.activityUpdatedAt = Date(timeIntervalSince1970: 1000)
    let later = Date(timeIntervalSince1970: 1000 + 1200)
    #expect(approval.effectiveState(at: later) == .awaitingApproval)
    #expect(approval.needsUser)
    let groups = AgentSessionGroups([approval], now: later)
    #expect(groups.active.first?.state == .awaitingApproval)
    #expect(AgentNoticeLevel.approvals.notifies(from: .working, to: .awaitingInput))
}

@Test func agentLongWorkingTurnStaysWorkingAndReadsQuiet() {
    var working = agentRecord(state: .working, event: "PreToolUse")
    working.activityUpdatedAt = Date(timeIntervalSince1970: 1000)
    #expect(!working.isQuiet(at: Date(timeIntervalSince1970: 1299)))
    #expect(working.nextUpdateDate(at: Date(timeIntervalSince1970: 1000)) == Date(timeIntervalSince1970: 1300.05))
    let later = Date(timeIntervalSince1970: 1000 + 420)
    #expect(working.effectiveState(at: later) == .working)
    #expect(working.isQuiet(at: later))
    #expect(AgentSessionGroups([working], now: later).active.count == 1)
}

@Test func agentOpenRefIsAcceptedOnlyAsClaudeDesktopID() throws {
    var codex = agentRecord()
    codex.openRef = "local_a75378d5"
    #expect(throws: AgentEventError.self) { try AgentSnapshot.decode(try agentData(codex), now: Date(timeIntervalSince1970: 1000)) }
    var record = agentRecord(provider: .claude)
    record.openRef = "local_a75378d5-9152-4e72-b7c0-cd0baa7abc67"
    let decoded = try AgentSnapshot.decode(try agentData(record), now: Date(timeIntervalSince1970: 1000))
    #expect(decoded.openRef == record.openRef)
    for bad in ["a75378d5", "local_", "local_../x", "local_a b", "local_" + String(repeating: "a", count: 65)] {
        record.openRef = bad
        #expect(throws: AgentEventError.self) { try AgentSnapshot.decode(try agentData(record), now: Date(timeIntervalSince1970: 1000)) }
    }
}

@Test func agentDecoderRejectsSecretsMalformedIDsFutureTimeAndCodexGuessedUsage() throws {
    let valid = try agentData(agentRecord())
    #expect(try AgentSnapshot.decode(valid, now: Date(timeIntervalSince1970: 1000)).state == .working)
    var json = try JSONSerialization.jsonObject(with: valid) as! [String: Any]
    json["prompt"] = "private-fixture"
    #expect(throws: (any Error).self) { try AgentSnapshot.decode(JSONSerialization.data(withJSONObject: json), now: Date(timeIntervalSince1970: 1000)) }
    var invalid = agentRecord(); invalid.sessionID = "../escape"
    #expect(throws: (any Error).self) { try AgentSnapshot.decode(agentData(invalid), now: Date(timeIntervalSince1970: 1000)) }
    invalid = agentRecord(); invalid.updatedAt = Date(timeIntervalSince1970: 9000)
    #expect(throws: (any Error).self) { try AgentSnapshot.decode(agentData(invalid), now: Date(timeIntervalSince1970: 1000)) }
    let usage = AgentUsage(contextUsedPercent: 40, updatedAt: Date(timeIntervalSince1970: 1000))
    #expect(throws: (any Error).self) { try AgentSnapshot.decode(agentData(agentRecord(usage: usage)), now: Date(timeIntervalSince1970: 1000)) }
    #expect(throws: (any Error).self) { try AgentSnapshot.decode(Data(repeating: 32, count: 65_537)) }
}

@Test func agentUsageKeepsZeroAndDropsExpiredOrStaleWindows() throws {
    let now = Date(timeIntervalSince1970: 1000)
    let usage = AgentUsage(contextUsedPercent: 0, fiveHourUsedPercent: 50, sevenDayUsedPercent: nil,
                           fiveHourResetsAt: now.addingTimeInterval(10), updatedAt: now)
    let snapshot = agentRecord(provider: .claude, event: "StatusLine", usage: usage)
    let decoded = try AgentSnapshot.decode(agentData(snapshot), now: now)
    #expect(decoded.freshUsage(at: now)?.contextUsedPercent == 0)
    #expect(decoded.freshUsage(at: now.addingTimeInterval(20))?.fiveHourUsedPercent == nil)
    #expect(decoded.freshUsage(at: now.addingTimeInterval(301)) == nil)
}

@Test func agentHookObserverWritesOnlyMinimalPrivateAtomicSnapshots() throws {
    let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/nova_agent_hook.py")
    let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = ["-c", """
import importlib.util, json, os, pathlib, stat, sys, tempfile
spec=importlib.util.spec_from_file_location('observer', sys.argv[1]); module=importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
with tempfile.TemporaryDirectory(dir='/private/tmp') as temporary:
    root=pathlib.Path(temporary)/'events'
    fixture={'session_id':'private/session/path', 'hook_event_name':'PermissionRequest', 'tool_name':'Bash', 'prompt':'private-fixture', 'transcript_path':'/secret', 'tool_input':{'command':'private-command'}}
    module.observer('codex', fixture, str(root))
    files=list(root.glob('*-*.json')); assert len(files)==1
    record=json.loads(files[0].read_text()); assert record['state']=='awaitingApproval'; assert record['tool']=='shell'
    assert 'private-fixture' not in files[0].read_text() and 'private-command' not in files[0].read_text() and 'private/session' not in files[0].read_text()
    assert stat.S_IMODE(root.stat().st_mode)==0o700 and stat.S_IMODE(files[0].stat().st_mode)==0o600
    fixture['hook_event_name']='UserPromptSubmit'; module.observer('codex', fixture, str(root)); assert json.loads(files[0].read_text())['state']=='working'
    fixture['hook_event_name']='SessionEnd'; module.observer('codex', fixture, str(root)); assert json.loads(files[0].read_text())['state']=='ended'
    fixture['hook_event_name']='Interrupt'; module.observer('claude', fixture, str(root)); assert len(list(root.glob('*-*.json')))==1
    fixture['hook_event_name']='PermissionRequest'; module.observer('claude', fixture, str(root))
    fixture['context_window']={'used_percentage':0, 'secret':'private-fixture'}; module.observer('claude', fixture, str(root), statusline=True)
    claude=json.loads(next(root.glob('claude-*.json')).read_text()); assert claude['state']=='awaitingApproval'; assert claude['usage']['contextUsedPercent']==0
    assert 'secret' not in json.dumps(claude)
    link=pathlib.Path(temporary)/'linked'; link.symlink_to(root, target_is_directory=True)
    try: module.observer('codex', fixture, str(link))
    except OSError: pass
    else: raise AssertionError('symlink directory accepted')
""", source.path]
    let stdout = Pipe(), stderr = Pipe(); process.standardOutput = stdout; process.standardError = stderr
    try process.run(); process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    #expect(stdout.fileHandleForReading.readDataToEndOfFile().isEmpty)
    #expect(stderr.fileHandleForReading.readDataToEndOfFile().isEmpty)
}

@Test func agentDecoderRejectsFiniteOverflowEpochAndUnrealisticResetDates() throws {
    let now = Date(timeIntervalSince1970: 1000)
    for epoch in [1e300, now.timeIntervalSince1970 + AgentUsage.maximumResetHorizon + 1, -1.0, 0.0] {
        let usage = AgentUsage(fiveHourUsedPercent: 50, fiveHourResetsAt: Date(timeIntervalSince1970: epoch), updatedAt: now)
        let record = agentRecord(provider: .claude, event: "StatusLine", usage: usage)
        #expect(throws: AgentEventError.self) { try AgentSnapshot.decode(agentData(record), now: now) }
        #expect(record.freshUsage(at: now) == nil)
    }
    let realistic = AgentUsage(fiveHourUsedPercent: 0, sevenDayUsedPercent: 75,
                               fiveHourResetsAt: now.addingTimeInterval(5 * 3600),
                               sevenDayResetsAt: now.addingTimeInterval(7 * 86400), updatedAt: now)
    #expect(try AgentSnapshot.decode(agentData(agentRecord(provider: .claude, event: "StatusLine", usage: realistic)), now: now).usage == realistic)
}

@Test func agentSchedulerIgnoresStaleQuotaResetDeadlinesAndKeepsFreshTransitions() {
    let now = Date(timeIntervalSince1970: 1000)
    let usage = AgentUsage(contextUsedPercent: 0, fiveHourUsedPercent: 50,
                           fiveHourResetsAt: now.addingTimeInterval(10), updatedAt: now)
    let record = agentRecord(provider: .claude, event: "StatusLine", usage: usage)
    #expect(record.nextUpdateDate(at: now) == now.addingTimeInterval(10))
    #expect(record.nextUpdateDate(at: now.addingTimeInterval(11)) == now.addingTimeInterval(300.05))
    // After the working state goes stale, the next wake drops the session from the list.
    #expect(record.nextUpdateDate(at: now.addingTimeInterval(301)) == now.addingTimeInterval(1800.05))
    #expect(record.nextUpdateDate(at: now.addingTimeInterval(1801)) == nil)
    let staleUsage = AgentUsage(fiveHourUsedPercent: 50, fiveHourResetsAt: now.addingTimeInterval(7 * 86400), updatedAt: now.addingTimeInterval(-1000))
    var stale = agentRecord(provider: .claude, event: "StatusLine", usage: staleUsage)
    stale.activityUpdatedAt = now.addingTimeInterval(-1000)
    #expect(stale.nextUpdateDate(at: now) == nil)
    stale.usage?.fiveHourResetsAt = Date(timeIntervalSince1970: 1e300)
    #expect(stale.nextUpdateDate(at: now) == nil)
    #expect(stale.nextUpdateDate(at: now, maximumAge: .infinity) == nil)
}

@Test func shippedObserversRegisterTurnEndEvents() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let codex = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Resources/AgentHooks/codex-hooks.fragment.json"))) as! [String: Any]
    let claude = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Resources/AgentHooks/claude-hooks.fragment.json"))) as! [String: Any]
    let codexHooks = codex["hooks"] as! [String: Any]
    // The observer prints nothing for Codex, so its Stop hook never continues or blocks a turn.
    #expect(codexHooks["Stop"] != nil)
    #expect(codexHooks["SessionEnd"] != nil)
    #expect(codexHooks["Interrupt"] != nil)
    let claudeHooks = claude["hooks"] as! [String: Any]
    #expect(claudeHooks["Stop"] != nil)
    let notification = (claudeHooks["Notification"] as! [[String: Any]]).first?["matcher"] as? String
    #expect(notification == "permission_prompt|elicitation_dialog|idle_prompt")
}

@Test func agentSnapshotDecodesOptionalTitleAndCost() throws {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let base = #"{"schemaVersion":1,"provider":"claude","sessionID":"\#(String(repeating: "a", count: 64))","label":"nova","state":"working","event":"UserPromptSubmit","tool":null,"updatedAt":1999999990,"activityUpdatedAt":1999999990,"usage":null"#
    let titled = try AgentSnapshot.decode(Data((base + #","title":"Notch tasarımını düzelt","costUSD":1.25}"#).utf8), now: now)
    #expect(titled.title == "Notch tasarımını düzelt")
    #expect(titled.costUSD == 1.25)
    let plain = try AgentSnapshot.decode(Data((base + "}").utf8), now: now)
    #expect(plain.title == nil && plain.costUSD == nil)
    #expect(throws: (any Error).self) { try AgentSnapshot.decode(Data((base + #","costUSD":-1}"#).utf8), now: now) }
}

@Test func agentSnapshotDropsMarkupTitle() throws {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let base = #"{"schemaVersion":1,"provider":"claude","sessionID":"\#(String(repeating: "b", count: 64))","label":"nova","state":"working","event":"UserPromptSubmit","updatedAt":1999999990,"activityUpdatedAt":1999999990"#
    for title in [#"<artifact-view-context id=\"1\">"#, "<system-reminder>", "Fix </div> spacing", "see <ide_selection> here"] {
        let value = try AgentSnapshot.decode(Data((base + #","title":"\#(title)"}"#).utf8), now: now)
        #expect(value.title == nil)
        #expect(value.label == "nova")
    }
    let kept = try AgentSnapshot.decode(Data((base + #","title":"Is 3 < 5 here?"}"#).utf8), now: now)
    #expect(kept.title == "Is 3 < 5 here?")
}

@Test func agentSnapshotDecodesTurnStartAndDuration() throws {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let base = #"{"schemaVersion":1,"provider":"codex","sessionID":"\#(String(repeating: "c", count: 64))","label":"nova","state":"completed","event":"Stop","updatedAt":1999999990,"activityUpdatedAt":1999999990"#
    let value = try AgentSnapshot.decode(Data((base + #","turnStartedAt":1999999870}"#).utf8), now: now)
    #expect(value.turnDuration == 120)
    #expect(try AgentSnapshot.decode(Data((base + "}").utf8), now: now).turnDuration == nil)
    #expect(throws: (any Error).self) { try AgentSnapshot.decode(Data((base + #","turnStartedAt":2000009999}"#).utf8), now: now) }
    let reversed = AgentSnapshot(provider: .codex, sessionID: String(repeating: "c", count: 64), label: "nova", state: .completed, event: "Stop",
                                 updatedAt: now, turnStartedAt: now.addingTimeInterval(30))
    #expect(reversed.turnDuration == nil)
}

@Test func agentNoticeLevelGatesStateChanges() {
    #expect(AgentNoticeLevel.all.notifies(from: .working, to: .awaitingApproval))
    #expect(AgentNoticeLevel.approvals.notifies(from: .working, to: .awaitingApproval))
    #expect(!AgentNoticeLevel.off.notifies(from: .working, to: .awaitingApproval))
    #expect(AgentNoticeLevel.all.notifies(from: .working, to: .completed))
    #expect(AgentNoticeLevel.all.notifies(from: .working, to: .failed))
    #expect(!AgentNoticeLevel.approvals.notifies(from: .working, to: .completed))
    #expect(!AgentNoticeLevel.all.notifies(from: .idle, to: .completed))
    #expect(!AgentNoticeLevel.all.notifies(from: .awaitingApproval, to: .awaitingApproval))
    #expect(!AgentNoticeLevel.all.notifies(from: .completed, to: .working))
}

@Test func agentConversationLinkNeedsClaudeDesktopAndItsSessionID() {
    var session = agentRecord(provider: .claude)
    session.app = AgentAppLink.claudeDesktop
    #expect(AgentAppLink.conversationURL(for: session) == nil)
    session.openRef = "local_a75378d5-9152-4e72-b7c0-cd0baa7abc67"
    #expect(AgentAppLink.conversationURL(for: session)?.absoluteString
        == "claude://code/continue?session=local_a75378d5-9152-4e72-b7c0-cd0baa7abc67")
    session.app = "com.apple.Terminal"
    #expect(AgentAppLink.conversationURL(for: session) == nil)
    session.app = AgentAppLink.claudeDesktop
    session.openRef = "local_a&b=c"
    #expect(AgentAppLink.conversationURL(for: session) == nil)
}
