import CoreLocation
import MapKit

/// Places saved before coordinates were stored (for example a district such as "Nilüfer", which AlAdhan's
/// own geocoder may refuse) get coordinates once from the system geocoder, then load by coordinates.
@MainActor enum PrayerCoordinateBackfill {
    private static var attempted: Set<String> = []

    static func run(store: AppStore, preferences: PrayerPreferences) {
        guard !preferences.hasCoordinates else { return }
        let query = [preferences.city, preferences.country].filter { !$0.isEmpty }.joined(separator: ", ")
        guard !query.isEmpty, attempted.insert(query.lowercased()).inserted else { return }
        Task { @MainActor [weak store] in
            guard let coordinate = await locate(query), let store,
                  store.document.prayer.sameLocation(as: preferences), !store.document.prayer.hasCoordinates else { return }
            var updated = store.document.prayer
            // About 1 km, matching places chosen from the device location.
            updated.latitude = (coordinate.latitude * 100).rounded() / 100
            updated.longitude = (coordinate.longitude * 100).rounded() / 100
            store.updatePrayerPreferences(updated)
        }
    }

    private static func locate(_ query: String) async -> CLLocationCoordinate2D? {
        if #available(macOS 26, *) {
            guard let request = MKGeocodingRequest(addressString: query) else { return nil }
            return await withCheckedContinuation { continuation in
                request.getMapItems { items, _ in continuation.resume(returning: items?.first?.location.coordinate) }
            }
        } else {
            return try? await CLGeocoder().geocodeAddressString(query).first?.location?.coordinate
        }
    }
}
