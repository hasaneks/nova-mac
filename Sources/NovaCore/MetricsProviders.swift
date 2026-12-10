import Foundation

/// Calendar-day strings ("2026-10-19") in one time zone, as the providers' date filters take them.
public struct MetricsDayRange: Equatable, Sendable {
    public var start: String
    public var end: String

    /// The inclusive `days`-long window ending on the day of `now` in `timeZone`.
    public init(days: Int, endingAt now: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        let first = calendar.date(byAdding: .day, value: -(max(1, days) - 1), to: today) ?? today
        start = Self.string(first, timeZone: timeZone)
        end = Self.string(today, timeZone: timeZone)
    }
    public static func string(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

// MARK: - RevenueCat REST API v2

/// RevenueCat REST API v2, Charts & Metrics domain (25 requests per minute per project).
/// Docs: https://www.revenuecat.com/docs/api-v2/charts-and-metrics
public enum RevenueCatAPI {
    public static let base = URL(string: "https://api.revenuecat.com/v2/")!
    /// RevenueCat's date filters are read as UTC days.
    public static let timeZone = TimeZone(identifier: "UTC")!

    /// `GET /projects/{project_id}/metrics/overview` (permission `charts_metrics:overview:read`).
    public static func overviewRequest(projectID: String, key: String) -> URLRequest? {
        request(path: "projects/\(projectID)/metrics/overview", query: [], key: key, projectID: projectID)
    }
    /// `GET /projects/{project_id}/metrics/revenue?start_date&end_date[&currency]` — inclusive; today may be partial.
    /// Without `currency` it answers in the project's primary currency while the overview defaults to USD,
    /// so callers pass the overview's currency.
    public static func revenueRequest(projectID: String, key: String, range: MetricsDayRange, currency: String? = nil) -> URLRequest? {
        var query = [URLQueryItem(name: "start_date", value: range.start), URLQueryItem(name: "end_date", value: range.end)]
        if let currency, supportedCurrencies.contains(currency) { query.append(URLQueryItem(name: "currency", value: currency)) }
        return request(path: "projects/\(projectID)/metrics/revenue", query: query, key: key, projectID: projectID)
    }
    /// The documented `currency` enum.
    public static let supportedCurrencies: Set<String> = ["USD", "EUR", "GBP", "AUD", "CAD", "JPY", "BRL", "KRW", "CNY", "MXN",
                                                          "SEK", "PLN", "NZD", "CHF"]
    private static func request(path: String, query: [URLQueryItem], key: String, projectID: String) -> URLRequest? {
        guard MetricsCredentialValidation.isValidProjectID(projectID),
              MetricsCredentialValidation.isValidKey(key, for: .revenueCat),
              var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false) else { return nil }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// `OverviewMetrics`: `{object, metrics: [{id, unit, period, value, …}], currency}`.
    public struct Overview: Decodable, Equatable, Sendable {
        public struct Metric: Decodable, Equatable, Sendable {
            public var id: String
            public var unit: String?
            public var period: String?
            public var value: Double
        }
        public var metrics: [Metric]
        public var currency: String?
    }
    /// `RevenueMetric`: `{object, start_date, end_date, currency, value, revenue_type}`.
    public struct Revenue: Decodable, Equatable, Sendable {
        public var currency: String
        public var value: Double
        public var start_date: String?
        public var end_date: String?
    }

    public static func decodeOverview(_ data: Data) throws -> Overview {
        do { return try JSONDecoder().decode(Overview.self, from: data) } catch { throw MetricsFailure.invalidResponse }
    }
    public static func decodeRevenue(_ data: Data) throws -> Revenue {
        do { return try JSONDecoder().decode(Revenue.self, from: data) } catch { throw MetricsFailure.invalidResponse }
    }

    /// Maps the documented overview metric ids; ids this build does not know are ignored.
    public static func snapshot(overview: Overview, today: Revenue?, week: Revenue?, fetchedAt: Date) -> RevenueSnapshot {
        let currency = overview.currency ?? today?.currency ?? week?.currency ?? "USD"
        func value(_ id: String, period: String? = nil) -> Double? {
            overview.metrics.first { $0.id == id && (period == nil || $0.period == period) && $0.value.isFinite }?.value
        }
        func count(_ id: String) -> Int? { value(id).map { Int($0.rounded()) } }
        // Revenue amounts from the range endpoint count only when in the overview's currency.
        func amount(_ metric: Revenue?) -> Double? {
            guard let metric, metric.currency == currency, metric.value.isFinite else { return nil }
            return metric.value
        }
        return RevenueSnapshot(provider: .revenueCat, currency: currency,
                               today: amount(today), week: amount(week), month: value("revenue", period: "P28D"),
                               mrr: value("mrr"), activeSubscriptions: count("active_subscriptions"),
                               activeTrials: count("active_trials"), newCustomers: count("new_customers"),
                               fetchedAt: fetchedAt, dayKey: today?.end_date ?? today?.start_date)
    }
}

// MARK: - Adapty Export Analytics API

/// Adapty Export Analytics API, `retrieveAnalyticsData` (2 requests per second per app).
/// Docs: https://adapty.io/docs/export-analytics-api, https://adapty.io/docs/api-export-analytics/operations/retrieveAnalyticsData
public enum AdaptyAPI {
    public static let endpoint = URL(string: "https://api-admin.adapty.io/api/v1/client-api/metrics/analytics/")!
    /// Requests are spaced so a full read stays under the per-app limit.
    public static let requestSpacing: Duration = .milliseconds(600)

    public enum Chart: String, Sendable, CaseIterable {
        case revenue, mrr
        case subscriptionsActive = "subscriptions_active"
        case trialsActive = "trials_active"
        /// A level at a point in time rather than a flow summed over days.
        public var isLevel: Bool { self != .revenue }
    }

    struct Body: Encodable {
        struct Filters: Encodable { var date: [String] }
        var chart_id: String
        var filters: Filters
        var period_unit: String
        var format: String
    }

    /// `POST` with `Authorization: Api-Key {secret}` and `Adapty-Tz` (optional IANA zone that groups the data). The dashboard
    /// cuts days in the app's Reporting timezone (App settings › General), so callers pass that zone, not blindly the Mac's.
    /// `date` is `[start, end]`, both included as the documented year sample `[2024-01-01, 2024-12-31]` reads; one day is `[day, day]`.
    public static func request(chart: Chart, range: MetricsDayRange, key: String, timeZone: TimeZone) -> URLRequest? {
        guard MetricsCredentialValidation.isValidKey(key, for: .adapty),
              let body = try? JSONEncoder().encode(Body(chart_id: chart.rawValue, filters: .init(date: [range.start, range.end]),
                                                         period_unit: "day", format: "json")) else { return nil }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("Api-Key " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(timeZone.identifier, forHTTPHeaderField: "Adapty-Tz")
        return request
    }

    /// `AnalyticsDataResponse`: `{data: {<metric>: MetricData}}`. `MetricData.value` is "the main value" over the whole
    /// date filter, aggregated by the metric's `default_aggregation`; `value_to` is the period's ending value when the
    /// metric has one. Amounts are in currency units (the documented sample describes $650 as 650), named by `unit`.
    public struct Response: Decodable, Sendable {
        public struct Metric: Decodable, Sendable {
            public var value: Double?
            public var value_to: Double?
            public var unit: String?
            public var default_aggregation: String?
        }
        public var data: [String: Metric]
    }

    /// The `data` key holding each revenue figure: the `revenue` chart answers with all three.
    public static func metricKey(_ basis: RevenueBasis) -> String {
        switch basis {
        case .gross: "revenue"
        case .proceeds: "proceeds"
        case .net: "net_revenue"
        }
    }

    /// The chart's main value. The `revenue` chart answers with `revenue` (before the store's fee), `proceeds` (after it)
    /// and `net_revenue` (after fee and taxes); `basis` picks one, never a fallback to another basis. `mrr` answers the same way.
    /// Level charts (MRR, active subscriptions, active trials) take the period's ending value when given, so a sum or
    /// average over the window never stands in for today's level. A lone entry under another name is the chart's value.
    /// A `null` or non-finite value is unknown (nil), not zero.
    public static func value(_ data: Data, chart: Chart, basis: RevenueBasis = .gross) throws -> (value: Double?, unit: String?) {
        let response: Response
        do { response = try JSONDecoder().decode(Response.self, from: data) } catch { throw MetricsFailure.invalidResponse }
        let metric: Response.Metric?
        if chart == .revenue {
            metric = response.data[metricKey(basis)]
        } else {
            // The `mrr` chart answers with the same `revenue`/`proceeds`/`net_revenue` entries as the revenue chart.
            metric = response.data[chart.rawValue] ?? (chart == .mrr ? response.data[metricKey(basis)] : nil)
                ?? (response.data.count == 1 ? response.data.first?.value : nil)
        }
        guard let metric else { throw MetricsFailure.invalidResponse }
        func finite(_ value: Double?) -> Double? { value.flatMap { $0.isFinite ? $0 : nil } }
        let value = chart.isLevel ? finite(metric.value_to) ?? finite(metric.value) : finite(metric.value)
        return (value, metric.unit)
    }

    /// An ISO 4217 code from a metric `unit` ("USD"); anything else ("percent") is not a currency.
    public static func currency(_ unit: String?) -> String? {
        guard let unit, unit.count == 3, unit.allSatisfy({ $0.isASCII && $0.isUppercase }) else { return nil }
        return unit
    }
}
