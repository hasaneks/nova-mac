import Foundation
import Testing
import NovaCore

@Test func routineWakesWithElapsedTimeAndFinishesOnce() throws {
    var timer = try RoutineTimer(duration: 25 * 60)
    let start = Date(timeIntervalSince1970: 1000)
    timer.start(at: start)
    #expect(timer.remaining(at: start.addingTimeInterval(1200)) == 300)
    let finished = timer.refresh(at: start.addingTimeInterval(1600))
    #expect(finished)
    #expect(timer.state == .finished)
    #expect(timer.remaining(at: start.addingTimeInterval(1600)) == 0)
    let repeated = timer.refresh(at: start.addingTimeInterval(1700))
    #expect(!repeated)
}

@Test func pausedTimerDoesNotConsumeSleepTimeAndResetReturnsIdle() throws {
    var timer = try RoutineTimer(duration: 60)
    let start = Date(timeIntervalSince1970: 1000)
    timer.start(at: start)
    timer.pause(at: start.addingTimeInterval(20))
    #expect(timer.remaining(at: start.addingTimeInterval(10000)) == 40)
    timer.resume(at: start.addingTimeInterval(10000))
    #expect(timer.remaining(at: start.addingTimeInterval(10030)) == 10)
    timer.reset()
    #expect(timer.state == .idle)
    #expect(timer.remaining(at: start) == 60)
    timer.resume(at: start)
    #expect(timer.state == .idle)
}

@Test func pomodoroCrossesWorkBreakAndLongBreakUsingPreviousDeadlines() throws {
    let start = Date(timeIntervalSince1970: 1000)
    var routine = try PomodoroRoutine(configuration: .init(work: 10, shortBreak: 3, longBreak: 8, workSessionsBeforeLongBreak: 2))
    routine.start(at: start)
    routine.advance(at: start.addingTimeInterval(10))
    #expect(routine.phase == .shortBreak)
    #expect(routine.completedWorkSessions == 1)
    routine.advance(at: start.addingTimeInterval(25))
    #expect(routine.phase == .longBreak)
    #expect(routine.completedWorkSessions == 2)
    #expect(routine.timer.remaining(at: start.addingTimeInterval(25)) == 6)
    routine.advance(at: start.addingTimeInterval(31 * 10000 + 5))
    #expect(routine.phase == .work)
    #expect(routine.completedWorkSessions == 20000)
    #expect(routine.timer.remaining(at: start.addingTimeInterval(31 * 10000 + 5)) == 5)
}

@Test func pomodoroPauseAndResetPreserveCorrectCycle() throws {
    let start = Date(timeIntervalSince1970: 1000)
    var routine = try PomodoroRoutine(configuration: .init(work: 10, shortBreak: 3, longBreak: 8, workSessionsBeforeLongBreak: 2))
    routine.start(at: start)
    routine.pause(at: start.addingTimeInterval(12))
    #expect(routine.phase == .shortBreak)
    #expect(routine.timer.state == .paused(remaining: 1))
    routine.advance(at: start.addingTimeInterval(500))
    #expect(routine.phase == .shortBreak)
    routine.resume(at: start.addingTimeInterval(500))
    routine.advance(at: start.addingTimeInterval(501))
    #expect(routine.phase == .work)
    routine.reset()
    #expect(routine.completedWorkSessions == 0)
    #expect(routine.timer.state == .idle)
}

@Test func routineRejectsInvalidDurationsAndCycles() {
    #expect(throws: RoutineError.invalidDuration) { try RoutineTimer(duration: 0) }
    #expect(throws: RoutineError.invalidDuration) { try RoutineTimer(duration: .infinity) }
    #expect(throws: RoutineError.invalidCycle) { try PomodoroRoutine(configuration: .init(workSessionsBeforeLongBreak: 0)) }
    #expect(throws: RoutineError.invalidCycle) { try PomodoroRoutine(configuration: .init(shortBreak: -1)) }
}
