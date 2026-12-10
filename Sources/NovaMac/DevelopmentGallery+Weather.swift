#if DEBUG
import SwiftUI
import AppKit

/// Debug gallery only: fixed weather in the disposable store so every style and scene can be checked offline.
/// Never compiled into release builds and never written to the user's cache.
@MainActor enum WeatherGallery {
    /// Fixture names accepted by `--weather-fixture` and rendered as `weather-<name>.png`.
    static let fixtures: [(name: String, code: Int, day: Bool)] = [
        ("clear-day", 0, true), ("clear-night", 0, false), ("partly-cloudy", 2, true), ("partly-cloudy-night", 2, false),
        ("cloudy", 3, true), ("fog", 45, true), ("drizzle", 53, true), ("rain", 63, true), ("rain-night", 63, false),
        ("heavy-rain", 65, true), ("thunderstorm", 95, true), ("snow", 73, true)
    ]

    static var requestedFixture: String? {
        guard let flag = CommandLine.arguments.firstIndex(of: "--weather-fixture"), flag + 1 < CommandLine.arguments.count else { return nil }
        return CommandLine.arguments[flag + 1]
    }

    /// Enables weather in the disposable store and installs the requested (default: partly cloudy) fixture.
    static func prepare(_ store: AppStore) {
        var preferences = store.document.weather
        preferences.enabled = true; preferences.city = "Bursa"
        preferences.latitude = 40.19; preferences.longitude = 29.06; preferences.timeZoneIdentifier = "Europe/Istanbul"
        preferences.animationsEnabled = true
        store.updateWeatherPreferences(preferences)
        let fixture = fixtures.first { $0.name == requestedFixture } ?? fixtures[2]
        store.weather.galleryFixture(snapshot(code: fixture.code, day: fixture.day, now: store.now))
    }

    /// One board per fixture with every style at the three gallery sizes.
    static func renderConditionBoards(_ store: AppStore, into folder: URL) {
        let only = requestedFixture
        store.setTheme(.dark)
        for fixture in fixtures where only == nil || only == fixture.name {
            store.weather.galleryFixture(snapshot(code: fixture.code, day: fixture.day, now: store.now))
            write(WeatherFixtureBoard(store: store, title: fixture.name).frame(width: 1240, height: 56 + 4 * 236),
                  to: folder.appendingPathComponent("weather-\(fixture.name).png"))
        }
        prepare(store)
    }

    static func snapshot(code: Int, day: Bool, now: Date) -> WeatherSnapshot {
        // Day fixtures sit mid-afternoon, night fixtures a few hours after sunset.
        let sunrise = day ? now.addingTimeInterval(-7 * 3600) : now.addingTimeInterval(-15 * 3600)
        let sunset = day ? now.addingTimeInterval(3.5 * 3600) : now.addingTimeInterval(-4 * 3600)
        let base: Double = [0: 21, 2: 18, 3: 15, 45: 9, 53: 12, 63: 11, 65: 10, 95: 17, 73: -2][code] ?? 15
        let hours = (0..<24).map { offset -> WeatherHourSnapshot in
            let date = now.addingTimeInterval(Double(offset) * 3600)
            let hourIsDay = (-1...1).contains { day in
                date >= sunrise.addingTimeInterval(Double(day) * 86_400) && date < sunset.addingTimeInterval(Double(day) * 86_400)
            }
            let hourCode = [code, code, code == 0 ? 1 : code, 2, code, 3][offset % 6]
            return WeatherHourSnapshot(date: date, temperatureCelsius: base + 3 * sin(Double(offset) / 4) - Double(offset) * 0.15,
                                       precipitationChance: [53, 63, 65, 95].contains(code) ? 0.4 + Double(offset % 4) * 0.15 : 0.0,
                                       symbolName: OpenMeteoCode.symbol(hourCode, isDay: hourIsDay),
                                       condition: OpenMeteoCode.condition(hourCode), isDay: hourIsDay)
        }
        let midnight = Calendar(identifier: .gregorian).startOfDay(for: now)
        let weekCodes: [Int] = [code, 2, 61, 3, 0, 80, 1]
        let highs: [Double] = [0, 2, -3, 1, 4, 2, 0]
        let lows: [Double] = [0, -1, -2, 1, 2, 3, 1]
        let chances: [Double] = [0.1, 0.05, 0.8, 0.2, 0.0, 0.45, 0.1]
        var daily: [WeatherDaySnapshot] = []
        for offset in 0..<7 {
            let shift = Double(offset) * 86_400
            daily.append(WeatherDaySnapshot(date: midnight.addingTimeInterval(shift), highCelsius: base + 3 + highs[offset],
                                            lowCelsius: base - 6 + lows[offset], precipitationChance: chances[offset],
                                            condition: OpenMeteoCode.condition(weekCodes[offset]),
                                            symbolName: OpenMeteoCode.symbol(weekCodes[offset], isDay: true),
                                            sunrise: sunrise.addingTimeInterval(shift), sunset: sunset.addingTimeInterval(shift)))
        }
        return WeatherSnapshot(date: now.addingTimeInterval(-300), expiresAt: now.addingTimeInterval(3600), latitude: 40.19, longitude: 29.06,
                               temperatureCelsius: base, apparentTemperatureCelsius: base - 2, humidity: 0.62, windKilometersPerHour: 14,
                               condition: OpenMeteoCode.condition(code), symbolName: OpenMeteoCode.symbol(code, isDay: day), hours: hours,
                               attributionMarkLightURL: nil, attributionMarkDarkURL: nil, attributionLegalURL: OpenMeteoParser.attributionURL,
                               source: .openMeteo, daily: daily, sunrise: sunrise, sunset: sunset, isDay: day)
    }

    private static func write(_ view: some View, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}

private struct WeatherFixtureBoard: View {
    @Bindable var store: AppStore
    let title: String
    var body: some View {
        ZStack(alignment: .topLeading) {
            NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance)
            VStack(alignment: .leading, spacing: 36) {
                ForEach(WidgetStyleCatalog.styles(for: .weather), id: \.self) { style in
                    HStack(alignment: .top, spacing: 24) {
                        Text(style).font(.caption.monospaced()).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
                        card(style, CGSize(width: 200, height: 200))
                        card(style, CGSize(width: 340, height: 200))
                        card(style, CGSize(width: 520, height: 200))
                    }
                }
            }.padding(28)
            Text(title).font(.caption.monospaced()).foregroundStyle(.secondary).padding(8)
        }
        .environment(\.colorScheme, store.mode.theme == .dark ? .dark : .light)
    }

    private func card(_ style: String, _ size: CGSize) -> some View {
        var widget = WidgetInstance(kind: .weather, text: "")
        widget.style = style
        return WidgetCard(widget: widget, store: store, displayID: "gallery").frame(width: size.width, height: size.height)
    }
}
#endif
