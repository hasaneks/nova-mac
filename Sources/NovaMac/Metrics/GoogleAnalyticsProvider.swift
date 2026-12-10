import Foundation

/// Access tokens minted from the service-account key, kept in memory only until they lapse.
actor GoogleTokenCache {
    static let shared = GoogleTokenCache()
    private var cached: (account: String, token: GoogleJWT.AccessToken)?

    func token(for account: GoogleServiceAccount) async throws -> String {
        let identity = account.client_email + "#" + (account.private_key_id ?? "")
        if let cached, cached.account == identity, cached.token.isUsable(at: Date()) { return cached.token.value }
        let now = Date()
        let assertion = try GoogleJWT.assertion(account: account, now: now)
        // The token endpoint answers a bad or revoked key, and an assertion outside its time window, with 400/401.
        let data = try await MetricsHTTP.data(GoogleJWT.tokenRequest(assertion: assertion)) { status, body, response in
            GoogleJWT.tokenFailure(status: status, body: body,
                                   serverDate: GoogleJWT.httpDate(response.value(forHTTPHeaderField: "Date")), now: Date())
        }
        let token = try GoogleJWT.decodeToken(data, now: now)
        cached = (identity, token)
        return token.value
    }

    func clear() { cached = nil }
}

/// Google Analytics Data API realtime reports with a service account (scope `analytics.readonly`).
/// A read is three small reports: the 30-minute total, users per minute, and the top three pages or countries.
struct GoogleAnalyticsProvider: MetricsProvider {
    var kind: MetricsProviderKind { .googleAnalytics }

    func fetch(_ credentials: MetricsCredentials, scope: MetricsFetchScope, now: Date) async throws -> MetricsSnapshot {
        guard let account = GoogleServiceAccount.parse(credentials.key) else { throw MetricsFailure.notConfigured }
        let token = try await GoogleTokenCache.shared.token(for: account)
        let property = credentials.projectID, breakdown = credentials.analyticsBreakdown
        func report(_ report: GoogleAnalyticsAPI.Report) async throws -> Data {
            do {
                return try await MetricsHTTP.data(GoogleAnalyticsAPI.request(propertyID: property, report: report, accessToken: token))
            } catch MetricsFailure.invalidKey {
                // A token revoked early: mint a new one next time.
                await GoogleTokenCache.shared.clear()
                throw MetricsFailure.invalidKey
            }
        }
        async let total = report(.total)
        async let minutes = report(.perMinute)
        async let top = report(.top(breakdown))
        return .analytics(AnalyticsSnapshot(activeUsers: try GoogleAnalyticsAPI.total(try await total),
                                            perMinute: try GoogleAnalyticsAPI.perMinute(try await minutes),
                                            top: try GoogleAnalyticsAPI.top(try await top),
                                            breakdown: breakdown, fetchedAt: now))
    }
}
