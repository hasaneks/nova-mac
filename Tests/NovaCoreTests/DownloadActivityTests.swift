import Foundation
import Testing
@testable import NovaCore

@Test func downloadNamesDropBrowserPartialSuffixes() {
    #expect(DownloadActivityState.finalName("Report.pdf.download") == "Report.pdf")
    #expect(DownloadActivityState.finalName("Disk.dmg.crdownload") == "Disk.dmg")
    #expect(DownloadActivityState.finalName("Song.mp3.PART") == "Song.mp3")
    #expect(DownloadActivityState.finalName("Notes.txt") == "Notes.txt")
    #expect(DownloadActivityState.finalName(".download") == ".download")
}

@Test func downloadStateTracksEachFileOnce() {
    var state = DownloadActivityState()
    let start = Date(timeIntervalSince1970: 1_000)
    #expect(!state.isActive)
    #expect(state.fraction == nil)
    state.begin(id: "a", fileName: "A.zip.download", now: start)
    state.begin(id: "a", fileName: "A.zip.download", now: start.addingTimeInterval(5))
    #expect(state.items.count == 1)
    #expect(state.items[0].name == "A.zip")
    // Unknown size keeps the ring indeterminate.
    #expect(state.fraction == nil)
    state.update(id: "a", fraction: 0.5)
    state.begin(id: "b", fileName: "B.dmg", now: start.addingTimeInterval(10))
    #expect(state.fraction == nil)
    state.update(id: "b", fraction: 1.7)
    #expect(state.fraction == 0.75)
    #expect(state.latest?.id == "b")
    state.update(id: "b", fraction: .nan)
    #expect(state.items.first { $0.id == "b" }?.fraction == 1)
    state.update(id: "missing", fraction: 0.3)
    #expect(state.end(id: "a")?.fraction == 0.5)
    #expect(state.end(id: "a") == nil)
    #expect(state.end(id: "b") != nil)
    #expect(!state.isActive)
}

@Test func downloadPercentRoundsDown() {
    #expect(DownloadActivityState.percent(0.999) == 99)
    #expect(DownloadActivityState.percent(1) == 100)
    #expect(DownloadActivityState.percent(nil) == nil)
    #expect(DownloadActivityState.percent(.infinity) == nil)
}

@Test func onlyAFinishedFileCountsAsDone() {
    #expect(DownloadCompletion.isFinished(lastFraction: 1, completedFlag: false, finalFileExists: true))
    #expect(DownloadCompletion.isFinished(lastFraction: 0.4, completedFlag: true, finalFileExists: true))
    #expect(DownloadCompletion.isFinished(lastFraction: nil, completedFlag: false, finalFileExists: true))
    // Cancelled half way: a file with that name may already have been there.
    #expect(!DownloadCompletion.isFinished(lastFraction: 0.4, completedFlag: false, finalFileExists: true))
    #expect(!DownloadCompletion.isFinished(lastFraction: 1, completedFlag: true, finalFileExists: false))
}

@Test func downloadTakesTheWingsAfterRoutineAndMusicButBeforeAlerts() {
    let contents = NotchPreferences.defaultContents
    let download = NotchCompactActivity(enabled: contents, routineRunning: false, musicPlaying: false,
                                        healthDown: true, agentAwaiting: false, keepAwake: true, downloading: true)
    #expect(download.primary == .download)
    #expect(download.alerts == [.health])
    let music = NotchCompactActivity(enabled: contents, routineRunning: false, musicPlaying: true,
                                     healthDown: false, agentAwaiting: false, downloading: true)
    #expect(music.primary == .music)
    let routine = NotchCompactActivity(enabled: contents, routineRunning: true, musicPlaying: false,
                                       healthDown: false, agentAwaiting: false, downloading: true)
    #expect(routine.primary == .routine)
}

@Test func downloadActivityPreferenceIsOffAndSurvivesRoundTrip() throws {
    #expect(NotchPreferences().downloadActivity == false)
    let old = try JSONDecoder().decode(NotchPreferences.self, from: Data("{}".utf8))
    #expect(old.downloadActivity == false)
    var on = NotchPreferences()
    on.downloadActivity = true
    let decoded = try JSONDecoder().decode(NotchPreferences.self, from: JSONEncoder().encode(on))
    #expect(decoded.downloadActivity)
}
