import SwiftUI

/// What a data page says while its feature is on but has nothing real to draw yet. Never demo data.
@MainActor struct StandbyEmptyContent {
    let source: StandbyDataSource
    let store: AppStore

    var symbol: String { source == .prayer ? "moon.stars.fill" : "cloud.sun.fill" }
    var color: Color { source == .prayer ? .teal : .cyan }
    var title: String { L(source == .prayer ? "standby.layout.prayerScene" : "standby.layout.weather") }
    var loading: Bool {
        switch source {
        case .prayer: store.prayerLoading
        case .weather: store.weather.status == .connecting
        }
    }
    var status: String {
        if loading { return L("status.loading") }
        return L(source == .prayer ? "standby.empty.prayer" : "weather.status.failed")
    }
}

/// Icon, title, status and a "Set location" hint on a dark plate.
struct StandbyEmptyCard: View {
    let content: StandbyEmptyContent
    var scale: CGFloat

    var body: some View {
        VStack(spacing: 16 * scale) {
            NovaIconTile(symbol: content.symbol, color: content.color, size: 64 * scale)
            VStack(spacing: 6 * scale) {
                Text(content.title)
                    .font(.system(size: 26 * scale, weight: .semibold))
                    .foregroundStyle(Color(white: 0.95))
                Text(content.status)
                    .font(.system(size: 20 * scale, weight: .regular))
                    .foregroundStyle(Color(white: 0.6))
            }
            .multilineTextAlignment(.center)
            .lineLimit(2)
            if content.loading {
                ProgressView().controlSize(.small).tint(.white)
            } else {
                Label(L("standby.empty.setLocation"), systemImage: "location.fill")
                    .font(.system(size: 18 * scale, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.85))
                    .padding(.horizontal, 18 * scale).padding(.vertical, 9 * scale)
                    .background(Capsule().fill(content.color.mix(with: .white, by: 0.25)))
            }
        }
        .padding(.horizontal, 44 * scale).padding(.vertical, 34 * scale)
        .standbyPlate(cornerRadius: 36 * scale, opacity: 0.4)
        .accessibilityElement(children: .combine)
    }
}

/// A prayer or weather page without data: the time stays useful, the card says what is missing.
struct StandbyEmptyPage: View {
    @Bindable var store: AppStore
    let source: StandbyDataSource
    var metrics: StandbyMetrics
    private var accent: Color { store.sceneAppearance.accent.color }

    var body: some View {
        let scale = metrics.scale
        VStack(spacing: 0) {
            StandbyDateLine(store: store, metrics: metrics, accent: accent)
            StandbyTimeText(value: StandbyText.time(store), size: min(metrics.content.height * 0.34, metrics.content.width * 0.22), accent: accent)
            Spacer(minLength: 24 * scale)
            StandbyEmptyCard(content: StandbyEmptyContent(source: source, store: store), scale: scale)
            Spacer(minLength: 0)
        }
        .offset(metrics.drift)
        .padding(metrics.insets)
        .frame(width: metrics.size.width, height: metrics.size.height)
        .background { StandbyGlow(color: accent, metrics: metrics) }
    }
}
