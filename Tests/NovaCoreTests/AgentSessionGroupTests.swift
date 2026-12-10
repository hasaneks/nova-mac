import Foundation
import Testing
import NovaCore

private let now = Date(timeIntervalSince1970: 100_000)

private func session(_ id: Character, _ state: AgentActivityState, age: TimeInterval, provider: AgentProviderKind = .claude) -> AgentSnapshot {
    let at = now.addingTimeInterval(-age)
    return AgentSnapshot(provider: provider, sessionID: String(repeating: id, count: 64), label: "Claude Code", state: state,
                         event: "SessionStart", updatedAt: at)
}

@Test func agentStateMappingReadsStartAndInterruptAsReadyAndEndAsEnded() {
    #expect(AgentSnapshot.state(for: "SessionStart") == .idle)
    #expect(AgentSnapshot.state(for: "Interrupt") == .idle)
    #expect(AgentSnapshot.state(for: "SessionEnd") == .ended)
    #expect(AgentSnapshot.state(for: "Stop") == .completed)
    #expect(AgentSnapshot.state(for: "PermissionRequest") == .awaitingApproval)
    #expect(AgentSnapshot.state(for: "PreToolUse") == .working)
    #expect(AgentSnapshot.state(for: "StatusLine", previous: .ended) == .ended)
}

@Test func agentStateDecodingToleratesEndedAndFutureValues() throws {
    let base = #"{"schemaVersion":1,"provider":"claude","sessionID":"\#(String(repeating: "d", count: 64))","label":"nova","event":"SessionEnd","updatedAt":99990,"activityUpdatedAt":99990,"state":"#
    #expect(try AgentSnapshot.decode(Data((base + #""ended"}"#).utf8), now: now).state == .ended)
    #expect(try AgentSnapshot.decode(Data((base + #""hibernating"}"#).utf8), now: now).state == .unknown)
    #expect(try AgentSnapshot.decode(Data((base + #""idle"}"#).utf8), now: now).state == .idle)
}

@Test func agentEndedSessionsDisappearImmediately() {
    let ended = session("a", .ended, age: 1)
    #expect(!ended.isVisible(at: now))
    #expect(ended.effectiveState(at: now) == .ended)
    #expect(ended.nextUpdateDate(at: now) == nil)
    let groups = AgentSessionGroups([ended, session("b", .idle, age: 1)], now: now)
    #expect(groups.count == 1)
    #expect(groups.ordinals[ended.id] == nil)
}

@Test func agentReadySessionsExpireAfterThirtyMinutes() {
    let ready = session("a", .idle, age: 0)
    #expect(ready.isVisible(at: now.addingTimeInterval(1799)))
    #expect(ready.effectiveState(at: now.addingTimeInterval(1799)) == .idle)
    #expect(!ready.isVisible(at: now.addingTimeInterval(1800)))
    #expect(ready.nextUpdateDate(at: now) == now.addingTimeInterval(1800.05))
    // A stale record is dropped on the same schedule.
    let stale = session("b", .working, age: 0)
    #expect(stale.effectiveState(at: now.addingTimeInterval(400)) == .working)
    #expect(!stale.isVisible(at: now.addingTimeInterval(1801)))
    #expect(AgentSessionGroups([ready, stale], now: now.addingTimeInterval(1801)).isEmpty)
}

@Test func agentFinishedTurnStaysNotableForTenMinutesThenReadsReady() {
    let done = session("a", .completed, age: 0)
    #expect(done.effectiveState(at: now.addingTimeInterval(599)) == .completed)
    #expect(done.effectiveState(at: now.addingTimeInterval(601)) == .idle)
    #expect(done.nextUpdateDate(at: now) == now.addingTimeInterval(600.05))
    #expect(AgentSessionGroups([done], now: now.addingTimeInterval(599)).active.count == 1)
    let later = AgentSessionGroups([done], now: now.addingTimeInterval(601))
    #expect(later.active.isEmpty && later.ready.count == 1)
    #expect(later.ready.first?.state == .idle)
}

@Test func agentGroupsPutActiveFirstByUrgencyAndFoldReadySessions() {
    let sessions = [
        session("a", .idle, age: 60), session("b", .completed, age: 30), session("c", .working, age: 10),
        session("d", .awaitingApproval, age: 50), session("e", .idle, age: 20, provider: .codex),
        session("f", .failed, age: 5), session("g", .unknown, age: 400), session("h", .working, age: 5),
        session("i", .awaitingInput, age: 1),
    ]
    let groups = AgentSessionGroups(sessions, now: now)
    #expect(groups.active.map(\.state) == [.awaitingApproval, .awaitingInput, .working, .working, .failed, .completed])
    #expect(groups.active[2].sessionID.first == "h") // most recent first within a state
    #expect(groups.ready.map { $0.sessionID.first } == ["e", "a", "g"])
    #expect(groups.readyProviders == [.claude, .codex])
    #expect(groups.headline?.state == .awaitingApproval && groups.headline?.count == 1)
    #expect(Set(groups.ordinals.values) == Set(1...9))
}

@Test func agentHeadlinePrefersWorkingOverDoneOverReady() {
    let working = AgentSessionGroups([session("a", .idle, age: 1), session("b", .working, age: 1), session("c", .working, age: 2),
                                      session("d", .completed, age: 1)], now: now)
    #expect(working.headline?.state == .working && working.headline?.count == 2)
    let done = AgentSessionGroups([session("a", .idle, age: 1), session("d", .completed, age: 1)], now: now)
    #expect(done.headline?.state == .completed && done.headline?.count == 1)
    let ready = AgentSessionGroups((["a", "b", "c", "d"] as [Character]).map { session($0, .idle, age: 1) }, now: now)
    #expect(ready.headline?.state == .idle && ready.headline?.count == 4)
    #expect(ready.active.isEmpty)
    #expect(AgentSessionGroups([], now: now).headline == nil)
}

@Test func agentOrdinalsAreStableAcrossStateChanges() {
    let first = AgentSessionGroups([session("b", .idle, age: 1), session("a", .working, age: 1)], now: now)
    let second = AgentSessionGroups([session("b", .awaitingApproval, age: 1), session("a", .idle, age: 1)], now: now)
    #expect(first.ordinals == second.ordinals)
    #expect(first.ordinals[session("a", .idle, age: 0).id] == 1)
}
