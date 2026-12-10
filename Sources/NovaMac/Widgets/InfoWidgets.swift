import AppKit
import SwiftUI

// MARK: - Clock

struct ClockWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color

    var body: some View {
        let context = ClockContext(widget: widget, store: store)
        let floating = widget.presentation == .floating
        Group {
            // A wide card pairs the digital time with a clock face instead of leaving half of it empty.
            if !floating && size.width > size.height * 2 && size.height >= 110 {
                HStack(spacing: 18) {
                    digital(context, width: size.width - size.height - 18, floating: false)
                    CompanionClockFace(date: store.now, calendar: context.calendar, accent: accent, showsSeconds: context.showsSeconds)
                        .frame(width: size.height, height: size.height)
                }
            } else {
                digital(context, width: size.width, floating: floating)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("widget.clock"))
        .accessibilityValue(context.time(store.now))
    }

    private func digital(_ context: ClockContext, width: CGFloat, floating: Bool) -> some View {
        let date = store.now
        let seconds = context.showsSeconds
        let main = context.parts(date)
        let full = context.parts(date, seconds: seconds)
        let secondsText = seconds ? date.formatted(Date.VerbatimFormatStyle(format: "\(second: .twoDigits)", locale: store.locale,
                                                                            timeZone: context.zone, calendar: context.calendar)) : nil
        let font = ClockFont(weight: weight, design: design)
        let metrics = ClockCardLayout(size: CGSize(width: width, height: size.height), sizeScale: widget.clock.sizeScale,
                                      showsDate: context.showsDate, main: main.digits, full: full.digits,
                                      period: main.period, seconds: secondsText, font: font, floating: floating)
        let shadow = floating ? Color.black.opacity(0.35) : .clear
        let alignment: HorizontalAlignment = metrics.centered ? .center : .leading
        return VStack(alignment: alignment, spacing: 0) {
            if metrics.showsDate {
                HStack(spacing: 6) {
                    Text(context.weekday(date)).novaAccentForeground(accent)
                    Text(context.day(date)).foregroundStyle(.secondary)
                }
                .font(.system(size: metrics.dateFontSize, weight: .semibold))
                .lineLimit(1)
                .shadow(color: shadow, radius: 6, y: 1)
                .padding(.bottom, metrics.centered ? metrics.dateFontSize * 0.6 : 0)
            }
            if !floating && !metrics.centered { Spacer(minLength: 0) }
            VStack(alignment: alignment, spacing: metrics.timeFontSize * 0.02) {
                HStack(alignment: .firstTextBaseline, spacing: metrics.timeFontSize * 0.1) {
                    timeText(metrics.split ? main.digits : full.digits, size: metrics.timeFontSize)
                    if !metrics.split, let period = main.period {
                        Text(period).font(.system(size: metrics.periodFontSize, weight: .semibold, design: design)).foregroundStyle(.secondary)
                    }
                }
                if metrics.split {
                    HStack(alignment: .firstTextBaseline, spacing: metrics.secondaryFontSize * 0.4) {
                        if let secondsText {
                            Text(secondsText).font(.system(size: metrics.secondaryFontSize, weight: .semibold, design: design)).monospacedDigit()
                        }
                        if let period = main.period {
                            Text(period).font(.system(size: metrics.secondaryFontSize, weight: .semibold, design: design))
                        }
                    }
                    .foregroundStyle(.secondary)
                    .padding(.leading, metrics.centered ? 0 : metrics.timeFontSize * 0.04)
                }
            }
            .lineLimit(1)
            .shadow(color: shadow, radius: 10, y: 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: metrics.centered ? .center : floating ? .bottomLeading : .topLeading)
    }

    private func timeText(_ value: String, size: CGFloat) -> some View {
        Text(value)
            .font(.system(size: size, weight: weight, design: design))
            .tracking(-size * ClockFont.tracking)
            .monospacedDigit().minimumScaleFactor(0.8)
    }

    private var weight: Font.Weight {
        switch widget.clock.weight { case .light: .light; case .regular: .regular; case .semibold: .semibold }
    }
    private var design: Font.Design {
        switch widget.clock.typography { case .standard: .default; case .rounded: .rounded; case .monospaced: .monospaced }
    }
}

/// Measures clock strings with the same system font the card draws, so sizes follow the real text width.
struct ClockFont {
    static let tracking: CGFloat = 0.025
    var weight: Font.Weight
    var design: Font.Design

    /// Width of `text` at a 1 pt font size, monospaced digits and card tracking included. Measure near the drawn
    /// size: below 20 pt the system font switches to wider text optics.
    func unitWidth(_ text: String, digits: Bool = true, weight override: Font.Weight? = nil, reference: CGFloat = 100) -> CGFloat {
        let nsWeight = Self.nsWeight(override ?? weight)
        var font = digits ? NSFont.monospacedDigitSystemFont(ofSize: reference, weight: nsWeight)
                          : NSFont.systemFont(ofSize: reference, weight: nsWeight)
        if let descriptor = font.fontDescriptor.withDesign(nsDesign), let designed = NSFont(descriptor: descriptor, size: reference) {
            font = designed
        }
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        let tracking = digits ? CGFloat(max(0, text.count - 1)) * reference * Self.tracking : 0
        return max(1, width - tracking) / reference
    }

    private var nsDesign: NSFontDescriptor.SystemDesign {
        switch design { case .rounded: .rounded; case .monospaced: .monospaced; default: .default }
    }
    private static func nsWeight(_ weight: Font.Weight) -> NSFont.Weight {
        switch weight {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        default: .regular
        }
    }
}

/// Digital clock sizes from the space and the actual time string. The size scale sets how much of the
/// fitting width the time takes; seconds and the day period move to a smaller line on narrow and tall cards.
struct ClockCardLayout {
    static let lineHeight: CGFloat = 1.2
    let timeFontSize: CGFloat
    let periodFontSize: CGFloat
    let secondaryFontSize: CGFloat
    let dateFontSize: CGFloat
    let showsDate: Bool
    /// Seconds and period sit on a second line under hours and minutes.
    let split: Bool
    /// Tall cards center the date and time block.
    let centered: Bool

    init(size: CGSize, sizeScale: Double, showsDate: Bool, main: String, full: String, period: String?, seconds: String?,
         font: ClockFont, floating: Bool = false) {
        let tall = !floating && size.height >= 220 && size.height > size.width * 1.05
        centered = tall
        split = (seconds != nil || period != nil) && (tall || size.width < 180)
        dateFontSize = tall ? min(20, max(13, size.width * 0.06)) : min(17, max(12, size.width * 0.045))
        let dateHeight = dateFontSize * Self.lineHeight + (tall ? dateFontSize * 0.6 : 4)
        let minimumTime: CGFloat = 20
        self.showsDate = showsDate && size.width >= 90 && size.height >= minimumTime * Self.lineHeight + dateHeight
        let available = CGSize(width: max(1, size.width), height: max(1, size.height - (self.showsDate ? dateHeight : 0)))

        let secondaryRatio: CGFloat = tall ? 0.3 : 0.36
        let periodRatio: CGFloat = 0.36
        // Width of the time line per point of font size.
        let unit: CGFloat
        let lines: CGFloat
        if split {
            let secondaryText = [seconds, period].compactMap { $0 }.joined(separator: "  ")
            unit = max(font.unitWidth(main), font.unitWidth(secondaryText, weight: .semibold) * secondaryRatio)
            lines = Self.lineHeight * (1 + secondaryRatio)
        } else {
            unit = font.unitWidth(seconds == nil ? main : full)
                + (period.map { 0.1 + font.unitWidth($0, digits: false, weight: .semibold) * periodRatio } ?? 0)
            lines = Self.lineHeight
        }
        let widthFit = available.width / unit
        let heightFit = available.height / lines
        // 1.0 leaves breathing room; 1.5 fills the width.
        let fill = min(1, 0.78 * sizeScale)
        timeFontSize = max(12, min(220, widthFit * fill, heightFit))
        periodFontSize = max(8, timeFontSize * periodRatio)
        secondaryFontSize = max(9, timeFontSize * secondaryRatio)
    }
}

// MARK: - System

struct SystemWidget: View {
    @Bindable var store: AppStore
    var size: CGSize
    static let cpuColor = NovaMetricColor.cpu
    static let memoryColor = NovaMetricColor.memory
    static let batteryColor = NovaMetricColor.battery

    private struct Gauge: Identifiable {
        var id: String { label }
        var label: String
        var symbol: String
        var value: Double?
        var color: Color
    }

    var body: some View {
        if let value = store.system.snapshot {
            let gauges = makeGauges(value)
            switch WidgetSizeClass(size) {
            case .tiny:
                Menu {
                    ForEach(gauges) { gauge in Text(gauge.label + " " + percentage(gauge.value)) }
                } label: { Image(systemName: "cpu") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(L("widget.system")).accessibilityValue(store.summary(for: .system))
            case .small:
                VStack(alignment: .leading, spacing: 9) {
                    WidgetCaption(title: L("widget.system"), symbol: "cpu", tint: Self.cpuColor)
                    ForEach(gauges) { gauge in bar(gauge) }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .medium, .large:
                let columns = CGFloat(gauges.count)
                let ring = max(44, min((size.width - 16 * (columns - 1)) / columns, size.height - 64, 104))
                VStack(spacing: 10) {
                    WidgetCaption(title: L("widget.system"), symbol: "cpu", tint: Self.cpuColor)
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        ForEach(gauges) { gauge in gaugeView(gauge, diameter: ring).frame(maxWidth: .infinity) }
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            WidgetEmptyState(kind: .system, status: store.summary(for: .system), size: size)
        }
    }

    private func makeGauges(_ value: SystemSnapshot) -> [Gauge] {
        let memory = value.totalMemoryBytes > 0 ? Double(value.usedMemoryBytes) / Double(value.totalMemoryBytes) * 100 : nil
        var gauges = [Gauge(label: L("system.cpu"), symbol: "cpu", value: value.cpuPercent, color: Self.cpuColor),
                      Gauge(label: L("system.memory"), symbol: "memorychip", value: memory, color: Self.memoryColor)]
        if let battery = value.batteryPercent {
            gauges.append(Gauge(label: L("system.battery"), symbol: value.isCharging == true ? "bolt.fill" : "battery.75percent",
                                value: battery, color: battery < 20 && value.isCharging != true ? .red : Self.batteryColor))
        }
        return gauges
    }

    /// System battery-widget style: a ring with the glyph inside and the value under it.
    private func gaugeView(_ gauge: Gauge, diameter: CGFloat) -> some View {
        VStack(spacing: 7) {
            NovaRing(progress: (gauge.value ?? 0) / 100, color: gauge.color, lineWidth: max(5, diameter * 0.1)) {
                Image(systemName: gauge.symbol).font(.system(size: diameter * 0.26, weight: .semibold)).foregroundStyle(gauge.color)
            }.frame(width: diameter, height: diameter)
            Text(percentage(gauge.value)).font(.system(size: max(13, diameter * 0.2), weight: .semibold)).monospacedDigit()
            Text(gauge.label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(gauge.label).accessibilityValue(percentage(gauge.value))
    }

    private func bar(_ gauge: Gauge) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: gauge.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(gauge.color)
                Text(gauge.label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(percentage(gauge.value)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            }
            ProgressBar(value: (gauge.value ?? 0) / 100, color: gauge.color, height: 5)
        }.accessibilityElement(children: .combine)
    }

    private func percentage(_ value: Double?) -> String {
        value.map { $0.formatted(.number.precision(.fractionLength(0)).locale(store.locale)) + "%" } ?? "—"
    }
}

struct ProgressBar: View {
    var value: Double
    var color: Color
    var height: CGFloat
    @Environment(\.widgetPalette) private var palette
    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(palette.track)
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: max(height, geometry.size.width * min(1, max(0, value))))
                }
        }.frame(height: height).accessibilityHidden(true)
    }
}

// MARK: - Service health

@MainActor
struct HealthCardSnapshot {
    struct Entry: Identifiable {
        var endpoint: HealthEndpoint
        var state: HealthState
        var id: UUID { endpoint.id }
    }
    let entries: [Entry]
    init(store: AppStore) {
        entries = store.document.healthEndpoints.filter(\.enabled).map {
            Entry(endpoint: $0, state: store.health.states[$0.id]?.state ?? .unknown)
        }.enumerated().sorted { lhs, rhs in
            let left = Self.priority(lhs.element.state), right = Self.priority(rhs.element.state)
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }
    var summaryState: HealthState { entries.first?.state ?? .unknown }
    var count: Int { entries.filter { $0.state.localizationKey == summaryState.localizationKey }.count }
    var healthyCount: Int { entries.filter { $0.state == .healthy }.count }
    var summary: String {
        entries.isEmpty ? L("status.notConfigured") : L(summaryState.localizationKey) + " · \(count)/\(entries.count)"
    }
    private static func priority(_ state: HealthState) -> Int {
        switch state {
        case .down: 0
        case .credentialsUnavailable, .connectionBlocked, .networkUnavailable: 1
        case .unknown, .paused: 2
        case .healthy: 3
        }
    }
}

struct HealthWidget: View {
    @Bindable var store: AppStore
    var size: CGSize

    var body: some View {
        let snapshot = HealthCardSnapshot(store: store)
        let sizeClass = WidgetSizeClass(size)
        if snapshot.entries.isEmpty {
            WidgetEmptyState(kind: .health, status: snapshot.summary, size: size)
        } else if sizeClass == .tiny {
            HealthStateMark(state: snapshot.summaryState, diameter: 12)
                .help(snapshot.summary)
                .accessibilityLabel(L("widget.health")).accessibilityValue(snapshot.summary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let rows = max(1, min(6, Int((size.height - 70) / 30)))
            let allHealthy = snapshot.healthyCount == snapshot.entries.count
            VStack(alignment: .leading, spacing: 8) {
                WidgetCaption(title: L("widget.health"), symbol: "waveform.path.ecg", tint: Self.color(snapshot.summaryState))
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "\(snapshot.healthyCount)/\(snapshot.entries.count)")
                        .font(.system(size: 28, weight: .semibold)).monospacedDigit()
                    Text(L(allHealthy ? "health.state.healthy" : snapshot.summaryState.localizationKey))
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Self.color(snapshot.summaryState))
                        .lineLimit(1)
                }
                ForEach(snapshot.entries.prefix(rows)) { entry in
                    HStack(spacing: 8) {
                        HealthStateMark(state: entry.state, diameter: 8).accessibilityHidden(true)
                        Text(entry.endpoint.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 4)
                        if size.width >= 190 {
                            Text(L(entry.state.localizationKey)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(entry.endpoint.name)
                    .accessibilityValue(L(entry.state.localizationKey))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    static func color(_ state: HealthState) -> Color {
        switch state {
        case .healthy: Color(red: 0.25, green: 0.75, blue: 0.42)
        case .down: Color(red: 0.95, green: 0.30, blue: 0.26)
        case .credentialsUnavailable, .connectionBlocked, .networkUnavailable: .orange
        case .unknown, .paused: .gray
        }
    }

    /// Shape for "Differentiate without color": the state reads from the glyph, not only its hue.
    static func symbol(_ state: HealthState) -> String {
        switch state {
        case .healthy: "checkmark.circle.fill"
        case .down: "xmark.circle.fill"
        case .credentialsUnavailable, .connectionBlocked, .networkUnavailable: "exclamationmark.triangle.fill"
        case .unknown, .paused: "questionmark.circle.fill"
        }
    }
}

/// A health state light; a state glyph instead when the user asks to differentiate without color.
struct HealthStateMark: View {
    var state: HealthState
    var diameter: CGFloat
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor

    var body: some View {
        if withoutColor {
            Image(systemName: HealthWidget.symbol(state)).font(.system(size: diameter * 1.3, weight: .semibold))
                .foregroundStyle(HealthWidget.color(state))
        } else {
            Circle().fill(HealthWidget.color(state)).frame(width: diameter, height: diameter)
        }
    }
}

