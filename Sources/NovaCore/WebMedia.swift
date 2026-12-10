import Foundation

/// YouTube and YouTube Music tab recognition for browser players.
public enum WebMediaSite: String, Sendable, Equatable {
    case youtube, youtubeMusic
    public var displayName: String { self == .youtubeMusic ? "YouTube Music" : "YouTube" }
}

public struct WebMediaMatch: Sendable, Equatable {
    public var site: WebMediaSite
    public var videoID: String?
    public init(site: WebMediaSite, videoID: String?) { self.site = site; self.videoID = videoID }
}

public enum WebMediaURL {
    /// Same rule as `scriptPattern`; HTTPS only, exact hosts. YouTube Music plays from any page, YouTube from watch/shorts/live.
    public static func match(_ string: String) -> WebMediaMatch? {
        guard string.utf8.count <= 4096, let components = URLComponents(string: string),
              components.scheme?.lowercased() == "https", components.user == nil, components.password == nil,
              let host = components.host?.lowercased() else { return nil }
        let path = components.path
        let queryID = components.queryItems?.first { $0.name == "v" }?.value.flatMap(validVideoID)
        if host == "music.youtube.com" { return WebMediaMatch(site: .youtubeMusic, videoID: path == "/watch" ? queryID : nil) }
        guard ["youtube.com", "www.youtube.com", "m.youtube.com"].contains(host) else { return nil }
        if path == "/watch" {
            guard let queryID else { return nil }
            return WebMediaMatch(site: .youtube, videoID: queryID)
        }
        for prefix in ["/shorts/", "/live/"] where path.hasPrefix(prefix) {
            let id = String(path.dropFirst(prefix.count).prefix { $0 != "/" })
            guard let id = validVideoID(id) else { return nil }
            return WebMediaMatch(site: .youtube, videoID: id)
        }
        return nil
    }

    /// Prefilter used inside browser scripts so non-media tab URLs never leave the browser.
    public static let scriptPattern = #"^https:\/\/((www\.|m\.)?youtube\.com\/(watch\?|shorts\/|live\/)|music\.youtube\.com\/)"#

    /// URL prefixes the browser itself filters tabs by (a scripting `whose` clause), so other tab URLs are never
    /// sent to Nova. Together they cover exactly `scriptPattern`, which still re-checks every returned URL.
    public static let scriptPrefixes: [String] = ["www.", "m.", ""].flatMap { sub in
        ["watch?", "shorts/", "live/"].map { "https://\(sub)youtube.com/\($0)" }
    } + ["https://music.youtube.com/"]

    /// The tab's own identity: browser, window, tab. Stable while the page navigates (YouTube Music
    /// keeps playing from `/`, `/playlist` or `/browse`).
    public static func tabKey(browser: String, window: String, tab: String) -> String {
        ["tab", browser, window, tab].joined(separator: "\u{0}")
    }

    /// Track key for a media tab. The video id when the URL has one; otherwise the tab's identity and
    /// the track title, never the page path: navigating while one song plays keeps the same track.
    public static func trackIdentity(videoID: String?, title: String, browser: String, window: String, tab: String) -> String {
        if let videoID { return videoID }
        return tabKey(browser: browser, window: window, tab: tab) + "\u{0}" + normalizedTitle(title)
    }

    /// Tab titles carry a counter and a site suffix the page's own metadata does not.
    public static func normalizedTitle(_ title: String) -> String {
        cleanTitle(title).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func validVideoID(_ id: String) -> String? {
        guard !id.isEmpty, id.count <= 32, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        return id
    }

    public static func thumbnailURL(videoID: String) -> URL? {
        validVideoID(videoID).flatMap { URL(string: "https://i.ytimg.com/vi/\($0)/hqdefault.jpg") }
    }

    /// "(3) Song - YouTube" → "Song".
    public static func cleanTitle(_ title: String) -> String {
        var value = title.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("("), let close = value.firstIndex(of: ")"),
           value[value.index(after: value.startIndex)..<close].allSatisfy(\.isNumber) {
            value = String(value[value.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        }
        for suffix in [" - YouTube Music", " - YouTube"] where value.hasSuffix(suffix) {
            value = String(value.dropLast(suffix.count))
        }
        return value.isEmpty ? title : value
    }
}

/// One media tab of a browser reading, as the tab chooser sees it.
public struct WebMediaTabCandidate: Sendable, Equatable {
    /// `WebMediaURL.tabKey`.
    public var key: String
    public var title: String
    /// Nil when the page could not be probed (JavaScript from Apple Events off, a loading tab).
    public var playing: Bool?
    /// The tab is the selected tab of its window.
    public var active: Bool
    public init(key: String, title: String, playing: Bool?, active: Bool) {
        self.key = key; self.title = title; self.playing = playing; self.active = active
    }
}

/// What Nova remembers about recent media tabs between reads: when each was last the selected tab,
/// when its title last changed (a new track) and the artwork its page last published. Without page
/// JavaScript the play state is unknown, so these decide which tab is the one playing.
public struct WebMediaTabMemory: Sendable, Equatable {
    struct Artwork: Sendable, Equatable {
        var title: String
        var url: String
    }
    struct Entry: Sendable, Equatable {
        var title: String
        var seenAt: Date
        var activeAt: Date?
        var active = false
        var titleChangedAt: Date?
        var artwork: Artwork?
    }

    private var entries: [String: Entry] = [:]
    /// Bounded: tabs not seen for the longest are forgotten first.
    public static let capacity = 24

    public init() {}

    /// Records one reading's tabs: which is selected and whose title changed.
    public mutating func observe(_ candidates: [WebMediaTabCandidate], at now: Date) {
        for candidate in candidates {
            let title = WebMediaURL.normalizedTitle(candidate.title)
            var entry = entries[candidate.key] ?? Entry(title: title, seenAt: now)
            if entry.title != title {
                entry.title = title
                entry.titleChangedAt = now
            }
            entry.seenAt = now
            // Only the switch to a tab counts: a tab that simply stays selected must not outrank a background
            // tab whose title just changed (a new track there).
            if candidate.active, !entry.active { entry.activeAt = now }
            entry.active = candidate.active
            entries[candidate.key] = entry
        }
        if entries.count > Self.capacity {
            let stale = entries.sorted { $0.value.seenAt < $1.value.seenAt }.prefix(entries.count - Self.capacity)
            for (key, _) in stale { entries.removeValue(forKey: key) }
        }
    }

    /// The tab to show: one the page reports playing; otherwise the one whose title changed or that was
    /// selected most recently; otherwise the first. Call after `observe` for the same reading.
    public func choose(_ candidates: [WebMediaTabCandidate]) -> Int? {
        guard !candidates.isEmpty else { return nil }
        if let playing = candidates.firstIndex(where: { $0.playing == true }) { return playing }
        var best: (index: Int, at: Date)?
        for (index, candidate) in candidates.enumerated() {
            guard let entry = entries[candidate.key],
                  let recency = [entry.titleChangedAt, entry.activeAt].compactMap({ $0 }).max() else { continue }
            if let current = best, recency <= current.at { continue }
            best = (index, recency)
        }
        return best?.index ?? 0
    }

    /// Artwork the page itself published for this tab and track.
    public mutating func rememberArtwork(_ url: String, title: String, key: String) {
        guard var entry = entries[key] else { return }
        entry.artwork = Artwork(title: WebMediaURL.normalizedTitle(title), url: url)
        entries[key] = entry
    }

    /// The tab's last page artwork, only while the tab still shows that track.
    public func artwork(key: String, title: String) -> String? {
        guard let artwork = entries[key]?.artwork else { return nil }
        let title = WebMediaURL.normalizedTitle(title)
        guard !title.isEmpty, !artwork.title.isEmpty else { return nil }
        // A tab title may add the artist after the song ("Song • Artist"); the page metadata names the song.
        return title == artwork.title || Self.extends(title, artwork.title) || Self.extends(artwork.title, title) ? artwork.url : nil
    }

    /// `title` is `base` followed by a separator ("Song • Artist", "Song - Artist"), not a longer word ("Love Story").
    static func extends(_ title: String, _ base: String) -> Bool {
        guard title.hasPrefix(base) else { return false }
        let rest = title.dropFirst(base.count)
        return [" • ", " - ", " – ", " — ", " | ", " · "].contains { rest.hasPrefix($0) }
    }
}
