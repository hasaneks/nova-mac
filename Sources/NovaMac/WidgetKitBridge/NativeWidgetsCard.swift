import SwiftUI

extension NativeWidgetKind {
    var titleKey: String {
        switch self {
        case .clock: "widget.clock"
        case .prayer: "widget.prayer"
        case .weather: "widget.weather"
        case .system: "widget.system"
        case .todo: "widget.todo"
        case .routines: "widgetkit.routines"
        case .home: "widget.home"
        case .homeDevice: "widgetkit.home.device"
        case .homeRoom: "widgetkit.home.room"
        case .homeScenes: "widgetkit.home.scenes"
        }
    }
    var symbol: String {
        switch self {
        case .clock: "clock.fill"
        case .prayer: "moon.stars.fill"
        case .weather: "cloud.sun.fill"
        case .system: "gauge.with.dots.needle.67percent"
        case .todo: "checklist"
        case .routines: "timer"
        case .home: "house.fill"
        case .homeDevice: "lightbulb.fill"
        case .homeRoom: "sofa.fill"
        case .homeScenes: "sparkles"
        }
    }
    var tint: Color {
        switch self {
        case .clock: .blue
        case .prayer: .indigo
        case .weather: .cyan
        case .system: .green
        case .todo: .orange
        case .routines: .pink
        case .home: .teal
        case .homeDevice: .yellow
        case .homeRoom: .brown
        case .homeScenes: .purple
        }
    }
}

extension WidgetKind {
    /// The native macOS widget that shows the same family, if any.
    var nativeWidget: NativeWidgetKind? {
        switch self {
        case .clock: .clock
        case .prayer: .prayer
        case .weather: .weather
        case .system: .system
        case .pomodoro, .water: .routines
        case .home: .home
        default: nil
        }
    }
}

/// The Widgets page card for the native macOS widgets: the kinds as chips (placed ones checked) and
/// where to add them. macOS has no API to open the widget gallery, so the card shows the path to it.
struct NativeWidgetsCard: View {
    var theme: Theme
    var accent: Color
    /// "Make room for macOS widgets"; nil hides the switch (gallery renders).
    var avoidNative: Binding<Bool>? = nil
    var writer = WidgetSnapshotWriter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NovaCard(theme: theme, padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    NovaIconTile(symbol: "square.grid.2x2.fill", color: accent, size: 30)
                    Text(L("widgetkit.title")).font(.system(size: 14, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if writer.active {
                        howTo
                    } else {
                        Label(L("widgetkit.unsigned"), systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.orange)
                    }
                }
                FlowChips(spacing: 6) {
                    ForEach(NativeWidgetKind.allCases, id: \.self) { chip($0) }
                }
                if let avoidNative {
                    Divider().opacity(0.5)
                    Toggle(isOn: avoidNative) {
                        Label(L("widgetkit.avoid"), systemImage: "rectangle.2.swap")
                    }.toggleStyle(.nova)
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: writer.placedKinds)
    }

    /// Right-click the desktop › Edit Widgets, as a glass capsule.
    private var howTo: some View {
        HStack(spacing: 6) {
            Image(systemName: "cursorarrow.click.2")
            Text(L("widgetkit.howTo"))
        }
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private func chip(_ kind: NativeWidgetKind) -> some View {
        let placed = writer.placedKinds?.contains(kind) == true
        return HStack(spacing: 5) {
            Image(systemName: placed ? "checkmark.circle.fill" : kind.symbol)
                .foregroundStyle(kind.tint)
                .contentTransition(.symbolEffect(.replace))
            Text(L(kind.titleKey)).lineLimit(1)
        }
        .font(.system(size: 11.5, weight: .semibold))
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(kind.tint.opacity(placed ? 0.18 : 0.09), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityValue(placed ? L("widgets.onDesktop") : "")
    }
}

/// Wraps chips onto as many lines as they need.
private struct FlowChips: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width { rows.append(Row()) }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

/// A small "macOS" mark on catalog cards whose family is also a native widget.
struct NativeWidgetBadge: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "square.grid.2x2.fill").font(.system(size: 8, weight: .bold))
            Text("macOS").font(.system(size: 9.5, weight: .bold))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(.regularMaterial, in: Capsule())
        .help(L("widgetkit.badge"))
        .accessibilityLabel(L("widgetkit.badge"))
    }
}
