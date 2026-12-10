import Foundation

/// A recurring window in the Mac's current local time, independent of the app language.
public struct RoutineQuietHours: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var startMinute: Int
    public var endMinute: Int
    public init(enabled: Bool = false, startMinute: Int = 22 * 60, endMinute: Int = 8 * 60) {
        self.enabled = enabled; self.startMinute = startMinute; self.endMinute = endMinute
    }
    public func validate() throws {
        guard (0..<1440).contains(startMinute), (0..<1440).contains(endMinute) else { throw RoutineError.invalidDuration }
    }
    public func contains(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        guard enabled, (try? validate()) != nil, date.timeIntervalSince1970.isFinite else { return false }
        let components = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = components.hour, let minute = components.minute else { return false }
        let localMinute = hour * 60 + minute
        if startMinute == endMinute { return true }
        if startMinute < endMinute { return (startMinute..<endMinute).contains(localMinute) }
        return localMinute >= startMinute || localMinute < endMinute
    }
}
