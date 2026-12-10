import Foundation
import Testing
@testable import NovaCore

struct IntegrationMigrationTests {
    @Test func legacyDocumentDefaultsPreserveLocalNoteAndLayout() throws {
        let fixture = Data(#"""
        {
          "schemaVersion": 1,
          "modes": [{
            "id": "00000000-0000-0000-0000-000000000001",
            "name": "Fixture", "theme": "matte", "accent": "blue",
            "layouts": {"fixture-display": {"widgets": [{
              "id": "00000000-0000-0000-0000-000000000002",
              "kind": "note", "x": 0.2, "y": 0.3,
              "width": 0.4, "height": 0.3,
              "text": "Yerel not\nQuoted: \"Nova\"", "opacity": 0.8
            }]}}
          }],
          "preferences": {
            "language": "tr", "notchEnabled": false, "desktopEnabled": true,
            "showSeconds": false, "pomodoroEnabled": false,
            "eyeEnabled": false, "breathingEnabled": false
          }
        }
        """#.utf8)
        var document = try JSONDecoder().decode(NovaDocument.self, from: fixture)
        try document.validate()
        let widget = try #require(document.modes.first?.layouts["fixture-display"]?.widgets.first)
        #expect(document.integrations == IntegrationPreferences())
        #expect(document.weather == WeatherPreferences())
        #expect(widget.noteSource == .nova)
        #expect(widget.appleNoteID == nil)
        #expect(widget.text == "Yerel not\nQuoted: \"Nova\"")
        #expect(widget.x == 0.2 && widget.y == 0.3 && widget.opacity == 0.8)
        #expect(document.preferences.desktopEnabled)
        #expect(document.modes.first?.theme == .matte)
    }

    @Test func integrationSettingsAndAppleNoteSelectionRoundTrip() throws {
        let local = WidgetInstance(kind: .note, text: "Local fixture")
        let apple = WidgetInstance(kind: .note, text: "Retained local fallback",
                                   noteSource: .appleNotes, appleNoteID: "fixture-note://selected-42")
        var document = NovaDocument(modes: [.init(layouts: [
            "fixture-display": .init(widgets: [local, apple])
        ])])
        document.integrations.musicSource = .spotify
        document.integrations.aiEnabled = true
        document.weather.enabled = true
        document.weather.city = "Tokyo"
        document.weather.latitude = 35.6762
        document.weather.longitude = 139.6503
        document.weather.timeZoneIdentifier = "Asia/Tokyo"
        document.weather.fahrenheit = true
        document.weather.animationsEnabled = true
        try document.validate()
        var decoded = try JSONDecoder().decode(NovaDocument.self, from: JSONEncoder().encode(document))
        try decoded.validate()
        #expect(decoded == document)
        #expect(decoded.modes[0].layouts["fixture-display"]?.widgets == [local, apple])
    }

    @Test func documentRejectsInvalidWeatherCoordinatesEvenWhenDisabled() throws {
        for (latitude, longitude) in [(90.001, 0.0), (-90.001, 0), (0, 180.001),
                                       (0, -180.001), (.nan, 0), (0, .infinity)] {
            var document = NovaDocument()
            document.weather.latitude = latitude
            document.weather.longitude = longitude
            #expect(throws: DocumentError.self) { try document.validate() }
        }
        for (latitude, longitude) in [(-90.0, -180.0), (90.0, 180.0)] {
            var preferences = WeatherPreferences()
            preferences.latitude = latitude
            preferences.longitude = longitude
            try preferences.validate()
        }
    }

    @Test func weatherPreferencesRequireRealTimeZoneAndBoundedCity() throws {
        var preferences = WeatherPreferences()
        preferences.timeZoneIdentifier = "Fixture/Unknown"
        #expect(throws: DocumentError.self) { try preferences.validate() }
        preferences.timeZoneIdentifier = "Pacific/Auckland"
        preferences.city = " \n\t "
        #expect(throws: DocumentError.self) { try preferences.validate() }
        preferences.city = String(repeating: "x", count: 201)
        #expect(throws: DocumentError.self) { try preferences.validate() }
        preferences.city = String(repeating: "x", count: 200)
        try preferences.validate()
    }

    @Test func appleNoteIDBoundsAreEnforcedDuringDecodeAndDocumentValidation() throws {
        let boundary = WidgetInstance(kind: .note, noteSource: .appleNotes,
                                      appleNoteID: String(repeating: "x", count: 512))
        let decoded = try JSONDecoder().decode(WidgetInstance.self, from: JSONEncoder().encode(boundary))
        #expect(decoded == boundary)
        var valid = NovaDocument(modes: [.init(layouts: ["fixture-display": .init(widgets: [boundary])])])
        try valid.validate()
        for id in [String(repeating: "x", count: 513), "fixture\nidentifier", "fixture\u{0000}identifier"] {
            let widget = WidgetInstance(kind: .note, noteSource: .appleNotes, appleNoteID: id)
            let data = try JSONEncoder().encode(widget)
            #expect(throws: DocumentError.self) { try JSONDecoder().decode(WidgetInstance.self, from: data) }
            var document = NovaDocument(modes: [.init(layouts: ["fixture-display": .init(widgets: [widget])])])
            #expect(throws: DocumentError.self) { try document.validate() }
        }
    }

    @Test func weatherSnapshotAcceptsPhysicalBoundariesAndAppleHTTPSAttribution() throws {
        let hours = [WeatherHourSnapshot(date: fixtureDate, temperatureCelsius: -150,
                                         precipitationChance: 0, symbolName: "snow")]
        let minimum = weather(temperature: -150, apparent: -200, humidity: 0, wind: 0, hours: hours)
        let maximum = weather(temperature: 100, apparent: 150, humidity: 1, wind: 600)
        try minimum.validate()
        try maximum.validate()
        let decoded = try JSONDecoder().decode(WeatherSnapshot.self, from: JSONEncoder().encode(minimum))
        #expect(decoded == minimum)
        try decoded.validate()
    }

    @Test func weatherSnapshotRejectsOutOfRangeAndNonfinitePhysicalValues() {
        let invalid = [weather(temperature: -150.001), weather(temperature: 100.001),
                       weather(temperature: .nan), weather(apparent: -200.001),
                       weather(apparent: 150.001), weather(humidity: -0.001),
                       weather(humidity: 1.001), weather(wind: -0.001),
                       weather(wind: 600.001), weather(wind: .infinity),
                       weather(latitude: 90.001), weather(longitude: -180.001)]
        for snapshot in invalid {
            #expect(throws: DocumentError.self) { try snapshot.validate() }
        }
        for hour in [WeatherHourSnapshot(date: fixtureDate, temperatureCelsius: 101,
                                         precipitationChance: 0.5, symbolName: "sun.max"),
                     WeatherHourSnapshot(date: fixtureDate, temperatureCelsius: 20,
                                         precipitationChance: 1.001, symbolName: "cloud.rain"),
                     WeatherHourSnapshot(date: fixtureDate, temperatureCelsius: 20,
                                         precipitationChance: .nan, symbolName: "cloud.rain")] {
            #expect(throws: DocumentError.self) { try weather(hours: [hour]).validate() }
        }
    }

    @Test func weatherSnapshotRejectsInvalidLifetimeAndOversizedForecast() throws {
        #expect(throws: DocumentError.self) { try weather(expiresAt: fixtureDate).validate() }
        #expect(throws: DocumentError.self) { try weather(expiresAt: fixtureDate.addingTimeInterval(-1)).validate() }
        #expect(throws: DocumentError.self) { try weather(date: Date(timeIntervalSince1970: .infinity)).validate() }
        let hours = (0..<25).map { offset in
            WeatherHourSnapshot(date: fixtureDate.addingTimeInterval(Double(offset) * 3600),
                                temperatureCelsius: 20, precipitationChance: 0.5, symbolName: "cloud")
        }
        try weather(hours: Array(hours.prefix(24))).validate()
        #expect(throws: DocumentError.self) { try weather(hours: hours).validate() }
    }

    @Test func weatherAttributionRejectsHTTPForeignHostsAndCredentialsInEverySlot() throws {
        for value in ["http://weather.apple.com/mark.svg", "https://apple.com.example.org/legal",
                      "https://exampleapple.com/legal", "https://example.org/legal",
                      "file:///tmp/mark.svg", "https://user@weather.apple.com/mark.svg",
                      "https://user:password@apple.com/legal"] {
            let url = try #require(URL(string: value))
            for slot in 0..<3 {
                #expect(throws: DocumentError.self) {
                    try weather(attribution: url, attributionSlot: slot).validate()
                }
            }
        }
    }

    private var fixtureDate: Date { Date(timeIntervalSince1970: 1_700_000_000) }

    private func weather(temperature: Double = 20, apparent: Double = 19,
                         humidity: Double = 0.5, wind: Double = 10,
                         latitude: Double = 41, longitude: Double = 29,
                         date: Date? = nil, expiresAt: Date? = nil,
                         hours: [WeatherHourSnapshot] = [], attribution: URL? = nil,
                         attributionSlot: Int = 0) -> WeatherSnapshot {
        let light = URL(string: "https://weather.apple.com/fixture-light.svg")!
        let dark = URL(string: "https://weather.apple.com/fixture-dark.svg")!
        let legal = URL(string: "https://apple.com/legal/fixture")!
        return WeatherSnapshot(date: date ?? fixtureDate,
                               expiresAt: expiresAt ?? fixtureDate.addingTimeInterval(900),
                               latitude: latitude, longitude: longitude,
                               temperatureCelsius: temperature, apparentTemperatureCelsius: apparent,
                               humidity: humidity, windKilometersPerHour: wind,
                               condition: "Clear", symbolName: "sun.max", hours: hours,
                               attributionMarkLightURL: attributionSlot == 0 ? (attribution ?? light) : light,
                               attributionMarkDarkURL: attributionSlot == 1 ? (attribution ?? dark) : dark,
                               attributionLegalURL: attributionSlot == 2 ? (attribution ?? legal) : legal)
    }
}
