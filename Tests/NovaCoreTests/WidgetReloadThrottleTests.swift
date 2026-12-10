import Foundation
import Testing
import NovaCore

private let base = Date(timeIntervalSince1970: 1_792_400_000)
private func at(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }

@Test func throttleReloadsFirstRequestAndHoldsBurst() {
    var throttle = WidgetReloadThrottle(intervals: [.todo: 2, .system: 300])
    let r1 = throttle.request([.todo, .system], at: base)
    #expect(r1 == .init(reload: [.todo, .system], retryAt: nil))
    // Inside the interval: kept, with the time to ask again.
    let r2 = throttle.request([.todo], at: at(0.5))
    #expect(r2 == .init(reload: [], retryAt: at(2)))
    let r3 = throttle.request([.system], at: at(1))
    #expect(r3 == .init(reload: [], retryAt: at(2)))
    // The trailing reload covers the whole burst once.
    let r4 = throttle.due(at: at(2))
    #expect(r4 == .init(reload: [.todo], retryAt: at(300)))
    #expect(throttle.pending == [.system])
    let r5 = throttle.due(at: at(3))
    #expect(r5 == .init(reload: [], retryAt: at(300)))
    let r6 = throttle.due(at: at(300))
    #expect(r6.reload == [.system])
    #expect(throttle.pending.isEmpty)
}

@Test func throttleReportsWhenAKindIsDue() {
    var throttle = WidgetReloadThrottle(intervals: [.system: 300])
    #expect(throttle.isDue(.system, at: base))
    _ = throttle.request([.system], at: base)
    #expect(!throttle.isDue(.system, at: at(299)))
    #expect(throttle.isDue(.system, at: at(300)))
    #expect(throttle.isDue(.system, at: at(-1)))
}

@Test func throttleImmediateAndClockJumps() {
    var throttle = WidgetReloadThrottle(intervals: [.routines: 60])
    _ = throttle.request([.routines], at: base)
    // A widget tap is never held.
    let r7 = throttle.request([.routines], at: at(1), immediate: true)
    #expect(r7.reload == [.routines])
    // A clock set backwards does not hold the kind until the old time comes round again.
    let r8 = throttle.request([.routines], at: at(-3600))
    #expect(r8.reload == [.routines])
}

@Test func sampleGateAllowsOneSamplePerInterval() {
    var gate = WidgetSampleGate(interval: 15)
    let r9 = gate.take(at: base)
    #expect(r9)
    let r10 = gate.take(at: at(10))
    #expect(!r10)
    let r11 = gate.take(at: at(15))
    #expect(r11)
    let r12 = gate.take(at: at(-100)) // clock went back
    #expect(r12)
}

@Test func widgetCommandFilesAndFreshness() throws {
    let id = UUID()
    let todo = WidgetCommand(action: .toggleTodo(id), issuedAt: base)
    let routine = WidgetCommand(action: .toggleRoutine(.pomodoro), issuedAt: at(1))
    #expect(WidgetCommand.decode(try todo.encoded()) == todo)
    #expect(WidgetCommand.decode(Data(count: WidgetCommand.maxFileBytes + 1)) == nil)
    #expect(todo.fileName < routine.fileName)
    #expect(todo.fileName.hasSuffix("-" + todo.id.uuidString + ".json"))
    // A finished task survives Nova being closed for hours; a timer start does not.
    #expect(todo.isFresh(at: at(3 * 3600)))
    #expect(!routine.isFresh(at: at(3600)))
    #expect(!todo.isFresh(at: at(-120)))
    let pending = WidgetCommand.pending([routine, todo, todo], now: at(60))
    #expect(pending == [todo, routine])
    #expect(WidgetCommand.pending([routine], now: at(600)).isEmpty)
}
