import SwiftUI

/// Service health entry: picks the style stored on the widget.
struct HealthStyledWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color

    var body: some View {
        switch widget.resolvedStyle {
        case "grid": HealthGridWidget(store: store, size: size)
        default: HealthWidget(store: store, size: size)
        }
    }
}

/// Status board: one tile per service with a lit dot, its name and state.
private struct HealthGridWidget: View {
    @Bindable var store: AppStore
    var size: CGSize
    @Environment(\.widgetPalette) private var palette

    var body: some View {
        let snapshot = HealthCardSnapshot(store: store)
        let sizeClass = WidgetSizeClass(size)
        if snapshot.entries.isEmpty {
            WidgetEmptyState(kind: .health, status: snapshot.summary, size: size)
        } else if sizeClass == .tiny {
            dots(snapshot)
        } else {
            let compact = sizeClass == .small
            let spacing: CGFloat = compact ? 6 : 8
            let tileHeight: CGFloat = compact ? 30 : 46
            let columns = max(1, Int((size.width + spacing) / ((compact ? 64 : size.width >= 400 ? 120 : 80) + spacing)))
            let tileWidth = (size.width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
            let rows = max(1, Int((size.height - 26 + spacing) / (tileHeight + spacing)))
            let capacity = columns * rows
            let overflow = snapshot.entries.count > capacity ? snapshot.entries.count - capacity + 1 : 0
            let shown = Array(snapshot.entries.prefix(overflow > 0 ? capacity - 1 : capacity))
            VStack(alignment: .leading, spacing: spacing) {
                WidgetCaption(title: L("widget.health"), symbol: "waveform.path.ecg", tint: HealthWidget.color(snapshot.summaryState),
                              trailing: "\(snapshot.healthyCount)/\(snapshot.entries.count)")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns), spacing: spacing) {
                    ForEach(shown) { entry in tile(entry, compact: compact || tileWidth < 90, showsCode: tileWidth >= 130).frame(height: tileHeight) }
                    if overflow > 0 {
                        WidgetOverflowMark(count: overflow, compact: compact || tileWidth < 90, tile: true).frame(height: tileHeight)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func tile(_ entry: HealthCardSnapshot.Entry, compact: Bool, showsCode: Bool) -> some View {
        let color = HealthWidget.color(entry.state)
        let code = store.health.states[entry.endpoint.id]?.lastStatusCode
        return HStack(alignment: compact ? .center : .top, spacing: 5) {
            StatusDot(state: entry.state, lit: entry.state == .healthy || entry.state == .down)
                .padding(.top, compact ? 0 : 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.endpoint.name).font(.system(size: compact ? 11 : 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                if !compact {
                    HStack(spacing: 4) {
                        Text(L(entry.state.localizationKey)).foregroundStyle(entry.state == .healthy ? AnyShapeStyle(.secondary) : AnyShapeStyle(color))
                        if showsCode, let code { Text("· \(code)").monospacedDigit().foregroundStyle(.tertiary) }
                    }
                    .font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 6).padding(.trailing, 8).padding(.vertical, compact ? 0 : 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .leading : .topLeading)
        .background(palette.chip, in: RoundedRectangle(cornerRadius: WidgetMetrics.tileRadius(compact: compact), style: .continuous))
        .overlay {
            if entry.state == .down {
                RoundedRectangle(cornerRadius: WidgetMetrics.tileRadius(compact: compact), style: .continuous).strokeBorder(color.opacity(0.5), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.endpoint.name)
        .accessibilityValue(L(entry.state.localizationKey))
    }

    /// Tiny size: one dot per service, worst first.
    private func dots(_ snapshot: HealthCardSnapshot) -> some View {
        let columns = max(1, Int(sqrt(Double(snapshot.entries.count)).rounded(.up)))
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(10), spacing: 4), count: columns), spacing: 4) {
            ForEach(snapshot.entries.prefix(16)) { entry in
                HealthStateMark(state: entry.state, diameter: 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help(snapshot.summary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("widget.health")).accessibilityValue(snapshot.summary)
    }
}

/// A status light with a soft halo for confirmed states.
private struct StatusDot: View {
    var state: HealthState
    var lit: Bool
    var body: some View {
        HealthStateMark(state: state, diameter: 8)
            .background { if lit { Circle().fill(HealthWidget.color(state).opacity(0.3)).frame(width: 16, height: 16) } }
            .frame(width: 16, height: 8)
            .accessibilityHidden(true)
    }
}
