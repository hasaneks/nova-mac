import Foundation

// Shared by the app and the NovaWidgets extension (Foundation-only, like WidgetSnapshot.swift).

/// A place label as people read it. Geocoders often repeat a name whose city and province match
/// ("Bursa, Bursa"), and older documents may already hold such a label; this drops the repeat.
public enum PlaceName {
    /// "Bursa, Bursa" → "Bursa"; "Bursa Bursa" → "Bursa"; "Nilüfer, Bursa" stays as it is.
    public static func cleaned(_ raw: String) -> String {
        var parts: [String] = []
        for part in raw.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !part.isEmpty {
            if !parts.contains(where: { same($0, part) }) { parts.append(part) }
        }
        let joined = parts.joined(separator: ", ")
        // A name repeated without a comma: the two halves read the same.
        let words = joined.split(separator: " ", omittingEmptySubsequences: true)
        if parts.count == 1, words.count >= 2, words.count.isMultiple(of: 2) {
            let half = words.count / 2
            let first = words[..<half].joined(separator: " "), second = words[half...].joined(separator: " ")
            if same(first, second) { return first }
        }
        return joined
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
