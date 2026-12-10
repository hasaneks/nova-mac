import Foundation

/// WMO weather interpretation codes as used by Open-Meteo (https://open-meteo.com/en/docs, "WMO Weather interpretation codes").
/// Conditions reuse WeatherKit's raw condition ids so both providers share one string catalog.
public enum OpenMeteoCode {
    public static func condition(_ code: Int) -> String {
        switch code {
        case 0: "clear"
        case 1: "mostlyClear"
        case 2: "partlyCloudy"
        case 3: "cloudy"
        case 45, 48: "foggy"
        case 51, 53, 55: "drizzle"
        case 56, 57: "freezingDrizzle"
        case 61, 63, 80, 81: "rain"
        case 65, 82: "heavyRain"
        case 66, 67: "freezingRain"
        case 71, 73, 85: "snow"
        case 75, 86: "heavySnow"
        case 77: "flurries"
        case 95, 96, 99: "thunderstorms"
        default: "unknown"
        }
    }

    public static func symbol(_ code: Int, isDay: Bool) -> String {
        switch code {
        case 0, 1: isDay ? "sun.max.fill" : "moon.stars.fill"
        case 2: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51, 53, 55: "cloud.drizzle.fill"
        case 56, 57, 66, 67: "cloud.sleet.fill"
        case 61, 63: "cloud.rain.fill"
        case 80, 81: isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case 65, 82: "cloud.heavyrain.fill"
        case 71, 73, 75, 85, 86: "cloud.snow.fill"
        case 77: "snowflake"
        case 95: "cloud.bolt.rain.fill"
        case 96, 99: "cloud.bolt.fill"
        default: "cloud.fill"
        }
    }
}

public enum OpenMeteoError: Error, Equatable { case invalidResponse, invalidHTTP, invalidLocation }

/// Decodes a `/v1/forecast` response requested with `timeformat=unixtime`.
public enum OpenMeteoParser {
    private struct Response: Decodable {
        let current: Current
        let hourly: Hourly?
        let daily: Daily?
    }
    private struct Current: Decodable {
        let time: Double
        let temperature_2m: Double
        let apparent_temperature: Double
        let relative_humidity_2m: Double
        let wind_speed_10m: Double
        let weather_code: Int
        let is_day: Int
    }
    private struct Hourly: Decodable {
        let time: [Double]
        let temperature_2m: [Double?]
        let precipitation_probability: [Double?]?
        let weather_code: [Int?]
        let is_day: [Int?]?
    }
    private struct Daily: Decodable {
        let time: [Double]
        let weather_code: [Int?]
        let temperature_2m_max: [Double?]
        let temperature_2m_min: [Double?]
        let sunrise: [Double?]?
        let sunset: [Double?]?
        let precipitation_probability_max: [Double?]?
    }

    public static let attributionURL = URL(string: "https://open-meteo.com/")!

    /// - Parameters:
    ///   - latitude/longitude: the requested coordinates; the snapshot keeps them (the API snaps to its grid).
    ///   - fetchedAt: lifetime anchor; Open-Meteo does not publish an expiry, so the snapshot lives one hour.
    public static func parse(_ data: Data, latitude: Double, longitude: Double, fetchedAt: Date = Date()) throws -> WeatherSnapshot {
        let response: Response
        do { response = try JSONDecoder().decode(Response.self, from: data) } catch { throw OpenMeteoError.invalidResponse }
        let current = response.current
        let isDay = current.is_day == 1
        let date = Date(timeIntervalSince1970: current.time)
        var hours: [WeatherHourSnapshot] = []
        if let hourly = response.hourly {
            for index in hourly.time.indices.prefix(24) {
                guard index < hourly.temperature_2m.count, let temperature = hourly.temperature_2m[index],
                      index < hourly.weather_code.count, let code = hourly.weather_code[index] else { continue }
                let day = hourly.is_day.flatMap { index < $0.count ? $0[index] : nil }.map { $0 == 1 } ?? isDay
                let chance = hourly.precipitation_probability.flatMap { index < $0.count ? $0[index] : nil } ?? 0
                hours.append(WeatherHourSnapshot(date: Date(timeIntervalSince1970: hourly.time[index]), temperatureCelsius: temperature,
                                                 precipitationChance: min(1, max(0, chance / 100)),
                                                 symbolName: OpenMeteoCode.symbol(code, isDay: day),
                                                 condition: OpenMeteoCode.condition(code), isDay: day))
            }
        }
        var days: [WeatherDaySnapshot] = []
        if let daily = response.daily {
            for index in daily.time.indices.prefix(16) {
                guard index < daily.weather_code.count, let code = daily.weather_code[index],
                      index < daily.temperature_2m_max.count, let high = daily.temperature_2m_max[index],
                      index < daily.temperature_2m_min.count, let low = daily.temperature_2m_min[index] else { continue }
                func value(_ array: [Double?]?) -> Double? { array.flatMap { index < $0.count ? $0[index] : nil } }
                days.append(WeatherDaySnapshot(date: Date(timeIntervalSince1970: daily.time[index]),
                                               highCelsius: max(high, low), lowCelsius: min(high, low),
                                               precipitationChance: value(daily.precipitation_probability_max).map { min(1, max(0, $0 / 100)) },
                                               condition: OpenMeteoCode.condition(code), symbolName: OpenMeteoCode.symbol(code, isDay: true),
                                               sunrise: value(daily.sunrise).map(Date.init(timeIntervalSince1970:)),
                                               sunset: value(daily.sunset).map(Date.init(timeIntervalSince1970:))))
            }
        }
        // Sun times of the forecast day containing the current reading.
        let today = days.last { $0.date <= date } ?? days.first
        let snapshot = WeatherSnapshot(
            date: date, expiresAt: max(date, fetchedAt).addingTimeInterval(3600), latitude: latitude, longitude: longitude,
            temperatureCelsius: current.temperature_2m, apparentTemperatureCelsius: current.apparent_temperature,
            humidity: min(1, max(0, current.relative_humidity_2m / 100)), windKilometersPerHour: current.wind_speed_10m,
            condition: OpenMeteoCode.condition(current.weather_code), symbolName: OpenMeteoCode.symbol(current.weather_code, isDay: isDay),
            hours: hours, attributionMarkLightURL: nil, attributionMarkDarkURL: nil, attributionLegalURL: attributionURL,
            source: .openMeteo, daily: days, sunrise: today?.sunrise, sunset: today?.sunset, isDay: isDay)
        do { try snapshot.validate() } catch { throw OpenMeteoError.invalidResponse }
        return snapshot
    }
}

/// API reference: https://open-meteo.com/en/docs (forecast endpoint, no key, CC BY 4.0 data).
public actor OpenMeteoClient {
    private let transport: HTTPTransport
    public init(transport: @escaping HTTPTransport = HTTPClient.live) { self.transport = transport }

    public static func request(latitude: Double, longitude: Double) throws -> URLRequest {
        guard latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude), (-180...180).contains(longitude) else {
            throw OpenMeteoError.invalidLocation
        }
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            .init(name: "latitude", value: String(format: "%.4f", latitude)),
            .init(name: "longitude", value: String(format: "%.4f", longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code,is_day"),
            .init(name: "hourly", value: "temperature_2m,precipitation_probability,weather_code,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,precipitation_probability_max"),
            .init(name: "forecast_hours", value: "24"),
            .init(name: "forecast_days", value: "7"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime")
        ]
        guard let url = components.url else { throw OpenMeteoError.invalidLocation }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public func fetch(latitude: Double, longitude: Double) async throws -> WeatherSnapshot {
        let request = try Self.request(latitude: latitude, longitude: longitude)
        try Task.checkCancellation()
        let response = try await transport(request)
        try Task.checkCancellation()
        guard (200...299).contains(response.statusCode), response.url.scheme == "https", response.url.host == "api.open-meteo.com",
              response.data.count <= 1_000_000 else { throw OpenMeteoError.invalidHTTP }
        return try OpenMeteoParser.parse(response.data, latitude: latitude, longitude: longitude)
    }
}
