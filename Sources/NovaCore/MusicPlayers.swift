import Foundation

/// Every player Nova can read. Each one is addressed only through its own documented scripting dictionary.
public enum MusicPlayer: String, CaseIterable, Codable, Sendable, Identifiable {
    case appleMusic, spotify, safari, chrome, brave, edge, arc

    public enum Family: Sendable { case native, safari, chromium }

    public var id: String { rawValue }

    public var bundleID: String {
        switch self {
        case .appleMusic: "com.apple.Music"
        case .spotify: "com.spotify.client"
        case .safari: "com.apple.Safari"
        case .chrome: "com.google.Chrome"
        case .brave: "com.brave.Browser"
        case .edge: "com.microsoft.edgemac"
        case .arc: "company.thebrowser.Browser"
        }
    }

    /// Product names are not translated.
    public var displayName: String {
        switch self {
        case .appleMusic: "Apple Music"
        case .spotify: "Spotify"
        case .safari: "Safari"
        case .chrome: "Chrome"
        case .brave: "Brave"
        case .edge: "Edge"
        case .arc: "Arc"
        }
    }

    public var family: Family {
        switch self {
        case .appleMusic, .spotify: .native
        case .safari: .safari
        case .chrome, .brave, .edge, .arc: .chromium
        }
    }

    public var isBrowser: Bool { family != .native }

    /// Public distributed notification the player posts on every play state or track change.
    public var playbackNotification: String? {
        switch self {
        case .appleMusic: "com.apple.Music.playerInfo"
        case .spotify: "com.spotify.client.PlaybackStateChanged"
        default: nil
        }
    }

    public init?(bundleID: String) {
        guard let player = Self.allCases.first(where: { $0.bundleID == bundleID }) else { return nil }
        self = player
    }

    public init?(source: MusicSource) {
        switch source {
        case .none, .automatic: return nil
        case .appleMusic: self = .appleMusic
        case .spotify: self = .spotify
        case .safari: self = .safari
        case .chrome: self = .chrome
        case .brave: self = .brave
        case .edge: self = .edge
        case .arc: self = .arc
        }
    }
}

/// Why a reachable player could not be read.
public enum MusicPlayerFailure: String, Sendable, Equatable {
    case timeout, notScriptable, unreadable
}

/// Per-player connection state shown in the connections list.
public enum MusicPlayerStatus: Sendable, Equatable {
    case unknown, ready, permissionRequired, denied, notRunning, javaScriptOff
    case failed(MusicPlayerFailure)

    /// Localization key suffix.
    public var key: String {
        switch self {
        case .unknown: "unknown"
        case .ready: "ready"
        case .permissionRequired: "permissionRequired"
        case .denied: "denied"
        case .notRunning: "notRunning"
        case .javaScriptOff: "javaScriptOff"
        case .failed: "failed"
        }
    }

    /// The player can be read (JavaScript-off browsers still report title and URL).
    public var isReadable: Bool { self == .ready || self == .javaScriptOff }
}

public struct MusicCandidate: Sendable, Equatable {
    public var player: MusicPlayer
    public var isPlaying: Bool
    public var hasTrack: Bool
    /// Last time the player's play state or track changed.
    public var changedAt: Date
    /// Last time the player went from not playing to playing (a track change while playing does not move it).
    public var startedAt: Date
    public init(player: MusicPlayer, isPlaying: Bool, hasTrack: Bool, changedAt: Date, startedAt: Date? = nil) {
        self.player = player; self.isPlaying = isPlaying; self.hasTrack = hasTrack; self.changedAt = changedAt
        self.startedAt = startedAt ?? changedAt
    }
}

public enum MusicTargetSelection {
    /// The most recently changed playing player wins. With nothing playing the current player keeps its
    /// paused track; otherwise the most recently changed player that still has one.
    /// `preferred` is the player the user picked at `pickedAt`; it wins while `keeps` holds.
    public static func choose(_ candidates: [MusicCandidate], current: MusicPlayer?, preferred: MusicPlayer? = nil,
                              pickedAt: Date = .distantPast, now: Date = Date()) -> MusicPlayer? {
        if let preferred, keeps(preferred, pickedAt: pickedAt, candidates, now: now) { return preferred }
        let playing = candidates.filter(\.isPlaying)
        if let winner = playing.max(by: { order($0, $1) }) { return winner.player }
        let withTrack = candidates.filter(\.hasTrack)
        if let current, withTrack.contains(where: { $0.player == current }) { return current }
        return withTrack.max(by: { order($0, $1) })?.player
    }

    /// A paused pick lets go after this long.
    public static let pausedPickHold: TimeInterval = 10 * 60

    /// A user pick holds while that player has a track, until another player starts playing after the pick,
    /// or the picked player has stayed paused longer than `pausedPickHold`.
    public static func keeps(_ preferred: MusicPlayer, pickedAt: Date, _ candidates: [MusicCandidate], now: Date = Date()) -> Bool {
        guard let picked = candidates.first(where: { $0.player == preferred }), picked.hasTrack else { return false }
        if candidates.contains(where: { $0.player != preferred && $0.isPlaying && $0.startedAt > pickedAt }) { return false }
        if !picked.isPlaying, let release = pickReleaseDate(picked, pickedAt: pickedAt), now >= release { return false }
        return true
    }

    /// When a paused pick lets go; nil while the picked player plays.
    public static func pickReleaseDate(_ picked: MusicCandidate, pickedAt: Date) -> Date? {
        guard !picked.isPlaying else { return nil }
        return max(picked.changedAt, pickedAt).addingTimeInterval(pausedPickHold)
    }

    /// When a player last started playing. It moves only on a not playing → playing change of the last known
    /// play state; a read that failed for a moment leaves that state (and so this time) as it was.
    public static func startedAt(previous: Date, wasPlaying: Bool, isPlaying: Bool, now: Date) -> Date {
        isPlaying && !wasPlaying ? now : previous
    }

    /// Ties break by catalog order so the choice is stable.
    private static func order(_ a: MusicCandidate, _ b: MusicCandidate) -> Bool {
        if a.changedAt != b.changedAt { return a.changedAt < b.changedAt }
        let index = MusicPlayer.allCases
        return index.firstIndex(of: a.player)! > index.firstIndex(of: b.player)!
    }

    /// Summary state for surfaces that show one line. A shown track always means ready.
    public static func overall(_ statuses: [MusicPlayer: MusicPlayerStatus], hasTrack: Bool) -> ProviderAccessState {
        if hasTrack { return .ready }
        let values = Array(statuses.values)
        if values.contains(where: \.isReadable) { return .ready }
        if values.contains(.permissionRequired) { return .permissionRequired }
        if values.contains(.denied) { return .denied }
        if values.contains(where: { if case .failed(.notScriptable) = $0 { true } else { false } }) { return .unavailable }
        if values.contains(where: { if case .failed = $0 { true } else { false } }) { return .failed }
        return .notRunning
    }
}

/// Track info carried by a player's public playback notification (no Automation access needed).
public struct PlayerNotificationInfo: Sendable, Equatable {
    public enum State: Sendable, Equatable { case playing, paused, stopped }
    public var state: State
    public var title: String
    public var artist: String
    public var album: String
    /// Seconds.
    public var duration: TimeInterval?
    /// Seconds; Spotify only.
    public var position: TimeInterval?
    /// Same form the scripted read reports, so artwork is not refetched for the same track.
    public var trackID: String?

    public var hasTrack: Bool { state != .stopped && !title.isEmpty }

    public init(state: State, title: String, artist: String, album: String,
                duration: TimeInterval? = nil, position: TimeInterval? = nil, trackID: String? = nil) {
        self.state = state; self.title = title; self.artist = artist; self.album = album
        self.duration = duration; self.position = position; self.trackID = trackID
    }

    /// Parses `com.spotify.client.PlaybackStateChanged` / `com.apple.Music.playerInfo` userInfo.
    /// Returns nil for players without a notification or a payload without a recognizable state.
    public static func parse(_ userInfo: [AnyHashable: Any]?, player: MusicPlayer) -> PlayerNotificationInfo? {
        guard player.playbackNotification != nil, let userInfo else { return nil }
        let state: State
        switch (userInfo["Player State"] as? String)?.lowercased() {
        case "playing": state = .playing
        case "paused": state = .paused
        case "stopped": state = .stopped
        default: return nil
        }
        func text(_ key: String) -> String {
            guard let value = userInfo[key] as? String, value.utf8.count <= 4096 else { return "" }
            return value
        }
        func number(_ key: String) -> Double? {
            guard let value = (userInfo[key] as? NSNumber)?.doubleValue, value.isFinite, value >= 0 else { return nil }
            return value
        }
        func seconds(_ value: Double?) -> TimeInterval? {
            guard let value, value < 86_400 else { return nil }
            return value
        }
        var info = PlayerNotificationInfo(state: state, title: text("Name"), artist: text("Artist"), album: text("Album"))
        switch player {
        case .spotify:
            info.duration = seconds(number("Duration").map { $0 / 1000 })
            info.position = seconds(number("Playback Position"))
            let id = text("Track ID")
            info.trackID = id.isEmpty || id.utf8.count > 1024 ? nil : id
        default:
            info.duration = seconds(number("Total Time").map { $0 / 1000 })
            if let id = userInfo["PersistentID"] as? NSNumber {
                info.trackID = String(format: "%016llX", UInt64(bitPattern: id.int64Value))
            }
        }
        if state == .stopped { info.title = ""; info.artist = ""; info.album = "" }
        return info
    }
}

/// What to do after an artwork attempt for the current track. An empty result (Apple Music often has no artwork
/// for a moment right after a track change) and a failure both wait and retry; the track settles on its
/// placeholder only after every retry is used up.
public enum MusicArtworkStep: Sendable, Equatable {
    case retry(after: Duration)
    case settle

    public static let retryDelays: [Duration] = [.seconds(2), .seconds(8), .seconds(30)]

    /// `attempts` counts the retries already scheduled for this track.
    public static func afterMiss(attempts: Int, delays: [Duration] = retryDelays) -> MusicArtworkStep {
        guard attempts >= 0, attempts < delays.count else { return .settle }
        return .retry(after: delays[attempts])
    }
}
