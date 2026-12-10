import Foundation

/// Nova commands the launcher can run. Titles come from the app's catalog; keywords match in both languages.
public enum LauncherNovaAction: Hashable, Sendable {
    case standby, keepAwake, pomodoro, eye, breathing, water, studio, focusNotch
    case mode(UUID)

    public var keywords: [String] {
        switch self {
        case .standby: ["bekleme", "standby", "ambient", "saat ekrani", "nightstand"]
        case .keepAwake: ["uyanik tut", "keep awake", "caffeinate", "kahve", "uyku", "sleep", "awake"]
        case .pomodoro: ["pomodoro", "odak", "focus", "zamanlayici", "timer", "rutin", "routine"]
        case .eye: ["goz", "eye", "20 20 20", "mola", "break", "rutin", "routine"]
        case .breathing: ["nefes", "breathe", "breathing", "rutin", "routine"]
        case .water: ["su", "water", "drink", "ic", "rutin", "routine"]
        case .studio: ["studio", "duzenleyici", "editor", "widget", "ayarlar", "settings"]
        case .focusNotch: ["notch", "centik", "panel"]
        case .mode: ["mod", "mode"]
        }
    }
}

public struct LauncherActionCandidate: Hashable, Sendable {
    public let action: LauncherNovaAction
    public let title: String
    public init(action: LauncherNovaAction, title: String) { self.action = action; self.title = title }
}

public struct LauncherActionMatch: Hashable, Sendable {
    public let candidate: LauncherActionCandidate
    public let score: Int
}

public enum LauncherActionMatcher {
    /// Matching actions, best first; ties keep the given order.
    public static func matches(_ query: String, in candidates: [LauncherActionCandidate], limit: Int = 4) -> [LauncherActionCandidate] {
        scoredMatches(query, in: candidates, limit: limit).map(\.candidate)
    }

    /// Matching actions with the score they ranked by, best first; ties keep the given order.
    public static func scoredMatches(_ query: String, in candidates: [LauncherActionCandidate], limit: Int = 4) -> [LauncherActionMatch] {
        let scored = candidates.enumerated().compactMap { index, candidate -> (Int, LauncherActionMatch)? in
            var keywords = candidate.action.keywords
            // "mod günlük" finds the Daily mode by its kind and name together.
            if case .mode = candidate.action { keywords += keywords.map { $0 + " " + candidate.title } }
            guard let score = score(query, candidate.title, keywords) else { return nil }
            return (index, LauncherActionMatch(candidate: candidate, score: score))
        }
        return scored.sorted { $0.1.score != $1.1.score ? $0.1.score > $1.1.score : $0.0 < $1.0 }.prefix(limit).map(\.1)
    }

    /// Loose hits would crowd the list: the title needs at least a substring match, a keyword a word start
    /// ("ta" must not surface standby through "standby").
    public static func score(_ query: String, _ title: String, _ keywords: [String]) -> Int? {
        let titleScore = LauncherRanking.score(query: query, candidate: title).flatMap { $0 >= 350 ? $0 : nil }
        let keywordScore = keywords.compactMap { LauncherRanking.score(query: query, candidate: $0) }
            .filter { $0 >= 600 }.max().map { $0 - 50 }
        return [titleScore, keywordScore].compactMap { $0 }.max()
    }
}
