import Foundation
import Testing
import NovaCore

@Test func standbyPageStateSeparatesOffFromWaiting() {
    #expect(StandbyPageState.resolve(enabled: false, hasData: true) == .hidden)
    #expect(StandbyPageState.resolve(enabled: true, hasData: false) == .empty)
    #expect(StandbyPageState.resolve(enabled: true, hasData: true) == .ready)
}

@Test func standbyLayoutsNameTheirDataSource() {
    #expect(StandbyLayout.clockPrayer.dataSource == .prayer)
    #expect(StandbyLayout.prayerScene.dataSource == .prayer)
    #expect(StandbyLayout.weather.dataSource == .weather)
    #expect(StandbyLayout.clock.dataSource == nil)
    #expect(StandbyLayout.stack.dataSource == nil)
}

@Test func standbyVisiblePagesDropOffFeaturesButKeepWaitingOnes() {
    let preferences = StandbyPreferences(playlist: [.clock, .weather, .prayerScene].map { StandbyPage(layout: $0) })
    let pages = preferences.visiblePages { layout in
        switch layout.dataSource {
        case .weather: .hidden
        case .prayer: .empty
        case nil: .ready
        }
    }
    #expect(pages.map(\.layout) == [.clock, .prayerScene])
}

@Test func standbyVisiblePagesFallBackToClockAndHonourRotation() {
    let weatherOnly = StandbyPreferences(playlist: [StandbyPage(layout: .weather)])
    #expect(weatherOnly.visiblePages { _ in .hidden }.map(\.layout) == [.clock])
    let still = StandbyPreferences(playlist: [.weather, .calendar, .clock].map { StandbyPage(layout: $0) }, rotationEnabled: false)
    #expect(still.visiblePages { $0 == .weather ? .hidden : .ready }.map(\.layout) == [.calendar])
}

@Test func standbyNightDurationWrapsPastMidnight() {
    #expect(StandbyPreferences(nightStartMinute: 22 * 60, nightEndMinute: 7 * 60).nightDurationMinutes == 9 * 60)
    #expect(StandbyPreferences(nightStartMinute: 13 * 60, nightEndMinute: 14 * 60 + 30).nightDurationMinutes == 90)
    #expect(StandbyPreferences(nightStartMinute: 600, nightEndMinute: 600).nightDurationMinutes == 0)
}

@Test func standbyShiftedMinuteWrapsBothWays() {
    #expect(StandbyPreferences.shiftedMinute(23 * 60 + 30, by: 30) == 0)
    #expect(StandbyPreferences.shiftedMinute(0, by: -30) == 23 * 60 + 30)
    #expect(StandbyPreferences.shiftedMinute(600, by: 1440) == 600)
}

@Test func standbyStepIndexPicksNearestStep() {
    #expect(StandbyPreferences.stepIndex(of: 30, in: StandbyPreferences.rotationSteps) == 3)
    #expect(StandbyPreferences.stepIndex(of: 7, in: StandbyPreferences.idleSteps) == 3)
    #expect(StandbyPreferences.stepIndex(of: 1000, in: StandbyPreferences.rotationSteps) == StandbyPreferences.rotationSteps.count - 1)
}
