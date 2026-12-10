import Foundation

/// Short setup steps and the official pages they happen on, per metrics service.
/// Steps are string-catalog keys; menu names stay as the services print them.
public enum MetricsSetupGuide {
    public struct Link: Equatable, Sendable {
        /// String-catalog key of the button title.
        public var titleKey: String
        public var url: URL
    }

    /// 2–4 numbered steps.
    public static func steps(for kind: MetricsProviderKind, railwayTokenKind: RailwayTokenKind = .account) -> [String] {
        switch kind {
        case .revenueCat:
            // https://www.revenuecat.com/docs/projects/authentication, https://www.revenuecat.com/docs/api-v2
            ["setup.revenueCat.keys", "setup.revenueCat.new", "setup.revenueCat.permission", "setup.revenueCat.project"]
        case .adapty:
            // https://adapty.io/docs/export-analytics-api-authorization, https://adapty.io/docs/general
            ["setup.adapty.settings", "setup.adapty.secret", "setup.adapty.timezone"]
        case .googleAnalytics:
            // https://developers.google.com/analytics/devguides/reporting/data/v1/quickstart-client-libraries
            ["setup.analytics.api", "setup.analytics.account", "setup.analytics.access", "setup.analytics.property"]
        case .railway:
            // https://docs.railway.com/reference/public-api
            railwayTokenKind == .project ? ["setup.railway.project", "setup.railway.environment"]
                : ["setup.railway.account", "setup.railway.workspace"]
        }
    }

    /// The pages the steps happen on, in step order.
    public static func links(for kind: MetricsProviderKind, railwayTokenKind: RailwayTokenKind = .account) -> [Link] {
        switch kind {
        case .revenueCat:
            [Link(titleKey: "setup.openDashboard", url: URL(string: "https://app.revenuecat.com/")!)]
        case .adapty:
            [Link(titleKey: "setup.openDashboard", url: URL(string: "https://app.adapty.io/settings/general")!)]
        case .googleAnalytics:
            [Link(titleKey: "setup.analytics.link.api",
                  url: URL(string: "https://console.cloud.google.com/apis/library/analyticsdata.googleapis.com")!),
             Link(titleKey: "setup.analytics.link.accounts",
                  url: URL(string: "https://console.cloud.google.com/iam-admin/serviceaccounts")!),
             Link(titleKey: "setup.analytics.link.admin", url: URL(string: "https://analytics.google.com/analytics/web/")!)]
        case .railway:
            railwayTokenKind == .project
                ? [Link(titleKey: "setup.openDashboard", url: URL(string: "https://railway.com/dashboard")!)]
                : [Link(titleKey: "setup.openDashboard", url: URL(string: "https://railway.com/account/tokens")!)]
        }
    }
}
