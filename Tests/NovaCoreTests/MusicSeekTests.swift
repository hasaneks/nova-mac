import Foundation
import Testing
@testable import NovaCore

struct MusicSeekTests {
    @Test func targetFollowsTheBarAndStaysInsideTheTrack() {
        #expect(MusicSeek.target(fraction: 0.5, duration: 200) == 100)
        #expect(MusicSeek.target(fraction: -0.2, duration: 200) == 0)
        // The very end stops short so the player does not jump to the next track.
        #expect(MusicSeek.target(fraction: 1, duration: 200) == 199.5)
        #expect(MusicSeek.target(fraction: 3, duration: 200) == 199.5)
    }

    @Test func unknownLengthCannotSeek() {
        #expect(MusicSeek.target(fraction: 0.5, duration: nil) == nil)
        #expect(MusicSeek.target(fraction: 0.5, duration: 0) == nil)
        #expect(MusicSeek.target(fraction: .nan, duration: 120) == nil)
        #expect(MusicSeek.target(fraction: 0.5, duration: .infinity) == nil)
    }

    @Test func clampHandlesInvalidInput() {
        #expect(MusicSeek.clamp(-5, duration: 100) == 0)
        #expect(MusicSeek.clamp(40, duration: 100) == 40)
        #expect(MusicSeek.clamp(.nan, duration: 100) == 0)
        #expect(MusicSeek.clamp(10, duration: 0) == 0)
        #expect(MusicSeek.clamp(0.2, duration: 0.3) == 0)
    }

    @Test func fractionIsBounded() {
        #expect(MusicSeek.fraction(position: 50, duration: 200) == 0.25)
        #expect(MusicSeek.fraction(position: 300, duration: 200) == 1)
        #expect(MusicSeek.fraction(position: nil, duration: 200) == 0)
        #expect(MusicSeek.fraction(position: 10, duration: 0) == 0)
    }

    @Test func clockText() {
        #expect(MusicSeek.clock(0) == "0:00")
        #expect(MusicSeek.clock(98.9) == "1:38")
        #expect(MusicSeek.clock(3725) == "1:02:05")
        #expect(MusicSeek.clock(-4) == "0:00")
        #expect(MusicSeek.clock(.nan) == "0:00")
        #expect(MusicSeek.remaining(position: 98, duration: 232) == "-2:14")
        #expect(MusicSeek.remaining(position: 300, duration: 232) == "-0:00")
    }

    @Test func seekIsAControl() {
        #expect(MusicControl.seek(12) == .seek(12))
        #expect(MusicControl.seek(12) != .seek(13))
        #expect(MusicControl.seek(0) != .playPause)
    }
}

struct MusicSourceOverrideTests {
    private let now = Date(timeIntervalSince1970: 1_000)

    @Test func pickedPlayerWinsOverANewerPlayingOne() {
        let candidates = [MusicCandidate(player: .spotify, isPlaying: false, hasTrack: true, changedAt: now),
                          MusicCandidate(player: .chrome, isPlaying: true, hasTrack: true, changedAt: now.addingTimeInterval(5))]
        #expect(MusicTargetSelection.choose(candidates, current: .chrome) == .chrome)
        // Chrome was already playing when Spotify was picked.
        #expect(MusicTargetSelection.choose(candidates, current: .chrome, preferred: .spotify,
                                            pickedAt: now.addingTimeInterval(6), now: now.addingTimeInterval(7)) == .spotify)
    }

    @Test func pickEndsWhenThatPlayerStops() {
        let candidates = [MusicCandidate(player: .chrome, isPlaying: true, hasTrack: true, changedAt: now)]
        #expect(!MusicTargetSelection.keeps(.spotify, pickedAt: now, candidates, now: now))
        #expect(MusicTargetSelection.choose(candidates, current: .spotify, preferred: .spotify) == .chrome)
        let noTrack = [MusicCandidate(player: .spotify, isPlaying: false, hasTrack: false, changedAt: now)] + candidates
        #expect(!MusicTargetSelection.keeps(.spotify, pickedAt: now, noTrack, now: now))
        #expect(MusicTargetSelection.choose(noTrack, current: .spotify, preferred: .spotify) == .chrome)
    }

    @Test func noPickKeepsAutomaticChoice() {
        let candidates = [MusicCandidate(player: .appleMusic, isPlaying: true, hasTrack: true, changedAt: now),
                          MusicCandidate(player: .spotify, isPlaying: false, hasTrack: true, changedAt: now.addingTimeInterval(9))]
        #expect(MusicTargetSelection.choose(candidates, current: nil, preferred: nil) == .appleMusic)
        #expect(MusicTargetSelection.keeps(.spotify, pickedAt: now.addingTimeInterval(10), candidates, now: now.addingTimeInterval(11)))
    }
}
