import Foundation
import CoreLocation
import WeatherKit
import Security
import CryptoKit
import Observation

enum WeatherAccessState: String { case disconnected, connecting, ready, stale, requiresEntitlement, failed }
typealias WeatherFetch = @Sendable (WeatherPreferences) async throws -> WeatherSnapshot

@MainActor @Observable final class WeatherProvider {
    private(set) var snapshot: WeatherSnapshot?
    private(set) var status: WeatherAccessState = .disconnected
    @ObservationIgnored private let fetch: WeatherFetch
    @ObservationIgnored private let cacheDirectory: URL
    @ObservationIgnored private var preferences = WeatherPreferences()
    @ObservationIgnored private var active = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var revision = UUID()

    /// WeatherKit when the app carries its entitlement; otherwise Open-Meteo, which needs no key.
    init(fetch: WeatherFetch? = nil, weatherKitEntitled: Bool? = nil, cacheDirectory: URL? = nil) {
        self.fetch = fetch ?? ((weatherKitEntitled ?? Self.hasEntitlement) ? WeatherProvider.live : WeatherProvider.openMeteo)
        self.cacheDirectory = cacheDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NovaMac/WeatherCache")
    }
    func configure(_ preferences: WeatherPreferences, active: Bool) {
        guard (try? preferences.validate()) != nil else { return }
        guard self.preferences != preferences || self.active != active else { return }
        let changedLocation = self.preferences.latitude != preferences.latitude || self.preferences.longitude != preferences.longitude
        self.preferences = preferences; self.active = active
        cancel()
        if changedLocation { snapshot = nil }
        guard preferences.enabled, active else { status = .disconnected; return }
        if snapshot == nil { snapshot = loadCache() }
        start(force: false)
    }
    func refresh() {
        guard preferences.enabled, active else { return }
        cancel(); start(force: true)
    }
    func stop() { cancel(); active = false; status = .disconnected }
    private func cancel() { revision = UUID(); task?.cancel(); task = nil }
    private func start(force: Bool) {
        let token = revision, preferences = self.preferences, fetch = self.fetch
        task = Task { [weak self] in
            var forced = force
            var failures = 0
            while !Task.isCancelled {
                guard let self, revision == token else { return }
                let currentIsFresh = snapshot.map { $0.expiresAt > Date() && Date().timeIntervalSince($0.date) < 1800 } ?? false
                if forced || !currentIsFresh {
                    status = snapshot == nil ? .connecting : .stale
                    do {
                        let value = try await fetch(preferences)
                        guard !Task.isCancelled, revision == token else { return }
                        try value.validate()
                        guard abs(value.latitude - preferences.latitude) < 0.01, abs(value.longitude - preferences.longitude) < 0.01,
                              value.date <= Date().addingTimeInterval(300), value.expiresAt > Date() else { throw DocumentError.invalid }
                        snapshot = value; status = .ready; failures = 0; saveCache(value)
                    } catch {
                        guard !Task.isCancelled, revision == token else { return }
                        status = snapshot == nil ? .failed : .stale; failures = min(5, failures + 1)
                    }
                } else { status = .ready }
                forced = false
                let delay = failures > 0 ? min(3600, 300 * pow(2, Double(failures - 1))) : 1800
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
    }
    private var cacheURL: URL {
        let key = String(preferences.latitude) + "|" + String(preferences.longitude)
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent(digest + ".json")
    }
    private func loadCache() -> WeatherSnapshot? {
        let url = cacheURL
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 100_000,
              let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(WeatherSnapshot.self, from: data),
              (try? value.validate()) != nil, value.date <= Date().addingTimeInterval(300),
              Date().timeIntervalSince(value.date) < 6 * 3600,
              abs(value.latitude - preferences.latitude) < 0.01, abs(value.longitude - preferences.longitude) < 0.01 else { return nil }
        return value
    }
    private func saveCache(_ value: WeatherSnapshot) {
        do {
            try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(value).write(to: cacheURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheURL.path)
        } catch { /* Current verified data stays usable without a writable cache. */ }
    }
    private static var hasEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.weatherkit" as CFString, nil) else { return false }
        return (value as? NSNumber)?.boolValue == true
    }
    #if DEBUG
    /// Development gallery only: a disposable store shows a fixed forecast without network access.
    func galleryFixture(_ value: WeatherSnapshot?) {
        cancel()
        snapshot = value
        status = value == nil ? .disconnected : .ready
    }
    #endif

    /// Open-Meteo forecast; the request carries only the configured coordinates and is never logged.
    static let openMeteo: WeatherFetch = { preferences in
        try await OpenMeteoClient().fetch(latitude: preferences.latitude, longitude: preferences.longitude)
    }
    static let live: WeatherFetch = { preferences in
        let service = WeatherService.shared
        let location = CLLocation(latitude: preferences.latitude, longitude: preferences.longitude)
        async let attribution = service.attribution
        let (current, hourly) = try await service.weather(for: location, including: .current, .hourly)
        let marks = try await attribution
        let hours = hourly.filter { $0.date >= Date().addingTimeInterval(-3600) }.prefix(12).map {
            WeatherHourSnapshot(date: $0.date, temperatureCelsius: $0.temperature.converted(to: .celsius).value,
                                precipitationChance: $0.precipitationChance, symbolName: $0.symbolName)
        }
        return WeatherSnapshot(date: current.date, expiresAt: current.metadata.expirationDate,
            latitude: preferences.latitude, longitude: preferences.longitude,
            temperatureCelsius: current.temperature.converted(to: .celsius).value,
            apparentTemperatureCelsius: current.apparentTemperature.converted(to: .celsius).value,
            humidity: current.humidity, windKilometersPerHour: current.wind.speed.converted(to: .kilometersPerHour).value,
            condition: current.condition.rawValue, symbolName: current.symbolName, hours: Array(hours),
            attributionMarkLightURL: marks.combinedMarkLightURL, attributionMarkDarkURL: marks.combinedMarkDarkURL,
            attributionLegalURL: marks.legalPageURL, source: .weatherKit)
    }
}
