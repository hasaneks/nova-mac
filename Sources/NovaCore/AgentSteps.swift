import Foundation

/// One tool step of the current turn as the observer records it: what kind of work, a file name or the
/// command's first word, and how long it took. Never a path, argument, prompt or file content.
public struct AgentStep: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case edit, read, run, search, web, mcp, agent, tool
        /// A kind written by a newer observer reads as a generic tool.
        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .tool
        }
    }
    /// The observer keeps the last steps of the turn only.
    public static let maximumCount = 5
    public static let maximumNameLength = 40

    public var kind: Kind
    /// File base name for edit/read steps, the command's first word for run steps.
    public var name: String?
    public var startedAt: Date
    /// Seconds; nil while the step runs.
    public var duration: TimeInterval?
    public var failed: Bool?
    /// Short hash pairing a tool's start and end events; never the tool's own id.
    public var ref: String?

    public init(kind: Kind, name: String? = nil, startedAt: Date, duration: TimeInterval? = nil, failed: Bool? = nil, ref: String? = nil) {
        self.kind = kind; self.name = name; self.startedAt = startedAt
        self.duration = duration; self.failed = failed; self.ref = ref
    }

    public var isFinished: Bool { duration != nil || failed == true }
    /// Running only while its session is busy; a step left open by an interrupted turn is not "running".
    public func isRunning(in state: AgentActivityState) -> Bool {
        !isFinished && (state == .working || state == .awaitingApproval || state == .awaitingInput)
    }
    /// Seconds since the step began, never negative.
    public func elapsed(at now: Date) -> TimeInterval {
        if let duration { return duration }
        let value = now.timeIntervalSince(startedAt)
        return value.isFinite ? max(0, value) : 0
    }

    /// A base name or command word: short, single line, no path separators or markup.
    public static func isSafeName(_ value: String) -> Bool {
        !value.isEmpty && value.count <= maximumNameLength && value.trimmingCharacters(in: .whitespaces) == value
            && !value.contains("/") && !value.contains("\\") && !value.contains("<") && !value.contains(">")
            && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    static let allowedKeys: Set<String> = ["kind", "name", "startedAt", "duration", "failed", "ref"]

    func validate(now: Date) throws {
        guard startedAt.timeIntervalSince1970.isFinite, startedAt.timeIntervalSince1970 > 0,
              startedAt <= now.addingTimeInterval(60),
              name.map(Self.isSafeName) ?? true,
              duration.map({ $0.isFinite && (0...86400).contains($0) }) ?? true,
              ref.map({ $0.count == 16 && $0.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }) ?? true
        else { throw AgentEventError.invalid }
    }
}

/// How the observer names tools across Claude Code, Codex, Cursor and Antigravity. Mirrors `scripts/nova_agent_hook.py`.
public enum AgentToolCatalog {
    static let run: Set<String> = ["Bash", "PowerShell", "Shell", "shell", "run_command", "run_terminal_cmd", "exec_command", "local_shell"]
    static let edit: Set<String> = ["Edit", "Write", "MultiEdit", "NotebookEdit", "apply_patch", "StrReplace", "Delete", "edit_file",
                                    "write_to_file", "replace_file_content", "multi_replace_file_content", "search_replace", "delete_file"]
    static let read: Set<String> = ["Read", "NotebookRead", "read_file", "view_file", "view_file_outline", "view_code_item"]
    static let search: Set<String> = ["Grep", "Glob", "LS", "grep_search", "find_by_name", "list_dir", "codebase_search", "file_search"]
    static let web: Set<String> = ["WebFetch", "WebSearch", "read_url_content", "search_web", "web_search"]
    static let agent: Set<String> = ["Task", "Agent"]

    public static func kind(forTool name: String) -> AgentStep.Kind {
        if run.contains(name) { return .run }
        if edit.contains(name) { return .edit }
        if read.contains(name) { return .read }
        if search.contains(name) { return .search }
        if web.contains(name) { return .web }
        if agent.contains(name) { return .agent }
        if name.hasPrefix("mcp__") || name.hasPrefix("mcp_") || name.hasPrefix("MCP:") { return .mcp }
        return .tool
    }
    /// The session's coarse `tool` field: `shell`, `files`, `mcp` or `tool`.
    public static func toolField(for kind: AgentStep.Kind) -> String {
        switch kind {
        case .run: "shell"
        case .edit, .read: "files"
        case .mcp: "mcp"
        case .search, .web, .agent, .tool: "tool"
        }
    }
}

/// Native hook events of Cursor and Antigravity in the shared event vocabulary. Mirrors `scripts/nova_agent_hook.py`.
public enum AgentHookEvents {
    /// Events Nova registers in `~/.cursor/hooks.json`. Cursor's permission hooks (`preToolUse`,
    /// `beforeShellExecution`) treat output that is not a decision as a block, so they are not registered.
    public static let cursorInstalled = ["sessionStart", "sessionEnd", "postToolUse", "postToolUseFailure",
                                         "afterShellExecution", "afterFileEdit", "stop", "afterAgentResponse"]
    /// Events Nova registers in `~/.gemini/config/hooks.json`.
    public static let antigravityInstalled = ["SessionStart", "PreToolUse", "PostToolUse", "Stop"]

    /// The shared event for a native one; nil when Nova ignores it.
    /// - Parameters:
    ///   - status: Cursor `stop.status` (`completed`, `aborted`, `error`).
    ///   - failed: Antigravity `error` was non-empty.
    ///   - fullyIdle: Antigravity `Stop.fullyIdle`; false means the agent keeps going.
    public static func canonical(provider: AgentProviderKind, native: String, status: String? = nil,
                                 failed: Bool = false, fullyIdle: Bool? = nil) -> String? {
        switch provider {
        case .cursor:
            switch native {
            case "sessionStart": return "SessionStart"
            case "sessionEnd": return "SessionEnd"
            case "preToolUse", "beforeShellExecution": return "PreToolUse"
            case "postToolUse", "afterShellExecution", "afterFileEdit": return "PostToolUse"
            case "postToolUseFailure": return "PostToolUseFailure"
            case "afterAgentResponse": return "AgentResponse"
            case "stop":
                switch status {
                case "error": return "StopFailure"
                case "aborted": return "Interrupt"
                default: return "Stop"
                }
            default: return nil
            }
        case .antigravity:
            switch native {
            case "SessionStart": return "SessionStart"
            case "PreToolUse": return "PreToolUse"
            case "PostToolUse": return failed ? "PostToolUseFailure" : "PostToolUse"
            case "Stop":
                if failed { return "StopFailure" }
                return fullyIdle == false ? "AgentResponse" : "Stop"
            default: return nil
            }
        case .claude, .codex:
            return AgentSnapshot.allowedEvents(for: provider).contains(native) ? native : nil
        }
    }

    /// Providers without a prompt event start a turn on their first busy event after a quiet state.
    public static func startsTurn(provider: AgentProviderKind, event: String, previous: AgentActivityState) -> Bool {
        switch provider {
        case .claude, .codex: return event == "UserPromptSubmit"
        case .cursor, .antigravity:
            return AgentSnapshot.state(for: event, previous: previous) == .working
                && ![.working, .awaitingApproval, .awaitingInput].contains(previous)
        }
    }
}

extension AgentSnapshot {
    /// The step in progress while the session is busy (the latest unfinished one).
    public var runningStep: AgentStep? {
        steps?.last(where: { $0.isRunning(in: state) })
    }
    /// Steps newest last, at most `AgentStep.maximumCount`.
    public var recentSteps: [AgentStep] { Array((steps ?? []).suffix(AgentStep.maximumCount)) }
}
