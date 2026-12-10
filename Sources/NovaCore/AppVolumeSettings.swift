import Foundation

/// Per-app volume and tone choices, keyed by the owning app's bundle ID.
/// Only non-default choices are stored; an app at 100 %, unmuted and without an active EQ needs no audio tap.
public struct AppVolumeSettings: Codable, Equatable, Sendable {
    public static let defaultsKey = "NovaAppVolumes"
    /// Up to 200 %; the tap's soft limiter keeps boosted peaks from hard clipping.
    public static let range: ClosedRange<Double> = 0...2

    public struct Choice: Codable, Equatable, Sendable {
        public var volume: Double
        public var muted: Bool
        /// Bands are kept while the EQ is switched off, so turning it back on restores them.
        public var equalizer: Equalizer
        public var equalizerEnabled: Bool

        public init(volume: Double = 1, muted: Bool = false, equalizer: Equalizer = .flat, equalizerEnabled: Bool = false) {
            self.volume = AppVolumeSettings.clamp(volume); self.muted = muted
            self.equalizer = equalizer; self.equalizerEnabled = equalizerEnabled
        }
        /// Nothing worth saving.
        public var isDefault: Bool { abs(volume - 1) < 0.005 && !muted && !equalizerEnabled && equalizer.isFlat }
        /// The EQ filters run only when switched on and not flat.
        public var equalizerActive: Bool { equalizerEnabled && !equalizer.isFlat }
        /// Whether the app's audio has to go through a tap at all.
        public var needsTap: Bool { muted || abs(volume - 1) >= 0.005 || equalizerActive }
        /// Linear gain applied to the tapped audio (0…2).
        public var gain: Double { muted ? 0 : volume }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let volume = try container.decodeIfPresent(Double.self, forKey: .volume) ?? 1
            self.volume = volume.isFinite ? AppVolumeSettings.clamp(volume) : 1
            muted = try container.decodeIfPresent(Bool.self, forKey: .muted) ?? false
            // Saved before the EQ existed: flat and off.
            equalizer = (try? container.decodeIfPresent(Equalizer.self, forKey: .equalizer)) ?? .flat
            equalizerEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .equalizerEnabled)) ?? false
        }
    }

    public private(set) var choices: [String: Choice]

    public init(choices: [String: Choice] = [:]) {
        self.choices = choices.filter { !$0.key.isEmpty && !$0.value.isDefault }
    }

    public static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(range.upperBound, max(range.lowerBound, value))
    }

    public func choice(for bundleID: String) -> Choice { choices[bundleID] ?? Choice() }
    public func volume(for bundleID: String) -> Double { choice(for: bundleID).volume }
    public func isMuted(_ bundleID: String) -> Bool { choice(for: bundleID).muted }
    public func gain(for bundleID: String) -> Double { choice(for: bundleID).gain }
    public func needsTap(_ bundleID: String) -> Bool { choice(for: bundleID).needsTap }
    public func equalizer(for bundleID: String) -> Equalizer { choice(for: bundleID).equalizer }
    public func isEqualizerEnabled(_ bundleID: String) -> Bool { choice(for: bundleID).equalizerEnabled }

    public mutating func setVolume(_ volume: Double, for bundleID: String) {
        var choice = choice(for: bundleID)
        choice.volume = Self.clamp(volume)
        // Dragging up from zero is an unmute gesture.
        if choice.volume > 0 { choice.muted = false }
        store(choice, for: bundleID)
    }

    public mutating func setMuted(_ muted: Bool, for bundleID: String) {
        var choice = choice(for: bundleID)
        choice.muted = muted
        // Unmuting a slider that sits at zero restores an audible level.
        if !muted && choice.volume == 0 { choice.volume = 1 }
        store(choice, for: bundleID)
    }

    public mutating func toggleMute(for bundleID: String) { setMuted(!isMuted(bundleID), for: bundleID) }

    /// Moving a band away from flat switches the EQ on.
    public mutating func setEqualizer(_ equalizer: Equalizer, for bundleID: String) {
        var choice = choice(for: bundleID)
        choice.equalizer = equalizer
        if !equalizer.isFlat { choice.equalizerEnabled = true }
        store(choice, for: bundleID)
    }

    public mutating func setEqualizerEnabled(_ enabled: Bool, for bundleID: String) {
        var choice = choice(for: bundleID)
        choice.equalizerEnabled = enabled
        store(choice, for: bundleID)
    }

    private mutating func store(_ choice: Choice, for bundleID: String) {
        guard !bundleID.isEmpty else { return }
        choices[bundleID] = choice.isDefault ? nil : choice
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
    public static func decoded(_ data: Data?) -> AppVolumeSettings {
        guard let data, let value = try? JSONDecoder().decode(AppVolumeSettings.self, from: data) else { return .init() }
        return AppVolumeSettings(choices: value.choices)
    }

    /// Maps an audio process bundle ID (often a helper such as `com.google.Chrome.helper`)
    /// to the running app that owns it, by the longest dotted bundle-ID prefix.
    public static func ownerBundleID(for processBundleID: String, runningApps: some Sequence<String>) -> String {
        var best: String?
        for app in runningApps where !app.isEmpty {
            guard processBundleID == app || processBundleID.hasPrefix(app + ".") else { continue }
            if app.count > (best?.count ?? 0) { best = app }
        }
        return best ?? processBundleID
    }

    /// The app a volume row belongs to. Helpers (`com.anthropic.claudefordesktop.helper`, Chrome's
    /// renderers) run as background-only or UI-element processes, so only regular Dock apps own
    /// helpers. A process that is itself a regular app owns itself; otherwise its owner is the
    /// running regular app with the longest dotted prefix, which keeps `com.google.Chrome.canary.helper`
    /// with Canary rather than Chrome. A UI-element app with no regular owner (a menu-bar player)
    /// stands alone; anything else (daemons) has no row.
    public static func owner(for processBundleID: String, regularApps: Set<String>, accessoryApps: Set<String>) -> String? {
        guard !processBundleID.isEmpty else { return nil }
        if regularApps.contains(processBundleID) { return processBundleID }
        let owner = ownerBundleID(for: processBundleID, runningApps: regularApps)
        if owner != processBundleID { return owner }
        return accessoryApps.contains(processBundleID) ? processBundleID : nil
    }
}
