import Foundation

public enum ClockFormat: String, Codable, CaseIterable, Sendable { case system, h12, h24 }
public enum ClockTypography: String, Codable, CaseIterable, Sendable { case standard, rounded, monospaced }
public enum ClockWeight: String, Codable, CaseIterable, Sendable { case light, regular, semibold }
public enum ClockPreferencesError: Error, Equatable, Sendable { case invalidTimeZone, invalidScale, invalidWorldZones }

public struct ClockPreferences: Codable, Equatable, Sendable {
    public var format: ClockFormat
    public var timezoneIdentifier: String?
    public var showDate: Bool
    /// Nil inherits the document's global seconds setting.
    public var showSeconds: Bool?
    public var typography: ClockTypography
    public var weight: ClockWeight
    public var sizeScale: Double
    /// Extra cities for the world style, as time zone identifiers (at most `maxWorldZones`).
    public var worldZones: [String]
    public static let defaultWorldZones = ["Europe/London", "America/New_York", "Asia/Tokyo"]
    public static let maxWorldZones = 4

    public init(format: ClockFormat = .system, timezoneIdentifier: String? = nil, showDate: Bool = true,
                showSeconds: Bool? = nil, typography: ClockTypography = .standard,
                weight: ClockWeight = .regular, sizeScale: Double = 1, worldZones: [String] = ClockPreferences.defaultWorldZones) {
        self.format = format; self.timezoneIdentifier = timezoneIdentifier; self.showDate = showDate
        self.showSeconds = showSeconds; self.typography = typography; self.weight = weight; self.sizeScale = sizeScale
        self.worldZones = worldZones
    }
    private enum CodingKeys: String, CodingKey { case format, timezoneIdentifier, showDate, showSeconds, typography, weight, sizeScale, worldZones }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = c.contains(.format) ? try c.decode(ClockFormat.self, forKey: .format) : .system
        timezoneIdentifier = try c.decodeIfPresent(String.self, forKey: .timezoneIdentifier)
        showDate = c.contains(.showDate) ? try c.decode(Bool.self, forKey: .showDate) : true
        showSeconds = try c.decodeIfPresent(Bool.self, forKey: .showSeconds)
        typography = c.contains(.typography) ? try c.decode(ClockTypography.self, forKey: .typography) : .standard
        weight = c.contains(.weight) ? try c.decode(ClockWeight.self, forKey: .weight) : .regular
        sizeScale = c.contains(.sizeScale) ? try c.decode(Double.self, forKey: .sizeScale) : 1
        worldZones = try c.decodeIfPresent([String].self, forKey: .worldZones) ?? Self.defaultWorldZones
        try validate()
    }
    public func validate() throws {
        if let identifier = timezoneIdentifier {
            guard !identifier.isEmpty, identifier.utf8.count <= 256,
                  !identifier.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  TimeZone(identifier: identifier) != nil else { throw ClockPreferencesError.invalidTimeZone }
        }
        guard sizeScale.isFinite, (0.7...1.5).contains(sizeScale) else { throw ClockPreferencesError.invalidScale }
        guard worldZones.count <= Self.maxWorldZones, Set(worldZones).count == worldZones.count,
              worldZones.allSatisfy({ $0.utf8.count <= 256 && TimeZone(identifier: $0) != nil }) else {
            throw ClockPreferencesError.invalidWorldZones
        }
    }
    public func resolvedTimeZone(deviceTimeZone: TimeZone) -> TimeZone {
        timezoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? deviceTimeZone
    }
    public func showsSeconds(defaultShowSeconds: Bool) -> Bool { showSeconds ?? defaultShowSeconds }

    /// Locale controls language and number symbols; it never selects the time zone.
    public func time(date: Date, locale: Locale, deviceTimeZone: TimeZone, defaultShowSeconds: Bool) -> String {
        let zone = resolvedTimeZone(deviceTimeZone: deviceTimeZone)
        let seconds = showsSeconds(defaultShowSeconds: defaultShowSeconds)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        switch format {
        case .system:
            let style = Date.FormatStyle(date: .omitted, time: seconds ? .standard : .shortened,
                                         locale: locale, calendar: calendar, timeZone: zone)
            return date.formatted(style)
        case .h24:
            let format: Date.FormatString = seconds
                ? "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)"
                : "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)"
            return date.formatted(Date.VerbatimFormatStyle(format: format, locale: locale, timeZone: zone, calendar: calendar))
        case .h12:
            let format: Date.FormatString = seconds
                ? "\(hour: .defaultDigits(clock: .twelveHour, hourCycle: .oneBased)):\(minute: .twoDigits):\(second: .twoDigits) \(dayPeriod: .standard(.abbreviated))"
                : "\(hour: .defaultDigits(clock: .twelveHour, hourCycle: .oneBased)):\(minute: .twoDigits) \(dayPeriod: .standard(.abbreviated))"
            return date.formatted(Date.VerbatimFormatStyle(format: format, locale: locale, timeZone: zone, calendar: calendar))
        }
    }
    public func date(date: Date, locale: Locale, deviceTimeZone: TimeZone) -> String {
        guard showDate else { return "" }
        let zone = resolvedTimeZone(deviceTimeZone: deviceTimeZone)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted,
                                               locale: locale, calendar: calendar, timeZone: zone))
    }
}

/// Which clock settings a style actually draws, so the inspector only offers controls that change something.
public struct ClockStyleCapabilities: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let seconds = ClockStyleCapabilities(rawValue: 1 << 0)
    public static let typography = ClockStyleCapabilities(rawValue: 1 << 1)
    public static let weight = ClockStyleCapabilities(rawValue: 1 << 2)
    public static let size = ClockStyleCapabilities(rawValue: 1 << 3)
    public static let date = ClockStyleCapabilities(rawValue: 1 << 4)
    public static let hourFormat = ClockStyleCapabilities(rawValue: 1 << 5)
    public static let timeZone = ClockStyleCapabilities(rawValue: 1 << 6)
    public static let worldZones = ClockStyleCapabilities(rawValue: 1 << 7)

    public static func of(style: String) -> ClockStyleCapabilities {
        switch style {
        case "swiss", "minimal": [.seconds, .date, .hourFormat, .timeZone]
        case "flip": [.seconds, .date, .hourFormat, .timeZone]
        case "words": [.date, .timeZone]
        case "world": [.hourFormat, .worldZones]
        default: [.seconds, .typography, .weight, .size, .date, .hourFormat, .timeZone]
        }
    }
}
