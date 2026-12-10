import Foundation

/// Adapty Export Analytics API (`retrieveAnalyticsData`) with the app's secret key.
/// One chart per request, spaced under the 2-per-second limit. Days are cut in the app's Reporting timezone when the user
/// set it (else the Mac's) and sent as `Adapty-Tz`, so "today" is the dashboard's today.
/// Revenue is event-based (transaction date), refunds subtracted, in USD; the chosen basis (gross by default, as the
/// dashboard) is read from the revenue chart's matching entry. Levels (MRR, active subscriptions/trials) are today's.
/// Today's revenue decides success; a secondary chart that fails stays unknown instead of failing the read.
struct AdaptyProvider: MetricsProvider {
    var kind: MetricsProviderKind { .adapty }

    func fetch(_ credentials: MetricsCredentials, scope: MetricsFetchScope, now: Date) async throws -> MetricsSnapshot {
        let zone = credentials.adaptyTimeZone
        let basis = credentials.adaptyRevenueBasis
        let key = credentials.key
        let today = MetricsDayRange(days: 1, endingAt: now, timeZone: zone)
        var first = true
        func read(_ chart: AdaptyAPI.Chart, _ range: MetricsDayRange) async throws -> (value: Double?, unit: String?) {
            if !first { try await Task.sleep(for: AdaptyAPI.requestSpacing) }
            first = false
            let data = try await MetricsHTTP.data(AdaptyAPI.request(chart: chart, range: range, key: key, timeZone: zone))
            return try AdaptyAPI.value(data, chart: chart, basis: basis)
        }
        func secondary(_ chart: AdaptyAPI.Chart, _ range: MetricsDayRange) async throws -> (value: Double?, unit: String?)? {
            do { return try await read(chart, range) } catch is CancellationError { throw CancellationError() } catch { return nil }
        }
        let todayRevenue = try await read(.revenue, today)
        // Adapty shows every monetary chart in USD; the response's unit wins when it names a currency.
        let currency = AdaptyAPI.currency(todayRevenue.unit) ?? "USD"
        guard scope == .full else {
            return .revenue(RevenueSnapshot(provider: .adapty, currency: currency, today: todayRevenue.value, fetchedAt: now,
                                           dayKey: today.end, basis: basis))
        }
        let week = try await secondary(.revenue, MetricsDayRange(days: RevenueRange.week.days, endingAt: now, timeZone: zone))
        let month = try await secondary(.revenue, MetricsDayRange(days: RevenueRange.month.days, endingAt: now, timeZone: zone))
        // Levels read for today only, so the value is today's level whatever the chart's aggregation.
        let mrr = try await secondary(.mrr, today)
        let subscriptions = try await secondary(.subscriptionsActive, today)
        let trials = try await secondary(.trialsActive, today)
        func sameCurrency(_ reading: (value: Double?, unit: String?)?) -> Double? {
            guard let reading else { return nil }
            return AdaptyAPI.currency(reading.unit).map { $0 == currency } != false ? reading.value : nil
        }
        func count(_ reading: (value: Double?, unit: String?)?) -> Int? { reading?.value.map { Int($0.rounded()) } }
        return .revenue(RevenueSnapshot(provider: .adapty, currency: currency, today: todayRevenue.value,
                                       week: sameCurrency(week), month: sameCurrency(month), mrr: sameCurrency(mrr),
                                       activeSubscriptions: count(subscriptions), activeTrials: count(trials),
                                       fetchedAt: now, dayKey: today.end, basis: basis))
    }
}
