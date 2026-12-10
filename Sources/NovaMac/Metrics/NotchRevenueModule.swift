import SwiftUI

/// Metrics tab: range chips (when a revenue service is on), then one card per enabled service — revenue figures,
/// GA4 live users with a per-minute sparkline, Railway services with their latest deployment.
/// Reads run only while this view is on screen.
struct NotchRevenueModule: View {
    static let symbol = "chart.line.uptrend.xyaxis"
    let store: AppStore
    let isPrivate: Bool
    @Environment(\.notchControls) private var controls
    private var metrics: MetricsStore { MetricsStore.shared }

    var body: some View {
        Group {
            if metrics.enabledProviders.isEmpty {
                MetricsSetupCard().notchCard()
            } else {
                VStack(spacing: 10) {
                    header
                    HStack(spacing: 10) {
                        ForEach(metrics.enabledProviders, id: \.self) { kind in
                            card(kind)
                        }
                    }
                }
                .frame(height: 176)
            }
        }
        .onAppear { if !controls.previewOnly { metrics.loadKeyStateIfNeeded() } }
        .task(id: VisibleReads(providers: metrics.configuredProviders, breakdown: metrics.settings.analyticsBreakdown)) {
            guard !controls.previewOnly else { return }
            await metrics.visibleLoop()
        }
    }

    /// The visible loop restarts when the configured providers or the analytics breakdown change.
    private struct VisibleReads: Hashable {
        var providers: [MetricsProviderKind]
        var breakdown: AnalyticsBreakdown
    }

    @ViewBuilder private func card(_ kind: MetricsProviderKind) -> some View {
        let compact = metrics.enabledProviders.count > 2
        switch kind.category {
        case .revenue:
            RevenueProviderCard(kind: kind, range: metrics.settings.range, isPrivate: isPrivate, locale: store.locale)
        case .analytics:
            AnalyticsCard(kind: kind, isPrivate: isPrivate, locale: store.locale, compact: compact)
        case .deploys:
            DeploysCard(kind: kind, isPrivate: isPrivate, locale: store.locale, compact: compact)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if metrics.enabledProviders.contains(where: { $0.category == .revenue }) {
                ForEach(RevenueRange.allCases, id: \.self) { range in
                    let selected = metrics.settings.range == range
                    Button {
                        metrics.updateSettings { $0.range = range }
                    } label: {
                        Text(L("revenue.range." + range.rawValue))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(selected ? Color.black : Color.white.opacity(0.7))
                            .padding(.horizontal, 10).frame(height: 24)
                            .background(selected ? Color.white : Color.white.opacity(0.1), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(NotchControlStyle(shape: .capsule))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Spacer(minLength: 0)
            let busy = !metrics.refreshing.isEmpty
            Button {
                guard !controls.previewOnly else { return }
                Task { await metrics.refreshNow() }
            } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(busy ? 0.35 : 0.75))
                    .frame(width: 26, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(NotchControlStyle(shape: .circle))
            .disabled(busy || metrics.configuredProviders.isEmpty)
            .help(L("action.refresh"))
            .accessibilityLabel(L("action.refresh"))
        }
    }
}

// MARK: - Setup

/// No service on: one button per service, each opening its setup guide in Studio.
private struct MetricsSetupCard: View {
    @Environment(\.notchControls) private var controls

    var body: some View {
        HStack(spacing: 12) {
            NotchUnavailable(symbol: NotchRevenueModule.symbol, title: L("notch.content.revenue"), status: L("setup.connect"))
            HStack(spacing: 8) {
                ForEach(MetricsProviderKind.allCases, id: \.self) { kind in
                    Button {
                        guard !controls.previewOnly else { return }
                        AppRuntime.shared.showMetricsSetup(kind)
                    } label: {
                        VStack(spacing: 5) {
                            MetricsGlyph(kind: kind).frame(width: 20, height: 20).foregroundStyle(Color.white.opacity(0.85))
                            Text(kind.shortName).font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.6)).lineLimit(1)
                        }
                        .frame(width: 74, height: 58)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(NotchControlStyle())
                    .help(L("setup.howTo"))
                    .accessibilityLabel(kind.displayName + ", " + L("setup.howTo"))
                }
            }
        }
    }
}

/// Opens a service's setup guide in Studio; the notch placeholder of a service that is on but not connected.
private struct MetricsSetupButton: View {
    let kind: MetricsProviderKind
    @Environment(\.notchControls) private var controls

    var body: some View {
        Button {
            guard !controls.previewOnly else { return }
            AppRuntime.shared.showMetricsSetup(kind)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "key.fill").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.6)).accessibilityHidden(true)
                Text(L("status.notConfigured")).font(.system(size: 14, weight: .medium)).lineLimit(2)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.45)).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(NotchControlStyle())
        .help(L("setup.howTo"))
    }
}

// MARK: - Shared card parts

/// Title row (glyph, name, age or warning) and the placeholder shown before a first read.
private struct MetricsCardFrame<Content: View>: View {
    let kind: MetricsProviderKind
    let locale: Locale
    var trailing: String? = nil
    @ViewBuilder let content: (MetricsSnapshot) -> Content
    private var metrics: MetricsStore { MetricsStore.shared }

    var body: some View {
        let snapshot = metrics.snapshots[kind]
        let failure = metrics.failures[kind]
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                MetricsGlyph(kind: kind).frame(width: 16, height: 16).foregroundStyle(Color.white.opacity(0.85))
                Text(kind.shortName).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.white.opacity(0.7))
                    .lineLimit(1).layoutPriority(1)
                if let trailing {
                    Text(trailing).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.white.opacity(0.45)).lineLimit(1)
                }
                Spacer(minLength: 4)
                status(snapshot: snapshot, failure: failure)
            }
            if let snapshot {
                content(snapshot)
            } else {
                Spacer(minLength: 6)
                placeholder(failure: failure)
                Spacer(minLength: 0)
            }
        }
        .notchCard(padding: 14)
    }

    @ViewBuilder private func status(snapshot: MetricsSnapshot?, failure: MetricsFailure?) -> some View {
        if let failure, snapshot != nil {
            Label(RevenueText.failure(failure), systemImage: "exclamationmark.triangle.fill")
                .labelStyle(.titleAndIcon)
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(NotchLive.awaitingYellow).lineLimit(1)
        } else if let snapshot, metrics.enabledProviders.count <= 2 {
            // Three or more cards leave no room for the age beside the name; failures still show.
            TimelineView(.everyMinute) { context in
                Text(RevenueText.age(snapshot.fetchedAt, now: context.date, locale: locale))
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(Color.white.opacity(0.45)).lineLimit(1)
            }
        } else if metrics.refreshing.contains(kind) {
            ProgressView().controlSize(.mini).tint(.white)
        }
    }

    @ViewBuilder private func placeholder(failure: MetricsFailure?) -> some View {
        let configured = metrics.isConfigured(kind)
        if failure == .notConfigured || (failure == nil && !configured) {
            MetricsSetupButton(kind: kind)
        } else {
            readState(failure: failure)
        }
    }

    @ViewBuilder private func readState(failure: MetricsFailure?) -> some View {
        let (symbol, text, color): (String, String, Color) = {
            if let failure, failure != .notConfigured {
                return ("exclamationmark.triangle.fill", RevenueText.failure(failure), NotchLive.awaitingYellow)
            }
            return ("hourglass", L("status.loading"), Color.white.opacity(0.6))
        }()
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(color).accessibilityHidden(true)
            Text(text).font(.system(size: 14, weight: .medium)).lineLimit(2)
        }
    }
}

private struct MetricsStat: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(Color.white.opacity(0.5)).lineLimit(1)
        }
    }
}

private let hiddenValue = "•••"

// MARK: - Revenue

private struct RevenueProviderCard: View {
    let kind: MetricsProviderKind
    let range: RevenueRange
    let isPrivate: Bool
    let locale: Locale

    var body: some View {
        MetricsCardFrame(kind: kind, locale: locale) { snapshot in
            if let revenue = snapshot.revenue {
                Spacer(minLength: 6)
                Text(amount(revenue.revenue(range), currency: revenue.currency))
                    .font(.novaNumber(30, weight: .medium)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                    .animation(NotchLive.numberAnimation, value: revenue.revenue(range))
                Text(RevenueText.title(revenue.basis) + " · " + L("revenue.range." + range.rawValue))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.white.opacity(0.5)).lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 12) {
                    MetricsStat(title: L("revenue.mrr"), value: amount(revenue.mrr, currency: revenue.currency))
                    MetricsStat(title: L("revenue.subscriptions"), value: count(revenue.activeSubscriptions))
                    MetricsStat(title: L("revenue.trials"), value: count(revenue.activeTrials))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func amount(_ value: Double?, currency: String) -> String {
        guard let value else { return "—" }
        return isPrivate ? hiddenValue : RevenueFormat.amount(value, currency: currency, locale: locale)
    }
    private func count(_ value: Int?) -> String {
        guard let value else { return "—" }
        return isPrivate ? hiddenValue : RevenueFormat.count(value, locale: locale)
    }
}

// MARK: - Analytics

private struct AnalyticsCard: View {
    let kind: MetricsProviderKind
    let isPrivate: Bool
    let locale: Locale
    let compact: Bool

    var body: some View {
        MetricsCardFrame(kind: kind, locale: locale) { snapshot in
            if let analytics = snapshot.analytics {
                Spacer(minLength: 6)
                HStack(alignment: .bottom, spacing: 10) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(isPrivate ? hiddenValue : RevenueFormat.count(analytics.activeUsers, locale: locale))
                            .font(.novaNumber(30, weight: .medium)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .contentTransition(.numericText())
                            .animation(NotchLive.numberAnimation, value: analytics.activeUsers)
                        Text(L("analytics.activeUsers"))
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.white.opacity(0.5)).lineLimit(1)
                    }
                    .layoutPriority(1)
                    MinuteSparkline(values: isPrivate ? [] : analytics.perMinute)
                        .frame(minWidth: 40, maxWidth: .infinity).frame(height: 30)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 8)
                if analytics.top.isEmpty {
                    MetricsStat(title: L("analytics.breakdown." + analytics.breakdown.rawValue), value: "—")
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(analytics.top.prefix(compact ? 2 : 3).enumerated()), id: \.offset) { _, item in
                            MetricsStat(title: isPrivate ? hiddenValue : item.name,
                                        value: isPrivate ? hiddenValue : RevenueFormat.count(item.users, locale: locale))
                                .frame(maxWidth: 120, alignment: .leading)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Thirty one-minute bars, oldest left; the current minute is brightest. Empty values draw a flat baseline.
private struct MinuteSparkline: View {
    let values: [Int]
    var body: some View {
        Canvas { context, size in
            let count = 30
            let gap: CGFloat = 1.5
            let width = max(1, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))
            let peak = max(values.max() ?? 0, 1)
            for index in 0..<count {
                let value = index < values.count ? values[index] : 0
                let height = max(2, size.height * CGFloat(value) / CGFloat(peak))
                let rect = CGRect(x: CGFloat(index) * (width + gap), y: size.height - height, width: width, height: height)
                let opacity = index == count - 1 ? 0.95 : (value > 0 ? 0.55 : 0.18)
                context.fill(Path(roundedRect: rect, cornerRadius: min(width / 2, 1.5)), with: .color(.white.opacity(opacity)))
            }
        }
    }
}

// MARK: - Deploys

private struct DeploysCard: View {
    let kind: MetricsProviderKind
    let isPrivate: Bool
    let locale: Locale
    let compact: Bool
    private var metrics: MetricsStore { MetricsStore.shared }
    private static let rowLimit = 4

    var body: some View {
        let services = metrics.snapshots[kind]?.deploys?.displayOrder ?? []
        let overflow = max(0, services.count - Self.rowLimit)
        MetricsCardFrame(kind: kind, locale: locale, trailing: overflow > 0 ? "+" + String(overflow) : nil) { snapshot in
            if let deploys = snapshot.deploys {
                Spacer(minLength: 6)
                if deploys.services.isEmpty {
                    Text(L("status.noData")).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white.opacity(0.6))
                    Spacer(minLength: 0)
                } else {
                    TimelineView(.everyMinute) { context in
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(deploys.displayOrder.prefix(Self.rowLimit)) { service in
                                row(service, multipleProjects: deploys.projectCount > 1, now: context.date)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func row(_ service: DeployService, multipleProjects: Bool, now: Date) -> some View {
        let phase = service.status?.phase
        let detail = service.environmentName ?? (multipleProjects ? service.projectName : nil)
        let statusText = service.status.map { L("deploy.status." + $0.key) } ?? L("status.noData")
        let trailing: String = {
            if phase == .live, let date = service.createdAt { return DeployText.age(date, now: now, locale: locale) }
            return statusText
        }()
        return HStack(spacing: 7) {
            Circle().fill(DeployText.color(phase)).frame(width: 7, height: 7)
                .overlay { if phase == .inProgress { Circle().stroke(DeployText.color(phase).opacity(0.4), lineWidth: 3) } }
            Text(isPrivate ? hiddenValue : service.serviceName)
                .font(.system(size: 12, weight: .semibold)).lineLimit(1).layoutPriority(1)
            if let detail, !detail.isEmpty, !isPrivate, !compact {
                Text(detail).font(.system(size: 10, weight: .medium)).foregroundStyle(Color.white.opacity(0.45)).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(trailing)
                .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                .foregroundStyle(phase == .failed ? NotchLive.alertRed : phase == .inProgress ? NotchLive.awaitingYellow
                                 : Color.white.opacity(0.5))
                .lineLimit(1)
        }
        .frame(height: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([isPrivate ? kind.displayName : service.serviceName, statusText,
                             service.createdAt.map { DeployText.age($0, now: now, locale: locale) } ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

@MainActor enum DeployText {
    static func color(_ phase: DeployStatus.Phase?) -> Color {
        switch phase {
        case .live?: Color(red: 0.3, green: 0.85, blue: 0.45)
        case .inProgress?: NotchLive.awaitingYellow
        case .failed?: NotchLive.alertRed
        default: Color.white.opacity(0.3)
        }
    }
    /// "3 min" / "2 h": one unit, narrow.
    static func age(_ date: Date, now: Date, locale: Locale) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        guard seconds >= 60 else { return L("revenue.justNow") }
        return Duration.seconds(seconds).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 1).locale(locale))
    }
}

@MainActor enum RevenueText {
    static func failure(_ failure: MetricsFailure) -> String {
        switch failure {
        case .notConfigured: L("status.notConfigured")
        case .offline: L("status.offline")
        default: L("revenue.error." + failure.rawValue)
        }
    }
    /// "Revenue", or which revenue when the provider names it (gross, proceeds, net).
    static func title(_ basis: RevenueBasis?) -> String {
        basis.map { L("revenue.title." + $0.rawValue) } ?? L("revenue.title")
    }
    static func age(_ date: Date, now: Date, locale: Locale) -> String {
        guard now.timeIntervalSince(date) >= 60 else { return L("revenue.justNow") }
        return date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated).locale(locale))
    }
}

/// Original monochrome marks for the services (not their brand assets): a ringed coin, a stepped bar,
/// a live pulse and a length of track.
struct MetricsGlyph: View {
    let kind: MetricsProviderKind
    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let rect = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            let color = GraphicsContext.Shading.foreground
            func dim(_ opacity: Double) -> GraphicsContext { var copy = context; copy.opacity = opacity; return copy }
            switch kind {
            case .revenueCat:
                context.stroke(Path(ellipseIn: rect.insetBy(dx: side * 0.08, dy: side * 0.08)), with: color, lineWidth: side * 0.12)
                context.fill(Path(ellipseIn: rect.insetBy(dx: side * 0.33, dy: side * 0.33)), with: color)
            case .adapty:
                let bar = side * 0.22, gap = side * 0.11
                for index in 0..<3 {
                    let height = side * (0.38 + 0.25 * Double(index))
                    let x = rect.minX + side * 0.06 + Double(index) * (bar + gap)
                    let path = Path(roundedRect: CGRect(x: x, y: rect.maxY - height - side * 0.06, width: bar, height: height),
                                    cornerRadius: bar * 0.35)
                    context.fill(path, with: color)
                }
            case .googleAnalytics:
                let center = CGPoint(x: rect.midX, y: rect.midY)
                context.fill(Path(ellipseIn: CGRect(x: center.x - side * 0.12, y: center.y - side * 0.12,
                                                    width: side * 0.24, height: side * 0.24)), with: color)
                for (radius, opacity) in [(0.29, 1.0), (0.45, 0.6)] {
                    for start in [-50.0, 130.0] {
                        var arc = Path()
                        arc.addArc(center: center, radius: side * radius, startAngle: .degrees(start), endAngle: .degrees(start + 100),
                                   clockwise: false)
                        dim(opacity).stroke(arc, with: color,
                                       style: StrokeStyle(lineWidth: side * 0.1, lineCap: .round))
                    }
                }
            case .railway:
                // A track running into the distance: rails converge upward, ties shrink.
                func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: rect.minX + side * x, y: rect.minY + side * y) }
                func railX(_ y: Double, left: Bool) -> Double {
                    let t = (y - 0.08) / 0.86
                    return left ? 0.4 - 0.3 * t : 0.6 + 0.3 * t
                }
                var rails = Path()
                for left in [true, false] {
                    rails.move(to: point(railX(0.08, left: left), 0.08))
                    rails.addLine(to: point(railX(0.94, left: left), 0.94))
                }
                context.stroke(rails, with: color, style: StrokeStyle(lineWidth: side * 0.11, lineCap: .round))
                var ties = Path()
                for y in [0.3, 0.56, 0.84] {
                    ties.move(to: point(railX(y, left: true) - 0.06, y))
                    ties.addLine(to: point(railX(y, left: false) + 0.06, y))
                }
                dim(0.6).stroke(ties, with: color, style: StrokeStyle(lineWidth: side * 0.09, lineCap: .round))
            }
        }
        .accessibilityHidden(true)
    }
}
