import Foundation

/// A service the optional metrics tab reads. Each one has its own secret in the Keychain.
public enum MetricsProviderKind: String, Codable, CaseIterable, Sendable {
    case revenueCat, adapty, googleAnalytics, railway

    public enum Category: Sendable { case revenue, analytics, deploys }
    public enum ProjectIDRequirement: Sendable { case none, optional, required }

    /// Product names are not translated.
    public var displayName: String {
        switch self {
        case .revenueCat: "RevenueCat"
        case .adapty: "Adapty"
        case .googleAnalytics: "Google Analytics"
        case .railway: "Railway"
        }
    }
    /// The card title, short enough for a quarter of the panel.
    public var shortName: String { self == .googleAnalytics ? "Analytics" : displayName }
    public var category: Category {
        switch self {
        case .revenueCat, .adapty: .revenue
        case .googleAnalytics: .analytics
        case .railway: .deploys
        }
    }
    /// RevenueCat needs its project ID and GA4 a property ID; a Railway project ID narrows an account token
    /// to one project; Adapty keys are app-specific.
    public var projectIDRequirement: ProjectIDRequirement {
        switch self {
        case .revenueCat, .googleAnalytics: .required
        case .railway: .optional
        case .adapty: .none
        }
    }
    public var needsProjectID: Bool { projectIDRequirement == .required }
}

/// A provider's latest read, shaped by what the service measures.
public enum MetricsSnapshot: Equatable, Sendable {
    case revenue(RevenueSnapshot)
    case analytics(AnalyticsSnapshot)
    case deploys(DeploySnapshot)

    public var fetchedAt: Date {
        switch self {
        case .revenue(let value): value.fetchedAt
        case .analytics(let value): value.fetchedAt
        case .deploys(let value): value.fetchedAt
        }
    }
    public var revenue: RevenueSnapshot? { if case .revenue(let value) = self { value } else { nil } }
    public var analytics: AnalyticsSnapshot? { if case .analytics(let value) = self { value } else { nil } }
    public var deploys: DeploySnapshot? { if case .deploys(let value) = self { value } else { nil } }
}

/// The revenue window a chip selects.
public enum RevenueRange: String, Codable, CaseIterable, Sendable {
    case today, week, month
    /// Inclusive day count.
    public var days: Int {
        switch self {
        case .today: 1
        case .week: 7
        case .month: 28
        }
    }
}

/// Which revenue a provider's amounts are, as Adapty's revenue chart separates them: before the store's fee (gross),
/// after the fee (proceeds), or after the fee and taxes (net). Refunds are subtracted in all three.
public enum RevenueBasis: String, Codable, CaseIterable, Sendable {
    case gross, proceeds, net
}

/// Provider-agnostic revenue figures. A nil field is one the provider did not report; it is never zero-filled.
public struct RevenueSnapshot: Codable, Equatable, Sendable {
    public var provider: MetricsProviderKind
    /// ISO 4217 code the amounts are in.
    public var currency: String
    public var today: Double?
    public var week: Double?
    public var month: Double?
    public var mrr: Double?
    public var activeSubscriptions: Int?
    public var activeTrials: Int?
    public var newCustomers: Int?
    public var fetchedAt: Date
    /// The provider's calendar day `today` covers ("2026-10-19"); sales compare only within one day.
    public var dayKey: String?
    /// Which revenue `today`/`week`/`month` are; nil when the provider does not say.
    public var basis: RevenueBasis?

    public init(provider: MetricsProviderKind, currency: String, today: Double? = nil, week: Double? = nil, month: Double? = nil,
                mrr: Double? = nil, activeSubscriptions: Int? = nil, activeTrials: Int? = nil, newCustomers: Int? = nil,
                fetchedAt: Date, dayKey: String? = nil, basis: RevenueBasis? = nil) {
        self.provider = provider; self.currency = currency
        self.today = today; self.week = week; self.month = month; self.mrr = mrr
        self.activeSubscriptions = activeSubscriptions; self.activeTrials = activeTrials; self.newCustomers = newCustomers
        self.fetchedAt = fetchedAt; self.dayKey = dayKey; self.basis = basis
    }

    public func revenue(_ range: RevenueRange) -> Double? {
        switch range {
        case .today: today
        case .week: week
        case .month: month
        }
    }

    /// A today-only check updates today's figure and keeps the rest of the last full read.
    /// Nil when the check answers for another provider or currency: the caller keeps this read and asks for a full one.
    public func merging(today partial: RevenueSnapshot) -> RevenueSnapshot? {
        guard partial.provider == provider, partial.currency == currency, partial.basis == basis else { return nil }
        var copy = self
        copy.today = partial.today
        copy.dayKey = partial.dayKey
        copy.fetchedAt = partial.fetchedAt
        return copy
    }
}

/// Why a read failed, in the few cases the UI names.
public enum MetricsFailure: String, Error, Codable, Equatable, Sendable {
    case notConfigured, invalidKey, forbidden, notFound, rateLimited, offline, server, invalidResponse
    /// The provider refused a signed request as outside its time window: the Mac's clock is off.
    case clockSkew

    public static func status(_ code: Int) -> MetricsFailure? {
        switch code {
        case 200..<300: nil
        case 401: .invalidKey
        case 403: .forbidden
        case 404: .notFound
        case 429: .rateLimited
        case 500..<600: .server
        default: .invalidResponse
        }
    }
}

public struct MetricsProviderSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// RevenueCat project ID; unused by Adapty.
    public var projectID: String
    public init(enabled: Bool = false, projectID: String = "") { self.enabled = enabled; self.projectID = projectID }
    private enum CodingKeys: String, CodingKey { case enabled, projectID }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        projectID = try values.decodeIfPresent(String.self, forKey: .projectID) ?? ""
    }
}

/// Non-secret settings of the metrics tab. Keys live only in the Keychain.
public struct MetricsSettings: Codable, Equatable, Sendable {
    public var providers: [MetricsProviderKind: MetricsProviderSettings]
    /// Slow background check for new sales; off by default.
    public var newSaleMoments: Bool
    public var range: RevenueRange
    /// What the Google Analytics card lists under the live count.
    public var analyticsBreakdown: AnalyticsBreakdown
    /// Which header the Railway token goes in.
    public var railwayTokenKind: RailwayTokenKind
    /// A moment when a Railway deployment fails or finishes; off by default.
    public var deployMoments: Bool
    /// Which of Adapty's revenue figures the card shows; gross is the dashboard's default.
    public var adaptyRevenueBasis: RevenueBasis
    /// IANA zone of the Adapty app's Reporting timezone; empty follows the Mac.
    public var adaptyTimeZone: String

    public init(providers: [MetricsProviderKind: MetricsProviderSettings] = [:], newSaleMoments: Bool = false,
                range: RevenueRange = .today, analyticsBreakdown: AnalyticsBreakdown = .pages,
                railwayTokenKind: RailwayTokenKind = .account, deployMoments: Bool = false,
                adaptyRevenueBasis: RevenueBasis = .gross, adaptyTimeZone: String = "") {
        self.providers = providers; self.newSaleMoments = newSaleMoments; self.range = range
        self.analyticsBreakdown = analyticsBreakdown; self.railwayTokenKind = railwayTokenKind; self.deployMoments = deployMoments
        self.adaptyRevenueBasis = adaptyRevenueBasis; self.adaptyTimeZone = adaptyTimeZone
    }
    /// The zone Adapty days are cut in: the chosen Reporting timezone, else the Mac's.
    public func adaptyZone(fallback: TimeZone) -> TimeZone {
        adaptyTimeZone.isEmpty ? fallback : TimeZone(identifier: adaptyTimeZone) ?? fallback
    }
    public subscript(kind: MetricsProviderKind) -> MetricsProviderSettings {
        get { providers[kind] ?? MetricsProviderSettings() }
        set { providers[kind] = newValue }
    }
    /// Whether the opt-in hidden-tab check for this provider is on.
    public func momentsEnabled(for kind: MetricsProviderKind) -> Bool {
        switch kind.category {
        case .revenue: newSaleMoments
        case .deploys: deployMoments
        case .analytics: false
        }
    }
    private enum CodingKeys: String, CodingKey {
        case providers, newSaleMoments, range, analyticsBreakdown, railwayTokenKind, deployMoments, adaptyRevenueBasis, adaptyTimeZone
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Unknown provider names (from a newer build) are dropped instead of failing the whole value.
        let raw = (try? values.decodeIfPresent([String: MetricsProviderSettings].self, forKey: .providers)) ?? [:]
        providers = Dictionary(uniqueKeysWithValues: raw.compactMap { key, value in
            MetricsProviderKind(rawValue: key).map { ($0, value) }
        })
        newSaleMoments = try values.decodeIfPresent(Bool.self, forKey: .newSaleMoments) ?? false
        range = (try? values.decodeIfPresent(RevenueRange.self, forKey: .range)) ?? .today
        analyticsBreakdown = (try? values.decodeIfPresent(AnalyticsBreakdown.self, forKey: .analyticsBreakdown)) ?? .pages
        railwayTokenKind = (try? values.decodeIfPresent(RailwayTokenKind.self, forKey: .railwayTokenKind)) ?? .account
        deployMoments = (try? values.decodeIfPresent(Bool.self, forKey: .deployMoments)) ?? false
        adaptyRevenueBasis = (try? values.decodeIfPresent(RevenueBasis.self, forKey: .adaptyRevenueBasis)) ?? .gross
        let zone = (try? values.decodeIfPresent(String.self, forKey: .adaptyTimeZone)) ?? ""
        adaptyTimeZone = TimeZone(identifier: zone) == nil ? "" : zone
    }
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(Dictionary(uniqueKeysWithValues: providers.map { ($0.key.rawValue, $0.value) }), forKey: .providers)
        try values.encode(newSaleMoments, forKey: .newSaleMoments)
        try values.encode(range, forKey: .range)
        try values.encode(analyticsBreakdown, forKey: .analyticsBreakdown)
        try values.encode(railwayTokenKind, forKey: .railwayTokenKind)
        try values.encode(deployMoments, forKey: .deployMoments)
        try values.encode(adaptyRevenueBasis, forKey: .adaptyRevenueBasis)
        try values.encode(adaptyTimeZone, forKey: .adaptyTimeZone)
    }
}

/// When the tab reads again. Foreground reads only while the tab is on screen.
public enum MetricsSchedule {
    /// Automatic reads while visible.
    public static let visibleInterval: TimeInterval = 5 * 60
    /// Deploy state changes within minutes; Railway is read every minute while visible.
    public static let deployVisibleInterval: TimeInterval = 60
    /// The opt-in new-sale check while hidden.
    public static let backgroundInterval: TimeInterval = 15 * 60
    /// The opt-in deploy check while hidden.
    public static let deployBackgroundInterval: TimeInterval = 5 * 60
    /// The refresh button and the Test button cannot hammer the rate limits.
    public static let manualCooldown: TimeInterval = 30
    /// Railway's hourly limits are small (Free 100): its manual reads wait a minute.
    public static let deployManualCooldown: TimeInterval = 60

    public static func manualCooldown(for kind: MetricsProviderKind) -> TimeInterval {
        kind.category == .deploys ? deployManualCooldown : manualCooldown
    }

    public static func visibleInterval(for kind: MetricsProviderKind) -> TimeInterval {
        kind.category == .deploys ? deployVisibleInterval : visibleInterval
    }
    /// Nil for providers without a hidden-tab check (analytics).
    public static func backgroundInterval(for kind: MetricsProviderKind) -> TimeInterval? {
        switch kind.category {
        case .revenue: backgroundInterval
        case .deploys: deployBackgroundInterval
        case .analytics: nil
        }
    }

    public static func isDue(lastAttempt: Date?, now: Date, interval: TimeInterval) -> Bool {
        guard let lastAttempt else { return true }
        let age = now.timeIntervalSince(lastAttempt)
        // A clock set backwards counts as due rather than waiting out the gap.
        return age < 0 || age >= interval
    }
    public static func delayUntilDue(lastAttempt: Date?, now: Date, interval: TimeInterval) -> TimeInterval {
        guard let lastAttempt else { return 0 }
        let age = now.timeIntervalSince(lastAttempt)
        return age < 0 ? 0 : max(0, interval - age)
    }
}

/// An HTTP 429 answer; `retryAfter` is the parsed `Retry-After` delay when the response sent one.
public struct MetricsRateLimit: Error, Equatable, Sendable {
    public var retryAfter: TimeInterval?
    public init(retryAfter: TimeInterval?) { self.retryAfter = retryAfter }
}

/// Per-provider wait after a rate limit: the provider's `Retry-After` when given, otherwise exponential
/// (1, 2, 4 … minutes, at most 30). Every read (visible loop, background check, refresh, Test) waits it out.
public struct MetricsBackoff: Equatable, Sendable {
    public static let base: TimeInterval = 60
    public static let cap: TimeInterval = 30 * 60
    /// A larger `Retry-After` is treated as this, so a bad header cannot stop reads for days.
    public static let maximumRetryAfter: TimeInterval = 6 * 60 * 60

    public private(set) var strikes = 0
    public private(set) var since: Date?
    public private(set) var delay: TimeInterval = 0

    public init() {}

    public mutating func record(retryAfter: TimeInterval?, now: Date) {
        strikes += 1
        let exponential = min(Self.cap, Self.base * pow(2, Double(min(strikes - 1, 16))))
        if let retryAfter, retryAfter.isFinite {
            delay = min(max(retryAfter, 1), Self.maximumRetryAfter)
        } else {
            delay = exponential
        }
        since = now
    }

    /// A successful read clears the wait and the strike count.
    public mutating func reset() { self = MetricsBackoff() }

    /// Seconds left to wait. A clock set backwards ends the wait rather than stretching it.
    public func remaining(now: Date) -> TimeInterval {
        guard let since else { return 0 }
        let elapsed = now.timeIntervalSince(since)
        guard elapsed >= 0 else { return 0 }
        return max(0, delay - elapsed)
    }

    public func isBlocked(now: Date) -> Bool { remaining(now: now) > 0 }

    /// `Retry-After` as delay-seconds or an HTTP-date (RFC 9110 §10.2.3); nil when absent or unreadable.
    public static func retryAfter(_ header: String?, now: Date) -> TimeInterval? {
        guard let text = header?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if text.allSatisfy(\.isASCII), let seconds = Int(text) { return seconds >= 0 ? TimeInterval(seconds) : nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return max(0, date.timeIntervalSince(now)) }
        }
        return nil
    }
}

/// New sales from successive reads of today's revenue.
public enum RevenueSaleDetector {
    /// Smaller rises (rounding, conversion drift) are not announced.
    public static let minimumSale = 0.5

    /// The amount today's revenue rose by, when the two reads describe the same provider, currency and day.
    /// A first read, a new day, a drop (refund) or a rise under `minimumSale` is not a sale.
    public static func newSale(previous: RevenueSnapshot?, current: RevenueSnapshot) -> Double? {
        guard let previous, previous.provider == current.provider, previous.currency == current.currency,
              let day = current.dayKey, previous.dayKey == day,
              let before = previous.today, let after = current.today,
              before.isFinite, after.isFinite else { return nil }
        let delta = after - before
        return delta >= minimumSale ? delta : nil
    }
}

/// Validation of what the settings form accepts. Values are never echoed back.
public enum MetricsCredentialValidation {
    public static let maximumBytes = 512

    /// RevenueCat secret keys begin `sk_`; Adapty secret keys `secret_` (public SDK keys are refused);
    /// Railway tokens are opaque; Google Analytics takes a service-account key (stored minimized, see `GoogleServiceAccount`).
    public static func isValidKey(_ key: String, for provider: MetricsProviderKind) -> Bool {
        if provider == .googleAnalytics { return GoogleServiceAccount.parse(key) != nil }
        guard !key.isEmpty, key.utf8.count <= maximumBytes,
              key.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 0x20 && $0.value < 0x7F }) else { return false }
        switch provider {
        case .revenueCat: return key.hasPrefix("sk_") && key.count > 3
        case .adapty: return key.hasPrefix("secret_") && key.count > 7
        case .railway: return key.count >= 16
        case .googleAnalytics: return false
        }
    }

    /// RevenueCat project IDs (`proj1ab2c3d4`): letters, digits, `_` and `-`, at most 255.
    public static func isValidProjectID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 255 else { return false }
        return id.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "_" || $0 == "-" }
    }

    /// The identifier a provider takes: RevenueCat project, GA4 numeric property, Railway project UUID.
    public static func isValidProjectID(_ id: String, for provider: MetricsProviderKind) -> Bool {
        switch provider {
        case .revenueCat: return isValidProjectID(id)
        case .googleAnalytics: return (1...20).contains(id.count) && id.unicodeScalars.allSatisfy { $0.value >= 0x30 && $0.value <= 0x39 }
        case .railway:
            return (1...64).contains(id.count)
                && id.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "-" }
        case .adapty: return false
        }
    }

    /// Whether the settings' identifier lets the provider read: required ones must be valid, optional ones empty or valid.
    public static func projectIDSatisfied(_ id: String, for provider: MetricsProviderKind) -> Bool {
        switch provider.projectIDRequirement {
        case .none: true
        case .optional: id.isEmpty || isValidProjectID(id, for: provider)
        case .required: isValidProjectID(id, for: provider)
        }
    }
}

/// Amount and count text for the tab.
public enum RevenueFormat {
    /// Whole units from 1 000 up, cents below; very large values use the compact form ("$1.2M").
    public static func amount(_ value: Double, currency: String, locale: Locale) -> String {
        guard value.isFinite else { return "—" }
        let style = FloatingPointFormatStyle<Double>.Currency(code: currency, locale: locale)
        let magnitude = abs(value)
        if magnitude >= 1_000_000 {
            return value.formatted(style.notation(.compactName).precision(.fractionLength(0...1)))
        }
        return value.formatted(style.precision(.fractionLength(magnitude >= 1_000 ? 0 : 2)))
    }
    public static func count(_ value: Int, locale: Locale) -> String {
        value.formatted(.number.locale(locale))
    }
}
