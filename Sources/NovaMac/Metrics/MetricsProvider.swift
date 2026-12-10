import Foundation

/// How much a read asks for: everything the tab shows, or only today's revenue for the new-sale check.
enum MetricsFetchScope: Sendable { case full, today }

/// What a provider needs to read; the key comes from the Keychain just before the request.
struct MetricsCredentials: Sendable {
    var key: String
    /// RevenueCat project, GA4 property, or Railway project (optional).
    var projectID: String
    /// The currency of the last full read, so a today-only check answers in the same one.
    var currency: String?
    var analyticsBreakdown: AnalyticsBreakdown = .pages
    var railwayTokenKind: RailwayTokenKind = .account
    var adaptyRevenueBasis: RevenueBasis = .gross
    /// The Adapty app's Reporting timezone (or the Mac's), so days match the dashboard.
    var adaptyTimeZone: TimeZone = .current
}

/// One metrics service read with plain URLSession; no SDKs. New services add a kind and a file here.
protocol MetricsProvider: Sendable {
    var kind: MetricsProviderKind { get }
    func fetch(_ credentials: MetricsCredentials, scope: MetricsFetchScope, now: Date) async throws -> MetricsSnapshot
}

enum MetricsProviders {
    static func provider(for kind: MetricsProviderKind) -> any MetricsProvider {
        switch kind {
        case .revenueCat: RevenueCatProvider()
        case .adapty: AdaptyProvider()
        case .googleAnalytics: GoogleAnalyticsProvider()
        case .railway: RailwayProvider()
        }
    }

    /// Forgets in-memory tokens and resolved projects after a key or project change.
    static func resetCaches(_ kind: MetricsProviderKind) async {
        switch kind {
        case .googleAnalytics: await GoogleTokenCache.shared.clear()
        case .railway: await RailwayProjectCache.shared.clear()
        case .revenueCat, .adapty: break
        }
    }
}

/// Ephemeral session: no cache, cookies or credential storage; responses and keys are never logged.
enum MetricsHTTP {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()
    static let maximumBytes = 1_000_000

    /// `failure` labels an unsuccessful status an endpoint documents differently (the token endpoint's 400).
    /// A 429 throws `MetricsRateLimit` with the parsed `Retry-After`.
    static func data(_ request: URLRequest?,
                     failure: (@Sendable (_ status: Int, _ body: Data, _ response: HTTPURLResponse) -> MetricsFailure)? = nil)
        async throws -> Data {
        guard let request else { throw MetricsFailure.notConfigured }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MetricsFailure.offline
        }
        guard let http = response as? HTTPURLResponse else { throw MetricsFailure.invalidResponse }
        if http.statusCode == 429 {
            throw MetricsRateLimit(retryAfter: MetricsBackoff.retryAfter(http.value(forHTTPHeaderField: "Retry-After"), now: Date()))
        }
        if let generic = MetricsFailure.status(http.statusCode) {
            throw failure.map { $0(http.statusCode, data.prefix(maximumBytes), http) } ?? generic
        }
        guard data.count <= maximumBytes else { throw MetricsFailure.invalidResponse }
        return data
    }
}
