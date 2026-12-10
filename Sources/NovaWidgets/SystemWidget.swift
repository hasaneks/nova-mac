import SwiftUI
import WidgetKit

/// CPU, memory and battery as Nova last sampled them: bars in small, rings in medium (the Batteries layout).
/// Older readings carry their age in the header.
struct SystemWidgetView: View {
    let entry: NovaEntry
    @NovaWidgetContext private var context

    var body: some View {
        Group {
            if let system = entry.snapshot?.system {
                content(system)
            } else {
                WidgetUnavailableView(entry: entry, symbol: "cpu", titleKey: "widget.system", missingKey: "status.noData")
            }
        }
        .environment(\.locale, entry.text.locale)
        .novaWidgetBackground(NovaWidgetStyle.cpu)
    }

    private struct Metric: Identifiable {
        var id: String { label }
        var label: String
        var value: Double?
        var color: Color
        var symbol: String
    }

    private func metrics(_ system: WidgetSnapshot.SystemSection) -> [Metric] {
        let text = entry.text
        var values = [Metric(label: text("system.cpu"), value: system.cpuPercent, color: NovaWidgetStyle.cpu, symbol: "cpu"),
                      Metric(label: text("system.memory"), value: system.memoryPercent, color: NovaWidgetStyle.memory, symbol: "memorychip")]
        if let battery = system.batteryPercent {
            values.append(Metric(label: text("system.battery"), value: battery, color: battery < 20 && system.charging != true ? .red : NovaWidgetStyle.battery,
                                 symbol: system.charging == true ? "battery.100percent.bolt" : battery < 20 ? "battery.25percent" : "battery.75percent"))
        }
        return values
    }

    private func percent(_ value: Double?) -> String {
        value.map { ($0 / 100).formatted(.percent.precision(.fractionLength(0)).locale(entry.text.locale)) } ?? "—"
    }

    /// "15 dk" since the sample, when it is old enough to matter; static so the header never widens.
    private func age(_ system: WidgetSnapshot.SystemSection) -> String? {
        guard system.isStale(at: entry.date) else { return nil }
        // Nova's own language, not the system's: the units come from the bundled catalog.
        let minutes = max(1, Int(entry.date.timeIntervalSince(system.sampledAt) / 60))
        return minutes < 60 ? "\(minutes) " + entry.text("unit.minutes") : "\(minutes / 60) " + entry.text("unit.hours")
    }

    @ViewBuilder private func content(_ system: WidgetSnapshot.SystemSection) -> some View {
        let items = metrics(system)
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(symbol: "gauge.with.dots.needle.67percent", title: entry.text("widget.system"), tint: NovaWidgetStyle.cpu,
                         trailing: age(system), trailingSymbol: "clock.arrow.circlepath")
            if context.family == .systemSmall {
                Spacer(minLength: 6)
                VStack(spacing: 9) { ForEach(items) { bar($0) } }
            } else {
                Spacer(minLength: 8)
                HStack(spacing: 12) { ForEach(items) { ring($0) } }
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func bar(_ metric: Metric) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: metric.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(context.tint(metric.color))
                    .frame(width: 14).widgetAccentable()
                Text(metric.label).font(WidgetStyle.captionStrong).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 2)
                Text(percent(metric.value)).font(WidgetStyle.number(14)).monospacedDigit().lineLimit(1)
            }
            WidgetBar(value: (metric.value ?? 0) / 100, tint: metric.color, height: 6)
                .opacity(metric.value == nil ? 0.5 : 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.label).accessibilityValue(percent(metric.value))
    }

    private func ring(_ metric: Metric) -> some View {
        let line: CGFloat = 7
        return VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.primary.opacity(context.fullColor ? 0.1 : 0.18), lineWidth: line)
                if let value = metric.value, value > 0 {
                    Circle().trim(from: 0, to: value / 100)
                        .stroke(context.tint(metric.color), style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .widgetAccentable()
                }
                VStack(spacing: 1) {
                    Image(systemName: metric.symbol).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(context.tint(metric.color)).widgetAccentable()
                    Text(percent(metric.value)).font(WidgetStyle.number(15)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(.horizontal, line + 3)
            }
            .padding(line / 2)
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 84)
            Text(metric.label).font(WidgetStyle.captionStrong).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.label).accessibilityValue(percent(metric.value))
    }
}
