import Foundation

/// Codex plan limits as reported by the documented `codex app-server` method `account/rateLimits/read`
/// (`GetAccountRateLimitsResponse` in openai/codex `app-server-protocol`). Account identifiers are never kept.
public struct CodexRateLimits: Equatable, Sendable {
    public struct Window: Equatable, Sendable {
        public var usedPercent: Double
        public var windowMinutes: Int?
        public var resetsAt: Date?
        public init(usedPercent: Double, windowMinutes: Int?, resetsAt: Date?) {
            self.usedPercent = usedPercent; self.windowMinutes = windowMinutes; self.resetsAt = resetsAt
        }
    }
    /// One quota bucket (`RateLimitSnapshot`): `codex` is the plan; others are named model quotas.
    public struct Bucket: Equatable, Sendable {
        public var id: String?
        public var name: String?
        /// Windows by length, shortest first; `primary` and `secondary` are read independently.
        public var windows: [Window]
        public init(id: String?, name: String?, windows: [Window]) { self.id = id; self.name = name; self.windows = windows }
    }
    public var plan: String?
    /// The plan bucket's windows, shortest first (5 h before 7 d).
    public var windows: [Window]
    /// Other named quotas from `rateLimitsByLimitId`, in id order.
    public var extraBuckets: [Bucket]
    public var creditBalance: Double?
    public var unlimitedCredits: Bool
    public var resetCreditsAvailable: Int
    /// The backend reports a reached limit (`rateLimitReachedType` or `ordinaryUsageAllowed == false`).
    public var limitReached: Bool
    public var readAt: Date

    public init(plan: String? = nil, windows: [Window], extraBuckets: [Bucket] = [], creditBalance: Double? = nil,
                unlimitedCredits: Bool = false, resetCreditsAvailable: Int = 0, limitReached: Bool = false, readAt: Date) {
        self.plan = plan; self.windows = windows; self.extraBuckets = extraBuckets; self.creditBalance = creditBalance
        self.unlimitedCredits = unlimitedCredits; self.resetCreditsAvailable = resetCreditsAvailable
        self.limitReached = limitReached; self.readAt = readAt
    }

    /// The plan id for display ("Pro", "Pro Lite"); nil when unknown.
    public var planName: String? {
        guard let plan, !plan.isEmpty, plan != "unknown" else { return nil }
        switch plan {
        case "prolite": return "Pro Lite"
        case "promax": return "Pro Max"
        case "edu_plus": return "Edu Plus"
        case "edu_pro": return "Edu Pro"
        case "ent26", "enterprise_cbp_automation", "enterprise_cbp_usage_based": return "Enterprise"
        case "self_serve_business_prolite", "self_serve_business_usage_based": return "Business"
        default: return plan.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
    }

    /// Parses the JSON-RPC `result`. Every field is optional; nil only when no quota at all is reported.
    public static func parse(_ result: [String: Any]?, readAt: Date) -> CodexRateLimits? {
        guard let result else { return nil }
        let byID = (result["rateLimitsByLimitId"] as? [String: Any] ?? [:]).compactMapValues { $0 as? [String: Any] }
        // The plan bucket: `rateLimits`, else the `codex` entry, else the only entry of the map.
        guard let main = result["rateLimits"] as? [String: Any] ?? byID["codex"] ?? (byID.count == 1 ? byID.values.first : nil)
        else { return nil }
        let mainID = main["limitId"] as? String ?? "codex"
        let extras = byID.keys.sorted().filter { $0 != mainID && $0 != "codex" }.compactMap { key -> Bucket? in
            guard let snapshot = byID[key] else { return nil }
            let windows = Self.windows(snapshot)
            return windows.isEmpty ? nil : Bucket(id: key, name: (snapshot["limitName"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                                                  windows: windows)
        }
        let credits = main["credits"] as? [String: Any]
        let balance = (credits?["balance"] as? String).flatMap(Double.init) ?? (credits?["balance"] as? NSNumber)?.doubleValue
        let resetCredits = ((result["rateLimitResetCredits"] as? [String: Any])?["availableCount"] as? NSNumber)?.intValue ?? 0
        let reached = main["rateLimitReachedType"] is String || result["ordinaryUsageAllowed"] as? Bool == false
        return CodexRateLimits(plan: main["planType"] as? String, windows: windows(main), extraBuckets: extras,
                               creditBalance: balance.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
                               unlimitedCredits: credits?["unlimited"] as? Bool ?? false,
                               resetCreditsAvailable: max(0, resetCredits), limitReached: reached, readAt: readAt)
    }

    /// `primary` and `secondary`, each null-safe, ordered by window length (unknown lengths last).
    static func windows(_ snapshot: [String: Any]) -> [Window] {
        func window(_ value: Any?) -> Window? {
            guard let value = value as? [String: Any], let used = (value["usedPercent"] as? NSNumber)?.doubleValue,
                  used.isFinite else { return nil }
            let resets = (value["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            let minutes = (value["windowDurationMins"] as? NSNumber)?.intValue
            return Window(usedPercent: min(100, max(0, used)), windowMinutes: minutes.flatMap { $0 > 0 ? $0 : nil }, resetsAt: resets)
        }
        return [window(snapshot["primary"]), window(snapshot["secondary"])].compactMap { $0 }
            .sorted { ($0.windowMinutes ?? .max) < ($1.windowMinutes ?? .max) }
    }

    /// Whether the reached-limit badge still applies at `now`. It clears only once every exhausted plan window
    /// (100 % used) has passed its reset time; a window still exhausted with an unpassed (or unknown) reset keeps it.
    /// When no plan window reads exhausted, the reached flag clears once any plan window resets after the reading.
    public func limitReachedShown(at now: Date) -> Bool {
        guard limitReached else { return false }
        let exhausted = windows.filter { $0.usedPercent >= 100 }
        if !exhausted.isEmpty {
            return exhausted.contains { !PlanLimitReading.didReset($0.resetsAt, now: now) }
        }
        let renewedSinceRead = windows.contains { window in
            guard let reset = window.resetsAt else { return false }
            return reset > readAt && PlanLimitReading.didReset(reset, now: now)
        }
        return !renewedSinceRead
    }

    /// The server leaves out a window that has reset and not started again. A window seen before whose reset
    /// time has passed comes back as fully available (0 % used, with its past reset time) instead of vanishing.
    /// Only a reading taken after that reset can mean this, and only on the plan the window was seen on.
    public func addingResetWindows(_ memory: CodexWindowMemory, now: Date) -> CodexRateLimits {
        var shown = self
        guard !CodexWindowMemory.plansDiffer(memory.plan, plan) else { return shown }
        let present = Set(windows.compactMap(\.windowMinutes))
        for (minutes, reset) in memory.resets where !present.contains(minutes) && reset <= readAt && reset <= now
            && now.timeIntervalSince(reset) < CodexWindowMemory.lifetime {
            shown.windows.append(Window(usedPercent: 0, windowMinutes: minutes, resetsAt: reset))
        }
        shown.windows.sort { ($0.windowMinutes ?? .max) < ($1.windowMinutes ?? .max) }
        return shown
    }
}

/// Last known reset time per plan window length; lengths and times only, nothing about the account.
public struct CodexWindowMemory: Codable, Equatable, Sendable {
    /// A remembered window is used for this long after its reset.
    public static let lifetime: TimeInterval = 8 * 86400
    public var resets: [Int: Date]
    /// The plan the windows were seen on (`planType`); a different plan has different windows.
    public var plan: String?
    public init(resets: [Int: Date] = [:], plan: String? = nil) { self.resets = resets; self.plan = plan }
    /// Both plans are known and not the same.
    static func plansDiffer(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs, !lhs.isEmpty, !rhs.isEmpty else { return false }
        return lhs != rhs
    }
    /// Remembers each window's reset time and forgets entries past `lifetime` or from another plan.
    public mutating func record(_ limits: CodexRateLimits, now: Date) {
        if Self.plansDiffer(plan, limits.plan) { resets = [:] }
        if let new = limits.plan, !new.isEmpty { plan = new }
        for window in limits.windows {
            if let minutes = window.windowMinutes, let reset = window.resetsAt { resets[minutes] = reset }
        }
        resets = resets.filter { now.timeIntervalSince($0.value) < Self.lifetime }
    }
}

/// How a plan window is labelled: by its length, not by its position in the response.
public enum PlanWindowLength: Equatable, Sendable {
    case hours(Int), days(Int), minutes(Int), unknown
    public init(minutes: Int?) {
        guard let minutes, minutes > 0 else { self = .unknown; return }
        if minutes % 1440 == 0 { self = .days(minutes / 1440) }
        else if minutes % 60 == 0 { self = .hours(minutes / 60) }
        else { self = .minutes(minutes) }
    }
}

/// The marked reply of the login shell asked for `command -v codex` and `$PATH`: two lines starting with the marker.
/// Startup files may print their own lines; only complete marked lines count.
public enum CodexShellReply {
    public static let marker = "@@NOVA@@"
    /// Marked lines that ended with a newline, without the marker.
    public static func markedLines(_ data: Data) -> [String] {
        var lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
        lines.removeLast() // Not ended by a newline yet (empty when the text ends with one).
        return lines.filter { $0.hasPrefix(marker) }.map { String($0.dropFirst(marker.count)) }
    }
    /// Both marked lines have arrived; reading can stop without waiting for the pipe to close.
    public static func isComplete(_ data: Data) -> Bool { markedLines(data).count >= 2 }
    /// The executable (absolute paths only) and PATH; both nil unless the reply has exactly two marked lines.
    public static func parse(_ data: Data) -> (codex: String?, path: String?) {
        let marked = markedLines(data)
        guard marked.count == 2 else { return (nil, nil) }
        return (marked[0].hasPrefix("/") ? marked[0] : nil, marked[1].isEmpty ? nil : marked[1])
    }
}
