import Foundation
import Testing
import NovaCore

private let now = Date(timeIntervalSince1970: 1_792_400_000) // 2026-10-19 (UTC)

// Shaped like the RevenueCat API v2 OverviewMetrics sample, with the dashboard's overview metric ids.
private let overviewJSON = """
{
  "object": "overview_metrics",
  "metrics": [
    {"object": "overview_metric", "id": "active_trials", "name": "Active Trials", "description": "string", "unit": "#",
     "period": "P0D", "value": 34765, "last_updated_at": 1658399423658, "last_updated_at_iso8601": "2022-10-13 09:45:00.123000+00:00"},
    {"object": "overview_metric", "id": "active_subscriptions", "name": "Active Subscriptions", "description": "string", "unit": "#",
     "period": "P0D", "value": 1204, "last_updated_at": 1658399423658, "last_updated_at_iso8601": "2022-10-13 09:45:00.123000+00:00"},
    {"object": "overview_metric", "id": "mrr", "name": "MRR", "description": "string", "unit": "$",
     "period": "P28D", "value": 12450.5, "last_updated_at": null, "last_updated_at_iso8601": null},
    {"object": "overview_metric", "id": "revenue", "name": "Revenue", "description": "string", "unit": "$",
     "period": "P28D", "value": 13980.25, "last_updated_at": 1658399423658, "last_updated_at_iso8601": "2022-10-13 09:45:00.123000+00:00"},
    {"object": "overview_metric", "id": "new_customers", "name": "New Customers", "description": "string", "unit": "#",
     "period": "P28D", "value": 811, "last_updated_at": 1658399423658, "last_updated_at_iso8601": "2022-10-13 09:45:00.123000+00:00"},
    {"object": "overview_metric", "id": "some_future_metric", "name": "Future", "description": "string", "unit": "#",
     "period": "P0D", "value": 1, "last_updated_at": null, "last_updated_at_iso8601": null}
  ],
  "currency": "EUR"
}
"""

private func revenueJSON(_ value: Double, start: String, end: String, currency: String = "EUR") -> Data {
    Data("""
    {"object": "revenue_metric", "start_date": "\(start)", "end_date": "\(end)", "currency": "\(currency)",
     "value": \(value), "revenue_type": "revenue"}
    """.utf8)
}

// Shaped like the Adapty retrieveAnalyticsData sample: one entry per metric under `data`.
private func adaptyJSON(_ keys: [String: Double], unit: String = "USD") -> Data {
    let entries = keys.map { key, value in
        """
        "\(key)": {"data": [], "value": \(value), "value_from": null, "value_to": null, "compare_value_from": null,
          "compare_value_to": null, "title": "\(key)", "type": "multi", "default_aggregation": "sum",
          "description": "<div>Total money received</div>", "metric_name": "Revenue", "is_json": true,
          "unit": "\(unit)", "recommended_period": null}
        """
    }
    return Data(("{\"data\": {" + entries.joined(separator: ",") + "}}").utf8)
}

@Test func revenueTabIsOptInAndOlderDocumentsDecode() throws {
    #expect(!NotchPreferences.defaultContents.contains(.revenue))
    #expect(!NotchPreferences().enabledContents.contains(.revenue))
    let old = try JSONDecoder().decode(NotchPreferences.self, from: Data("{\"enabledContents\":[\"music\",\"clipboard\"]}".utf8))
    #expect(old.enabledContents == [.music, .clipboard])
    let opted = NotchPreferences(enabledContents: [.music, .revenue])
    let restored = try JSONDecoder().decode(NotchPreferences.self, from: JSONEncoder().encode(opted))
    #expect(restored.enabledContents == [.music, .revenue])
}

@Test func metricsSettingsDefaultOffAndRoundTrip() throws {
    let empty = try JSONDecoder().decode(MetricsSettings.self, from: Data("{}".utf8))
    #expect(empty == MetricsSettings())
    #expect(!empty.newSaleMoments)
    #expect(!empty[.revenueCat].enabled && !empty[.adapty].enabled)
    var settings = MetricsSettings(range: .week)
    settings[.revenueCat] = MetricsProviderSettings(enabled: true, projectID: "proj1ab2c3d4")
    settings.newSaleMoments = true
    let data = try JSONEncoder().encode(settings)
    #expect(try JSONDecoder().decode(MetricsSettings.self, from: data) == settings)
    // Never a key in the stored settings.
    #expect(!String(decoding: data, as: UTF8.self).contains("sk_"))
    let unknown = try JSONDecoder().decode(MetricsSettings.self, from: Data(
        "{\"providers\":{\"stripe\":{\"enabled\":true},\"adapty\":{\"enabled\":true}},\"range\":\"year\"}".utf8))
    #expect(unknown.providers.keys.sorted { $0.rawValue < $1.rawValue } == [.adapty])
    #expect(unknown.range == .today)
}

@Test func revenueCatRequestsFollowTheDocumentedShape() throws {
    let overview = try #require(RevenueCatAPI.overviewRequest(projectID: "proj1ab2c3d4", key: "sk_test123"))
    #expect(overview.url?.absoluteString == "https://api.revenuecat.com/v2/projects/proj1ab2c3d4/metrics/overview")
    #expect(overview.httpMethod == "GET")
    #expect(overview.value(forHTTPHeaderField: "Authorization") == "Bearer sk_test123")
    let week = MetricsDayRange(days: 7, endingAt: now, timeZone: RevenueCatAPI.timeZone)
    #expect(week == MetricsDayRange(days: 7, endingAt: now, timeZone: TimeZone(identifier: "UTC")!))
    #expect(week.start == "2026-10-13" && week.end == "2026-10-19")
    let revenue = try #require(RevenueCatAPI.revenueRequest(projectID: "proj1ab2c3d4", key: "sk_test123", range: week))
    #expect(revenue.url?.absoluteString
            == "https://api.revenuecat.com/v2/projects/proj1ab2c3d4/metrics/revenue?start_date=2026-10-13&end_date=2026-10-19")
    let euro = try #require(RevenueCatAPI.revenueRequest(projectID: "proj1ab2c3d4", key: "sk_test123", range: week, currency: "EUR"))
    #expect(euro.url?.query == "start_date=2026-10-13&end_date=2026-10-19&currency=EUR")
    let odd = try #require(RevenueCatAPI.revenueRequest(projectID: "proj1ab2c3d4", key: "sk_test123", range: week, currency: "TRY"))
    #expect(odd.url?.query == "start_date=2026-10-13&end_date=2026-10-19")
    // Path injection and wrong key kinds never build a request.
    #expect(RevenueCatAPI.overviewRequest(projectID: "../apps", key: "sk_test123") == nil)
    #expect(RevenueCatAPI.overviewRequest(projectID: "proj1", key: "appl_public") == nil)
}

@Test func revenueCatOverviewAndRevenueParse() throws {
    let overview = try RevenueCatAPI.decodeOverview(Data(overviewJSON.utf8))
    let today = try RevenueCatAPI.decodeRevenue(revenueJSON(312.4, start: "2026-10-19", end: "2026-10-19"))
    let week = try RevenueCatAPI.decodeRevenue(revenueJSON(2950, start: "2026-10-13", end: "2026-10-19"))
    let snapshot = RevenueCatAPI.snapshot(overview: overview, today: today, week: week, fetchedAt: now)
    #expect(snapshot.currency == "EUR")
    #expect(snapshot.mrr == 12450.5)
    #expect(snapshot.month == 13980.25)
    #expect(snapshot.today == 312.4 && snapshot.week == 2950)
    #expect(snapshot.activeSubscriptions == 1204 && snapshot.activeTrials == 34765 && snapshot.newCustomers == 811)
    #expect(snapshot.dayKey == "2026-10-19")
    #expect(snapshot.revenue(.month) == 13980.25)
    // A range total in another currency is not mixed in.
    let usd = try RevenueCatAPI.decodeRevenue(revenueJSON(10, start: "2026-10-19", end: "2026-10-19", currency: "USD"))
    #expect(RevenueCatAPI.snapshot(overview: overview, today: usd, week: nil, fetchedAt: now).today == nil)
    // Missing metrics stay nil, never zero.
    let sparse = try RevenueCatAPI.decodeOverview(Data("{\"object\":\"overview_metrics\",\"metrics\":[],\"currency\":\"USD\"}".utf8))
    let bare = RevenueCatAPI.snapshot(overview: sparse, today: nil, week: nil, fetchedAt: now)
    #expect(bare.mrr == nil && bare.month == nil && bare.activeSubscriptions == nil)
    #expect(throws: MetricsFailure.invalidResponse) { try RevenueCatAPI.decodeOverview(Data("<html>".utf8)) }
}

@Test func adaptyRequestAndResponseFollowTheDocumentedShape() throws {
    let zone = TimeZone(identifier: "Europe/Istanbul")!
    let range = MetricsDayRange(days: 28, endingAt: now, timeZone: zone)
    #expect(range.start == "2026-09-22" && range.end == "2026-10-19")
    let request = try #require(AdaptyAPI.request(chart: .revenue, range: range, key: "secret_live_abc.def", timeZone: zone))
    #expect(request.url?.absoluteString == "https://api-admin.adapty.io/api/v1/client-api/metrics/analytics/")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Api-Key secret_live_abc.def")
    #expect(request.value(forHTTPHeaderField: "Adapty-Tz") == "Europe/Istanbul")
    let bodyData = try #require(request.httpBody)
    let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
    #expect(body["chart_id"] as? String == "revenue")
    #expect((body["filters"] as? [String: Any])?["date"] as? [String] == ["2026-09-22", "2026-10-19"])
    #expect(body["format"] as? String == "json")
    #expect(AdaptyAPI.request(chart: .mrr, range: range, key: "public_live_abc", timeZone: zone) == nil)

    let revenue = try AdaptyAPI.value(adaptyJSON(["revenue": 640.5, "proceeds": 540, "net_revenue": 600]), chart: .revenue)
    #expect(revenue.value == 640.5)
    #expect(AdaptyAPI.currency(revenue.unit) == "USD")
    let active = try AdaptyAPI.value(adaptyJSON(["subscriptions_active": 98], unit: "count"), chart: .subscriptionsActive)
    #expect(active.value == 98)
    #expect(AdaptyAPI.currency("percent") == nil)
    #expect(throws: MetricsFailure.invalidResponse) { try AdaptyAPI.value(Data("{\"data\":{}}".utf8), chart: .mrr) }
    // A null value is unknown, not a failure; a lone entry under another name is the chart's value.
    let empty = try AdaptyAPI.value(Data("{\"data\":{\"mrr\":{\"value\":null,\"unit\":\"USD\"}}}".utf8), chart: .mrr)
    #expect(empty.value == nil && empty.unit == "USD")
    let renamed = try AdaptyAPI.value(Data("{\"data\":{\"trials\":{\"value\":12,\"unit\":\"count\"}}}".utf8), chart: .trialsActive)
    #expect(renamed.value == 12)
}

// The documented 200 sample of retrieveAnalyticsData (revenue chart): three entries, units in whole USD.
private let adaptyRevenueSample = """
{"data": {
  "revenue": {"data": [], "value": 650.0, "value_from": null, "value_to": null, "compare_value_from": null,
    "compare_value_to": null, "title": "revenue", "type": "multi", "default_aggregation": "sum",
    "description": "<div>Calculated before the store's fee. revenue = 5*$10 + 1*$100 + 10*$50 = $650</div>",
    "metric_name": "Revenue", "is_json": true, "unit": "USD", "recommended_period": null},
  "proceeds": {"data": [], "value": 552.5, "value_from": null, "value_to": null, "compare_value_from": null,
    "compare_value_to": null, "title": "revenue", "type": "multi", "default_aggregation": "sum",
    "description": "<div></div>", "metric_name": "Revenue", "is_json": true, "unit": "USD", "recommended_period": null},
  "net_revenue": {"data": [], "value": 470.25, "value_from": null, "value_to": null, "compare_value_from": null,
    "compare_value_to": null, "title": "revenue", "type": "multi", "default_aggregation": "sum",
    "description": "<div></div>", "metric_name": "Revenue", "is_json": true, "unit": "USD",
    "recommended_period": {"date_from": "2026-09-19", "date_to": "2026-10-19", "period_unit": "day"}}
}}
"""

@Test func adaptyRevenueBasisPicksItsOwnEntryInWholeUnits() throws {
    let data = Data(adaptyRevenueSample.utf8)
    // Gross is the dashboard's default and the documented "$650" reads as 650, not cents.
    #expect(try AdaptyAPI.value(data, chart: .revenue).value == 650)
    #expect(try AdaptyAPI.value(data, chart: .revenue, basis: .gross).value == 650)
    #expect(try AdaptyAPI.value(data, chart: .revenue, basis: .proceeds).value == 552.5)
    #expect(try AdaptyAPI.value(data, chart: .revenue, basis: .net).value == 470.25)
    #expect(AdaptyAPI.currency(try AdaptyAPI.value(data, chart: .revenue, basis: .net).unit) == "USD")
    // A missing basis is a failure, never another basis's figure.
    let grossOnly = adaptyJSON(["revenue": 10])
    #expect(throws: MetricsFailure.invalidResponse) { try AdaptyAPI.value(grossOnly, chart: .revenue, basis: .net) }
}

@Test func adaptyLevelsTakeThePeriodEndNotTheAggregate() throws {
    // A level chart over a window: `value` is an aggregate, `value_to` the ending level the dashboard headline shows.
    let mrr = Data("""
    {"data": {"mrr": {"data": [], "value": 5940.0, "value_from": 1900.0, "value_to": 1980.0, "default_aggregation": "sum",
      "unit": "USD"}}}
    """.utf8)
    #expect(try AdaptyAPI.value(mrr, chart: .mrr).value == 1980)
    let active = Data("{\"data\":{\"subscriptions_active\":{\"value\":98,\"value_to\":null,\"unit\":\"count\"}}}".utf8)
    #expect(try AdaptyAPI.value(active, chart: .subscriptionsActive).value == 98)
    // Revenue is a flow: the window's sum, never its last day.
    let revenue = Data("{\"data\":{\"revenue\":{\"value\":640.5,\"value_to\":12.0,\"unit\":\"USD\"}}}".utf8)
    #expect(try AdaptyAPI.value(revenue, chart: .revenue).value == 640.5)
    #expect(AdaptyAPI.Chart.revenue.isLevel == false && AdaptyAPI.Chart.mrr.isLevel && AdaptyAPI.Chart.trialsActive.isLevel)
}

@Test func adaptyMRRReadsTheBasisEntryLikeTheLiveAPI() throws {
    // The live `mrr` chart answers with revenue/proceeds/net_revenue entries, not one named `mrr`.
    let mrr = adaptyJSON(["revenue": 1.59, "proceeds": 1.35, "net_revenue": 1.2])
    #expect(try AdaptyAPI.value(mrr, chart: .mrr).value == 1.59)
    #expect(try AdaptyAPI.value(mrr, chart: .mrr, basis: .proceeds).value == 1.35)
    #expect(try AdaptyAPI.value(mrr, chart: .mrr, basis: .net).value == 1.2)
}

@Test func adaptyDaysFollowTheReportingTimezone() throws {
    // 22:30 UTC on 19 Oct is already 20 Oct in Istanbul: "today" depends on the zone the dashboard reports in.
    let late = ISO8601DateFormatter().date(from: "2026-10-19T22:30:00Z")!
    var settings = MetricsSettings()
    #expect(settings.adaptyZone(fallback: TimeZone(identifier: "Europe/Istanbul")!).identifier == "Europe/Istanbul")
    settings.adaptyTimeZone = "America/Los_Angeles"
    let zone = settings.adaptyZone(fallback: TimeZone(identifier: "Europe/Istanbul")!)
    let today = MetricsDayRange(days: 1, endingAt: late, timeZone: zone)
    #expect(today.start == "2026-10-19" && today.end == "2026-10-19")
    let istanbul = MetricsDayRange(days: 1, endingAt: late, timeZone: TimeZone(identifier: "Europe/Istanbul")!)
    #expect(istanbul.start == "2026-10-20" && istanbul.end == "2026-10-20")
    let request = try #require(AdaptyAPI.request(chart: .revenue, range: today, key: "secret_live_abc", timeZone: zone))
    #expect(request.value(forHTTPHeaderField: "Adapty-Tz") == "America/Los_Angeles")
    let bodyData = try #require(request.httpBody)
    let body = try #require(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
    #expect((body["filters"] as? [String: Any])?["date"] as? [String] == ["2026-10-19", "2026-10-19"])
    #expect(body["period_unit"] as? String == "day")
    // Settings round-trip; an unknown zone falls back to the Mac's.
    settings.adaptyRevenueBasis = .proceeds
    #expect(try JSONDecoder().decode(MetricsSettings.self, from: JSONEncoder().encode(settings)) == settings)
    let odd = try JSONDecoder().decode(MetricsSettings.self, from: Data("{\"adaptyTimeZone\":\"Mars/Base\"}".utf8))
    #expect(odd.adaptyTimeZone == "" && odd.adaptyRevenueBasis == .gross)
}

@Test func revenueOfAnotherBasisIsNotMergedIntoTheLastRead() {
    let full = RevenueSnapshot(provider: .adapty, currency: "USD", today: 10, week: 70, fetchedAt: now, dayKey: "2026-10-19", basis: .gross)
    let net = RevenueSnapshot(provider: .adapty, currency: "USD", today: 8, fetchedAt: now, dayKey: "2026-10-19", basis: .net)
    #expect(full.merging(today: net) == nil)
    let gross = RevenueSnapshot(provider: .adapty, currency: "USD", today: 12, fetchedAt: now, dayKey: "2026-10-19", basis: .gross)
    #expect(full.merging(today: gross)?.today == 12)
}

@Test func setupGuidesAreShortAndLinkToOfficialPages() {
    let hosts: [MetricsProviderKind: Set<String>] = [
        .revenueCat: ["app.revenuecat.com"], .adapty: ["app.adapty.io"],
        .googleAnalytics: ["console.cloud.google.com", "analytics.google.com"], .railway: ["railway.com"]]
    for kind in MetricsProviderKind.allCases {
        for tokenKind in RailwayTokenKind.allCases {
            let steps = MetricsSetupGuide.steps(for: kind, railwayTokenKind: tokenKind)
            #expect((2...4).contains(steps.count))
            #expect(steps.allSatisfy { $0.hasPrefix("setup.") })
            let links = MetricsSetupGuide.links(for: kind, railwayTokenKind: tokenKind)
            #expect(!links.isEmpty)
            #expect(links.allSatisfy { $0.url.scheme == "https" && hosts[kind]!.contains($0.url.host() ?? "") })
        }
    }
    #expect(MetricsSetupGuide.links(for: .railway).first?.url.path() == "/account/tokens")
    #expect(MetricsSetupGuide.links(for: .adapty).first?.url.path() == "/settings/general")
    #expect(MetricsSetupGuide.links(for: .googleAnalytics).first?.url.lastPathComponent == "analyticsdata.googleapis.com")
}

@Test func failuresMapFromStatusCodes() {
    #expect(MetricsFailure.status(200) == nil)
    #expect(MetricsFailure.status(401) == .invalidKey)
    #expect(MetricsFailure.status(403) == .forbidden)
    #expect(MetricsFailure.status(404) == .notFound)
    #expect(MetricsFailure.status(429) == .rateLimited)
    #expect(MetricsFailure.status(503) == .server)
    #expect(MetricsFailure.status(423) == .invalidResponse)
}

@Test func credentialsAreValidatedWithoutEchoing() {
    #expect(MetricsCredentialValidation.isValidKey("sk_abcDEF123", for: .revenueCat))
    #expect(!MetricsCredentialValidation.isValidKey("sk_", for: .revenueCat))
    #expect(!MetricsCredentialValidation.isValidKey("sk_abc def", for: .revenueCat))
    #expect(!MetricsCredentialValidation.isValidKey("sk_abc\n", for: .revenueCat))
    #expect(!MetricsCredentialValidation.isValidKey("appl_abc", for: .revenueCat))
    #expect(MetricsCredentialValidation.isValidKey("secret_live_Pj1P1xzM.2CvS", for: .adapty))
    #expect(!MetricsCredentialValidation.isValidKey("public_live_abc", for: .adapty))
    #expect(!MetricsCredentialValidation.isValidKey(String(repeating: "a", count: 600), for: .adapty))
    #expect(MetricsCredentialValidation.isValidProjectID("proj1ab2c3d4"))
    #expect(!MetricsCredentialValidation.isValidProjectID(""))
    #expect(!MetricsCredentialValidation.isValidProjectID("proj/1"))
    #expect(!MetricsCredentialValidation.isValidProjectID("projé"))
}

@Test func newSalesOnlyWithinOneDayAndCurrency() {
    let base = RevenueSnapshot(provider: .revenueCat, currency: "USD", today: 100, fetchedAt: now, dayKey: "2026-10-19")
    var up = base; up.today = 109.99
    #expect(abs((RevenueSaleDetector.newSale(previous: base, current: up) ?? 0) - 9.99) < 0.0001)
    #expect(RevenueSaleDetector.newSale(previous: nil, current: up) == nil)
    #expect(RevenueSaleDetector.newSale(previous: base, current: base) == nil)
    var refund = base; refund.today = 90
    #expect(RevenueSaleDetector.newSale(previous: base, current: refund) == nil)
    var nextDay = up; nextDay.dayKey = "2026-10-20"
    #expect(RevenueSaleDetector.newSale(previous: base, current: nextDay) == nil)
    var euro = up; euro.currency = "EUR"
    #expect(RevenueSaleDetector.newSale(previous: base, current: euro) == nil)
    var other = up; other.provider = .adapty
    #expect(RevenueSaleDetector.newSale(previous: base, current: other) == nil)
    var unknown = up; unknown.today = nil
    #expect(RevenueSaleDetector.newSale(previous: base, current: unknown) == nil)
    var drift = base; drift.today = 100.3
    #expect(RevenueSaleDetector.newSale(previous: base, current: drift) == nil)
    var small = base; small.today = 100.5
    #expect(RevenueSaleDetector.newSale(previous: base, current: small) == 0.5)
}

@Test func todayOnlyChecksMergeIntoTheLastFullRead() throws {
    let full = RevenueSnapshot(provider: .adapty, currency: "USD", today: 10, week: 70, month: 300, mrr: 250,
                               activeSubscriptions: 40, fetchedAt: now, dayKey: "2026-10-19")
    let partial = RevenueSnapshot(provider: .adapty, currency: "USD", today: 25, fetchedAt: now.addingTimeInterval(900), dayKey: "2026-10-19")
    let merged = try #require(full.merging(today: partial))
    #expect(merged.today == 25 && merged.week == 70 && merged.mrr == 250 && merged.activeSubscriptions == 40)
    #expect(merged.fetchedAt == partial.fetchedAt)
    var euro = partial; euro.currency = "EUR"
    #expect(full.merging(today: euro) == nil)
}

@Test func scheduleRespectsIntervals() {
    #expect(MetricsSchedule.isDue(lastAttempt: nil, now: now, interval: MetricsSchedule.visibleInterval))
    #expect(!MetricsSchedule.isDue(lastAttempt: now.addingTimeInterval(-60), now: now, interval: MetricsSchedule.visibleInterval))
    #expect(MetricsSchedule.isDue(lastAttempt: now.addingTimeInterval(-300), now: now, interval: MetricsSchedule.visibleInterval))
    #expect(MetricsSchedule.isDue(lastAttempt: now.addingTimeInterval(120), now: now, interval: MetricsSchedule.visibleInterval))
    #expect(MetricsSchedule.delayUntilDue(lastAttempt: now.addingTimeInterval(-60), now: now, interval: 300) == 240)
    #expect(MetricsSchedule.delayUntilDue(lastAttempt: nil, now: now, interval: 300) == 0)
}

@Test func amountsFormatByLocaleAndSize() {
    let us = Locale(identifier: "en_US")
    #expect(RevenueFormat.amount(12450.7, currency: "USD", locale: us) == "$12,451")
    #expect(RevenueFormat.amount(312.4, currency: "USD", locale: us) == "$312.40")
    #expect(RevenueFormat.amount(2_400_000, currency: "USD", locale: us) == "$2.4M")
    let tr = RevenueFormat.amount(12450, currency: "USD", locale: Locale(identifier: "tr_TR"))
    #expect(tr.contains("12.450") && tr.contains("$"))
    #expect(RevenueFormat.amount(.nan, currency: "USD", locale: us) == "—")
    #expect(RevenueFormat.count(34765, locale: us) == "34,765")
}

@Test func rateLimitBackoffHonorsRetryAfterAndGrowsExponentially() {
    #expect(MetricsBackoff.retryAfter("120", now: now) == 120)
    #expect(MetricsBackoff.retryAfter(" 0 ", now: now) == 0)
    #expect(MetricsBackoff.retryAfter("-5", now: now) == nil)
    #expect(MetricsBackoff.retryAfter(nil, now: now) == nil)
    #expect(MetricsBackoff.retryAfter("soon", now: now) == nil)
    // HTTP-date: `now` is 2026-10-19 08:53:20 GMT.
    #expect(MetricsBackoff.retryAfter("Mon, 19 Oct 2026 09:00:00 GMT", now: now) == 400)
    #expect(MetricsBackoff.retryAfter("Mon, 19 Oct 2026 08:00:00 GMT", now: now) == 0)

    var backoff = MetricsBackoff()
    #expect(!backoff.isBlocked(now: now))
    backoff.record(retryAfter: nil, now: now)
    #expect(backoff.remaining(now: now) == 60)
    backoff.record(retryAfter: nil, now: now)
    #expect(backoff.remaining(now: now) == 120)
    for _ in 0..<10 { backoff.record(retryAfter: nil, now: now) }
    #expect(backoff.remaining(now: now) == MetricsBackoff.cap)
    #expect(backoff.isBlocked(now: now.addingTimeInterval(29 * 60)))
    #expect(!backoff.isBlocked(now: now.addingTimeInterval(30 * 60)))
    // Retry-After wins over the exponential step, within a sane maximum.
    backoff.record(retryAfter: 15, now: now)
    #expect(backoff.remaining(now: now.addingTimeInterval(5)) == 10)
    backoff.record(retryAfter: 90 * 24 * 3600, now: now)
    #expect(backoff.remaining(now: now) == MetricsBackoff.maximumRetryAfter)
    // A clock set backwards ends the wait instead of stretching it.
    #expect(backoff.remaining(now: now.addingTimeInterval(-60)) == 0)
    backoff.reset()
    #expect(backoff.strikes == 0 && !backoff.isBlocked(now: now))
    backoff.record(retryAfter: nil, now: now)
    #expect(backoff.remaining(now: now) == 60)
}

@Test func railwayManualReadsWaitAMinute() {
    #expect(MetricsSchedule.manualCooldown(for: .railway) == 60)
    #expect(MetricsSchedule.manualCooldown(for: .revenueCat) == 30)
    #expect(MetricsSchedule.manualCooldown(for: .googleAnalytics) == 30)
    #expect(MetricsFailure(rawValue: "clockSkew") == .clockSkew)
}
