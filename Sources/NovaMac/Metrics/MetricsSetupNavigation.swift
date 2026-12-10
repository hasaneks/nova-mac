import Observation

/// A request from the notch Metrics tab to show a service's setup in Studio › Notch, with its guide open.
@MainActor @Observable final class MetricsSetupNavigation {
    static let shared = MetricsSetupNavigation()
    /// Bumped per request so the same service can be asked for twice.
    private(set) var requestID = 0
    private(set) var focus: MetricsProviderKind?
    /// Set until Studio shows the Notch page for the request.
    var pendingSurface = false
    /// Set until the Notch page scrolls to the metrics settings once for the request.
    @ObservationIgnored private var pendingScroll = false
    /// The service whose guide opens once for the request.
    @ObservationIgnored private var pendingGuide: MetricsProviderKind?

    func request(_ kind: MetricsProviderKind?) {
        focus = kind
        pendingSurface = true
        pendingScroll = true
        pendingGuide = kind
        requestID += 1
    }

    /// True once per request: later visits to the page keep their own scroll position.
    func consumeScroll() -> Bool {
        defer { pendingScroll = false }
        return pendingScroll
    }

    /// True once per request for its service: a guide the user closed stays closed on the next visit.
    func consumeGuide(for kind: MetricsProviderKind) -> Bool {
        guard pendingGuide == kind else { return false }
        pendingGuide = nil
        return true
    }
}

extension AppRuntime {
    /// Opens Studio on the Notch page scrolled to the metrics settings (and the service's guide, when given).
    func showMetricsSetup(_ kind: MetricsProviderKind?) {
        MetricsSetupNavigation.shared.request(kind)
        showStudio()
    }
}
