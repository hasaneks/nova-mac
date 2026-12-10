import Foundation
import Testing
import NovaCore

@Test func compactNotchStaysEmptyWithoutConfirmedActivity() {
    let state = NotchCompactActivity(enabled: NotchPreferences.defaultContents, routineRunning: false,
                                     musicPlaying: false, healthDown: false, agentAwaiting: false)
    #expect(state.isEmpty)
    #expect(state.alerts.isEmpty)
}

@Test func ongoingRoutineOwnsWingsAndAlertsBecomeBadges() {
    let state = NotchCompactActivity(enabled: NotchPreferences.defaultContents, routineRunning: true,
                                     musicPlaying: true, healthDown: true, agentAwaiting: true)
    #expect(state.primary == .routine)
    #expect(state.alerts == [.health, .agent])
    let music = NotchCompactActivity(enabled: NotchPreferences.defaultContents, routineRunning: false,
                                     musicPlaying: true, healthDown: false, agentAwaiting: true)
    #expect(music.primary == .music)
    #expect(music.alerts == [.agent])
}

@Test func alertIsPrimaryOnlyWhenNothingIsOngoing() {
    let state = NotchCompactActivity(enabled: NotchPreferences.defaultContents, routineRunning: false,
                                     musicPlaying: false, healthDown: true, agentAwaiting: true)
    #expect(state.primary == .health)
    #expect(state.alerts == [.agent])
}

@Test func disabledModulesNeverClaimTheCompactNotch() {
    let state = NotchCompactActivity(enabled: [.prayer, .system], routineRunning: true,
                                     musicPlaying: true, healthDown: true, agentAwaiting: true)
    #expect(state.isEmpty)
}

@Test func dimmingClampsAndScalesTowardBlack() {
    #expect(DisplayDimming.clamped(-1) == 0)
    #expect(DisplayDimming.clamped(.nan) == 0)
    #expect(DisplayDimming.clamped(2) == DisplayDimming.maximumLevel)
    let table: [Float] = [0, 0.5, 1]
    #expect(DisplayDimming.scaled(table, level: 0) == table)
    let half = DisplayDimming.scaled(table, level: 0.5)
    #expect(half == [0, 0.25, 0.5])
    // Never reaches full black, so the screen stays usable.
    #expect(DisplayDimming.scaled(table, level: 5).last! > 0.19)
}

@Test func dimmingLabelsSplitTwinMonitorsIntoLeftAndRight() {
    let twins = DisplayDimming.labels(names: ["SAMSUNG (2)", "SAMSUNG (1)"], minX: [1920, -1920])
    #expect(twins.map(\.name) == ["SAMSUNG", "SAMSUNG"])
    #expect(twins.map(\.side) == [.right, .left])
    // Distinct models, stacked twins and three of a kind keep the system names.
    #expect(DisplayDimming.labels(names: ["LG", "Dell (1)"], minX: [0, 100]).map(\.side) == [nil, nil])
    #expect(DisplayDimming.labels(names: ["LG (1)", "LG (2)"], minX: [0, 0]).map(\.name) == ["LG (1)", "LG (2)"])
    let three = DisplayDimming.labels(names: ["LG (1)", "LG (2)", "LG (3)"], minX: [0, 1, 2])
    #expect(three.map(\.name) == ["LG (1)", "LG (2)", "LG (3)"])
    #expect(DisplayDimming.labels(names: ["Studio (A)"], minX: [0]).map(\.name) == ["Studio (A)"])
}

// MARK: Routine wings

private func activity(_ kind: RoutineKind, remaining: TimeInterval, alerting: Bool = false, at seconds: TimeInterval,
                      wings: NotchRoutineWings = .pulse, music: Bool = true) -> NotchCompactActivity {
    NotchCompactActivity(enabled: NotchPreferences.defaultContents,
                         routine: NotchRoutineSalience(kind: kind, remainingSeconds: remaining, alerting: alerting,
                                                       now: Date(timeIntervalSince1970: seconds)),
                         wings: wings, musicPlaying: music, healthDown: false, agentAwaiting: false)
}

@Test func shortUserStartedRoutinesAlwaysOwnTheWings() {
    #expect(activity(.pomodoro, remaining: 1200, at: 30).primary == .routine)
    #expect(activity(.breathing, remaining: 90, at: 30).primary == .routine)
}

@Test func longRunningRoutinesYieldToMusicBetweenPulses() {
    // 30 s into a minute: no pulse, far from the end.
    #expect(activity(.eye, remaining: 900, at: 1_000_000_030).primary == .music)
    #expect(activity(.water, remaining: 1800, at: 1_000_000_030).primary == .music)
    // Nothing else ongoing: the wings stay empty instead of holding the routine.
    #expect(activity(.eye, remaining: 900, at: 1_000_000_030, music: false).isEmpty)
}

@Test func longRunningRoutinesPulseEveryFiveMinutes() {
    // 1_000_000_200 is a whole five minutes; the first four seconds pulse.
    #expect(activity(.eye, remaining: 900, at: 1_000_000_200).primary == .routine)
    #expect(activity(.eye, remaining: 900, at: 1_000_000_203.9).primary == .routine)
    #expect(activity(.eye, remaining: 900, at: 1_000_000_204).primary == .music)
    // Other whole minutes no longer pulse.
    #expect(activity(.eye, remaining: 900, at: 1_000_000_260).primary == .music)
    #expect(activity(.water, remaining: 1800, at: 1_000_000_440).primary == .music)
    #expect(activity(.water, remaining: 1800, at: 1_000_000_500).primary == .routine)
}

@Test func pulseClockWakesOnlyAtWingChanges() {
    func next(_ kind: RoutineKind, remaining: TimeInterval, at seconds: TimeInterval,
              wings: NotchRoutineWings = .pulse) -> TimeInterval? {
        NotchRoutineSalience(kind: kind, remainingSeconds: remaining, now: Date(timeIntervalSince1970: seconds))
            .nextWingsChange(wings).map { $0.timeIntervalSince1970 - seconds }
    }
    // Inside a pulse: wake at its end. Between pulses: wake at the next one.
    #expect(next(.eye, remaining: 900, at: 1_000_000_201) == 3)
    #expect(next(.eye, remaining: 900, at: 1_000_000_230) == 270)
    // The final stretch starting earlier wins.
    #expect(next(.water, remaining: 100, at: 1_000_000_230) == 40)
    // Already in the final stretch: only pulse edges remain.
    #expect(next(.water, remaining: 30, at: 1_000_000_230) == 270)
    // Nothing time-based to watch.
    #expect(next(.pomodoro, remaining: 900, at: 1_000_000_230) == nil)
    #expect(next(.eye, remaining: 900, at: 1_000_000_230, wings: .always) == nil)
    #expect(next(.eye, remaining: 900, at: .nan) == nil)
}

@Test func longRunningRoutinesShowNearTheEndAndWhileAlerting() {
    #expect(activity(.eye, remaining: 60, at: 1_000_000_030).primary == .routine)
    #expect(activity(.water, remaining: 12, at: 1_000_000_030).primary == .routine)
    #expect(activity(.eye, remaining: 61, at: 1_000_000_030).primary == .music)
    #expect(activity(.eye, remaining: 15, alerting: true, at: 1_000_000_030).primary == .routine)
    #expect(activity(.water, remaining: 3000, alerting: true, at: 1_000_000_030).primary == .routine)
}

@Test func alwaysModeKeepsTheRoutineInTheWings() {
    #expect(activity(.eye, remaining: 900, at: 1_000_000_030, wings: .always).primary == .routine)
    #expect(activity(.water, remaining: .infinity, at: .nan, wings: .always).primary == .routine)
}

@Test func malformedRoutineValuesNeverTrap() {
    #expect(activity(.eye, remaining: .nan, at: .nan).primary == .music)
    #expect(activity(.eye, remaining: -5, at: .infinity).primary == .routine)
}

@Test func pausedTrackKeepsTheHoverPeekOverKeepAwake() {
    let keepAwake = NotchCompactActivity(enabled: NotchPreferences.defaultContents, routineRunning: false,
                                         musicPlaying: false, healthDown: false, agentAwaiting: false, keepAwake: true)
    #expect(keepAwake.primary == .keepAwake)
    #expect(keepAwake.peeksPausedTrack(musicEnabled: true, trackLoaded: true))
    #expect(!keepAwake.peeksPausedTrack(musicEnabled: true, trackLoaded: false))
    #expect(!keepAwake.peeksPausedTrack(musicEnabled: false, trackLoaded: true))
    let idle = NotchCompactActivity(enabled: NotchPreferences.defaultContents, routineRunning: false,
                                    musicPlaying: false, healthDown: false, agentAwaiting: false)
    #expect(idle.peeksPausedTrack(musicEnabled: true, trackLoaded: true))
    let routine = NotchCompactActivity(enabled: NotchPreferences.defaultContents, routineRunning: true,
                                       musicPlaying: false, healthDown: false, agentAwaiting: false, keepAwake: true)
    #expect(!routine.peeksPausedTrack(musicEnabled: true, trackLoaded: true))
}
