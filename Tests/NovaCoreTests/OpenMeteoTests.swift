import Foundation
import Testing
import NovaCore

/// Trimmed shape of a real `/v1/forecast` response (Bursa, unixtime), with one null hourly value.
private let fixture = """
{"latitude":40.212605,"longitude":29.01397,"utc_offset_seconds":10800,"timezone":"Europe/Istanbul",
 "current":{"time":1792314900,"interval":900,"temperature_2m":14.6,"apparent_temperature":11.8,
  "relative_humidity_2m":55,"wind_speed_10m":12.0,"weather_code":3,"is_day":1},
 "hourly":{"time":[1792314000,1792317600,1792321200,1792324800],
  "temperature_2m":[14.4,15.1,null,13.2],"precipitation_probability":[0,10,20,null],
  "weather_code":[3,61,61,0],"is_day":[1,1,1,0]},
 "daily":{"time":[1792270800,1792357200,1792443600],"weather_code":[61,2,95],
  "temperature_2m_max":[15.2,16.9,19.7],"temperature_2m_min":[10.3,8.3,8.8],
  "sunrise":[1792297057,1792383522,1792469987],"sunset":[1792336804,1792423115,1792509428],
  "precipitation_probability_max":[100,3,null]}}
"""

private func parse(_ text: String = fixture) throws -> WeatherSnapshot {
    try OpenMeteoParser.parse(Data(text.utf8), latitude: 40.19, longitude: 29.06, fetchedAt: Date(timeIntervalSince1970: 1792315000))
}

@Test func openMeteoDecodesCurrentHourlyAndDaily() throws {
    let snapshot = try parse()
    #expect(snapshot.source == .openMeteo)
    #expect(snapshot.latitude == 40.19 && snapshot.longitude == 29.06)
    #expect(snapshot.temperatureCelsius == 14.6 && snapshot.apparentTemperatureCelsius == 11.8)
    #expect(snapshot.humidity == 0.55 && snapshot.windKilometersPerHour == 12)
    #expect(snapshot.condition == "cloudy" && snapshot.symbolName == "cloud.fill")
    #expect(snapshot.isDay == true)
    #expect(snapshot.date == Date(timeIntervalSince1970: 1792314900))
    #expect(snapshot.expiresAt == Date(timeIntervalSince1970: 1792315000 + 3600))
    // The null temperature hour is dropped; a null chance reads as zero.
    #expect(snapshot.hours.count == 3)
    #expect(snapshot.hours[1].precipitationChance == 0.1 && snapshot.hours[1].condition == "rain")
    #expect(snapshot.hours[2].isDay == false && snapshot.hours[2].symbolName == "moon.stars.fill")
    #expect(snapshot.hours[2].precipitationChance == 0)
    let daily = try #require(snapshot.daily)
    #expect(daily.count == 3)
    #expect(daily[0].highCelsius == 15.2 && daily[0].lowCelsius == 10.3 && daily[0].precipitationChance == 1)
    #expect(daily[2].condition == "thunderstorms" && daily[2].precipitationChance == nil)
    #expect(snapshot.sunrise == Date(timeIntervalSince1970: 1792297057))
    #expect(snapshot.sunset == Date(timeIntervalSince1970: 1792336804))
    #expect(snapshot.attributionLegalURL?.host == "open-meteo.com")
    #expect(snapshot.attributionMarkLightURL == nil)
    try snapshot.validate()
}

@Test func openMeteoRejectsMalformedAndOutOfRangeResponses() {
    #expect(throws: OpenMeteoError.self) { try parse("{}") }
    #expect(throws: OpenMeteoError.self) { try parse("not json") }
    #expect(throws: OpenMeteoError.self) {
        try parse(fixture.replacingOccurrences(of: "\"temperature_2m\":14.6", with: "\"temperature_2m\":914.6"))
    }
    #expect(throws: OpenMeteoError.self) {
        try parse(fixture.replacingOccurrences(of: "\"wind_speed_10m\":12.0", with: "\"wind_speed_10m\":null"))
    }
}

@Test func openMeteoWMOCodesMapToSharedConditions() {
    let expected: [Int: String] = [0: "clear", 1: "mostlyClear", 2: "partlyCloudy", 3: "cloudy", 45: "foggy", 48: "foggy",
        51: "drizzle", 55: "drizzle", 56: "freezingDrizzle", 61: "rain", 65: "heavyRain", 66: "freezingRain", 71: "snow",
        75: "heavySnow", 77: "flurries", 80: "rain", 82: "heavyRain", 85: "snow", 86: "heavySnow", 95: "thunderstorms",
        96: "thunderstorms", 99: "thunderstorms", 42: "unknown", -1: "unknown"]
    for (code, condition) in expected { #expect(OpenMeteoCode.condition(code) == condition) }
    #expect(OpenMeteoCode.symbol(0, isDay: true) == "sun.max.fill")
    #expect(OpenMeteoCode.symbol(0, isDay: false) == "moon.stars.fill")
    #expect(OpenMeteoCode.symbol(2, isDay: false) == "cloud.moon.fill")
}

@Test func weatherScenesFollowConditions() {
    #expect(WeatherSceneKind(condition: "clear") == .clear)
    #expect(WeatherSceneKind(condition: "mostlyClear") == .clear)
    #expect(WeatherSceneKind(condition: "partlyCloudy") == .partlyCloudy)
    #expect(WeatherSceneKind(condition: "cloudy") == .cloudy)
    #expect(WeatherSceneKind(condition: "foggy") == .fog)
    #expect(WeatherSceneKind(condition: "drizzle") == .drizzle)
    #expect(WeatherSceneKind(condition: "rain") == .rain)
    #expect(WeatherSceneKind(condition: "heavyRain") == .heavyRain)
    #expect(WeatherSceneKind(condition: "thunderstorms") == .thunderstorm)
    #expect(WeatherSceneKind(condition: "heavySnow") == .snow)
    #expect(WeatherSceneKind(condition: "unknown") == .cloudy)
}

@Test func weatherSnapshotUsesForecastSunTimesForDayAndNight() throws {
    let snapshot = try parse()
    #expect(snapshot.isDaytime(at: Date(timeIntervalSince1970: 1792314900)))
    #expect(!snapshot.isDaytime(at: Date(timeIntervalSince1970: 1792336804 + 3 * 3600)))
    #expect(snapshot.skyPhase(at: Date(timeIntervalSince1970: 1792314900)) == .day)
    #expect(snapshot.skyPhase(at: Date(timeIntervalSince1970: 1792336804 + 4 * 3600)) == .night)
}

@Test func openMeteoRequestCarriesDocumentedParametersAndTimeout() throws {
    let request = try OpenMeteoClient.request(latitude: 40.19, longitude: 29.06)
    let url = try #require(request.url)
    #expect(url.host == "api.open-meteo.com" && url.path == "/v1/forecast" && url.scheme == "https")
    let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    #expect(items["timezone"] == "auto" && items["forecast_hours"] == "24" && items["forecast_days"] == "7")
    #expect(items["current"]?.contains("is_day") == true && items["daily"]?.contains("sunset") == true)
    #expect(request.timeoutInterval == 15)
    #expect(throws: OpenMeteoError.self) { try OpenMeteoClient.request(latitude: 91, longitude: 0) }
}

@Test func openMeteoClientRejectsForeignHostsAndErrors() async throws {
    let body = Data(fixture.utf8)
    let foreign = OpenMeteoClient { _ in HTTPResult(data: body, statusCode: 200, url: URL(string: "https://example.org/v1/forecast")!) }
    await #expect(throws: OpenMeteoError.self) { try await foreign.fetch(latitude: 40.19, longitude: 29.06) }
    let failing = OpenMeteoClient { request in HTTPResult(data: body, statusCode: 500, url: request.url!) }
    await #expect(throws: OpenMeteoError.self) { try await failing.fetch(latitude: 40.19, longitude: 29.06) }
    let good = OpenMeteoClient { request in HTTPResult(data: body, statusCode: 200, url: request.url!) }
    let snapshot = try await good.fetch(latitude: 40.19, longitude: 29.06)
    #expect(snapshot.condition == "cloudy")
}

@Test func olderWeatherKitCachesStillDecode() throws {
    let legacy = """
    {"date":0,"expiresAt":900,"latitude":41,"longitude":29,"temperatureCelsius":20,"apparentTemperatureCelsius":19,
     "humidity":0.5,"windKilometersPerHour":10,"condition":"clear","symbolName":"sun.max",
     "hours":[{"date":0,"temperatureCelsius":20,"precipitationChance":0.1,"symbolName":"sun.max"}],
     "attributionMarkLightURL":"https://weather.apple.com/l.svg","attributionMarkDarkURL":"https://weather.apple.com/d.svg",
     "attributionLegalURL":"https://apple.com/legal"}
    """
    let snapshot = try JSONDecoder().decode(WeatherSnapshot.self, from: Data(legacy.utf8))
    #expect(snapshot.resolvedSource == .weatherKit && snapshot.daily == nil && snapshot.isDay == nil)
    try snapshot.validate()
    let reencoded = try JSONDecoder().decode(WeatherSnapshot.self, from: JSONEncoder().encode(try parse()))
    #expect(reencoded == (try parse()))
}

@Test func openMeteoSnapshotsRejectAppleMarksAndWeatherKitNeedsThem() throws {
    let base = try parse()
    let forged = WeatherSnapshot(date: base.date, expiresAt: base.expiresAt, latitude: base.latitude, longitude: base.longitude,
        temperatureCelsius: 10, apparentTemperatureCelsius: 10, humidity: 0.5, windKilometersPerHour: 5, condition: "clear",
        symbolName: "sun.max", hours: [], attributionMarkLightURL: nil, attributionMarkDarkURL: nil,
        attributionLegalURL: URL(string: "https://example.org/")!, source: .openMeteo)
    #expect(throws: DocumentError.self) { try forged.validate() }
    let unattributed = WeatherSnapshot(date: base.date, expiresAt: base.expiresAt, latitude: base.latitude, longitude: base.longitude,
        temperatureCelsius: 10, apparentTemperatureCelsius: 10, humidity: 0.5, windKilometersPerHour: 5, condition: "clear",
        symbolName: "sun.max", hours: [], attributionMarkLightURL: nil, attributionMarkDarkURL: nil, attributionLegalURL: nil)
    #expect(throws: DocumentError.self) { try unattributed.validate() }
}
