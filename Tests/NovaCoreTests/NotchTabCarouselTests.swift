import Foundation
import Testing
@testable import NovaCore

@Test func notchTabCarouselStepsWithoutWrapping() {
    #expect(NotchTabCarousel(count: 3, activeIndex: 0).index(after: -1) == nil)
    #expect(NotchTabCarousel(count: 3, activeIndex: 0).index(after: 1) == 1)
    #expect(NotchTabCarousel(count: 3, activeIndex: 2).index(after: 1) == nil)
    #expect(NotchTabCarousel(count: 0, activeIndex: 0).index(after: 1) == nil)
    #expect(NotchTabCarousel(count: 5, activeIndex: 9).activeIndex == 4)
}

@Test func notchTabCarouselNumberKeys() {
    let carousel = NotchTabCarousel(count: 4, activeIndex: 0)
    #expect(carousel.index(number: 1) == 0)
    #expect(carousel.index(number: 4) == 3)
    #expect(carousel.index(number: 5) == nil)
    #expect(carousel.index(number: 0) == nil)
    #expect(NotchTabCarousel(count: 12, activeIndex: 0).index(number: 10) == nil)
}

@Test func notchTabStripFitsEveryTabWithoutScrolling() {
    // Default modules (overview + 8) in a 14" header half: every icon visible.
    let typical = NotchTabStripLayout(count: 9, width: 215)
    #expect(!typical.scrolls)
    #expect(typical.slot * 9 <= 215)
    #expect(typical.slot >= NotchTabStripLayout.minSlot)
    // Few tabs never stretch past the max slot.
    #expect(NotchTabStripLayout(count: 3, width: 215).slot == NotchTabStripLayout.maxSlot)
    // Every module on: the row scrolls instead of shrinking icons below the minimum.
    let crowded = NotchTabStripLayout(count: 13, width: 215)
    #expect(crowded.scrolls && crowded.slot == NotchTabStripLayout.minSlot)
    #expect(!NotchTabStripLayout(count: 0, width: .nan).scrolls)
    // The crowded row shifts to keep the active tab in view, clamped at both ends.
    #expect(crowded.shift(activeIndex: 0, count: 13, width: 215) == 0)
    #expect(crowded.shift(activeIndex: 12, count: 13, width: 215) == 13 * 22 - 215)
    let middle = crowded.shift(activeIndex: 6, count: 13, width: 215)
    #expect(middle > 0 && middle < 13 * 22 - 215)
    #expect(typical.shift(activeIndex: 8, count: 9, width: 215) == 0)
}

@Test func notchSwipeTrackerStepsEarlyThenNeedsLongerTravel() {
    var tracker = NotchSwipeTracker()
    tracker.begin()
    #expect(tracker.add(14) == 0)
    #expect(tracker.preview == 0.5)
    #expect(tracker.add(14) == 1)
    #expect(tracker.preview == 0)
    // The second tab in the same stroke needs the longer distance.
    #expect(tracker.add(40) == 0)
    #expect(tracker.add(32) == 1)
    #expect(tracker.steps == 2)
    // Backwards travel and a fresh stroke.
    tracker.begin()
    #expect(tracker.add(-30) == -1)
    #expect(tracker.add(.infinity) == 0)
    tracker.begin()
    #expect(tracker.add(-100) == -1 && tracker.preview == 0)
    #expect(tracker.add(-500) == -1)
}

@Test func notchSwipeTrackerPreviewIsClamped() {
    var tracker = NotchSwipeTracker()
    _ = tracker.add(28)
    _ = tracker.add(-200)
    #expect(tracker.preview == 0)
    _ = tracker.add(-60)
    #expect(tracker.preview < 0 && tracker.preview >= -1)
}

@Test func notchWheelStepperOneTabPerNotchWithCooldown() {
    var wheel = NotchWheelStepper()
    #expect(wheel.step(deviceDelta: -1, at: 10) == 1)
    #expect(wheel.step(deviceDelta: -1, at: 10.05) == 0)
    #expect(wheel.step(deviceDelta: 1, at: 10.2) == -1)
    #expect(wheel.step(deviceDelta: 0.01, at: 11) == 0)
    #expect(wheel.step(deviceDelta: .nan, at: 12) == 0)
}

@Test func notchTabMemoryRestoresWithinWindow() {
    let closed = Date(timeIntervalSince1970: 1_000_000)
    var memory = NotchTabMemory<String>()
    let tabs = ["overview", "music", "prayer", "ai"]
    #expect(memory.tabToOpen(now: closed, windowMinutes: 5, available: tabs, attention: nil) == nil)
    memory.panelClosed(on: "music", at: closed)
    #expect(memory.tabToOpen(now: closed.addingTimeInterval(299), windowMinutes: 5, available: tabs, attention: nil) == "music")
    #expect(memory.tabToOpen(now: closed.addingTimeInterval(301), windowMinutes: 5, available: tabs, attention: nil) == nil)
    #expect(memory.tabToOpen(now: closed.addingTimeInterval(61), windowMinutes: 1, available: tabs, attention: nil) == nil)
    #expect(memory.tabToOpen(now: closed.addingTimeInterval(800), windowMinutes: 15, available: tabs, attention: nil) == "music")
    // "Never", a clock that went backwards, and a tab that was turned off.
    #expect(memory.tabToOpen(now: closed.addingTimeInterval(1), windowMinutes: 0, available: tabs, attention: nil) == nil)
    #expect(memory.tabToOpen(now: closed.addingTimeInterval(-5), windowMinutes: 5, available: tabs, attention: nil) == nil)
    #expect(memory.tabToOpen(now: closed.addingTimeInterval(1), windowMinutes: 5, available: ["overview"], attention: nil) == nil)
}

@Test func notchTabMemoryAttentionWinsAndAutomaticIsNotRemembered() {
    let closed = Date(timeIntervalSince1970: 2_000_000)
    var memory = NotchTabMemory<String>()
    memory.panelClosed(on: "music", at: closed)
    let tabs = ["music", "prayer", "ai"]
    #expect(memory.tabToOpen(now: closed, windowMinutes: 5, available: tabs, attention: "prayer") == "prayer")
    #expect(memory.tabToOpen(now: closed, windowMinutes: 0, available: tabs, attention: "ai") == "ai")
    // An attention tab that is not shown does not block the remembered one.
    #expect(memory.tabToOpen(now: closed, windowMinutes: 5, available: tabs, attention: "clock") == "music")
    // Closing on the automatic tab clears the memory, so the next opening is automatic again.
    memory.panelClosed(on: nil, at: closed.addingTimeInterval(10))
    #expect(memory.tab == nil && memory.closedAt == nil)
    #expect(memory.tabToOpen(now: closed.addingTimeInterval(11), windowMinutes: 5, available: tabs, attention: nil) == nil)
    memory.panelClosed(on: "ai", at: closed)
    memory.forget()
    #expect(memory.tabToOpen(now: closed, windowMinutes: 5, available: tabs, attention: nil) == nil)
}

@Test func notchPreferencesTabMemoryWindow() throws {
    #expect(NotchPreferences().tabMemoryMinutes == 5)
    #expect(NotchPreferences(tabMemoryMinutes: 7).tabMemoryMinutes == 5)
    #expect(NotchPreferences(tabMemoryMinutes: 0).tabMemoryMinutes == 0)
    let old = try JSONDecoder().decode(NotchPreferences.self, from: Data("{}".utf8))
    #expect(old.tabMemoryMinutes == 5)
    var preferences = NotchPreferences()
    preferences.tabMemoryMinutes = 15
    let round = try JSONDecoder().decode(NotchPreferences.self, from: JSONEncoder().encode(preferences))
    #expect(round.tabMemoryMinutes == 15)
    let odd = try JSONDecoder().decode(NotchPreferences.self, from: Data(#"{"tabMemoryMinutes": 999}"#.utf8))
    #expect(odd.tabMemoryMinutes == 5)
}

@Test func notchDockMetricsReserveRoomAndFindTheIcons() {
    #expect(NotchDockMetrics.panelExtra(.header) == 0 && NotchDockMetrics.belowPanel(.header) == 0)
    #expect(NotchDockMetrics.panelExtra(.bottomDock) > NotchDockMetrics.barHeight)
    #expect(NotchDockMetrics.belowPanel(.bottomDock) == 0 && NotchDockMetrics.panelExtra(.floatingDock) == 0)
    // The window keeps room for whichever dock is larger.
    #expect(NotchDockMetrics.envelopeReserve >= NotchDockMetrics.panelExtra(.bottomDock))
    #expect(NotchDockMetrics.envelopeReserve >= NotchDockMetrics.belowPanel(.floatingDock))
    // Plain wheel targets: the header row, or the dock at the bottom of the drawn surface.
    #expect(NotchDockMetrics.isOverTabs(fromTop: 20, drawnHeight: 300, headerHeight: 32, placement: .header))
    #expect(!NotchDockMetrics.isOverTabs(fromTop: 280, drawnHeight: 300, headerHeight: 32, placement: .header))
    #expect(NotchDockMetrics.isOverTabs(fromTop: 280, drawnHeight: 300, headerHeight: 32, placement: .bottomDock))
    #expect(!NotchDockMetrics.isOverTabs(fromTop: 20, drawnHeight: 300, headerHeight: 32, placement: .bottomDock))
    #expect(!NotchDockMetrics.isOverTabs(fromTop: 150, drawnHeight: 300, headerHeight: 32, placement: .floatingDock))
    #expect(NotchDockMetrics.isOverTabs(fromTop: 285, drawnHeight: 300, headerHeight: 32, placement: .floatingDock))
    #expect(!NotchDockMetrics.isOverTabs(fromTop: .nan, drawnHeight: 300, headerHeight: 32, placement: .bottomDock))
    // A revealed overflow row adds a second row below the capsule; the window already reserves it.
    let twoRows = NotchDockMetrics.belowPanel(.floatingDock, overflowRow: true)
    #expect(twoRows == NotchDockMetrics.belowPanel(.floatingDock) + NotchDockMetrics.overflowRowGap + NotchDockMetrics.barHeight)
    #expect(NotchDockMetrics.envelopeReserve >= twoRows + NotchDockMetrics.tooltipReserve)
    #expect(NotchDockMetrics.isOverTabs(fromTop: 300 - 70, drawnHeight: 300, headerHeight: 32, placement: .floatingDock, overflowRow: true))
    #expect(!NotchDockMetrics.isOverTabs(fromTop: 300 - 70, drawnHeight: 300, headerHeight: 32, placement: .floatingDock))
    // Dock slots are roomier than the header's, but crowded docks still fall back to the minimum.
    #expect(NotchTabStripLayout(count: 9, width: 560, maxSlot: NotchTabStripLayout.dockMaxSlot).slot == NotchTabStripLayout.dockMaxSlot)
    #expect(NotchTabStripLayout(count: 13, width: 215, maxSlot: NotchTabStripLayout.dockMaxSlot).scrolls)
}

@Test func floatingDockOverflowKeepsTheFirstEightByOrder() {
    // Up to nine tabs all sit in the capsule.
    for count in [0, 1, 5, 9] {
        let dock = NotchDockOverflow(count: count)
        #expect(!dock.hasOverflow && dock.primary == 0..<count && dock.overflow.isEmpty && dock.capsuleSlots == count)
    }
    // Ten or more: the first eight, the "more" button in the ninth slot, the rest behind it.
    let crowded = NotchDockOverflow(count: 13)
    #expect(crowded.hasOverflow && crowded.primary == 0..<8 && crowded.overflow == 8..<13 && crowded.capsuleSlots == 9)
    #expect(!crowded.isOverflow(7) && crowded.isOverflow(8) && crowded.isOverflow(12) && !crowded.isOverflow(13))
    #expect(NotchDockOverflow(count: 10).overflow == 8..<10)
    #expect(NotchDockOverflow(count: -3).count == 0)
}
