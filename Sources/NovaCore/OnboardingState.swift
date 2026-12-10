import Foundation

/// What the user mostly does at the Mac; the welcome flow recommends features from these.
/// Prayer times are an extra feature, not a way of working (stored "prayer" values are dropped).
public enum WorkPersona: String, Codable, CaseIterable, Sendable {
    case developer, student, designer, office, wellbeing
}

/// Progress of the welcome flow. A version bump shows the flow again only to people who finished an older one
/// and only when `OnboardingState.current` says so.
public struct OnboardingState: Codable, Equatable, Sendable {
    public static let current = 3
    /// 0: never finished (or skipped).
    public var completedVersion: Int = 0
    public var personas: [WorkPersona] = []
    /// One-time hints already shown outside the welcome flow (see `Hint`).
    public var seenHints: [String] = []

    public init(completedVersion: Int = 0, personas: [WorkPersona] = [], seenHints: [String] = []) {
        self.completedVersion = completedVersion; self.personas = personas; self.seenHints = seenHints
    }

    public var needsWelcome: Bool { completedVersion < Self.current }

    public enum Hint {
        /// The notch was turned on outside the welcome flow and greeted the user once.
        public static let notch = "notch"
        /// The first widget added outside the welcome flow showed its label.
        public static let widget = "widget"
    }
    public func hasSeen(_ hint: String) -> Bool { seenHints.contains(hint) }
    /// Returns false when the hint was already seen.
    @discardableResult public mutating func markSeen(_ hint: String) -> Bool {
        guard !seenHints.contains(hint), !hint.isEmpty, hint.count <= 64, seenHints.count < 64 else { return false }
        seenHints.append(hint)
        return true
    }

    private enum CodingKeys: String, CodingKey { case completedVersion, personas, seenHints }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        completedVersion = max(0, (try? values.decodeIfPresent(Int.self, forKey: .completedVersion)) ?? 0)
        // Unknown personas from a newer build are dropped.
        let stored = (try? values.decodeIfPresent([String].self, forKey: .personas)) ?? []
        var seen = Set<WorkPersona>()
        personas = stored.compactMap(WorkPersona.init(rawValue:)).filter { seen.insert($0).inserted }
        let hints = (try? values.decodeIfPresent([String].self, forKey: .seenHints)) ?? []
        var seenHint = Set<String>()
        seenHints = Array(hints.filter { !$0.isEmpty && $0.count <= 64 && seenHint.insert($0).inserted }.prefix(64))
    }
}
