import Foundation
import Testing
import NovaCore

private let config = PomodoroConfiguration(work: 1500, shortBreak: 300, longBreak: 900, workSessionsBeforeLongBreak: 4)

@Test func routineStateRoundTripsThroughJSON() throws {
    let state = RoutineRuntimeState(pomodoroConfiguration: config, pomodoroPhase: .shortBreak, pomodoroCompletedSessions: 2,
                                    pomodoro: .init(deadline: Date(timeIntervalSince1970: 1_000), remaining: 120),
                                    eye: .init(deadline: nil, remaining: 400), eyeResting: false,
                                    water: .init(deadline: Date(timeIntervalSince1970: 2_000), remaining: 60))
    let decoded = try JSONDecoder().decode(RoutineRuntimeState.self, from: JSONEncoder().encode(state))
    #expect(decoded == state)
}

@Test func pausedPomodoroKeepsItsRemainingTime() throws {
    let now = Date(timeIntervalSince1970: 10_000)
    let state = RoutineRuntimeState(pomodoroConfiguration: config, pomodoro: .init(deadline: nil, remaining: 600))
    let routine = try #require(state.restoredPomodoro(configuration: config, at: now))
    #expect(routine.timer.remaining(at: now) == 600)
    #expect(routine.phase == .work)
}

@Test func runningPomodoroAdvancesPastDeadlinesWhileClosed() throws {
    let start = Date(timeIntervalSince1970: 0)
    // Work ended at 1500; the short break runs 1500...1800. Reopened at 1600.
    let state = RoutineRuntimeState(pomodoroConfiguration: config, pomodoro: .init(deadline: start.addingTimeInterval(1500), remaining: 1500))
    let routine = try #require(state.restoredPomodoro(configuration: config, at: start.addingTimeInterval(1600)))
    #expect(routine.phase == .shortBreak)
    #expect(routine.completedWorkSessions == 1)
    #expect(routine.timer.remaining(at: start.addingTimeInterval(1600)) == 200)
}

@Test func changedPomodoroSettingsDiscardTheSavedCycle() {
    let state = RoutineRuntimeState(pomodoroConfiguration: config, pomodoro: .init(deadline: nil, remaining: 600))
    #expect(state.restoredPomodoro(configuration: PomodoroConfiguration(work: 3000), at: Date()) == nil)
    #expect(RoutineRuntimeState(pomodoroConfiguration: config).restoredPomodoro(configuration: config, at: Date()) == nil)
}
