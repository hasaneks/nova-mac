import CoreLocation
import MapKit
import Observation

struct PrayerLocationChoice: Identifiable, Sendable {
    var id: String { displayName + "|" + country + "|" + timeZoneIdentifier }
    /// Locality queried by name when the coordinate request fails.
    let city: String
    let country: String
    let timeZoneIdentifier: String
    let latitude: Double?
    let longitude: Double?
    /// "Nilüfer, Bursa": the locality with its province or state.
    let displayName: String

    init(city: String, country: String, timeZoneIdentifier: String, coordinate: CLLocationCoordinate2D?, context: String?) {
        self.city = city; self.country = country; self.timeZoneIdentifier = timeZoneIdentifier
        // About a kilometre: plenty for prayer times, and no precise home position is stored.
        if let coordinate, CLLocationCoordinate2DIsValid(coordinate) {
            latitude = (coordinate.latitude * 100).rounded() / 100
            longitude = (coordinate.longitude * 100).rounded() / 100
        } else { latitude = nil; longitude = nil }
        displayName = Self.displayName(city: city, context: context)
    }

    /// Locality plus its wider area when that adds something ("Nilüfer, Bursa"; "Bursa" stays "Bursa").
    static func displayName(city: String, context: String?) -> String {
        guard let context = context?.trimmingCharacters(in: .whitespacesAndNewlines), !context.isEmpty else { return city }
        // cityWithContext repeats a city that is also its province ("Bursa, Bursa"); PlaceName drops the repeat.
        if context.localizedCaseInsensitiveContains(city) { return PlaceName.cleaned(context) }
        return PlaceName.cleaned(city + ", " + context)
    }

    func applied(to preferences: PrayerPreferences) -> PrayerPreferences {
        var preferences = preferences
        preferences.city = city; preferences.country = country
        preferences.timeZoneIdentifier = timeZoneIdentifier
        preferences.latitude = latitude; preferences.longitude = longitude
        preferences.displayName = displayName == city ? nil : displayName
        return preferences
    }
}

/// Search does not request device location. Current location is an explicit user action.
@MainActor @Observable final class PrayerLocationResolver: NSObject, @preconcurrency CLLocationManagerDelegate {
    private(set) var choices: [PrayerLocationChoice] = []
    private(set) var loading = false
    private(set) var statusKey: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var manager: CLLocationManager?

    func search(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 200 else { return }
        task?.cancel(); revision = UUID(); let token = revision
        loading = true; statusKey = nil; choices = []
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let request = MKLocalSearch.Request(); request.naturalLanguageQuery = query; request.resultTypes = .address
                let search = MKLocalSearch(request: request)
                let cancel: @MainActor @Sendable () -> Void = { search.cancel() }
                let response = try await withTaskCancellationHandler { try await search.start() } onCancel: {
                    Task { @MainActor in cancel() }
                }
                guard !Task.isCancelled, token == revision else { return }
                var seen = Set<String>()
                choices = response.mapItems.compactMap { item in
                    guard let choice = Self.choice(item, fallbackName: item.name) else { return nil }
                    return seen.insert(choice.id).inserted ? choice : nil
                }.prefix(6).map { $0 }
                loading = false
                if choices.isEmpty { statusKey = "location.noResults" }
            } catch {
                guard !Task.isCancelled, token == revision else { return }
                loading = false; statusKey = "location.failed"
            }
        }
    }

    /// City, country, zone, coordinate and the province or state around the locality.
    nonisolated private static func choice(_ item: MKMapItem, fallbackName: String?) -> PrayerLocationChoice? {
        let city: String?, country: String?, coordinate: CLLocationCoordinate2D?, context: String?
        if #available(macOS 26, *) {
            city = item.addressRepresentations?.cityName ?? fallbackName
            country = item.addressRepresentations?.regionName
            coordinate = item.location.coordinate
            // "Nilüfer, Bursa": cityWithContext adds the province/state and leaves the country out.
            context = item.addressRepresentations?.cityWithContext
        } else {
            let place = item.placemark
            city = place.locality ?? fallbackName
            country = place.country
            coordinate = place.coordinate
            context = Self.area(locality: place.locality, administrative: place.administrativeArea, sub: place.subAdministrativeArea)
        }
        guard let city, let country, let zone = item.timeZone, !city.isEmpty, !country.isEmpty else { return nil }
        return PrayerLocationChoice(city: city, country: country, timeZoneIdentifier: zone.identifier, coordinate: coordinate, context: context)
    }

    /// The province (Bursa) for a district (Nilüfer); the sub-area when the province repeats the locality.
    nonisolated private static func area(locality: String?, administrative: String?, sub: String?) -> String? {
        for candidate in [administrative, sub] {
            if let candidate, !candidate.isEmpty, candidate.caseInsensitiveCompare(locality ?? "") != .orderedSame { return candidate }
        }
        return nil
    }

    /// The button's entry: Nova's primer before the location prompt, then the one-shot fix.
    /// A refused grant still runs it, so the row shows the "permission denied" state.
    func useCurrentLocationAfterPrimer() {
        PermissionCenter.shared.prime(.location) { [weak self] granted in
            if granted || PermissionCenter.shared.state(for: .location).needsSystemSettings { self?.useCurrentLocation() }
        }
    }

    func useCurrentLocation() {
        task?.cancel(); revision = UUID(); loading = true; statusKey = nil; choices = []
        let manager = manager ?? CLLocationManager(); self.manager = manager
        manager.delegate = self; manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: loading = false; statusKey = "location.permissionDenied"
        // Always, the macOS "authorized" alias and when-in-use (raw 4, reported on newer systems) all allow a one-shot request.
        default: manager.requestLocation()
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard loading else { return }
        switch manager.authorizationStatus {
        case .notDetermined: break
        case .denied, .restricted: loading = false; statusKey = "location.permissionDenied"
        default: manager.requestLocation()
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // A transient "unknown" fix is followed by another update or failure.
        if (error as? CLError)?.code == .locationUnknown { return }
        guard loading else { return }
        loading = false
        statusKey = (error as? CLError)?.code == .denied ? "location.permissionDenied" : "location.failed"
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last, loading else { return }
        let token = revision
        task = Task { [weak self] in
            guard let self else { return }
            do {
                var choice: PrayerLocationChoice
                if #available(macOS 26, *) {
                    guard let request = MKReverseGeocodingRequest(location: location) else { throw DocumentError.invalid }
                    // The (non-Sendable) map item is read where it arrives; only the Sendable choice crosses back.
                    choice = try await withCheckedThrowingContinuation { continuation in
                        request.getMapItems { items, error in
                            if let error { continuation.resume(throwing: error); return }
                            guard let item = items?.first, let resolved = Self.choice(item, fallbackName: nil) else {
                                continuation.resume(throwing: DocumentError.invalid); return
                            }
                            continuation.resume(returning: resolved)
                        }
                    }
                } else {
                    guard let place = try await CLGeocoder().reverseGeocodeLocation(location).first,
                          let city = place.locality ?? place.subAdministrativeArea ?? place.administrativeArea,
                          let country = place.country, let zone = place.timeZone else { throw DocumentError.invalid }
                    choice = .init(city: city, country: country, timeZoneIdentifier: zone.identifier, coordinate: nil,
                                   context: Self.area(locality: city, administrative: place.administrativeArea, sub: place.subAdministrativeArea))
                }
                // The device fix is the place itself; never the geocoder's city centroid.
                choice = PrayerLocationChoice(city: choice.city, country: choice.country, timeZoneIdentifier: choice.timeZoneIdentifier,
                                              coordinate: location.coordinate, context: choice.displayName)
                guard !Task.isCancelled, token == revision else { return }
                choices = [choice]; loading = false
            } catch {
                guard !Task.isCancelled, token == revision else { return }
                loading = false; statusKey = "location.failed"
            }
        }
    }
    func cancel() { task?.cancel(); revision = UUID(); manager?.stopUpdatingLocation(); loading = false }
}
