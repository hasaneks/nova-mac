import Foundation
import Testing
import NovaCore

private let stepNow = Date(timeIntervalSince1970: 2_000_000_000)
private func stepBase(_ provider: String = "claude", event: String = "PreToolUse", state: String = "working") -> String {
    #"{"schemaVersion":1,"provider":"\#(provider)","sessionID":"\#(String(repeating: "d", count: 64))","label":"nova","state":"\#(state)","event":"\#(event)","updatedAt":1999999990,"activityUpdatedAt":1999999990"#
}

@Test func agentStepsDecodeAndExposeTheRunningStep() throws {
    let json = stepBase() + #","steps":[{"kind":"edit","name":"Hero.swift","startedAt":1999999900,"duration":2.5},{"kind":"run","name":"swift","startedAt":1999999950,"ref":"0123456789abcdef"}]}"#
    let value = try AgentSnapshot.decode(Data(json.utf8), now: stepNow)
    #expect(value.recentSteps.map(\.kind) == [.edit, .run])
    #expect(value.runningStep?.name == "swift")
    #expect(value.runningStep?.elapsed(at: stepNow) == 50)
    #expect(value.recentSteps.first?.elapsed(at: stepNow) == 2.5)
    // A finished turn leaves an open step behind; it is not "running" any more.
    var done = value; done.state = .completed
    #expect(done.runningStep == nil)
    #expect(try AgentSnapshot.decode(Data((stepBase() + "}").utf8), now: stepNow).steps == nil)
}

@Test func agentStepsRejectPathsArgumentsAndOversizedLists() {
    let bad = [
        #"[{"kind":"edit","name":"Sources/Hero.swift","startedAt":1999999900}]"#,
        #"[{"kind":"run","name":"swift build","startedAt":1999999900,"command":"swift build"}]"#,
        #"[{"kind":"run","name":"<script>","startedAt":1999999900}]"#,
        #"[{"kind":"run","startedAt":2000009999}]"#,
        #"[{"kind":"run","startedAt":1999999900,"duration":-1}]"#,
        #"[{"kind":"run","startedAt":1999999900,"ref":"tool-use-id"}]"#,
        "[" + Array(repeating: #"{"kind":"read","startedAt":1999999900}"#, count: 6).joined(separator: ",") + "]",
        #"{"kind":"read"}"#,
    ]
    for steps in bad {
        #expect(throws: (any Error).self) { try AgentSnapshot.decode(Data((stepBase() + #","steps":"# + steps + "}").utf8), now: stepNow) }
    }
    #expect(AgentStep.isSafeName("Hero.swift") && AgentStep.isSafeName("pnpm"))
    #expect(!AgentStep.isSafeName(" lead") && !AgentStep.isSafeName("a\\b") && !AgentStep.isSafeName(String(repeating: "x", count: 41)))
}

@Test func agentStepKindFromNewerObserverReadsAsTool() throws {
    let json = stepBase() + #","steps":[{"kind":"teleport","startedAt":1999999900}]}"#
    #expect(try AgentSnapshot.decode(Data(json.utf8), now: stepNow).steps?.first?.kind == .tool)
}

@Test func agentToolCatalogCoversEveryProvider() {
    for name in ["Bash", "Shell", "run_command", "run_terminal_cmd"] { #expect(AgentToolCatalog.kind(forTool: name) == .run) }
    for name in ["Edit", "apply_patch", "write_to_file", "replace_file_content", "StrReplace"] { #expect(AgentToolCatalog.kind(forTool: name) == .edit) }
    for name in ["Read", "view_file", "read_file"] { #expect(AgentToolCatalog.kind(forTool: name) == .read) }
    #expect(AgentToolCatalog.kind(forTool: "grep_search") == .search)
    #expect(AgentToolCatalog.kind(forTool: "mcp__github__list") == .mcp)
    #expect(AgentToolCatalog.kind(forTool: "SomethingNew") == .tool)
    #expect(AgentToolCatalog.toolField(for: .run) == "shell" && AgentToolCatalog.toolField(for: .read) == "files")
}

@Test func cursorEventsMapToSharedStates() throws {
    let map = { (native: String, status: String?) in AgentHookEvents.canonical(provider: .cursor, native: native, status: status) }
    #expect(map("sessionStart", nil) == "SessionStart")
    #expect(map("afterShellExecution", nil) == "PostToolUse")
    #expect(map("afterFileEdit", nil) == "PostToolUse")
    #expect(map("beforeShellExecution", nil) == "PreToolUse")
    #expect(map("afterAgentResponse", nil) == "AgentResponse")
    #expect(map("stop", "completed") == "Stop")
    #expect(map("stop", "error") == "StopFailure")
    #expect(map("stop", "aborted") == "Interrupt")
    #expect(map("beforeReadFile", nil) == nil)
    for native in AgentHookEvents.cursorInstalled {
        let event = try #require(AgentHookEvents.canonical(provider: .cursor, native: native, status: "completed"))
        #expect(AgentSnapshot.allowedEvents(for: .cursor).contains(event))
    }
    // Permission hooks need a decision on stdout; Nova never registers them.
    #expect(!AgentHookEvents.cursorInstalled.contains("preToolUse") && !AgentHookEvents.cursorInstalled.contains("beforeShellExecution"))
    #expect(AgentSnapshot.state(for: "AgentResponse") == .working)
    #expect(AgentSnapshot.state(for: "Interrupt") == .idle)
}

@Test func antigravityEventsMapToSharedStates() throws {
    #expect(AgentHookEvents.canonical(provider: .antigravity, native: "PostToolUse") == "PostToolUse")
    #expect(AgentHookEvents.canonical(provider: .antigravity, native: "PostToolUse", failed: true) == "PostToolUseFailure")
    #expect(AgentHookEvents.canonical(provider: .antigravity, native: "Stop", fullyIdle: true) == "Stop")
    #expect(AgentHookEvents.canonical(provider: .antigravity, native: "Stop", fullyIdle: false) == "AgentResponse")
    #expect(AgentHookEvents.canonical(provider: .antigravity, native: "Stop", failed: true) == "StopFailure")
    #expect(AgentHookEvents.canonical(provider: .antigravity, native: "PreInvocation") == nil)
    for native in AgentHookEvents.antigravityInstalled {
        let event = try #require(AgentHookEvents.canonical(provider: .antigravity, native: native))
        #expect(AgentSnapshot.allowedEvents(for: .antigravity).contains(event))
    }
}

@Test func turnsStartOnPromptOrFirstBusyEvent() {
    #expect(AgentHookEvents.startsTurn(provider: .claude, event: "UserPromptSubmit", previous: .idle))
    #expect(!AgentHookEvents.startsTurn(provider: .claude, event: "PreToolUse", previous: .idle))
    #expect(AgentHookEvents.startsTurn(provider: .cursor, event: "PostToolUse", previous: .completed))
    #expect(!AgentHookEvents.startsTurn(provider: .cursor, event: "PostToolUse", previous: .working))
    #expect(!AgentHookEvents.startsTurn(provider: .antigravity, event: "SessionStart", previous: .unknown))
}

@Test func activityOnlyProvidersCarryNoUsage() throws {
    let usage = #","usage":{"contextUsedPercent":10,"updatedAt":1999999990}}"#
    #expect(throws: (any Error).self) { try AgentSnapshot.decode(Data((stepBase("cursor", event: "PostToolUse") + usage).utf8), now: stepNow) }
    #expect(try AgentSnapshot.decode(Data((stepBase("antigravity", event: "Stop", state: "completed") + "}").utf8), now: stepNow).provider == .antigravity)
    #expect(throws: (any Error).self) { try AgentSnapshot.decode(Data((stepBase("cursor", event: "UserPromptSubmit") + "}").utf8), now: stepNow) }
    #expect(!AgentProviderKind.cursor.reportsLimits && !AgentProviderKind.antigravity.reportsLimits && AgentProviderKind.claude.reportsLimits)
}

@Test func agentResponseNeverReopensAFinishedTurn() {
    #expect(AgentSnapshot.state(for: "AgentResponse", previous: .completed) == .completed)
    #expect(AgentSnapshot.state(for: "AgentResponse", previous: .failed) == .failed)
    #expect(AgentSnapshot.state(for: "AgentResponse", previous: .working) == .working)
}
