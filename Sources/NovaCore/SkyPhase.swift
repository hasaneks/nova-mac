import Foundation

/// Part of the day for drawing a sky, derived from the location's own sun times
/// (prayer times or forecast sunrise/sunset). Pure and time-zone free: all inputs are absolute dates.
public enum SkyPhase: String, Equatable, Sendable, CaseIterable {
    case night, dawn, morning, day, golden, sunset, dusk

    public struct Times: Equatable, Sendable {
        /// First light (fajr) and last light (isha); when unknown, sunrise − 75 min and sunset + 75 min.
        public var dawn: Date
        public var sunrise: Date
        public var sunset: Date
        public var dusk: Date
        public init(dawn: Date? = nil, sunrise: Date, sunset: Date, dusk: Date? = nil) {
            self.sunrise = sunrise; self.sunset = sunset
            self.dawn = dawn ?? sunrise.addingTimeInterval(-75 * 60)
            self.dusk = dusk ?? sunset.addingTimeInterval(75 * 60)
        }
    }

    public static func at(_ now: Date, times: Times) -> SkyPhase {
        if now < times.dawn || now >= times.dusk { return .night }
        if now < times.sunrise { return .dawn }
        if now < times.sunrise.addingTimeInterval(90 * 60) { return .morning }
        if now < times.sunset.addingTimeInterval(-90 * 60) { return .day }
        if now < times.sunset.addingTimeInterval(-20 * 60) { return .golden }
        if now < times.sunset.addingTimeInterval(20 * 60) { return .sunset }
        return .dusk
    }

    /// Sun position along its arc, 0 at sunrise and 1 at sunset; nil while the sun is down.
    public static func sunProgress(_ now: Date, times: Times) -> Double? {
        let span = times.sunset.timeIntervalSince(times.sunrise)
        guard span > 0, now >= times.sunrise, now <= times.sunset else { return nil }
        return now.timeIntervalSince(times.sunrise) / span
    }

    /// Fraction of the synodic month: 0 new moon, 0.5 full moon. Reference new moon 2000-01-06 18:14 UTC.
    public static func moonPhase(at date: Date) -> Double {
        let synodic = 29.530588853 * 86_400
        let reference = Date(timeIntervalSince1970: 947_182_440)
        let cycles = date.timeIntervalSince(reference) / synodic
        let fraction = cycles - cycles.rounded(.down)
        return fraction.isFinite ? fraction : 0
    }
}
