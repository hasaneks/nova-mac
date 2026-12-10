import Foundation

/// Where a snapshot came from; decides which attribution the widget shows. Older caches carry no value and mean WeatherKit.
public enum WeatherSource: String, Codable, Equatable, Sendable { case weatherKit, openMeteo }

public struct WeatherHourSnapshot: Codable, Equatable, Identifiable, Sendable {
    public var id: Date { date }
    public let date: Date
    public let temperatureCelsius: Double
    public let precipitationChance: Double
    public let symbolName: String
    /// Optional fields added with Open-Meteo; absent in older caches.
    public let condition: String?
    public let isDay: Bool?
    public init(date: Date, temperatureCelsius: Double, precipitationChance: Double, symbolName: String,
                condition: String? = nil, isDay: Bool? = nil) {
        self.date = date; self.temperatureCelsius = temperatureCelsius
        self.precipitationChance = precipitationChance; self.symbolName = symbolName
        self.condition = condition; self.isDay = isDay
    }
}

/// One forecast day. `date` is the location's local midnight as an absolute instant.
public struct WeatherDaySnapshot: Codable, Equatable, Identifiable, Sendable {
    public var id: Date { date }
    public let date: Date
    public let highCelsius: Double
    public let lowCelsius: Double
    public let precipitationChance: Double?
    public let condition: String
    public let symbolName: String
    public let sunrise: Date?
    public let sunset: Date?
    public init(date: Date, highCelsius: Double, lowCelsius: Double, precipitationChance: Double?, condition: String,
                symbolName: String, sunrise: Date?, sunset: Date?) {
        self.date = date; self.highCelsius = highCelsius; self.lowCelsius = lowCelsius
        self.precipitationChance = precipitationChance; self.condition = condition; self.symbolName = symbolName
        self.sunrise = sunrise; self.sunset = sunset
    }
}

public struct WeatherSnapshot: Codable, Equatable, Sendable {
    public let date: Date
    public let expiresAt: Date
    public let latitude: Double
    public let longitude: Double
    public let temperatureCelsius: Double
    public let apparentTemperatureCelsius: Double
    public let humidity: Double
    public let windKilometersPerHour: Double
    public let condition: String
    public let symbolName: String
    public let hours: [WeatherHourSnapshot]
    /// WeatherKit marks and legal page; Open-Meteo snapshots carry only the provider page as `attributionLegalURL`.
    public let attributionMarkLightURL: URL?
    public let attributionMarkDarkURL: URL?
    public let attributionLegalURL: URL?
    public let source: WeatherSource?
    public let daily: [WeatherDaySnapshot]?
    public let sunrise: Date?
    public let sunset: Date?
    public let isDay: Bool?

    public var resolvedSource: WeatherSource { source ?? .weatherKit }

    public init(date: Date, expiresAt: Date, latitude: Double, longitude: Double, temperatureCelsius: Double,
                apparentTemperatureCelsius: Double, humidity: Double, windKilometersPerHour: Double, condition: String,
                symbolName: String, hours: [WeatherHourSnapshot], attributionMarkLightURL: URL?, attributionMarkDarkURL: URL?,
                attributionLegalURL: URL?, source: WeatherSource? = nil, daily: [WeatherDaySnapshot]? = nil,
                sunrise: Date? = nil, sunset: Date? = nil, isDay: Bool? = nil) {
        self.date = date; self.expiresAt = expiresAt; self.latitude = latitude; self.longitude = longitude
        self.temperatureCelsius = temperatureCelsius; self.apparentTemperatureCelsius = apparentTemperatureCelsius
        self.humidity = humidity; self.windKilometersPerHour = windKilometersPerHour
        self.condition = condition; self.symbolName = symbolName; self.hours = hours
        self.attributionMarkLightURL = attributionMarkLightURL; self.attributionMarkDarkURL = attributionMarkDarkURL
        self.attributionLegalURL = attributionLegalURL; self.source = source; self.daily = daily
        self.sunrise = sunrise; self.sunset = sunset; self.isDay = isDay
    }

    public func validate() throws {
        guard date.timeIntervalSince1970.isFinite, expiresAt.timeIntervalSince1970.isFinite, expiresAt > date,
              latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude), (-180...180).contains(longitude),
              [temperatureCelsius, apparentTemperatureCelsius, humidity, windKilometersPerHour].allSatisfy(\.isFinite),
              (-150...100).contains(temperatureCelsius), (-200...150).contains(apparentTemperatureCelsius),
              (0...1).contains(humidity), (0...600).contains(windKilometersPerHour),
              condition.count < 80, symbolName.count < 100, hours.count <= 24 else { throw DocumentError.invalid }
        for hour in hours {
            guard hour.temperatureCelsius.isFinite, (-150.0...100.0).contains(hour.temperatureCelsius),
                  hour.precipitationChance.isFinite, (0.0...1.0).contains(hour.precipitationChance),
                  hour.date.timeIntervalSince1970.isFinite, hour.symbolName.count < 100,
                  (hour.condition?.count ?? 0) < 80 else { throw DocumentError.invalid }
        }
        if let daily {
            guard daily.count <= 16 else { throw DocumentError.invalid }
            for day in daily {
                guard day.date.timeIntervalSince1970.isFinite, day.highCelsius.isFinite, day.lowCelsius.isFinite,
                      (-150.0...100.0).contains(day.highCelsius), (-150.0...100.0).contains(day.lowCelsius),
                      day.lowCelsius <= day.highCelsius, day.condition.count < 80, day.symbolName.count < 100,
                      day.precipitationChance.map({ $0.isFinite && (0.0...1.0).contains($0) }) ?? true,
                      Self.ordered(day.sunrise, day.sunset) else { throw DocumentError.invalid }
            }
        }
        guard Self.ordered(sunrise, sunset) else { throw DocumentError.invalid }
        switch resolvedSource {
        case .weatherKit:
            for url in [attributionMarkLightURL, attributionMarkDarkURL, attributionLegalURL] {
                guard let url, Self.trusted(url, host: "apple.com") else { throw DocumentError.invalid }
            }
        case .openMeteo:
            guard attributionMarkLightURL == nil, attributionMarkDarkURL == nil,
                  attributionLegalURL.map({ Self.trusted($0, host: "open-meteo.com") }) ?? true else { throw DocumentError.invalid }
        }
    }

    private static func trusted(_ url: URL, host expected: String) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, let host = url.host else { return false }
        return host == expected || host.hasSuffix("." + expected)
    }
    private static func ordered(_ sunrise: Date?, _ sunset: Date?) -> Bool {
        if let sunrise, !sunrise.timeIntervalSince1970.isFinite { return false }
        if let sunset, !sunset.timeIntervalSince1970.isFinite { return false }
        if let sunrise, let sunset { return sunrise < sunset }
        return true
    }
}

/// Background scene a weather widget draws; derived from the provider's condition id (WeatherKit raw values).
public enum WeatherSceneKind: String, Equatable, Sendable, CaseIterable {
    case clear, partlyCloudy, cloudy, fog, drizzle, rain, heavyRain, thunderstorm, snow

    public init(condition: String) {
        switch condition {
        case "clear", "mostlyClear", "hot", "frigid", "breezy", "windy": self = .clear
        case "partlyCloudy", "sunShowers", "sunFlurries": self = .partlyCloudy
        case "cloudy", "mostlyCloudy", "smoky", "blowingDust": self = .cloudy
        case "foggy", "haze": self = .fog
        case "drizzle", "freezingDrizzle": self = .drizzle
        case "rain", "freezingRain", "sleet", "wintryMix": self = .rain
        case "heavyRain", "hail": self = .heavyRain
        case "thunderstorms", "isolatedThunderstorms", "scatteredThunderstorms", "strongStorms", "tropicalStorm", "hurricane":
            self = .thunderstorm
        case "snow", "heavySnow", "flurries", "blowingSnow", "blizzard": self = .snow
        default: self = .cloudy
        }
    }

    /// The sun, moon and stars show through only on mostly clear skies.
    public var clearSky: Bool { self == .clear || self == .partlyCloudy }
}

extension WeatherSnapshot {
    /// Day or night at `now`: forecast sun times first, then the provider's flag, then the symbol.
    public func isDaytime(at now: Date) -> Bool {
        if let times = sunTimes(around: now) { return now >= times.sunrise && now < times.sunset }
        if let isDay { return isDay }
        return !symbolName.contains("moon")
    }

    /// Sunrise/sunset of the forecast day closest to `now`.
    public func sunTimes(around now: Date) -> SkyPhase.Times? {
        var candidates: [(Date, Date)] = (daily ?? []).compactMap { day in
            guard let sunrise = day.sunrise, let sunset = day.sunset else { return nil }
            return (sunrise, sunset)
        }
        if let sunrise, let sunset { candidates.append((sunrise, sunset)) }
        let best = candidates.min { lhs, rhs in
            abs(lhs.0.addingTimeInterval(lhs.1.timeIntervalSince(lhs.0) / 2).timeIntervalSince(now))
                < abs(rhs.0.addingTimeInterval(rhs.1.timeIntervalSince(rhs.0) / 2).timeIntervalSince(now))
        }
        guard let best, best.0 < best.1 else { return nil }
        return SkyPhase.Times(sunrise: best.0, sunset: best.1)
    }

    /// Sky phase for drawing: real sun times when known, otherwise plain day or night.
    public func skyPhase(at now: Date) -> SkyPhase {
        if let times = sunTimes(around: now) { return SkyPhase.at(now, times: times) }
        return isDaytime(at: now) ? .day : .night
    }
}
