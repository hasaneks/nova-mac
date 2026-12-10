import Foundation
import Testing
import NovaCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)

@Test func countdownRunsPausesAndFinishesOnce() {
    var timer = FocusTimer(minutes: 10)
    #expect(timer.phase == .idle)
    #expect(timer.display(at: t0) == 600)
    timer.start(at: t0)
    #expect(timer.phase == .running)
    #expect(timer.remaining(at: t0.addingTimeInterval(120)) == 480)
    timer.pause(at: t0.addingTimeInterval(120))
    #expect(timer.phase == .paused)
    // Paused time does not count.
    #expect(timer.remaining(at: t0.addingTimeInterval(5_000)) == 480)
    timer.resume(at: t0.addingTimeInterval(1_000))
    #expect(timer.deadline == t0.addingTimeInterval(1_480))
    let changed1 = timer.refresh(at: t0.addingTimeInterval(1_479))
    #expect(!changed1)
    let changed2 = timer.refresh(at: t0.addingTimeInterval(1_480))
    #expect(changed2)
    #expect(timer.phase == .finished)
    let changed3 = timer.refresh(at: t0.addingTimeInterval(1_500))
    #expect(!changed3)
    #expect(timer.progress(at: t0.addingTimeInterval(1_500)) == 1)
}

@Test func minutesAreClampedToTheRulerRange() {
    #expect(FocusTimer(minutes: 0).duration == 60)
    #expect(FocusTimer(minutes: 500).duration == 120 * 60)
    var timer = FocusTimer(minutes: 25)
    timer.setMinutes(40)
    #expect(timer.duration == 2_400)
    timer.start(at: t0)
    timer.setMinutes(5) // only an idle countdown changes length this way
    #expect(timer.duration == 2_400)
}

@Test func extendingAndShorteningKeepsElapsedTime() {
    var timer = FocusTimer(minutes: 25)
    timer.start(at: t0)
    let now = t0.addingTimeInterval(600)
    timer.extend(by: 300, at: now)
    #expect(timer.remaining(at: now) == 1_200)
    timer.setRemaining(120, at: now)
    #expect(timer.remaining(at: now) == 120)
    #expect(timer.isRunning)
    // At least a second always remains.
    timer.setRemaining(-50, at: now)
    #expect(timer.remaining(at: now) == 1)
}

@Test func extendingAFinishedCountdownRunsAgain() {
    var timer = FocusTimer(minutes: 5, purpose: .pomodoro)
    timer.start(at: t0)
    timer.refresh(at: t0.addingTimeInterval(400))
    #expect(timer.phase == .finished)
    let later = t0.addingTimeInterval(450)
    timer.extend(by: 300, at: later)
    #expect(timer.phase == .running)
    #expect(timer.remaining(at: later) == 300)
    #expect(timer.purpose == .pomodoro)
}

@Test func stopwatchCountsUpAndPauses() {
    var watch = FocusTimer.stopwatch()
    #expect(watch.mode == .stopwatch)
    #expect(watch.display(at: t0) == 0)
    watch.toggle(at: t0)
    #expect(watch.display(at: t0.addingTimeInterval(75)) == 75)
    #expect(abs(watch.progress(at: t0.addingTimeInterval(75)) - 0.25) < 0.0001)
    watch.toggle(at: t0.addingTimeInterval(75))
    #expect(watch.phase == .paused)
    #expect(watch.display(at: t0.addingTimeInterval(500)) == 75)
    // A stopwatch never finishes; it stops at the cap.
    watch.resume(at: t0.addingTimeInterval(500))
    let changed4 = watch.refresh(at: t0.addingTimeInterval(FocusTimer.maximumDuration * 2))
    #expect(!changed4)
    #expect(watch.phase == .paused)
    #expect(watch.display(at: t0) == FocusTimer.maximumDuration)
    watch.reset()
    #expect(watch.phase == .idle)
    #expect(watch.display(at: t0) == 0)
}

@Test func startingAgainAfterFinishBeginsFromZero() {
    var timer = FocusTimer(minutes: 1)
    timer.start(at: t0)
    timer.refresh(at: t0.addingTimeInterval(61))
    timer.start(at: t0.addingTimeInterval(100))
    #expect(timer.remaining(at: t0.addingTimeInterval(100)) == 60)
}

@Test func focusTimerSurvivesRelaunchAndFinishesSilentlyWhileClosed() throws {
    var timer = FocusTimer(minutes: 10)
    timer.start(at: t0)
    let state = RoutineRuntimeState(pomodoroConfiguration: .init(), focus: timer)
    #expect(!state.isEmpty)
    let decoded = try JSONDecoder().decode(RoutineRuntimeState.self, from: JSONEncoder().encode(state))
    #expect(decoded == state)
    let resumed = try #require(decoded.restoredFocus(at: t0.addingTimeInterval(300)))
    #expect(resumed.remaining(at: t0.addingTimeInterval(300)) == 300)
    // Time ran out while closed: the timer comes back idle, never as a stale finished ring.
    #expect(decoded.restoredFocus(at: t0.addingTimeInterval(3_000)) == nil)
    #expect(decoded.restoredFocus(at: t0.addingTimeInterval(600)) == nil)
    // A paused timer keeps its time however long Nova was closed.
    timer.pause(at: t0.addingTimeInterval(120))
    let paused = RoutineRuntimeState(pomodoroConfiguration: .init(), focus: timer)
    let restored = try #require(paused.restoredFocus(at: t0.addingTimeInterval(90_000)))
    #expect(restored.phase == .paused && restored.remaining(at: t0.addingTimeInterval(90_000)) == 480)
}

@Test func pausingAfterTheDeadlineFinishesInsteadOfPausing() {
    var timer = FocusTimer(minutes: 1)
    timer.start(at: t0)
    timer.pause(at: t0.addingTimeInterval(60.4))
    #expect(timer.phase == .finished)
}

@Test func rulerFiveMinuteSnapHoldsUntilTheDragClearlySlows() {
    let ruler = TimeRuler(pointsPerMinute: 10, fastVelocity: 500)
    // Entering five-minute mode needs the full threshold.
    #expect(ruler.step(forVelocity: 450, previous: 1) == 1)
    #expect(ruler.step(forVelocity: 500, previous: 1) == 5)
    // Once in it, jitter around the threshold keeps it; only below 60 % does it let go.
    #expect(ruler.step(forVelocity: 450, previous: 5) == 5)
    #expect(ruler.step(forVelocity: -301, previous: 5) == 5)
    #expect(ruler.step(forVelocity: 299, previous: 5) == 1)
    #expect(ruler.step(forVelocity: .nan, previous: 5) == 1)
    #expect(ruler.value(start: 25, translation: -120, velocity: -400, previousStep: 5) == 35)
    #expect(ruler.value(start: 25, translation: -120, velocity: -400, previousStep: 1) == 37)
}

@Test func compactWingDropsSecondsFromAnHour() {
    #expect(FocusTimer.compactClockText(59, countsUp: false) == "00:59")
    #expect(FocusTimer.compactClockText(23 * 60 + 59, countsUp: true) == "23:59")
    #expect(FocusTimer.compactClockText(3599, countsUp: false) == "59:59")
    #expect(FocusTimer.compactClockText(3900, countsUp: false) == "1:05")
    // A countdown rounds up to the minute it is in, a stopwatch down.
    #expect(FocusTimer.compactClockText(3901, countsUp: false) == "1:06")
    #expect(FocusTimer.compactClockText(3959, countsUp: true) == "1:05")
    #expect(FocusTimer.compactClockText(23 * 3600 + 59 * 60 + 30, countsUp: true) == "23:59")
    #expect(FocusTimer.compactClockText(-5, countsUp: true) == "00:00")
    // Never longer than five characters, so it fits the fixed wing.
    for seconds in stride(from: 0, through: 24 * 3600, by: 97) {
        #expect(FocusTimer.compactClockText(seconds, countsUp: true).count <= 5)
        #expect(FocusTimer.compactClockText(seconds, countsUp: false).count <= 5)
    }
}

@Test func olderRoutineStateWithoutFocusStillDecodes() throws {
    let legacy = RoutineRuntimeState(pomodoroConfiguration: .init(), eye: .init(deadline: nil, remaining: 400))
    var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any])
    #expect(object["focus"] == nil)
    object["focus"] = ["mode": "warp"]
    let damaged = try JSONSerialization.data(withJSONObject: object)
    let decoded = try JSONDecoder().decode(RoutineRuntimeState.self, from: damaged)
    #expect(decoded.focus == nil)
    #expect(decoded.eye == legacy.eye)
}

@Test func rulerMapsTravelToMinutes() {
    let ruler = TimeRuler(pointsPerMinute: 10, fastVelocity: 500)
    // Moving the ruler left shows larger values.
    #expect(ruler.value(start: 25, translation: -50, velocity: 0) == 30)
    #expect(ruler.value(start: 25, translation: 34, velocity: 0) == 22)
    #expect(ruler.liveValue(start: 25, translation: -35) == 28.5)
    // Fast drags snap to five minutes.
    #expect(ruler.value(start: 25, translation: -120, velocity: -900) == 35)
    #expect(ruler.step(forVelocity: 499) == 1)
    #expect(ruler.step(forVelocity: -500) == 5)
    // Clamped to 1...120.
    #expect(ruler.value(start: 3, translation: 400, velocity: 0) == 1)
    #expect(ruler.value(start: 3, translation: 400, velocity: 900) == 1)
    #expect(ruler.value(start: 110, translation: -400, velocity: 0) == 120)
    #expect(ruler.position(of: 30, value: 25) == 50)
    #expect(ruler.liveValue(current: 25, scroll: 20) == 23)
}

@Test func rulerAccessibilityStepsAndHapticTicks() {
    let ruler = TimeRuler()
    #expect(ruler.adjusted(12, by: 1) == 13)
    #expect(ruler.adjusted(1, by: -1) == 1)
    #expect(ruler.adjusted(12, by: 5) == 15)
    #expect(ruler.adjusted(15, by: 5) == 20)
    #expect(ruler.adjusted(12, by: -5) == 10)
    #expect(ruler.adjusted(10, by: -5) == 5)
    #expect(ruler.adjusted(3, by: -5) == 1)
    #expect(ruler.adjusted(118, by: 5) == 120)
    #expect(TimeRuler.crossesMajorTick(from: 4, to: 5))
    #expect(TimeRuler.crossesMajorTick(from: 6, to: 5))
    #expect(TimeRuler.crossesMajorTick(from: 3, to: 12))
    #expect(!TimeRuler.crossesMajorTick(from: 5, to: 6))
    #expect(!TimeRuler.crossesMajorTick(from: 5, to: 4))
    #expect(!TimeRuler.crossesMajorTick(from: 7, to: 7))
    #expect(ruler.visibleMinutes(value: 2, width: 90) == 1...7)
}
