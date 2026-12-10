#if DEBUG
import AppKit
import SwiftUI

/// Debug gallery only: the Metrics tab with fixture figures that never reach the network or the Keychain,
/// written as `notch-expanded-revenue*.png` (empty, setup, data, errors, private), `notch-expanded-metrics*.png`
/// (GA4 and Railway, all four services, errors, private), `notch-peek-revenue-sale.png`, `notch-peek-deploy-failed.png`
/// and `notch-settings-metrics*.png` (keys saved, first setup).
@MainActor enum RevenueGallery {
    static func render(store: AppStore, shot: (String, Bool, Bool, NotchTab?, Date?, Bool, Bool) -> Void) {
        let original = store.document.notch
        let metrics = MetricsStore.shared
        let savedSettings = metrics.settings, savedSnapshots = metrics.snapshots, savedFailures = metrics.failures
        var notch = original
        notch.enabledContents.append(.revenue)
        store.setNotchPreferences(notch)
        metrics.galleryFixture(settings: MetricsSettings(), snapshots: [:])
        shot("notch-expanded-revenue-empty", true, false, .module(.revenue), nil, false, false)

        let settings = revenueSettings
        let fixtures = self.fixtures(now: Date())
        let revenue: [MetricsProviderKind: MetricsSnapshot] = [.revenueCat: fixtures[.revenueCat]!, .adapty: fixtures[.adapty]!]
        metrics.galleryFixture(settings: settings, snapshots: revenue)
        shot("notch-expanded-revenue", true, false, .module(.revenue), nil, false, false)

        // Services on without a saved key: each card opens its setup guide.
        metrics.galleryFixture(settings: settings, snapshots: [:], keysSaved: false)
        shot("notch-expanded-revenue-setup", true, false, .module(.revenue), nil, false, false)

        // An invalid key before any data, and a rate limit over the last good read.
        metrics.galleryFixture(settings: settings, snapshots: [.adapty: fixtures[.adapty]!],
                               failures: [.revenueCat: .invalidKey, .adapty: .rateLimited])
        shot("notch-expanded-revenue-errors", true, false, .module(.revenue), nil, false, false)

        metrics.galleryFixture(settings: settings, snapshots: revenue)
        var hidden = notch
        hidden.hideSensitiveData = true
        store.setNotchPreferences(hidden)
        shot("notch-expanded-revenue-private", true, false, .module(.revenue), nil, false, false)
        store.setNotchPreferences(notch)

        // GA4 live users and Railway deploys.
        var live = MetricsSettings(deployMoments: true)
        live[.googleAnalytics] = MetricsProviderSettings(enabled: true, projectID: "123456789")
        live[.railway] = MetricsProviderSettings(enabled: true)
        let liveSnapshots: [MetricsProviderKind: MetricsSnapshot] = [.googleAnalytics: fixtures[.googleAnalytics]!,
                                                                     .railway: fixtures[.railway]!]
        metrics.galleryFixture(settings: live, snapshots: liveSnapshots)
        shot("notch-expanded-metrics-live", true, false, .module(.revenue), nil, false, false)
        metrics.galleryFixture(settings: live, snapshots: [.railway: fixtures[.railway]!],
                               failures: [.googleAnalytics: .forbidden, .railway: .rateLimited])
        shot("notch-expanded-metrics-live-errors", true, false, .module(.revenue), nil, false, false)
        metrics.galleryFixture(settings: live, snapshots: liveSnapshots)
        store.setNotchPreferences(hidden)
        shot("notch-expanded-metrics-live-private", true, false, .module(.revenue), nil, false, false)
        store.setNotchPreferences(notch)

        var all = settings
        all[.googleAnalytics] = live[.googleAnalytics]
        all[.railway] = live[.railway]
        metrics.galleryFixture(settings: all, snapshots: fixtures)
        shot("notch-expanded-metrics-all", true, false, .module(.revenue), nil, false, false)

        store.moments.enqueue(NotchMoment(kind: .general, key: "revenue:revenueCat", symbol: NotchRevenueModule.symbol,
                                          title: L("revenue.newSale"),
                                          text: "+" + RevenueFormat.amount(9.99, currency: "USD", locale: store.locale) + " · RevenueCat",
                                          privateText: "RevenueCat", tone: .positive))
        shot("notch-peek-revenue-sale", false, false, nil, nil, true, false)
        store.moments.clear()
        if let failed = fixtures[.railway]?.deploys?.services.first(where: { $0.status == .failed }) {
            store.moments.enqueue(MetricsStore.deployMoment(DeployEvent(kind: .failed, service: failed), others: 1))
            shot("notch-peek-deploy-failed", false, false, nil, nil, true, false)
            store.moments.clear()
        }

        metrics.galleryFixture(settings: savedSettings, snapshots: savedSnapshots, failures: savedFailures)
        store.setNotchPreferences(original)
    }

    /// The settings section with every service on, in an off-screen window (AppKit controls draw only there).
    static func renderSettings(store: AppStore, into folder: URL) async {
        let metrics = MetricsStore.shared
        let savedSettings = metrics.settings, savedSnapshots = metrics.snapshots, savedFailures = metrics.failures
        var settings = revenueSettings
        settings[.googleAnalytics] = MetricsProviderSettings(enabled: true, projectID: "123456789")
        settings[.railway] = MetricsProviderSettings(enabled: true)
        settings.deployMoments = true
        // Keys saved (guides collapsed), then none saved (every guide open, as on first setup).
        for (name, keysSaved, height) in [("notch-settings-metrics", true, 1100.0), ("notch-settings-metrics-setup", false, 1560.0)] {
            metrics.galleryFixture(settings: settings, snapshots: [:], keysSaved: keysSaved)
            let view = Form { RevenueSettingsSection(store: store) }.formStyle(.grouped).frame(width: 620, height: height)
                .environment(\.colorScheme, .dark).background(Color(nsColor: .windowBackgroundColor))
            let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 620, height: height),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            let hosting = NSHostingView(rootView: view)
            hosting.frame = CGRect(x: 0, y: 0, width: 620, height: height)
            window.contentView = hosting
            window.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(1.5))
            hosting.layoutSubtreeIfNeeded()
            if let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
            }
            window.orderOut(nil)
            window.close()
        }
        metrics.galleryFixture(settings: savedSettings, snapshots: savedSnapshots, failures: savedFailures)
    }

    private static var revenueSettings: MetricsSettings {
        var settings = MetricsSettings(range: .week)
        settings[.revenueCat] = MetricsProviderSettings(enabled: true, projectID: "proj1ab2c3d4")
        settings[.adapty] = MetricsProviderSettings(enabled: true)
        return settings
    }

    private static func fixtures(now: Date) -> [MetricsProviderKind: MetricsSnapshot] {
        let revenueCat = RevenueSnapshot(provider: .revenueCat, currency: "USD", today: 312.4, week: 2_950, month: 13_980.25,
                                         mrr: 12_450.5, activeSubscriptions: 1_204, activeTrials: 87, newCustomers: 811,
                                         fetchedAt: now.addingTimeInterval(-3 * 60), dayKey: "fixture")
        let adapty = RevenueSnapshot(provider: .adapty, currency: "USD", today: 48.99, week: 640.5, month: 2_315,
                                     mrr: 1_980, activeSubscriptions: 98, activeTrials: 12,
                                     fetchedAt: now.addingTimeInterval(-40), dayKey: "fixture", basis: .gross)
        let minutes = (0..<30).map { index in Int(6 + 4 * sin(Double(index) / 3.2) + Double(index) / 4) }
        let analytics = AnalyticsSnapshot(activeUsers: 128, perMinute: minutes,
                                          top: [AnalyticsTopItem(name: "/pricing", users: 41), AnalyticsTopItem(name: "/", users: 33),
                                                AnalyticsTopItem(name: "/docs/install", users: 12)],
                                          breakdown: .pages, fetchedAt: now.addingTimeInterval(-90))
        func service(_ id: String, _ name: String, _ status: DeployStatus, minutesAgo: Double) -> DeployService {
            DeployService(projectID: "p1", projectName: "shop", serviceID: id, serviceName: name, environmentID: "e1",
                          deploymentID: "d-" + id, status: status, createdAt: now.addingTimeInterval(-minutesAgo * 60))
        }
        let deploys = DeploySnapshot(services: [service("s1", "api", .success, minutesAgo: 12),
                                                service("s2", "worker", .building, minutesAgo: 1),
                                                service("s3", "web", .failed, minutesAgo: 6),
                                                service("s4", "cron", .success, minutesAgo: 190),
                                                service("s5", "postgres", .success, minutesAgo: 2 * 24 * 60)],
                                     projectCount: 1, fetchedAt: now.addingTimeInterval(-20))
        return [.revenueCat: .revenue(revenueCat), .adapty: .revenue(adapty), .googleAnalytics: .analytics(analytics),
                .railway: .deploys(deploys)]
    }
}
#endif
