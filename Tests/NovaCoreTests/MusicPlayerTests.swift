import Foundation
import Testing
@testable import NovaCore

struct MusicPlayerTests {
    @Test func browserTrackIdentityFollowsTabNotPath() {
        func key(_ title: String, tab: String = "id:7", video: String? = nil) -> String {
            WebMediaURL.trackIdentity(videoID: video, title: title, browser: "com.google.Chrome", window: "id:1", tab: tab)
        }
        #expect(key("Song", video: "abc") == "abc")
        // The page path is not part of the key: browsing `/playlist` while one song plays keeps the track.
        #expect(key("Song") == key("Song"))
        // A tab title's counter and site suffix are refinements of the same track.
        #expect(key("(2) Song - YouTube Music") == key("song"))
        #expect(key("Song") != key("Other song"))
        #expect(key("Song") != key("Song", tab: "id:8"))
        #expect(WebMediaURL.trackIdentity(videoID: nil, title: "Song", browser: "com.google.Chrome", window: "id:1", tab: "id:7")
            != WebMediaURL.trackIdentity(videoID: nil, title: "Song", browser: "com.apple.Safari", window: "id:1", tab: "id:7"))
    }

    private func tab(_ key: String, _ title: String, playing: Bool? = nil, active: Bool = false) -> WebMediaTabCandidate {
        WebMediaTabCandidate(key: key, title: title, playing: playing, active: active)
    }

    @Test func tabChoicePrefersPlayingThenRecentTab() {
        var memory = WebMediaTabMemory()
        let t0 = Date(timeIntervalSince1970: 1000)
        // First read without JavaScript: the selected tab wins over the first one.
        var reading = [tab("a", "Video A"), tab("b", "Song B", active: true)]
        memory.observe(reading, at: t0)
        #expect(memory.choose(reading) == 1)
        // The user switched to another tab; "b" stays the most recently selected media tab.
        reading = [tab("a", "Video A"), tab("b", "Song B")]
        memory.observe(reading, at: t0.addingTimeInterval(5))
        #expect(memory.choose(reading) == 1)
        // "a" changes its title (its next track started): it is the one playing now.
        reading = [tab("a", "Video A2"), tab("b", "Song B")]
        memory.observe(reading, at: t0.addingTimeInterval(10))
        #expect(memory.choose(reading) == 0)
        // A page that reports playing always wins.
        reading = [tab("a", "Video A2", playing: false), tab("b", "Song B", playing: true)]
        memory.observe(reading, at: t0.addingTimeInterval(15))
        #expect(memory.choose(reading) == 1)
        #expect(memory.choose([]) == nil)
        // Nothing known: the first tab.
        #expect(WebMediaTabMemory().choose([tab("x", "X"), tab("y", "Y")]) == 0)
    }

    @Test func tabMemoryReusesArtworkOnlyForSameTrack() {
        var memory = WebMediaTabMemory()
        memory.observe([tab("a", "Song")], at: Date(timeIntervalSince1970: 0))
        memory.rememberArtwork("https://lh3.googleusercontent.com/x", title: "Song", key: "a")
        #expect(memory.artwork(key: "a", title: "Song - YouTube Music") == "https://lh3.googleusercontent.com/x")
        #expect(memory.artwork(key: "a", title: "Song • Artist") == "https://lh3.googleusercontent.com/x")
        #expect(memory.artwork(key: "a", title: "Next song") == nil)
        #expect(memory.artwork(key: "b", title: "Song") == nil)
        memory.rememberArtwork("https://lh3.googleusercontent.com/love", title: "Love", key: "a")
        #expect(memory.artwork(key: "a", title: "Love Story") == nil)
    }

    @Test func backgroundTitleChangeOutranksStaticSelection() {
        var memory = WebMediaTabMemory()
        let start = Date(timeIntervalSince1970: 0)
        memory.observe([tab("watch", "Paused video", active: true), tab("music", "Song A")], at: start)
        for step in 1...3 {
            let reading = [tab("watch", "Paused video", active: true), tab("music", "Song \(step)")]
            memory.observe(reading, at: start.addingTimeInterval(Double(step)))
            #expect(memory.choose(reading) == 1)
        }
        // Without a new title the background tab keeps winning until another tab is selected.
        let quiet = [tab("watch", "Paused video", active: true), tab("music", "Song 3")]
        memory.observe(quiet, at: start.addingTimeInterval(10))
        #expect(memory.choose(quiet) == 1)
        memory.observe([tab("watch", "Paused video"), tab("music", "Song 3")], at: start.addingTimeInterval(11))
        let reselected = [tab("watch", "Paused video", active: true), tab("music", "Song 3")]
        memory.observe(reselected, at: start.addingTimeInterval(12))
        #expect(memory.choose(reselected) == 0)
    }

    @Test func tabMemoryStaysBounded() {
        var memory = WebMediaTabMemory()
        for index in 0..<(WebMediaTabMemory.capacity + 5) {
            memory.observe([tab("t\(index)", "T", active: true)], at: Date(timeIntervalSince1970: Double(index)))
        }
        // The oldest tabs were forgotten: no recency, so the first candidate.
        #expect(memory.choose([tab("t0", "T"), tab("t\(WebMediaTabMemory.capacity + 4)", "T")]) == 1)
        #expect(memory.choose([tab("t1", "T"), tab("t2", "T")]) == 0)
    }

    @Test func missingArtworkRetriesBeforeSettling() {
        #expect(MusicArtworkStep.afterMiss(attempts: 0) == .retry(after: .seconds(2)))
        #expect(MusicArtworkStep.afterMiss(attempts: 1) == .retry(after: .seconds(8)))
        #expect(MusicArtworkStep.afterMiss(attempts: 2) == .retry(after: .seconds(30)))
        #expect(MusicArtworkStep.afterMiss(attempts: 3) == .settle)
        #expect(MusicArtworkStep.afterMiss(attempts: 0, delays: []) == .settle)
    }

    @Test func spotifyNotificationParses() throws {
        let info = try #require(PlayerNotificationInfo.parse([
            "Player State": "Playing", "Name": "Song", "Artist": "Band", "Album": "Record",
            "Duration": 215_000, "Playback Position": 12.5, "Track ID": "spotify:track:abc"
        ], player: .spotify))
        #expect(info.state == .playing)
        #expect(info.title == "Song" && info.artist == "Band" && info.album == "Record")
        #expect(info.duration == 215)
        #expect(info.position == 12.5)
        #expect(info.trackID == "spotify:track:abc")
        #expect(info.hasTrack)
    }

    @Test func musicNotificationParsesPersistentIDAsScriptForm() throws {
        let info = try #require(PlayerNotificationInfo.parse([
            "Player State": "Paused", "Name": "Şarkı", "Artist": "Sanatçı", "Album": "Albüm",
            "Total Time": 180_500, "PersistentID": NSNumber(value: Int64(-2))
        ], player: .appleMusic))
        #expect(info.state == .paused)
        #expect(info.duration == 180.5)
        #expect(info.position == nil)
        #expect(info.trackID == "FFFFFFFFFFFFFFFE")
    }

    @Test func stoppedNotificationHasNoTrack() throws {
        let info = try #require(PlayerNotificationInfo.parse(["Player State": "Stopped", "Name": "Old"], player: .appleMusic))
        #expect(!info.hasTrack)
        #expect(info.title.isEmpty)
    }

    @Test func invalidNotificationIsIgnored() {
        #expect(PlayerNotificationInfo.parse(["Name": "x"], player: .spotify) == nil)
        #expect(PlayerNotificationInfo.parse(["Player State": "Playing"], player: .chrome) == nil)
        #expect(PlayerNotificationInfo.parse(nil, player: .spotify) == nil)
        let info = PlayerNotificationInfo.parse(["Player State": "Playing", "Name": "A", "Duration": -5, "Playback Position": Double.nan], player: .spotify)
        #expect(info?.duration == nil && info?.position == nil)
    }

    @Test func youtubeURLsMatch() {
        #expect(WebMediaURL.match("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=3") == WebMediaMatch(site: .youtube, videoID: "dQw4w9WgXcQ"))
        #expect(WebMediaURL.match("https://m.youtube.com/watch?v=abc_-1") == WebMediaMatch(site: .youtube, videoID: "abc_-1"))
        #expect(WebMediaURL.match("https://youtube.com/shorts/xyz123") == WebMediaMatch(site: .youtube, videoID: "xyz123"))
        #expect(WebMediaURL.match("https://www.youtube.com/live/liveID9?feature=share") == WebMediaMatch(site: .youtube, videoID: "liveID9"))
        #expect(WebMediaURL.match("https://music.youtube.com/watch?v=m1&list=RD") == WebMediaMatch(site: .youtubeMusic, videoID: "m1"))
        #expect(WebMediaURL.match("https://music.youtube.com/library") == WebMediaMatch(site: .youtubeMusic, videoID: nil))
    }

    @Test func nonMediaURLsDoNotMatch() {
        for url in ["http://www.youtube.com/watch?v=abc", "https://www.youtube.com/", "https://www.youtube.com/results?search_query=x",
                    "https://youtube.com.evil.example/watch?v=abc", "https://evil.example/music.youtube.com/",
                    "https://www.youtube.com/watch?v=bad%20id", "https://www.youtube.com/watch", "https://user@music.youtube.com/",
                    "file:///music.youtube.com/", "not a url"] {
            #expect(WebMediaURL.match(url) == nil, "\(url)")
        }
    }

    @Test func scriptPatternAgreesWithMatcher() throws {
        let regex = try NSRegularExpression(pattern: WebMediaURL.scriptPattern)
        for url in ["https://www.youtube.com/watch?v=abc", "https://music.youtube.com/", "https://youtube.com/shorts/a"] {
            #expect(regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil)
        }
        for url in ["https://www.youtube.com/", "https://youtube.com.evil.example/watch?v=a", "http://music.youtube.com/"] {
            #expect(regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) == nil)
        }
    }

    @Test func scriptPrefixesCoverExactlyThePattern() throws {
        let regex = try NSRegularExpression(pattern: WebMediaURL.scriptPattern)
        func pattern(_ url: String) -> Bool { regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil }
        func prefixed(_ url: String) -> Bool { WebMediaURL.scriptPrefixes.contains { url.hasPrefix($0) } }
        for prefix in WebMediaURL.scriptPrefixes { #expect(pattern(prefix), "\(prefix)") }
        for url in ["https://www.youtube.com/watch?v=abc", "https://m.youtube.com/watch?v=abc", "https://youtube.com/watch?v=abc",
                    "https://youtube.com/shorts/a", "https://www.youtube.com/live/b", "https://m.youtube.com/shorts/c",
                    "https://music.youtube.com/", "https://music.youtube.com/watch?v=m1"] {
            #expect(WebMediaURL.match(url) != nil, "\(url)")
            #expect(prefixed(url), "\(url)")
        }
        for url in ["https://www.youtube.com/", "https://mail.google.com/mail/u/0/", "https://www.youtube.com/results?search_query=a",
                    "http://music.youtube.com/", "https://youtube.com.evil.example/watch?v=a", "https://www.youtube.com/feed/history"] {
            #expect(!prefixed(url), "\(url)")
            #expect(!pattern(url), "\(url)")
        }
    }

    @Test func titleCleaning() {
        #expect(WebMediaURL.cleanTitle("(3) Song - YouTube") == "Song")
        #expect(WebMediaURL.cleanTitle("Track - YouTube Music") == "Track")
        #expect(!WebMediaURL.cleanTitle(" - YouTube").isEmpty)
    }

    @Test func mostRecentlyChangedPlayingPlayerWins() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let candidates = [
            MusicCandidate(player: .spotify, isPlaying: true, hasTrack: true, changedAt: t0),
            MusicCandidate(player: .chrome, isPlaying: true, hasTrack: true, changedAt: t0.addingTimeInterval(5)),
            MusicCandidate(player: .appleMusic, isPlaying: false, hasTrack: true, changedAt: t0.addingTimeInterval(9))
        ]
        #expect(MusicTargetSelection.choose(candidates, current: .spotify) == .chrome)
    }

    @Test func pausedSelectionKeepsCurrentPlayer() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let candidates = [
            MusicCandidate(player: .spotify, isPlaying: false, hasTrack: true, changedAt: t0),
            MusicCandidate(player: .appleMusic, isPlaying: false, hasTrack: true, changedAt: t0.addingTimeInterval(9)),
            MusicCandidate(player: .safari, isPlaying: false, hasTrack: false, changedAt: t0.addingTimeInterval(20))
        ]
        #expect(MusicTargetSelection.choose(candidates, current: .spotify) == .spotify)
        #expect(MusicTargetSelection.choose(candidates, current: .safari) == .appleMusic)
        #expect(MusicTargetSelection.choose([], current: .spotify) == nil)
    }

    @Test func pickHoldsAgainstPlayersAlreadyPlaying() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let picked = t0.addingTimeInterval(10)
        let candidates = [
            MusicCandidate(player: .spotify, isPlaying: true, hasTrack: true, changedAt: t0.addingTimeInterval(30), startedAt: t0),
            MusicCandidate(player: .appleMusic, isPlaying: false, hasTrack: true, changedAt: t0.addingTimeInterval(5))
        ]
        // Spotify started before the pick; its later track change does not release it.
        #expect(MusicTargetSelection.keeps(.appleMusic, pickedAt: picked, candidates, now: picked.addingTimeInterval(60)))
        #expect(MusicTargetSelection.choose(candidates, current: .spotify, preferred: .appleMusic,
                                            pickedAt: picked, now: picked.addingTimeInterval(60)) == .appleMusic)
    }

    @Test func pickReleasesWhenAnotherPlayerStartsAfterIt() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let candidates = [
            MusicCandidate(player: .chrome, isPlaying: true, hasTrack: true, changedAt: t0.addingTimeInterval(20)),
            MusicCandidate(player: .appleMusic, isPlaying: true, hasTrack: true, changedAt: t0)
        ]
        #expect(!MusicTargetSelection.keeps(.appleMusic, pickedAt: t0.addingTimeInterval(10), candidates, now: t0.addingTimeInterval(30)))
        #expect(MusicTargetSelection.choose(candidates, current: .appleMusic, preferred: .appleMusic,
                                            pickedAt: t0.addingTimeInterval(10), now: t0.addingTimeInterval(30)) == .chrome)
        // A paused other player does not release it.
        var paused = candidates; paused[0].isPlaying = false
        #expect(MusicTargetSelection.keeps(.appleMusic, pickedAt: t0.addingTimeInterval(10), paused, now: t0.addingTimeInterval(30)))
    }

    @Test func pausedPickReleasesAfterTenMinutes() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let picked = MusicCandidate(player: .spotify, isPlaying: false, hasTrack: true, changedAt: t0)
        let pickedAt = t0.addingTimeInterval(60)
        #expect(MusicTargetSelection.pickReleaseDate(picked, pickedAt: pickedAt) == pickedAt.addingTimeInterval(600))
        #expect(MusicTargetSelection.keeps(.spotify, pickedAt: pickedAt, [picked], now: pickedAt.addingTimeInterval(599)))
        #expect(!MusicTargetSelection.keeps(.spotify, pickedAt: pickedAt, [picked], now: pickedAt.addingTimeInterval(600)))
        // Playing holds indefinitely; no track or quit releases at once.
        var playing = picked; playing.isPlaying = true
        #expect(MusicTargetSelection.pickReleaseDate(playing, pickedAt: pickedAt) == nil)
        #expect(MusicTargetSelection.keeps(.spotify, pickedAt: pickedAt, [playing], now: pickedAt.addingTimeInterval(86_400)))
        var empty = picked; empty.hasTrack = false
        #expect(!MusicTargetSelection.keeps(.spotify, pickedAt: pickedAt, [empty], now: pickedAt))
        #expect(!MusicTargetSelection.keeps(.spotify, pickedAt: pickedAt, [], now: pickedAt))
    }

    @Test func overallStatusPrefersActionableState() {
        #expect(MusicTargetSelection.overall([.spotify: .denied], hasTrack: true) == .ready)
        #expect(MusicTargetSelection.overall([.spotify: .denied, .chrome: .permissionRequired], hasTrack: false) == .permissionRequired)
        #expect(MusicTargetSelection.overall([.chrome: .javaScriptOff], hasTrack: false) == .ready)
        #expect(MusicTargetSelection.overall([.spotify: .failed(.notScriptable)], hasTrack: false) == .unavailable)
        #expect(MusicTargetSelection.overall([.spotify: .failed(.timeout)], hasTrack: false) == .failed)
        #expect(MusicTargetSelection.overall([.spotify: .notRunning], hasTrack: false) == .notRunning)
    }

    @Test func playerCatalogRoundTrips() {
        for player in MusicPlayer.allCases {
            #expect(MusicPlayer(bundleID: player.bundleID) == player)
            #expect(MusicSource(rawValue: player.rawValue).flatMap(MusicPlayer.init(source:)) == player)
        }
        #expect(MusicPlayer(source: .automatic) == nil)
        #expect(MusicPlayer.chrome.family == .chromium && MusicPlayer.safari.family == .safari && !MusicPlayer.spotify.isBrowser)
    }

    @Test func musicSourceDecodingIsBackwardCompatible() throws {
        let decoder = JSONDecoder()
        #expect(try decoder.decode(IntegrationPreferences.self, from: Data(#"{"musicSource":"spotify","aiEnabled":false}"#.utf8)).musicSource == .spotify)
        #expect(try decoder.decode(IntegrationPreferences.self, from: Data(#"{"musicSource":"vinylPlayer","aiEnabled":false}"#.utf8)).musicSource == .automatic)
        var preferences = IntegrationPreferences(); preferences.musicSource = .arc
        let data = try JSONEncoder().encode(preferences)
        #expect(try decoder.decode(IntegrationPreferences.self, from: data) == preferences)
    }

    @Test func startTimeMovesOnlyWhenPlaybackStarts() {
        let earlier = Date(timeIntervalSince1970: 1_000)
        let now = Date(timeIntervalSince1970: 2_000)
        #expect(MusicTargetSelection.startedAt(previous: earlier, wasPlaying: false, isPlaying: true, now: now) == now)
        // A read after a transient failure keeps the last known play state, so the start time stays.
        #expect(MusicTargetSelection.startedAt(previous: earlier, wasPlaying: true, isPlaying: true, now: now) == earlier)
        #expect(MusicTargetSelection.startedAt(previous: earlier, wasPlaying: true, isPlaying: false, now: now) == earlier)
        // A fresh record (after the app quit) starts again.
        #expect(MusicTargetSelection.startedAt(previous: .distantPast, wasPlaying: false, isPlaying: true, now: now) == now)
        // So a browser that flickered does not release a pick made after it started.
        let browser = MusicCandidate(player: .chrome, isPlaying: true, hasTrack: true, changedAt: now,
                                     startedAt: MusicTargetSelection.startedAt(previous: earlier, wasPlaying: true, isPlaying: true, now: now))
        let picked = MusicCandidate(player: .spotify, isPlaying: true, hasTrack: true, changedAt: earlier)
        #expect(MusicTargetSelection.keeps(.spotify, pickedAt: Date(timeIntervalSince1970: 1_500), [browser, picked], now: now))
    }
}
