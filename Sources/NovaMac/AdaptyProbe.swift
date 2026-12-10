#if DEBUG
import AppKit

/// Debug-only check: `Nova --adapty-probe` reads the stored Adapty key from the Keychain, prints each chart's
/// response shape (metric names, value fields, point count) and the snapshot `AdaptyProvider` builds from them.
/// The key itself is never printed.
@MainActor enum AdaptyProbe {
    static var requested: Bool { CommandLine.arguments.contains("--adapty-probe") }

    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        Task { @MainActor in
            let settings = UserDefaults.standard.data(forKey: MetricsStore.settingsKey)
                .flatMap { try? JSONDecoder().decode(MetricsSettings.self, from: $0) } ?? MetricsSettings()
            let zone = settings.adaptyZone(fallback: .current)
            print("zone", zone.identifier, "basis", settings.adaptyRevenueBasis.rawValue)
            let key: String
            do { key = try await MetricsCredentialStore.shared.value(.adapty) } catch {
                print("ADAPTY KEY UNAVAILABLE", error); exit(1)
            }
            let now = Date()
            for (chart, days) in [(AdaptyAPI.Chart.revenue, 1), (.revenue, 30), (.mrr, 1), (.mrr, 30), (.subscriptionsActive, 1)] {
                let range = MetricsDayRange(days: days, endingAt: now, timeZone: zone)
                print("\n==", chart.rawValue, range.start, range.end)
                do {
                    let data = try await MetricsHTTP.data(AdaptyAPI.request(chart: chart, range: range, key: key, timeZone: zone))
                    describe(data)
                    print("parsed", String(describing: try? AdaptyAPI.value(data, chart: chart, basis: settings.adaptyRevenueBasis)))
                } catch { print("FAILED", error) }
                try? await Task.sleep(for: AdaptyAPI.requestSpacing)
            }
            let credentials = MetricsCredentials(key: key, projectID: "", currency: nil, adaptyRevenueBasis: settings.adaptyRevenueBasis, adaptyTimeZone: zone)
            do {
                let snapshot = try await AdaptyProvider().fetch(credentials, scope: .full, now: now)
                print("\nSNAPSHOT", String(describing: snapshot.revenue))
            } catch { print("\nSNAPSHOT FAILED", error) }
            exit(0)
        }
    }

    private static func describe(_ data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            print("raw", String(decoding: data.prefix(600), as: UTF8.self)); return
        }
        guard let metrics = object["data"] as? [String: Any] else {
            print("top-level keys", object.keys.sorted(), String(decoding: data.prefix(600), as: UTF8.self)); return
        }
        for (name, entry) in metrics.sorted(by: { $0.key < $1.key }) {
            guard let metric = entry as? [String: Any] else { print(name, "->", type(of: entry), entry); continue }
            let fields = ["value", "value_from", "value_to", "unit", "default_aggregation", "type"]
                .map { "\($0)=\(metric[$0].map { "\($0)" } ?? "-")" }.joined(separator: " ")
            let points = metric["data"] as? [Any] ?? []
            print(name, fields, "points=\(points.count)")
            if let first = points.first { print("   first", first) }
            if points.count > 1, let last = points.last { print("   last ", last) }
        }
    }
}
#endif
