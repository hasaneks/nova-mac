import Foundation
import Observation

@MainActor @Observable final class Localization {
    static let shared = Localization()
    var preference: AppLanguage = .system
    var code: String {
        if preference != .system { return preference.rawValue }
        return Locale.preferredLanguages.first?.hasPrefix("tr") == true ? "tr" : "en"
    }
    var locale: Locale { Locale(identifier: code) }
    /// `L()` runs hundreds of times per render; the language bundles are looked up once, not per call.
    @ObservationIgnored private var bundles: [String: Bundle] = [:]
    private func bundle(_ code: String) -> Bundle? {
        if let cached = bundles[code] { return cached }
        guard let path = Bundle.main.path(forResource: code, ofType: "lproj"), let bundle = Bundle(path: path) else { return nil }
        bundles[code] = bundle
        return bundle
    }
    func string(_ key: String) -> String {
        let value = (bundle(code) ?? Bundle.main).localizedString(forKey: key, value: nil, table: "Localizable")
        if value != key { return value }
        return bundle("en")?.localizedString(forKey: key, value: key, table: "Localizable") ?? key
    }
}
@MainActor func L(_ key: String) -> String { Localization.shared.string(key) }
