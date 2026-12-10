import Foundation
import Testing
import NovaCore

private struct Item: MomentQueueItem, Equatable {
    let id = UUID()
    var slot: String
    var priority: Int
    var label: String
    init(_ slot: String, _ priority: Int = 2, _ label: String = "") {
        self.slot = slot; self.priority = priority; self.label = label
    }
}

@Test func momentQueueReplacesOnlyTheSameSlot() {
    var queue = MomentQueueState<Item>()
    let approvalA = Item("ai:A", 2, "approval")
    queue.enqueue(approvalA)
    // Agent B finishing does not wipe agent A's approval; it waits its turn.
    queue.enqueue(Item("ai:B", 2, "done"))
    #expect(queue.current == approvalA)
    #expect(queue.pending.map(\.slot) == ["ai:B"])
    // A newer moment for A replaces A in place.
    let doneA = Item("ai:A", 2, "done")
    queue.enqueue(doneA)
    #expect(queue.current == doneA)
    #expect(queue.pending.map(\.slot) == ["ai:B"])
    // A newer pending moment for B replaces the pending one.
    queue.enqueue(Item("ai:B", 2, "failed"))
    #expect(queue.pending.map(\.label) == ["failed"])
}

@Test func momentQueueInterruptsByPriorityAndResumes() {
    var queue = MomentQueueState<Item>()
    let routine = Item("routine:eye", 2)
    queue.enqueue(routine)
    let hud = Item("hud", 4)
    queue.enqueue(hud)
    #expect(queue.current == hud)
    #expect(queue.pending == [routine])
    queue.enqueue(Item("device:Mouse", 1))
    #expect(queue.pending.map(\.slot) == ["routine:eye", "device:Mouse"])
    queue.advance()
    #expect(queue.current == routine)
    queue.advance()
    #expect(queue.current?.slot == "device:Mouse")
    queue.advance()
    #expect(queue.current == nil)
}

@Test func momentQueueWithdrawsStaleMomentsImmediately() {
    var queue = MomentQueueState<Item>()
    queue.enqueue(Item("routine:water", 2))
    queue.enqueue(Item("health:x", 3))
    queue.enqueue(Item("prayer", 1))
    // A recovered endpoint's visible notice yields at once to the next moment.
    queue.removeAll { $0.slot == "health:x" }
    #expect(queue.current?.slot == "routine:water")
    // A snoozed routine's notice no longer holds the slot.
    queue.removeAll { $0.slot == "routine:water" }
    #expect(queue.current?.slot == "prayer")
    // Removing a pending moment leaves the visible one alone.
    queue.enqueue(Item("ai:A", 0))
    queue.removeAll { $0.slot == "ai:A" }
    #expect(queue.current?.slot == "prayer")
    #expect(queue.pending.isEmpty)
    queue.removeAll()
    #expect(queue.current == nil)
}

@Test func momentCountdownStopsWhileHeld() {
    var countdown = MomentCountdown(duration: 6, now: 100, held: false)
    #expect(countdown.remaining(at: 102) == 4)
    // The panel opens: the strip keeps the moment, its time stops.
    countdown.hold(at: 102)
    #expect(countdown.isHeld)
    #expect(countdown.remaining(at: 500) == 4)
    countdown.hold(at: 600)
    #expect(countdown.remaining(at: 700) == 4)
    // The panel closes: the moment continues with what was left.
    countdown.release(at: 700)
    #expect(countdown.remaining(at: 703) == 1)
    #expect(countdown.remaining(at: 710) == 0)
}

@Test func momentCountdownArrivingUnderOpenPanelWaits() {
    var countdown = MomentCountdown(duration: 3, now: 10, held: true)
    #expect(countdown.remaining(at: 60) == 3)
    countdown.release(at: 60)
    countdown.release(at: 61)
    #expect(countdown.remaining(at: 62) == 1)
}

@Test func notchPanelFrameToleratesRounding() {
    let target = CGRect(x: 412.25, y: 640, width: 772, height: 372)
    #expect(NotchPanelFrame.same(target, CGRect(x: 412, y: 640, width: 772, height: 372)))
    #expect(NotchPanelFrame.same(target, target.offsetBy(dx: 0.5, dy: -0.5)))
    #expect(!NotchPanelFrame.same(target, target.offsetBy(dx: 2, dy: 0)))
    #expect(!NotchPanelFrame.same(target, CGRect(x: 412.25, y: 640, width: 800, height: 372)))
}
