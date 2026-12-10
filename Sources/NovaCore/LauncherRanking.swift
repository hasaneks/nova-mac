import Foundation

/// Fuzzy launcher matching: exact > prefix > word start > initials > substring > subsequence,
/// on Turkish-aware folded text ("İ", "ı" and "I" all read as "i"; "ş" as "s").
public enum LauncherRanking {
    public static func fold(_ text: String) -> String {
        var mapped = ""
        mapped.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "İ", "I", "ı": mapped.append("i")
            default: mapped.append(character)
            }
        }
        return mapped.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Higher is better; nil when `candidate` does not match `query` at all.
    public static func score(query: String, candidate: String) -> Int? {
        let q = fold(query).trimmingCharacters(in: .whitespaces)
        let c = fold(candidate)
        guard !q.isEmpty, !c.isEmpty else { return nil }
        // Shorter names win ties, so "Notes" ranks above "Notes Helper" for "no".
        let lengthPenalty = min(c.count - min(q.count, c.count), 60)
        if c == q { return 1000 }
        if c.hasPrefix(q) { return 900 - lengthPenalty }
        let words = words(in: candidate).map(fold)
        if let index = words.firstIndex(where: { $0.hasPrefix(q) }) { return 750 - min(index, 10) * 5 - lengthPenalty }
        // Multi-word queries: every query word starts a candidate word, in order.
        let queryWords = q.split(separator: " ").map(String.init)
        if queryWords.count > 1, matchesWordsInOrder(queryWords, words) { return 700 - lengthPenalty }
        let initials = String(words.compactMap(\.first))
        if q.count > 1, initials.hasPrefix(q) { return 650 - lengthPenalty }
        if let range = c.range(of: q) { return 500 - min(c.distance(from: c.startIndex, to: range.lowerBound), 50) - lengthPenalty }
        if let gaps = subsequenceGaps(q.replacingOccurrences(of: " ", with: ""), in: c) { return 300 - min(gaps, 200) }
        return nil
    }

    /// The best score among a title and its search keywords; keywords rank a little below the title.
    public static func score(query: String, title: String, keywords: [String]) -> Int? {
        let titleScore = score(query: query, candidate: title)
        let keywordScore = keywords.compactMap { score(query: query, candidate: $0) }.max().map { $0 - 50 }
        return [titleScore, keywordScore].compactMap { $0 }.max()
    }

    /// Words split at spaces, punctuation and lower-to-upper case changes ("VisualStudio" → Visual, Studio).
    static func words(in text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var previousLower = false
        for character in text {
            if character.isLetter || character.isNumber {
                if character.isUppercase && previousLower, !current.isEmpty {
                    result.append(current); current = ""
                }
                current.append(character)
                previousLower = character.isLowercase
            } else {
                if !current.isEmpty { result.append(current); current = "" }
                previousLower = false
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func matchesWordsInOrder(_ query: [String], _ words: [String]) -> Bool {
        var index = 0
        for part in query {
            guard index < words.count, let found = words[index...].firstIndex(where: { $0.hasPrefix(part) }) else { return false }
            index = found + 1
        }
        return true
    }

    /// Characters skipped between matched query characters; nil when `query` is not a subsequence.
    private static func subsequenceGaps(_ query: String, in candidate: String) -> Int? {
        guard !query.isEmpty else { return nil }
        var gaps = 0
        var started = false
        var queryIndex = query.startIndex
        for character in candidate {
            guard queryIndex < query.endIndex else { break }
            if character == query[queryIndex] {
                started = true
                queryIndex = query.index(after: queryIndex)
            } else if started {
                gaps += 1
            }
        }
        return queryIndex == query.endIndex ? gaps : nil
    }
}
