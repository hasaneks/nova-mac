import Foundation

/// Search over settings pages: each page lists its own title and the labels of its controls, already localized.
public struct SettingsIndex<ID: Hashable & Sendable>: Sendable {
    public struct Entry: Sendable {
        public var id: ID
        public var terms: [String]
        public init(id: ID, terms: [String]) { self.id = id; self.terms = terms }
    }
    private let entries: [(ID, [String])]

    public init(_ entries: [Entry]) {
        self.entries = entries.map { ($0.id, $0.terms.map(Self.fold)) }
    }

    /// Pages whose title or labels contain every word of the query, title matches first.
    /// An empty query returns nothing so the caller shows the full list.
    public func search(_ query: String) -> [ID] {
        let words = Self.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        var scored: [(ID, Int, Int)] = []
        for (index, entry) in entries.enumerated() {
            let (id, terms) = entry
            guard words.allSatisfy({ word in terms.contains { $0.contains(word) } }) else { continue }
            let titleHit = words.allSatisfy { terms.first?.contains($0) == true }
            scored.append((id, titleHit ? 0 : 1, index))
        }
        return scored.sorted { ($0.1, $0.2) < ($1.1, $1.2) }.map(\.0)
    }

    /// Case, accent and Turkish dotted/dotless i insensitive.
    static func fold(_ text: String) -> String {
        text.replacingOccurrences(of: "İ", with: "i").replacingOccurrences(of: "I", with: "ı")
            .lowercased()
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en"))
            .replacingOccurrences(of: "ı", with: "i")
    }
}
