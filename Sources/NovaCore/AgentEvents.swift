import Foundation

public enum AgentProviderKind: String, Codable, Sendable, CaseIterable {
    case codex, claude, cursor, antigravity
    /// Only Claude (status line) and Codex (app server) report plan limits through an official source.
    public var reportsLimits: Bool { self == .claude || self == .codex }
}
/// `idle` is a session waiting for the user's next message ("ready"); `ended` is a closed session.
/// `awaitingInput` is a turn paused on the user's answer (a question or a plan to approve), not a tool permission.
public enum AgentActivityState: String, Codable, Sendable {
    case idle, working, awaitingApproval, awaitingInput, completed, failed, unknown, ended
    /// A value written by a newer observer reads as `unknown` instead of rejecting the record.
    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}
public enum AgentEventError: Error { case invalid, tooLarge }

/// Only fields explicitly emitted by the local observer are accepted. No transcript paths or content.
public struct AgentUsage: Codable, Equatable, Sendable {
    /// Epoch seconds, with one day's allowance beyond the longest supported seven-day window.
    public static let maximumResetHorizon: TimeInterval = 8 * 86400
    public var contextUsedPercent: Double?
    public var fiveHourUsedPercent: Double?
    public var sevenDayUsedPercent: Double?
    public var fiveHourResetsAt: Date?
    public var sevenDayResetsAt: Date?
    public var updatedAt: Date
    public init(contextUsedPercent: Double? = nil, fiveHourUsedPercent: Double? = nil, sevenDayUsedPercent: Double? = nil,
                fiveHourResetsAt: Date? = nil, sevenDayResetsAt: Date? = nil, updatedAt: Date) {
        self.contextUsedPercent = contextUsedPercent; self.fiveHourUsedPercent = fiveHourUsedPercent
        self.sevenDayUsedPercent = sevenDayUsedPercent; self.fiveHourResetsAt = fiveHourResetsAt
        self.sevenDayResetsAt = sevenDayResetsAt; self.updatedAt = updatedAt
    }
    public func validate(now: Date) throws {
        guard [contextUsedPercent, fiveHourUsedPercent, sevenDayUsedPercent].compactMap({ $0 }).allSatisfy({ $0.isFinite && (0...100).contains($0) }),
              updatedAt.timeIntervalSince1970.isFinite, updatedAt.timeIntervalSince1970 > 0, updatedAt <= now.addingTimeInterval(60),
              [fiveHourResetsAt, sevenDayResetsAt].compactMap({ $0 }).allSatisfy({
                  $0.timeIntervalSince1970.isFinite && $0.timeIntervalSince1970 > 0
                    && $0 <= now.addingTimeInterval(Self.maximumResetHorizon)
              }) else { throw AgentEventError.invalid }
    }
}

/// How a plan-limit reading is shown: fresh, stale (dimmed with its age) or not at all.
/// A missing window is unknown, never "0 % used"; a window whose reset time has passed is fully available.
public enum PlanLimitReading {
    public enum Freshness: Equatable, Sendable { case fresh, stale }
    /// Older readings are dimmed and labelled with their age.
    public static let staleAfter: TimeInterval = 900
    /// Older readings are hidden.
    public static let hiddenAfter: TimeInterval = 3600

    /// nil when the reading is too old, invalid or more than a minute in the future.
    public static func freshness(readAt: Date, now: Date) -> Freshness? {
        guard readAt.timeIntervalSince1970.isFinite, readAt.timeIntervalSince1970 > 0,
              readAt <= now.addingTimeInterval(60) else { return nil }
        let age = now.timeIntervalSince(readAt)
        guard age < hiddenAfter else { return nil }
        return age >= staleAfter ? .stale : .fresh
    }
    /// Whether the window's reset time has passed since it was read.
    public static func didReset(_ resetsAt: Date?, now: Date) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }
    /// The used share of a window: 0 once its reset time has passed; nil when missing or invalid.
    public static func usedPercent(_ used: Double?, resetsAt: Date?, now: Date) -> Double? {
        guard let used, used.isFinite, (0...100).contains(used) else { return nil }
        return didReset(resetsAt, now: now) ? 0 : used
    }
    /// The next moment what is shown changes: the reading turns stale or hidden, or a window resets.
    public static func nextChange(readAt: Date, resets: [Date?], now: Date) -> Date? {
        guard freshness(readAt: readAt, now: now) != nil else { return nil }
        let candidates = [readAt.addingTimeInterval(staleAfter), readAt.addingTimeInterval(hiddenAfter)] + resets.compactMap { $0 }
        return candidates.filter { $0 > now }.min()
    }
}

/// Whether Claude's usage card shows, and how. Limits come only from Claude's status line, which runs in the terminal
/// Claude Code; desktop use leaves sessions and activity without limits, so the card still shows them.
public enum ClaudeUsageCard: Equatable, Sendable {
    /// Plan windows from a fresh or stale status-line reading.
    case limits
    /// No reading: today's activity, where limits come from, and the status line's install state.
    case activity
    public static func decide(hasLimits: Bool, hasSessions: Bool, hasActivity: Bool, statusLineMissing: Bool) -> ClaudeUsageCard? {
        if hasLimits { return .limits }
        // Hooks without Nova's status line also earn the card: it carries the install action.
        if hasSessions || hasActivity || statusLineMissing { return .activity }
        return nil
    }
}

extension AgentUsage {
    /// Whether the record reports any plan window at all (context share alone does not count).
    public var reportsPlanWindow: Bool { fiveHourUsedPercent != nil || sevenDayUsedPercent != nil }
    /// Plan windows as known at `now`: a reset window reads 0 % used and keeps its past reset time
    /// (`PlanLimitReading.didReset`); nil when the reading is hidden or reports no window.
    public func planWindows(at now: Date) -> AgentUsage? {
        guard PlanLimitReading.freshness(readAt: updatedAt, now: now) != nil else { return nil }
        var shown = self
        shown.fiveHourUsedPercent = PlanLimitReading.usedPercent(fiveHourUsedPercent, resetsAt: fiveHourResetsAt, now: now)
        if shown.fiveHourUsedPercent == nil { shown.fiveHourResetsAt = nil }
        shown.sevenDayUsedPercent = PlanLimitReading.usedPercent(sevenDayUsedPercent, resetsAt: sevenDayResetsAt, now: now)
        if shown.sevenDayUsedPercent == nil { shown.sevenDayResetsAt = nil }
        return shown.reportsPlanWindow ? shown : nil
    }
}

public struct AgentSnapshot: Codable, Equatable, Identifiable, Sendable {
    public var schemaVersion: Int = 1
    public var provider: AgentProviderKind
    /// SHA-256 of provider and original session id; never the original id or path.
    public var sessionID: String
    public var label: String
    public var state: AgentActivityState
    public var event: String
    public var tool: String?
    public var updatedAt: Date
    public var activityUpdatedAt: Date
    public var usage: AgentUsage?
    /// First plain line of the session's first usable prompt (≤60 chars), recorded only when the user opted in; never markup.
    public var title: String?
    /// Session cost the tool reported to its status line, in US dollars.
    public var costUSD: Double?
    /// When the current turn's prompt was submitted; a finished turn's duration is measured from here.
    public var turnStartedAt: Date?
    /// The turn's last tool steps, oldest first.
    public var steps: [AgentStep]?
    /// Model name the tool reported (status line or hook input), at most 40 characters.
    public var model: String?
    /// Bundle identifier of the terminal or editor running the session; nothing else about it.
    public var app: String?
    /// Input + output tokens the status line reported for the whole session.
    public var tokens: Int?
    /// The host app's own id for this session (Claude desktop's `local_…`), used only to open that conversation.
    public var openRef: String?
    public var id: String { provider.rawValue + ":" + sessionID }
    public init(provider: AgentProviderKind, sessionID: String, label: String, state: AgentActivityState,
                event: String, tool: String? = nil, updatedAt: Date, activityUpdatedAt: Date? = nil, usage: AgentUsage? = nil,
                title: String? = nil, costUSD: Double? = nil, turnStartedAt: Date? = nil, steps: [AgentStep]? = nil,
                model: String? = nil, app: String? = nil, tokens: Int? = nil, openRef: String? = nil) {
        self.provider = provider; self.sessionID = sessionID; self.label = label; self.state = state
        self.event = event; self.tool = tool; self.updatedAt = updatedAt
        self.activityUpdatedAt = activityUpdatedAt ?? updatedAt; self.usage = usage
        self.title = title; self.costUSD = costUSD; self.turnStartedAt = turnStartedAt; self.steps = steps
        self.model = model; self.app = app; self.tokens = tokens; self.openRef = openRef
    }
    /// Length of the turn that just ended; nil without a plausible start.
    public var turnDuration: TimeInterval? {
        guard let turnStartedAt else { return nil }
        let value = activityUpdatedAt.timeIntervalSince(turnStartedAt)
        return value.isFinite && (0...86400).contains(value) ? value : nil
    }
    /// A finished or failed turn stays notable this long, then the session reads as ready.
    public static let finishedLifetime: TimeInterval = 600
    /// A session without activity this long (or an ended one) is no longer listed.
    public static let visibleLifetime: TimeInterval = 1800
    /// A working turn without events this long reads as quiet: a long command, a build or a stopped turn
    /// whose tool sends no end event. It stays listed as working, with the time since its last event.
    public static let quietAfter: TimeInterval = 300
    /// A turn waiting on the user keeps waiting (an unanswered approval never turns into "ready");
    /// a working turn stays working while listed and reads as quiet after `quietAfter`; a finished turn
    /// turns into ready after `finishedLifetime`; ready and ended never go stale on their own.
    public func effectiveState(at now: Date) -> AgentActivityState {
        if state == .ended { return .ended }
        if activityUpdatedAt > now.addingTimeInterval(60) { return .unknown }
        let age = now.timeIntervalSince(activityUpdatedAt)
        switch state {
        case .working, .awaitingApproval, .awaitingInput: return state
        case .completed, .failed: return age > Self.finishedLifetime ? .idle : state
        case .idle, .unknown, .ended: return state
        }
    }
    /// A working turn whose last event is older than `quietAfter`.
    public func isQuiet(at now: Date) -> Bool {
        effectiveState(at: now) == .working && now.timeIntervalSince(activityUpdatedAt) > Self.quietAfter
    }
    /// Waiting on the user: a tool permission, a question or a plan.
    public var needsUser: Bool { AgentSessionGroups.needsUser(state) }
    /// Listed only while open and active within `visibleLifetime`.
    public func isVisible(at now: Date) -> Bool {
        state != .ended && activityUpdatedAt <= now.addingTimeInterval(60)
            && now.timeIntervalSince(activityUpdatedAt) < Self.visibleLifetime
    }
    public func freshUsage(at now: Date, maximumAge: TimeInterval = 300) -> AgentUsage? {
        guard let usage, (try? usage.validate(now: now)) != nil,
              now.timeIntervalSince(usage.updatedAt) <= maximumAge else { return nil }
        var fresh = usage
        if let reset = fresh.fiveHourResetsAt, reset <= now { fresh.fiveHourUsedPercent = nil; fresh.fiveHourResetsAt = nil }
        if let reset = fresh.sevenDayResetsAt, reset <= now { fresh.sevenDayUsedPercent = nil; fresh.sevenDayResetsAt = nil }
        return fresh
    }
    /// Only visible fresh data supplies expiry/reset deadlines. Stale raw usage never schedules a wake.
    public func nextUpdateDate(at now: Date, maximumAge: TimeInterval = 300) -> Date? {
        guard maximumAge.isFinite, (0...86400).contains(maximumAge) else { return nil }
        var deadlines: [Date] = []
        if state != .ended, activityUpdatedAt.timeIntervalSince1970.isFinite,
           activityUpdatedAt.timeIntervalSince1970 > 0, activityUpdatedAt <= now.addingTimeInterval(60) {
            switch state {
            case .working: deadlines.append(activityUpdatedAt.addingTimeInterval(Self.quietAfter + 0.05))
            case .completed, .failed: deadlines.append(activityUpdatedAt.addingTimeInterval(Self.finishedLifetime + 0.05))
            case .awaitingApproval, .awaitingInput, .idle, .unknown, .ended: break
            }
            deadlines.append(activityUpdatedAt.addingTimeInterval(Self.visibleLifetime + 0.05))
        }
        if let fresh = freshUsage(at: now, maximumAge: maximumAge),
           [fresh.contextUsedPercent, fresh.fiveHourUsedPercent, fresh.sevenDayUsedPercent].contains(where: { $0 != nil }) {
            deadlines.append(fresh.updatedAt.addingTimeInterval(maximumAge + 0.05))
            if fresh.fiveHourUsedPercent != nil, let reset = fresh.fiveHourResetsAt { deadlines.append(reset) }
            if fresh.sevenDayUsedPercent != nil, let reset = fresh.sevenDayResetsAt { deadlines.append(reset) }
        }
        return deadlines.filter { $0 > now }.min()
    }
    /// Plan limits are account-wide: per tool, the most recently reported plan usage across all sessions
    /// (by `usage.updatedAt`), still raw. A newer reading whose window reset wins over an older one; the caller
    /// applies `planWindows(at:)` so it reads as fully available instead of falling back to the older value.
    public static func freshestPlanUsage(_ snapshots: [AgentSnapshot], now: Date) -> [AgentProviderKind: AgentUsage] {
        var result: [AgentProviderKind: AgentUsage] = [:]
        for snapshot in snapshots {
            guard let usage = snapshot.usage, usage.reportsPlanWindow, (try? usage.validate(now: now)) != nil,
                  PlanLimitReading.freshness(readAt: usage.updatedAt, now: now) != nil else { continue }
            if let existing = result[snapshot.provider], existing.updatedAt >= usage.updatedAt { continue }
            result[snapshot.provider] = usage
        }
        return result
    }
    public static func decode(_ data: Data, now: Date = Date()) throws -> AgentSnapshot {
        guard data.count <= 65_536 else { throw AgentEventError.tooLarge }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(json.keys).isSubset(of: ["schemaVersion", "provider", "sessionID", "label", "state", "event", "tool", "updatedAt", "activityUpdatedAt", "usage", "title", "costUSD", "turnStartedAt", "steps", "model", "app", "tokens", "openRef"]) else { throw AgentEventError.invalid }
        if let usage = json["usage"] as? [String: Any], !Set(usage.keys).isSubset(of: ["contextUsedPercent", "fiveHourUsedPercent", "sevenDayUsedPercent", "fiveHourResetsAt", "sevenDayResetsAt", "updatedAt"]) { throw AgentEventError.invalid }
        if let steps = json["steps"], !(steps is NSNull) {
            guard let list = steps as? [[String: Any]], list.count <= AgentStep.maximumCount,
                  list.allSatisfy({ Set($0.keys).isSubset(of: AgentStep.allowedKeys) }) else { throw AgentEventError.invalid }
        }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        var value = try decoder.decode(AgentSnapshot.self, from: data)
        // An older observer could record harness context (`<system-reminder>`, `<artifact-view-context …>`) as the
        // title; such a title is dropped so the session shows its label instead of markup.
        if let title = value.title, isMarkup(title) { value.title = nil }
        guard value.schemaVersion == 1, value.sessionID.count == 64,
              value.sessionID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              !value.label.isEmpty, value.label.count <= 80, !value.label.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              [value.updatedAt, value.activityUpdatedAt].allSatisfy({ $0.timeIntervalSince1970.isFinite && $0 <= now.addingTimeInterval(60) }),
              [nil, "shell", "files", "mcp", "tool"].contains(value.tool),
              allowedEvents(for: value.provider).contains(value.event),
              value.provider == .claude || value.usage == nil,
              value.title.map({ !$0.isEmpty && $0.count <= 80 && !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }) ?? true,
              value.model.map({ !$0.isEmpty && $0.count <= 40 && !isMarkup($0) && !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }) ?? true,
              value.app.map(AgentAppLink.isValidBundleID) ?? true,
              value.tokens.map({ (0...10_000_000_000).contains($0) }) ?? true,
              value.openRef.map({ value.provider == .claude && isValidOpenRef($0) }) ?? true,
              value.costUSD.map({ $0.isFinite && (0...100_000).contains($0) }) ?? true,
              value.turnStartedAt.map({ $0.timeIntervalSince1970.isFinite && $0.timeIntervalSince1970 > 0 && $0 <= now.addingTimeInterval(60) }) ?? true else { throw AgentEventError.invalid }
        try value.usage?.validate(now: now)
        try value.steps?.forEach { try $0.validate(now: now) }
        return value
    }
    /// Claude desktop's session id: `local_` and 1…64 letters, digits or hyphens.
    public static func isValidOpenRef(_ value: String) -> Bool {
        guard value.hasPrefix("local_") else { return false }
        let rest = value.dropFirst(6)
        return (1...64).contains(rest.count)
            && rest.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
    }
    /// A title that opens with `<` or holds a `<tag` / `</tag` pattern.
    public static func isMarkup(_ text: String) -> Bool {
        if text.hasPrefix("<") { return true }
        let scalars = Array(text.unicodeScalars)
        for index in scalars.indices where scalars[index] == "<" {
            var next = index + 1
            if next < scalars.count, scalars[next] == "/" { next += 1 }
            if next < scalars.count, scalars[next].isASCII, CharacterSet.letters.contains(scalars[next]) { return true }
        }
        return false
    }
    public static func allowedEvents(for provider: AgentProviderKind) -> Set<String> {
        let common: Set<String> = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop", "SessionEnd"]
        switch provider {
        case .codex: return common.union(["Interrupt"])
        case .claude: return common.union(["PostToolUseFailure", "StopFailure", "PermissionDenied", "Notification", "StatusLine"])
        case .cursor: return ["SessionStart", "SessionEnd", "PreToolUse", "PostToolUse", "PostToolUseFailure", "AgentResponse", "Stop", "StopFailure", "Interrupt"]
        case .antigravity: return ["SessionStart", "PreToolUse", "PostToolUse", "PostToolUseFailure", "AgentResponse", "Stop", "StopFailure"]
        }
    }
    public static func state(for event: String, previous: AgentActivityState = .unknown) -> AgentActivityState {
        switch event {
        case "SessionStart", "Interrupt": .idle
        case "SessionEnd": .ended
        case "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionDenied": .working
        // A response may land after the turn's Stop; it never reopens a finished turn.
        case "AgentResponse": [.completed, .failed, .ended].contains(previous) ? previous : .working
        case "PermissionRequest", "Notification": .awaitingApproval
        case "Stop": .completed
        case "StopFailure": .failed
        case "StatusLine": previous
        default: .unknown
        }
    }
}

extension AgentNoticeLevel {
    /// Notch notices for a session's state change: approvals unless off; finished or failed turns only with `all`.
    public func notifies(from previous: AgentActivityState, to current: AgentActivityState) -> Bool {
        guard previous != current else { return false }
        switch current {
        case .awaitingApproval, .awaitingInput: return self != .off
        case .completed, .failed: return self == .all && previous == .working
        case .idle, .working, .unknown, .ended: return false
        }
    }
}

/// Sessions as the notch and widget list them: active turns as rows, ready sessions in one summary.
public struct AgentSessionGroups: Equatable, Sendable {
    /// Approval, input, working, failed and recently finished sessions, most urgent first, then most recent.
    public var active: [AgentSnapshot]
    /// Sessions waiting for the next message (including stale records), most recent first.
    public var ready: [AgentSnapshot]
    /// 1-based ordinal per session id; stable while the visible set is unchanged and independent of order.
    public var ordinals: [String: Int]

    /// Copies carry their effective state at `now`; ended and expired sessions are dropped.
    public init(_ sessions: [AgentSnapshot], now: Date) {
        let visible = sessions.filter { $0.isVisible(at: now) }.map { session -> AgentSnapshot in
            var shown = session
            shown.state = session.effectiveState(at: now)
            return shown
        }
        active = visible.filter { Self.isActive($0.state) }.sorted { lhs, rhs in
            let left = Self.priority(lhs.state), right = Self.priority(rhs.state)
            return left == right ? lhs.activityUpdatedAt > rhs.activityUpdatedAt : left < right
        }
        ready = visible.filter { !Self.isActive($0.state) }.sorted { $0.activityUpdatedAt > $1.activityUpdatedAt }
        ordinals = Dictionary(uniqueKeysWithValues: Set(visible.map(\.id)).sorted().enumerated().map { ($1, $0 + 1) })
    }

    public var isEmpty: Bool { active.isEmpty && ready.isEmpty }
    public var count: Int { active.count + ready.count }
    /// Ready sessions' tools, Claude first, each once.
    public var readyProviders: [AgentProviderKind] {
        [AgentProviderKind.claude, .codex, .cursor, .antigravity].filter { kind in ready.contains { $0.provider == kind } }
    }
    /// The most important state and how many sessions share it: approval > input > working > failed > done > ready.
    public var headline: (state: AgentActivityState, count: Int)? {
        if let lead = active.first { return (lead.state, active.filter { $0.state == lead.state }.count) }
        return ready.isEmpty ? nil : (.idle, ready.count)
    }

    /// Waiting on the user: a tool permission, a question or a plan.
    public static func needsUser(_ state: AgentActivityState) -> Bool { state == .awaitingApproval || state == .awaitingInput }
    public static func isActive(_ state: AgentActivityState) -> Bool {
        [.awaitingApproval, .awaitingInput, .working, .failed, .completed].contains(state)
    }
    public static func priority(_ state: AgentActivityState) -> Int {
        switch state {
        case .awaitingApproval: 0
        case .awaitingInput: 1
        case .working: 2
        case .failed: 3
        case .completed: 4
        case .idle, .unknown: 5
        case .ended: 6
        }
    }
}
