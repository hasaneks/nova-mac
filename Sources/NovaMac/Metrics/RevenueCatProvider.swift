import Foundation

/// RevenueCat REST API v2 with a secret key (`charts_metrics:overview:read`).
/// A full read is three requests (overview, today, 7 days) against a 25-per-minute limit.
struct RevenueCatProvider: MetricsProvider {
    var kind: MetricsProviderKind { .revenueCat }

    func fetch(_ credentials: MetricsCredentials, scope: MetricsFetchScope, now: Date) async throws -> MetricsSnapshot {
        let project = credentials.projectID, key = credentials.key
        let todayRange = MetricsDayRange(days: 1, endingAt: now, timeZone: RevenueCatAPI.timeZone)
        switch scope {
        case .today:
            let data = try await MetricsHTTP.data(RevenueCatAPI.revenueRequest(projectID: project, key: key, range: todayRange,
                                                                               currency: credentials.currency))
            let today = try RevenueCatAPI.decodeRevenue(data)
            guard today.value.isFinite else { throw MetricsFailure.invalidResponse }
            return .revenue(RevenueSnapshot(provider: .revenueCat, currency: today.currency, today: today.value, fetchedAt: now,
                                           dayKey: today.end_date ?? todayRange.end))
        case .full:
            let overview = try RevenueCatAPI.decodeOverview(
                try await MetricsHTTP.data(RevenueCatAPI.overviewRequest(projectID: project, key: key)))
            let currency = overview.currency
            let weekRange = MetricsDayRange(days: RevenueRange.week.days, endingAt: now, timeZone: RevenueCatAPI.timeZone)
            async let todayData = MetricsHTTP.data(RevenueCatAPI.revenueRequest(projectID: project, key: key, range: todayRange,
                                                                                currency: currency))
            async let weekData = MetricsHTTP.data(RevenueCatAPI.revenueRequest(projectID: project, key: key, range: weekRange,
                                                                               currency: currency))
            let today = try RevenueCatAPI.decodeRevenue(try await todayData)
            let week = try RevenueCatAPI.decodeRevenue(try await weekData)
            return .revenue(RevenueCatAPI.snapshot(overview: overview, today: today, week: week, fetchedAt: now))
        }
    }
}
