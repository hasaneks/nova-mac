import Foundation

/// Time as words, rounded down to five minutes; `extraMinutes` (0–4) is shown as dots.
public enum WordClock {
    public struct Phrase: Equatable, Sendable {
        public var words: [String]
        public var extraMinutes: Int
        public init(words: [String], extraMinutes: Int) { self.words = words; self.extraMinutes = extraMinutes }
    }

    public static func phrase(hour: Int, minute: Int, language: String) -> Phrase {
        let rounded = (minute / 5) * 5
        let extra = minute - rounded
        return Phrase(words: language == "tr" ? turkish(hour: hour, minute: rounded) : english(hour: hour, minute: rounded),
                      extraMinutes: extra)
    }

    private static let trHours = ["ON İKİ", "BİR", "İKİ", "ÜÇ", "DÖRT", "BEŞ", "ALTI", "YEDİ", "SEKİZ", "DOKUZ", "ON", "ON BİR"]
    /// Accusative ("üçü geçiyor") and dative ("üçe var") forms follow vowel harmony and the buffer consonant.
    private static let trAccusative = ["ON İKİYİ", "BİRİ", "İKİYİ", "ÜÇÜ", "DÖRDÜ", "BEŞİ", "ALTIYI", "YEDİYİ", "SEKİZİ", "DOKUZU", "ONU", "ON BİRİ"]
    private static let trDative = ["ON İKİYE", "BİRE", "İKİYE", "ÜÇE", "DÖRDE", "BEŞE", "ALTIYA", "YEDİYE", "SEKİZE", "DOKUZA", "ONA", "ON BİRE"]
    private static let trMinutes = [5: "BEŞ", 10: "ON", 15: "ÇEYREK", 20: "YİRMİ", 25: "YİRMİ BEŞ"]

    private static func turkish(hour: Int, minute: Int) -> [String] {
        let current = ((hour % 12) + 12) % 12
        let next = (current + 1) % 12
        switch minute {
        case 0: return ["SAAT", trHours[current]]
        case 30: return ["SAAT", trHours[current], "BUÇUK"]
        case 5...25: return [trAccusative[current], trMinutes[minute]!, "GEÇİYOR"]
        default: return [trDative[next], trMinutes[60 - minute]!, "VAR"]
        }
    }

    private static let enHours = ["TWELVE", "ONE", "TWO", "THREE", "FOUR", "FIVE", "SIX", "SEVEN", "EIGHT", "NINE", "TEN", "ELEVEN"]
    private static let enMinutes = [5: "FIVE", 10: "TEN", 15: "QUARTER", 20: "TWENTY", 25: "TWENTY FIVE", 30: "HALF"]

    private static func english(hour: Int, minute: Int) -> [String] {
        let current = ((hour % 12) + 12) % 12
        let next = (current + 1) % 12
        switch minute {
        case 0: return ["IT IS", enHours[current], "O'CLOCK"]
        case 5...30: return [enMinutes[minute]!, "PAST", enHours[current]]
        default: return [enMinutes[60 - minute]!, "TO", enHours[next]]
        }
    }
}
