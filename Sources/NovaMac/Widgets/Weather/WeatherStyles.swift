import SwiftUI

/// Weather family entry: picks the style stored on the widget. Shows content only for real, verified data.
struct WeatherStyledWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color

    var body: some View {
        if store.document.weather.enabled, let snapshot = store.weather.snapshot,
           store.weather.status == .ready || store.weather.status == .stale {
            let context = WeatherContext(snapshot: snapshot, preferences: store.document.weather,
                                         status: store.weather.status, locale: store.locale, now: store.now)
            Group {
                if WidgetSizeClass(size) == .tiny {
                    WeatherTinyContent(context: context, size: size)
                } else {
                    switch widget.resolvedStyle {
                    case "card": WeatherCardStyle(context: context, size: size)
                    case "minimal": WeatherMinimalStyle(context: context, size: size)
                    case "weekly":
                        if context.days.count >= 3 { WeatherWeeklyStyle(context: context, size: size) }
                        else { WeatherCardStyle(context: context, size: size) }
                    default: WeatherSceneStyle(context: context, size: size)
                    }
                }
            }
            .foregroundStyle(.white)
            .accessibilityElement(children: .contain)
        } else {
            WidgetEmptyState(kind: .weather, status: L("weather.status." + store.weather.status.rawValue), size: size)
        }
    }
}

/// Surface behind weather content: the animated scene for "scene", a calm gradient for the others.
struct WeatherStyledBackground: View {
    @Bindable var store: AppStore
    var style: String

    var body: some View {
        if let snapshot = store.weather.snapshot {
            let now = store.now
            let kind = WeatherSceneKind(condition: snapshot.condition)
            let phase = snapshot.skyPhase(at: now)
            switch style {
            case "card":
                LinearGradient(colors: WeatherScenePalette.calm(kind, phase: phase), startPoint: .top, endPoint: .bottom)
                    .accessibilityHidden(true)
            case "minimal":
                ZStack {
                    LinearGradient(colors: [WeatherScenePalette.rgb(22, 24, 30), WeatherScenePalette.rgb(12, 13, 17)], startPoint: .top, endPoint: .bottom)
                    GeometryReader { geometry in
                        RadialGradient(colors: [WeatherScenePalette.calm(kind, phase: phase)[0].opacity(0.75), .clear],
                                       center: UnitPoint(x: 0.12, y: 0.1), startRadius: 0,
                                       endRadius: max(geometry.size.width, geometry.size.height) * 0.85)
                    }
                }
                .accessibilityHidden(true)
            case "weekly":
                LinearGradient(colors: WeatherScenePalette.calm(kind, phase: phase), startPoint: .top, endPoint: .bottom)
                    .overlay(Color.black.opacity(0.22))
                    .accessibilityHidden(true)
            default:
                WeatherScene(snapshot: snapshot, now: now, animationsEnabled: store.document.weather.animationsEnabled)
            }
        } else {
            Color.clear
        }
    }
}

// MARK: - Shared formatting

/// Formatting for one verified snapshot. Hours and days are shown in the location's own time zone.
struct WeatherContext {
    let snapshot: WeatherSnapshot
    let preferences: WeatherPreferences
    let status: WeatherAccessState
    let locale: Locale
    let now: Date

    var zone: TimeZone { TimeZone(identifier: preferences.timeZoneIdentifier) ?? .gmt }

    func temperature(_ celsius: Double) -> String {
        let value = preferences.fahrenheit ? celsius * 9 / 5 + 32 : celsius
        let rounded = value.rounded()
        return (rounded == 0 ? 0 : rounded).formatted(.number.locale(locale).precision(.fractionLength(0))) + "°"
    }

    @MainActor var conditionName: String { Self.conditionName(snapshot.condition) }

    @MainActor static func conditionName(_ raw: String) -> String {
        let key = "weather.condition." + raw
        let result = L(key)
        return result == key ? L("weather.condition.unknown") : result
    }

    /// Forecast days from today on; today's entry carries the high and low.
    var days: [WeatherDaySnapshot] {
        (snapshot.daily ?? []).filter { $0.date.addingTimeInterval(86_400) > now }
    }
    var today: WeatherDaySnapshot? { days.first { $0.date <= now } }

    var hours: [WeatherHourSnapshot] { snapshot.hours.filter { $0.date > now.addingTimeInterval(-3600) } }

    func hourLabel(_ date: Date) -> String {
        var format = Date.FormatStyle.dateTime.hour().locale(locale)
        format.timeZone = zone
        return date.formatted(format)
    }

    func weekday(_ date: Date) -> String {
        var format = Date.FormatStyle.dateTime.weekday(.abbreviated).locale(locale)
        format.timeZone = zone
        return date.formatted(format).localizedCapitalized
    }

    var stale: Bool { status == .stale }
}

/// Up/down arrows with today's high and low; spoken with full words.
private struct WeatherHighLow: View {
    var context: WeatherContext
    var day: WeatherDaySnapshot
    var size: CGFloat

    var body: some View {
        HStack(spacing: size * 0.45) {
            HStack(spacing: 1) {
                Image(systemName: "arrow.up").font(.system(size: size * 0.78, weight: .bold))
                Text(context.temperature(day.highCelsius))
            }
            HStack(spacing: 1) {
                Image(systemName: "arrow.down").font(.system(size: size * 0.78, weight: .bold))
                Text(context.temperature(day.lowCelsius))
            }
        }
        .font(.system(size: size, weight: .medium)).monospacedDigit().lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("weather.high") + " " + context.temperature(day.highCelsius) + ", "
                            + L("weather.low") + " " + context.temperature(day.lowCelsius))
    }
}

/// Source credit: Open-Meteo by name (CC BY 4.0), WeatherKit by its own mark.
struct WeatherSourceCredit: View {
    var snapshot: WeatherSnapshot
    var size: CGFloat = 9
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        switch snapshot.resolvedSource {
        case .openMeteo:
            Text(verbatim: "Open-Meteo")
                .font(.system(size: size, weight: .medium)).opacity(0.6).lineLimit(1).fixedSize()
                .accessibilityLabel(Text(verbatim: "Open-Meteo"))
        case .weatherKit:
            AsyncImage(url: colorScheme == .dark ? snapshot.attributionMarkDarkURL : snapshot.attributionMarkLightURL) { phase in
                if case .success(let mark) = phase {
                    mark.resizable().scaledToFit()
                } else {
                    Text(verbatim: "Apple Weather").font(.system(size: size, weight: .medium)).opacity(0.6)
                }
            }
            .frame(maxWidth: size * 8, maxHeight: size * 1.3)
            .accessibilityLabel(Text(verbatim: "Apple Weather"))
        }
    }
}

private struct WeatherStaleBadge: View {
    var context: WeatherContext
    var body: some View {
        if context.stale {
            Image(systemName: "clock.badge.exclamationmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
                .accessibilityLabel(L("weather.status.stale")).help(L("weather.status.stale"))
        }
    }
}

private struct WeatherSymbol: View {
    var name: String
    var size: CGFloat
    var body: some View {
        Image(systemName: name).symbolRenderingMode(.multicolor).font(.system(size: size, weight: .medium))
            .accessibilityHidden(true)
    }
}

/// One hour: time, symbol and temperature; rain chance appears when it is meaningful.
private struct WeatherHourColumn: View {
    var context: WeatherContext
    var hour: WeatherHourSnapshot
    var scale: CGFloat = 1
    var showsChance = false

    var body: some View {
        VStack(spacing: 4 * scale) {
            Text(context.hourLabel(hour.date)).font(.system(size: 11 * scale, weight: .semibold)).opacity(0.72)
                .fixedSize()
            WeatherSymbol(name: hour.symbolName, size: 15 * scale).frame(height: 18 * scale)
            if showsChance {
                Text(hour.precipitationChance >= 0.2 ? hour.precipitationChance.formatted(.percent.locale(context.locale).precision(.fractionLength(0))) : " ")
                    .font(.system(size: 9 * scale, weight: .bold)).foregroundStyle(Color(red: 0.55, green: 0.82, blue: 1))
            }
            Text(context.temperature(hour.temperatureCelsius)).font(.system(size: 13 * scale, weight: .semibold))
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(context.hourLabel(hour.date))
        .accessibilityValue(context.temperature(hour.temperatureCelsius) + ", " + WeatherContext.conditionName(hour.condition ?? "unknown"))
    }
}

private struct WeatherHourRow: View {
    var context: WeatherContext
    var count: Int
    var scale: CGFloat = 1
    var showsChance = false
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(context.hours.prefix(count))) { hour in
                WeatherHourColumn(context: context, hour: hour, scale: scale, showsChance: showsChance)
            }
        }
    }
}

/// Tiny tiles: symbol and temperature only.
private struct WeatherTinyContent: View {
    var context: WeatherContext
    var size: CGSize
    var body: some View {
        HStack(spacing: 3) {
            WeatherSymbol(name: context.snapshot.symbolName, size: min(16, max(8, size.height * 0.45)))
            if size.width > 44 {
                Text(context.temperature(context.snapshot.temperatureCelsius))
                    .font(.system(size: min(16, max(8, size.height * 0.45)), weight: .semibold)).monospacedDigit()
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(context.temperature(context.snapshot.temperatureCelsius) + ", " + context.conditionName)
    }
}

private extension WeatherContext {
    @MainActor var currentSummary: String {
        [temperature(snapshot.temperatureCelsius), conditionName, preferences.city].joined(separator: ", ")
    }
}

private struct Layout {
    let size: CGSize
    var sizeClass: WidgetSizeClass { WidgetSizeClass(size) }
    var wide: Bool { size.width >= size.height * 1.5 && size.width >= 240 }
    var tall: Bool { size.height >= 230 }
}

// MARK: - Scene

/// Over the animated sky: city, big temperature, condition and high/low; wide tiles add six hours.
private struct WeatherSceneStyle: View {
    var context: WeatherContext
    var size: CGSize

    var body: some View {
        let layout = Layout(size: size)
        Group {
            if layout.sizeClass == .small {
                compact
            } else if layout.wide || layout.tall {
                expanded(layout)
            } else {
                square
            }
        }
        .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(context.preferences.city).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            WeatherStaleBadge(context: context)
            Spacer(minLength: 4)
        }
    }

    private var bigTemperature: some View {
        Text(context.temperature(context.snapshot.temperatureCelsius))
            .font(.system(size: min(58, size.height * 0.34), weight: .light)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .accessibilityLabel(context.currentSummary)
    }

    private var square: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            bigTemperature.padding(.top, -2)
            Spacer(minLength: 0)
            WeatherSymbol(name: context.snapshot.symbolName, size: 17).padding(.bottom, 4)
            Text(context.conditionName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            HStack(alignment: .lastTextBaseline) {
                if let today = context.today { WeatherHighLow(context: context, day: today, size: 13) }
                Spacer(minLength: 4)
                WeatherSourceCredit(snapshot: context.snapshot)
            }.padding(.top, 2)
        }
    }

    private var compact: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(context.preferences.city).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text(context.temperature(context.snapshot.temperatureCelsius))
                .font(.system(size: min(38, size.height * 0.32), weight: .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityLabel(context.currentSummary)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                WeatherSymbol(name: context.snapshot.symbolName, size: 12)
                if let today = context.today, size.width >= 110 { WeatherHighLow(context: context, day: today, size: 11) }
            }
            if size.height >= 100 { WeatherSourceCredit(snapshot: context.snapshot, size: 8).padding(.top, 3) }
        }
    }

    private func expanded(_ layout: Layout) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    Text(context.temperature(context.snapshot.temperatureCelsius))
                        .font(.system(size: min(52, size.height * 0.32), weight: .light)).monospacedDigit().lineLimit(1)
                        .accessibilityLabel(context.currentSummary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    WeatherSymbol(name: context.snapshot.symbolName, size: 18).padding(.bottom, 2)
                    Text(context.conditionName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if let today = context.today { WeatherHighLow(context: context, day: today, size: 13) }
                    WeatherSourceCredit(snapshot: context.snapshot).padding(.top, 1)
                }
            }
            Spacer(minLength: 6)
            if layout.tall && context.days.count > 1 {
                WeatherHourRow(context: context, count: layout.wide ? 6 : 5)
                Spacer(minLength: 8)
                WeatherDayList(context: context, count: min(4, Int((size.height - 170) / 26)), rowHeight: 24)
            } else {
                WeatherHourRow(context: context, count: size.width >= 330 ? 6 : 5)
            }
        }
    }
}

// MARK: - Card

/// Apple-Weather-like tile on a calm gradient: city, temperature, condition, high/low and an hourly strip.
private struct WeatherCardStyle: View {
    var context: WeatherContext
    var size: CGSize

    var body: some View {
        let layout = Layout(size: size)
        Group {
            if layout.sizeClass == .small {
                compact
            } else {
                full(layout)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var compact: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top) {
                Text(context.temperature(context.snapshot.temperatureCelsius))
                    .font(.system(size: min(32, size.height * 0.3), weight: .regular)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityLabel(context.currentSummary)
                Spacer(minLength: 2)
                WeatherSymbol(name: context.snapshot.symbolName, size: 18)
            }
            Text(context.preferences.city).font(.system(size: 11, weight: .semibold)).lineLimit(1).opacity(0.85)
            Spacer(minLength: 0)
            if let today = context.today, size.width >= 100 { WeatherHighLow(context: context, day: today, size: 11) }
            if size.height >= 100 { WeatherSourceCredit(snapshot: context.snapshot, size: 8) }
        }
    }

    private func full(_ layout: Layout) -> some View {
        let hours = layout.wide ? (size.width >= 330 ? 6 : 5) : 4
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Image(systemName: "location.fill").font(.system(size: 9, weight: .bold)).accessibilityHidden(true)
                        Text(context.preferences.city).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        WeatherStaleBadge(context: context)
                    }
                    Text(context.temperature(context.snapshot.temperatureCelsius))
                        .font(.system(size: layout.wide ? 42 : 40, weight: .regular)).monospacedDigit().lineLimit(1)
                        .accessibilityLabel(context.currentSummary)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    WeatherSymbol(name: context.snapshot.symbolName, size: layout.wide ? 18 : 22).padding(.bottom, 2)
                    if layout.wide {
                        Text(context.conditionName).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        if let today = context.today { WeatherHighLow(context: context, day: today, size: 12) }
                    }
                }
            }
            if !layout.wide {
                HStack(alignment: .lastTextBaseline) {
                    Text(context.conditionName).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 2)
                    if let today = context.today { WeatherHighLow(context: context, day: today, size: 12) }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 6)
            VStack(spacing: 4) {
                WeatherHourRow(context: context, count: hours, scale: layout.wide ? 1 : 0.9, showsChance: layout.wide && size.height >= 190)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: WidgetMetrics.tileRadius(compact: false), style: .continuous))
            }
            HStack {
                Spacer()
                WeatherSourceCredit(snapshot: context.snapshot, size: 8)
            }.padding(.top, 3)
        }
    }
}

// MARK: - Minimal

/// A big symbol and the temperature, nothing else.
private struct WeatherMinimalStyle: View {
    var context: WeatherContext
    var size: CGSize

    var body: some View {
        let layout = Layout(size: size)
        let symbol = min(size.height * (layout.wide ? 0.62 : 0.42), size.width * 0.4)
        let degrees = min(size.height * (layout.wide ? 0.46 : 0.34), size.width * 0.32)
        ZStack(alignment: .bottomTrailing) {
            Group {
                if layout.wide {
                    HStack(spacing: size.width * 0.06) {
                        WeatherSymbol(name: context.snapshot.symbolName, size: symbol)
                        temperature(degrees)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        WeatherSymbol(name: context.snapshot.symbolName, size: symbol)
                        Spacer(minLength: 0)
                        temperature(degrees)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
            if size.height >= 100 {
                HStack(spacing: 4) {
                    WeatherStaleBadge(context: context)
                    WeatherSourceCredit(snapshot: context.snapshot, size: 8)
                }
            }
        }
    }

    private func temperature(_ points: CGFloat) -> some View {
        Text(context.temperature(context.snapshot.temperatureCelsius))
            .font(.system(size: points, weight: .thin)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.5)
            .accessibilityLabel(context.currentSummary)
    }
}

// MARK: - Weekly

/// Five days with low–high bars on one shared scale.
private struct WeatherWeeklyStyle: View {
    var context: WeatherContext
    var size: CGSize

    var body: some View {
        let layout = Layout(size: size)
        Group {
            if layout.sizeClass == .small {
                VStack(alignment: .leading, spacing: 4) {
                    current(compact: true)
                    Spacer(minLength: 0)
                    WeatherDayList(context: context, count: 3, rowHeight: 18, bars: false)
                }
            } else if layout.wide {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.preferences.city).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(context.temperature(context.snapshot.temperatureCelsius))
                            .font(.system(size: 40, weight: .light)).monospacedDigit().lineLimit(1)
                            .accessibilityLabel(context.currentSummary)
                        Spacer(minLength: 0)
                        WeatherSymbol(name: context.snapshot.symbolName, size: 16)
                        Text(context.conditionName).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                        WeatherSourceCredit(snapshot: context.snapshot, size: 8).padding(.top, 2)
                    }
                    .frame(width: min(150, size.width * 0.3), alignment: .leading)
                    WeatherDayList(context: context, count: 5, rowHeight: nil)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    current(compact: false)
                    WeatherDayList(context: context, count: 5, rowHeight: nil)
                    HStack { Spacer(); WeatherSourceCredit(snapshot: context.snapshot, size: 8) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func current(compact: Bool) -> some View {
        HStack(spacing: 5) {
            Text(context.preferences.city).font(.system(size: compact ? 11 : 13, weight: .semibold)).lineLimit(1)
            WeatherStaleBadge(context: context)
            Spacer(minLength: 2)
            WeatherSymbol(name: context.snapshot.symbolName, size: compact ? 12 : 14)
            Text(context.temperature(context.snapshot.temperatureCelsius)).font(.system(size: compact ? 13 : 15, weight: .semibold))
                .monospacedDigit().accessibilityLabel(context.currentSummary)
        }
    }
}

/// Daily rows: weekday, symbol with rain chance, low, range bar, high.
private struct WeatherDayList: View {
    var context: WeatherContext
    var count: Int
    /// nil stretches rows to fill the available height.
    var rowHeight: CGFloat?
    var bars = true

    var body: some View {
        let days = Array(context.days.prefix(max(0, count)))
        let low = days.map(\.lowCelsius).min() ?? 0
        let high = days.map(\.highCelsius).max() ?? 1
        VStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                row(day, index: index, range: low...max(high, low + 1))
                    .frame(height: rowHeight)
                    .frame(maxHeight: rowHeight == nil ? .infinity : nil)
                if index < days.count - 1 && bars {
                    Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5)
                }
            }
        }
    }

    private func row(_ day: WeatherDaySnapshot, index: Int, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 5) {
            Text(context.weekday(day.date)).font(.system(size: 13, weight: .semibold))
                .frame(width: bars ? 32 : 36, alignment: .leading)
            VStack(spacing: 0) {
                WeatherSymbol(name: day.symbolName, size: 13)
                if bars, let chance = day.precipitationChance, chance >= 0.2 {
                    Text(chance.formatted(.percent.locale(context.locale).precision(.fractionLength(0))))
                        .font(.system(size: 8, weight: .bold)).foregroundStyle(Color(red: 0.55, green: 0.82, blue: 1))
                }
            }
            .frame(width: 24)
            if bars {
                Text(context.temperature(day.lowCelsius)).opacity(0.6).frame(width: 30, alignment: .trailing)
                WeatherRangeBar(range: range, low: day.lowCelsius, high: day.highCelsius,
                                current: index == 0 && day.date <= context.now ? context.snapshot.temperatureCelsius : nil)
                    .frame(height: 5)
                Text(context.temperature(day.highCelsius)).frame(width: 30, alignment: .trailing)
            } else {
                Spacer(minLength: 2)
                Text(context.temperature(day.highCelsius))
                Text(context.temperature(day.lowCelsius)).opacity(0.6)
            }
        }
        .font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(context.weekday(day.date))
        .accessibilityValue(WeatherContext.conditionName(day.condition) + ", " + L("weather.high") + " " + context.temperature(day.highCelsius)
                            + ", " + L("weather.low") + " " + context.temperature(day.lowCelsius))
    }
}

/// Low–high capsule on the week's scale, colored by temperature; a dot marks the current reading.
private struct WeatherRangeBar: View {
    var range: ClosedRange<Double>
    var low: Double
    var high: Double
    var current: Double?

    var body: some View {
        GeometryReader { geometry in
            let span = range.upperBound - range.lowerBound
            let start = (low - range.lowerBound) / span * geometry.size.width
            let end = (high - range.lowerBound) / span * geometry.size.width
            let width = max(geometry.size.height, end - start)
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.22))
                Capsule()
                    .fill(LinearGradient(colors: [Self.color(low), Self.color(high)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: width)
                    .offset(x: min(start, geometry.size.width - width))
                if let current {
                    let x = min(max((current - range.lowerBound) / span * geometry.size.width, start), start + width)
                    Circle().fill(.white).overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 1))
                        .frame(width: geometry.size.height + 2, height: geometry.size.height + 2)
                        .offset(x: x - (geometry.size.height + 2) / 2, y: 0)
                }
            }
        }
        .accessibilityHidden(true)
    }

    static func color(_ celsius: Double) -> Color {
        let stops: [(Double, (Double, Double, Double))] = [
            (-10, (0.45, 0.55, 1)), (0, (0.4, 0.75, 1)), (10, (0.35, 0.85, 0.8)), (18, (0.6, 0.86, 0.38)),
            (25, (1, 0.82, 0.3)), (32, (1, 0.55, 0.25)), (40, (0.95, 0.3, 0.25))
        ]
        guard let upper = stops.firstIndex(where: { $0.0 >= celsius }) else { let c = stops[stops.count - 1].1; return Color(red: c.0, green: c.1, blue: c.2) }
        guard upper > 0 else { let c = stops[0].1; return Color(red: c.0, green: c.1, blue: c.2) }
        let (t0, c0) = stops[upper - 1], (t1, c1) = stops[upper]
        let f = (celsius - t0) / (t1 - t0)
        return Color(red: c0.0 + (c1.0 - c0.0) * f, green: c0.1 + (c1.1 - c0.1) * f, blue: c0.2 + (c1.2 - c0.2) * f)
    }
}
