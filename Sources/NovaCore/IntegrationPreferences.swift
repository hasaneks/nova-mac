import Foundation

/// `automatic` follows whichever supported player is running; it never launches one.
/// Unknown stored values (e.g. a player removed in a later version) decode as `automatic`.
public enum MusicSource: String, Codable, CaseIterable, Sendable {
    case none, automatic, appleMusic, spotify, safari, chrome, brave, edge, arc
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MusicSource(rawValue: raw) ?? .automatic
    }
}
public enum MusicControl: Sendable, Equatable {
    case playPause, next, previous
    /// Jump to this many seconds into the track.
    case seek(TimeInterval)
}

/// Seek bar arithmetic and its time labels.
public enum MusicSeek {
    /// Seconds for a bar fraction, or nil when the track has no known length.
    public static func target(fraction: Double, duration: TimeInterval?) -> TimeInterval? {
        guard let duration, duration.isFinite, duration > 0, fraction.isFinite else { return nil }
        return clamp(fraction * duration, duration: duration)
    }

    /// Keeps a target inside the track, a moment short of its end so the player does not skip ahead.
    public static func clamp(_ seconds: TimeInterval, duration: TimeInterval) -> TimeInterval {
        guard seconds.isFinite, duration.isFinite, duration > 0 else { return 0 }
        return min(max(0, seconds), max(0, duration - 0.5))
    }

    /// Bar fill for a position, 0...1.
    public static func fraction(position: TimeInterval?, duration: TimeInterval?) -> Double {
        guard let position, let duration, duration > 0, position.isFinite else { return 0 }
        return min(1, max(0, position / duration))
    }

    /// "3:07", "1:02:05"; negative or invalid input reads as zero.
    public static func clock(_ seconds: TimeInterval) -> String {
        let value = seconds.isFinite ? max(0, Int(seconds.rounded(.down))) : 0
        let hours = value / 3600, minutes = value / 60 % 60, rest = value % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    /// "-2:14": what is left of the track.
    public static func remaining(position: TimeInterval, duration: TimeInterval) -> String {
        "-" + clock(max(0, duration - position))
    }
}
public enum ProviderAccessState: String, Sendable {
    case disconnected, connecting, ready, notRunning, notInstalled, permissionRequired, denied, unavailable, failed
}
public enum NoteSource: String, Codable, CaseIterable, Sendable { case nova, appleNotes }

public struct IntegrationPreferences: Codable, Equatable, Sendable {
    public var musicSource: MusicSource = .automatic
    public var aiEnabled = false
    public init() {}
}

public struct WeatherPreferences: Codable, Equatable, Sendable {
    public var enabled = false
    public var city = "Istanbul"
    public var latitude = 41.0082
    public var longitude = 28.9784
    public var timeZoneIdentifier = "Europe/Istanbul"
    public var fahrenheit = false
    public var animationsEnabled = false
    public init() {}
    public func validate() throws {
        guard !city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, city.count <= 200,
              latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude),
              TimeZone(identifier: timeZoneIdentifier) != nil else { throw DocumentError.invalid }
    }
}
