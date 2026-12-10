import CoreLocation
import MapKit

@MainActor final class WeatherLocationResolver {
    func resolve(city: String, current: WeatherPreferences) async throws -> WeatherPreferences {
        let query = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 200 else { throw DocumentError.invalid }
        let coordinate: CLLocationCoordinate2D
        let zone: TimeZone
        if #available(macOS 26, *) {
            guard let request = MKGeocodingRequest(addressString: query) else { throw DocumentError.invalid }
            let cancel: @MainActor @Sendable () -> Void = { request.cancel() }
            let result: (Double, Double, String) = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    request.getMapItems { items, error in
                        if let error { continuation.resume(throwing: error); return }
                        guard let item = items?.first, let timeZone = item.timeZone else {
                            continuation.resume(throwing: DocumentError.invalid); return
                        }
                        let point = item.location.coordinate
                        continuation.resume(returning: (point.latitude, point.longitude, timeZone.identifier))
                    }
                }
            } onCancel: { Task { @MainActor in cancel() } }
            try Task.checkCancellation()
            guard let timeZone = TimeZone(identifier: result.2) else { throw DocumentError.invalid }
            coordinate = CLLocationCoordinate2D(latitude: result.0, longitude: result.1); zone = timeZone
        } else {
            let geocoder = CLGeocoder()
            let cancel: @MainActor @Sendable () -> Void = { geocoder.cancelGeocode() }
            let placemarks = try await withTaskCancellationHandler {
                try await geocoder.geocodeAddressString(query)
            } onCancel: { Task { @MainActor in cancel() } }
            try Task.checkCancellation()
            guard let place = placemarks.first, let location = place.location, let timeZone = place.timeZone else { throw DocumentError.invalid }
            coordinate = location.coordinate; zone = timeZone
        }
        var value = current
        value.city = query; value.latitude = coordinate.latitude; value.longitude = coordinate.longitude
        value.timeZoneIdentifier = zone.identifier
        try value.validate()
        return value
    }
}
