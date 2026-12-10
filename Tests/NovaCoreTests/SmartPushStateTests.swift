import Foundation
import Testing
@testable import NovaCore

@Test func pushChannelBacksOffWhileItKeepsDropping() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    var push = SmartPushState()
    #expect(push.canStart(now: now) && !push.live)
    // Never came up: 10 s, 20 s, 40 s … up to 5 minutes.
    var waits: [TimeInterval] = []
    for _ in 0..<7 {
        push.ended(failure: .unreachable, now: now)
        waits.append(push.nextAttempt!.timeIntervalSince(now))
    }
    #expect(waits == [10, 20, 40, 80, 160, 300, 300])
    #expect(!push.canStart(now: now.addingTimeInterval(299)) && push.canStart(now: now.addingTimeInterval(300)))
}

@Test func pushChannelThatCameUpStartsTheBackoffOver() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    var push = SmartPushState()
    push.ended(failure: nil, now: now)
    push.ended(failure: nil, now: now)
    push.connected()
    #expect(push.live && push.attempts == 0 && push.canStart(now: now))
    // While live the store does not poll.
    #expect(SmartPollSchedule.pollInterval(pushLive: push.live, failures: 0, base: 10) == nil)
    push.ended(failure: nil, now: now)
    #expect(!push.live && push.nextAttempt == now.addingTimeInterval(10))
    #expect(SmartPollSchedule.pollInterval(pushLive: push.live, failures: 0, base: 10) == 10)
}

@Test func pushChannelClosedByNovaReopensWithoutWaiting() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    var push = SmartPushState()
    push.connected()
    // Sleep or no surface left: no backoff is owed.
    push.stopped()
    #expect(!push.live && push.canStart(now: now))
    // A backoff earned before the Mac slept is dropped at the wake.
    push.ended(failure: .unreachable, now: now)
    push.ended(failure: .unreachable, now: now)
    #expect(!push.canStart(now: now))
    push.resumed()
    #expect(push.canStart(now: now) && push.attempts == 2)
}

@Test func pushChannelStaysShutAfterARefusedSecret() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    var push = SmartPushState()
    push.connected()
    push.ended(failure: .invalidCredentials, now: now)
    #expect(push.refused && !push.live)
    #expect(!push.canStart(now: now.addingTimeInterval(3_600)))
    push.resumed()
    #expect(!push.canStart(now: now))
    // A new secret or address resets the connection's state.
    #expect(SmartPushState().canStart(now: now))
}
