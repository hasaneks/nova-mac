import Charts
import SwiftUI

/// System family entry: picks the style stored on the widget.
struct SystemStyledWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color

    var body: some View {
        switch widget.resolvedStyle {
        case "graph": SystemGraphWidget(store: store, size: size)
        case "battery": SystemBatteryWidget(store: store, size: size)
        default: SystemWidget(store: store, size: size)
        }
    }
}

// MARK: - Graph

/// CPU and RAM over the last minute as two soft area lines.
private struct SystemGraphWidget: View {
    @Bindable var store: AppStore
    var size: CGSize
    /// The provider's last minute of readings (kept in memory only, shared with the notch charts).
    private var history: SystemHistory { store.system.history }

    var body: some View {
        Group {
            if let snapshot = store.system.snapshot {
                content(snapshot)
            } else {
                WidgetEmptyState(kind: .system, status: store.summary(for: .system), size: size)
            }
        }
    }

    @ViewBuilder private func content(_ snapshot: SystemSnapshot) -> some View {
        let samples = history.samples
        let memory = snapshot.memoryPercent
        switch WidgetSizeClass(size) {
        case .tiny:
            chart(samples, now: snapshot.sampledAt, cpuOnly: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .help(L("system.cpu") + " " + percentage(snapshot.cpuPercent))
        case .small:
            VStack(alignment: .leading, spacing: 6) {
                readout(L("system.cpu"), percentage(snapshot.cpuPercent), color: SystemWidget.cpuColor, big: true)
                chart(samples, now: snapshot.sampledAt, cpuOnly: false)
            }
        case .medium, .large:
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    readout(L("system.cpu"), percentage(snapshot.cpuPercent), color: SystemWidget.cpuColor, big: true)
                    readout(L("system.memory"), percentage(memory), color: SystemWidget.memoryColor, big: true)
                    Spacer(minLength: 0)
                    if size.width >= 260 {
                        Text(Duration.seconds(60).formatted(.units(allowed: [.seconds], width: .abbreviated).locale(store.locale))).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                chart(samples, now: snapshot.sampledAt, cpuOnly: false)
            }
        }
    }

    private func readout(_ label: String, _ value: String, color: Color, big: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
            Text(value).font(.novaNumber(big ? 24 : 16)).monospacedDigit().lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(value)
    }

    private func chart(_ samples: [SystemSample], now: Date, cpuOnly: Bool) -> some View {
        Chart {
            ForEach(samples, id: \.date) { sample in
                if let cpu = sample.cpu {
                    AreaMark(x: .value("t", sample.date), y: .value("v", cpu), series: .value("s", "cpu\(sample.segment)"), stacking: .unstacked)
                        .foregroundStyle(LinearGradient(colors: [SystemWidget.cpuColor.opacity(0.35), SystemWidget.cpuColor.opacity(0)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("t", sample.date), y: .value("v", cpu), series: .value("s", "cpu\(sample.segment)"))
                        .foregroundStyle(SystemWidget.cpuColor)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                }
            }
            if !cpuOnly {
                ForEach(samples, id: \.date) { sample in
                    if let memory = sample.memory {
                        LineMark(x: .value("t", sample.date), y: .value("v", memory), series: .value("s", "ram\(sample.segment)"))
                            .foregroundStyle(SystemWidget.memoryColor)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.monotone)
                    }
                }
            }
            if samples.count == 1, let only = samples.first {
                if let cpu = only.cpu { PointMark(x: .value("t", only.date), y: .value("v", cpu)).foregroundStyle(SystemWidget.cpuColor) }
                if !cpuOnly, let memory = only.memory {
                    PointMark(x: .value("t", only.date), y: .value("v", memory)).foregroundStyle(SystemWidget.memoryColor)
                }
            }
        }
        .chartXScale(domain: now.addingTimeInterval(-SystemHistory.window)...now)
        .chartYScale(domain: 0...100)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(values: [0, 50, 100]) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3])).foregroundStyle(Color.primary.opacity(0.15))
            }
        }
        .chartLegend(.hidden)
        .accessibilityHidden(true)
    }

    private func percentage(_ value: Double?) -> String {
        value.map { $0.formatted(.number.precision(.fractionLength(0)).locale(store.locale)) + "%" } ?? "—"
    }
}

// MARK: - Battery

/// Battery widget look: a heavy ring around the laptop glyph, the percent and the charge state.
private struct SystemBatteryWidget: View {
    @Bindable var store: AppStore
    var size: CGSize

    var body: some View {
        if let snapshot = store.system.snapshot {
            if let percent = snapshot.batteryPercent {
                battery(percent: percent, charging: snapshot.isCharging == true)
            } else {
                WidgetEmptyState(kind: .system, status: L("system.noBattery"), size: size)
            }
        } else {
            WidgetEmptyState(kind: .system, status: store.summary(for: .system), size: size)
        }
    }

    private func color(_ percent: Double, charging: Bool) -> Color {
        if charging { return NovaMetricColor.charging }
        if percent <= 20 { return NovaMetricColor.low }
        return NovaMetricColor.charging
    }

    @ViewBuilder private func battery(percent: Double, charging: Bool) -> some View {
        let tint = color(percent, charging: charging)
        let value = percent.formatted(.number.precision(.fractionLength(0)).locale(store.locale)) + "%"
        // Not charging can also mean full on power, so only charging is stated.
        let state = charging ? Self.sentence(L("system.charging")) : nil
        Group {
            switch WidgetSizeClass(size) {
            case .tiny:
                ring(percent: percent, tint: tint, charging: charging, diameter: min(size.width, size.height))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .small:
                VStack(spacing: 6) {
                    ring(percent: percent, tint: tint, charging: charging, diameter: max(36, min(size.width, size.height - 26)))
                    Text(value).font(.novaNumber(16)).monospacedDigit()
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .medium, .large:
                if size.width > size.height * 1.35 {
                    HStack(spacing: 22) {
                        ring(percent: percent, tint: tint, charging: charging, diameter: min(size.height, 150, size.width - 190))
                        VStack(alignment: .leading, spacing: 6) {
                            Label(L("system.battery"), systemImage: "laptopcomputer")
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                            Text(value).font(.novaNumber(min(52, size.height * 0.32))).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.6)
                            HStack(spacing: 8) {
                                BatteryGlyph(level: percent / 100, tint: tint, charging: charging).frame(width: 40, height: 18)
                                if let state {
                                    Text(state).font(.system(size: 13, weight: .medium)).foregroundStyle(tint).lineLimit(1)
                                }
                            }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 10) {
                        ring(percent: percent, tint: tint, charging: charging, diameter: max(60, min(size.width - 20, size.height - 46)))
                        HStack(spacing: 6) {
                            Text(value).font(.novaNumber(22)).monospacedDigit()
                            if charging { Image(systemName: "bolt.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(tint) }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("system.battery"))
        .accessibilityValue(state.map { value + ", " + $0 } ?? value)
    }

    private func ring(percent: Double, tint: Color, charging: Bool, diameter: CGFloat) -> some View {
        NovaRing(progress: percent / 100, color: tint, lineWidth: max(4, diameter * 0.11)) {
            Image(systemName: "laptopcomputer").font(.system(size: diameter * 0.28, weight: .medium))
                .foregroundStyle(.primary)
                .overlay(alignment: .topTrailing) {
                    if charging {
                        Image(systemName: "bolt.fill").font(.system(size: diameter * 0.15, weight: .heavy)).foregroundStyle(tint)
                            .offset(x: diameter * 0.08, y: -diameter * 0.1)
                    }
                }
        }
        .frame(width: diameter, height: diameter)
    }

    /// "şarj oluyor" → "Şarj oluyor" in the app language.
    static func sentence(_ text: String) -> String {
        guard let first = text.first else { return text }
        return String(first).uppercased(with: Localization.shared.locale) + text.dropFirst()
    }
}

/// Horizontal battery outline filled to the level.
private struct BatteryGlyph: View {
    var level: Double
    var tint: Color
    var charging: Bool
    var body: some View {
        GeometryReader { geometry in
            let body = CGSize(width: geometry.size.width * 0.9, height: geometry.size.height)
            HStack(spacing: geometry.size.width * 0.02) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: body.height * 0.3, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.35), lineWidth: 1.2)
                    RoundedRectangle(cornerRadius: body.height * 0.2, style: .continuous)
                        .fill(tint)
                        .frame(width: max(2, (body.width - 5) * min(1, max(0, level))))
                        .padding(2.5)
                }
                .frame(width: body.width, height: body.height)
                Capsule().fill(Color.primary.opacity(0.35)).frame(width: geometry.size.width * 0.06, height: body.height * 0.38)
            }
        }
        .accessibilityHidden(true)
    }
}
