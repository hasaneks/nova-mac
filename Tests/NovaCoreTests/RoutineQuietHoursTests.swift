import Foundation
import Testing
@testable import NovaCore

struct RoutineQuietHoursTests {
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }
    @Test func crossingMidnightHasInclusiveStartExclusiveEnd() {
        let hours = RoutineQuietHours(enabled: true)
        let calendar = calendar("UTC")
        #expect(!hours.contains(date("2026-10-04T21:59:59Z"), calendar: calendar))
        #expect(hours.contains(date("2026-10-04T22:00:00Z"), calendar: calendar))
        #expect(hours.contains(date("2026-10-05T00:00:00Z"), calendar: calendar))
        #expect(hours.contains(date("2026-10-05T07:59:59Z"), calendar: calendar))
        #expect(!hours.contains(date("2026-10-05T08:00:00Z"), calendar: calendar))
    }
    @Test func daytimeDisabledAndWholeDayWindows() {
        let calendar = calendar("UTC")
        let morning = date("2026-10-04T08:00:00Z")
        #expect(!RoutineQuietHours().contains(morning, calendar: calendar))
        #expect(RoutineQuietHours(enabled: true, startMinute: 480, endMinute: 600).contains(morning, calendar: calendar))
        #expect(!RoutineQuietHours(enabled: true, startMinute: 480, endMinute: 600).contains(date("2026-10-04T10:00:00Z"), calendar: calendar))
        #expect(RoutineQuietHours(enabled: true, startMinute: 480, endMinute: 480).contains(morning, calendar: calendar))
    }
    @Test func localTimezoneAndRepeatedDSTHourRemainQuiet() {
        let hours = RoutineQuietHours(enabled: true, startMinute: 60, endMinute: 180)
        let calendar = calendar("America/New_York")
        #expect(hours.contains(date("2026-11-01T05:30:00Z"), calendar: calendar))
        #expect(hours.contains(date("2026-11-01T06:30:00Z"), calendar: calendar))
        #expect(!hours.contains(date("2026-11-01T08:00:00Z"), calendar: calendar))
        #expect(RoutineQuietHours(enabled: true).contains(date("2026-10-04T20:00:00Z"), calendar: self.calendar("Europe/Istanbul")))
    }
    @Test func invalidMinutesDoNotSilenceDelivery() {
        let hours = RoutineQuietHours(enabled: true, startMinute: -1)
        #expect(throws: RoutineError.invalidDuration) { try hours.validate() }
        #expect(!hours.contains(date("2026-10-04T22:00:00Z")))
    }
}
