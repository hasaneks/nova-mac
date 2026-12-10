import SwiftUI
import WidgetKit

/// Current conditions over a sky that follows day/night and the weather; medium adds the next hours.
struct WeatherWidgetView: View {
    let entry: NovaEntry
    @NovaWidgetContext private var context

    var body: some View {
        Group {
            if let weather = entry.snapshot?.weather {
                content(weather)
                    .foregroundStyle(context.fullColor ? Color.white : Color.primary)
                    .environment(\.colorScheme, context.fullColor ? .dark : colorSchemeFallback)
                    .novaContainerBackground { sky(weather) }
            } else {
                WidgetUnavailableView(entry: entry, symbol: "cloud.sun", titleKey: "widget.weather", missingKey: "status.notConfigured")
                    .novaWidgetBackground(entry.accent)
            }
        }
        .environment(\.locale, entry.text.locale)
    }

    @Environment(\.colorScheme) private var colorSchemeFallback

    private func sky(_ weather: WidgetSnapshot.WeatherSection) -> LinearGradient {
        let rgb = NovaWidgetStyle.rgb
        let condition = weather.condition.lowercased()
        let colors: [Color]
        if condition.contains("rain") || condition.contains("drizzle") || condition.contains("storm") || condition.contains("hail")
            || condition.contains("shower") {
            colors = weather.isDay ? [rgb(96, 122, 152), rgb(58, 76, 102)] : [rgb(42, 52, 74), rgb(20, 26, 40)]
        } else if condition.contains("snow") || condition.contains("sleet") || condition.contains("flurr") || condition.contains("blizzard")
            || condition.contains("wintry") || condition.contains("frigid") {
            colors = weather.isDay ? [rgb(128, 158, 194), rgb(88, 114, 152)] : [rgb(50, 62, 92), rgb(24, 30, 52)]
        } else if condition.contains("cloud") || condition.contains("fog") || condition.contains("haze") || condition.contains("smok")
            || condition.contains("dust") {
            colors = weather.isDay ? [rgb(112, 142, 176), rgb(74, 102, 136)] : [rgb(40, 50, 74), rgb(20, 26, 44)]
        } else {
            colors = weather.isDay ? [rgb(64, 152, 236), rgb(30, 100, 204)] : [rgb(26, 38, 86), rgb(8, 14, 40)]
        }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    private func conditionName(_ raw: String) -> String {
        let value = entry.text("weather.condition." + raw)
        return value == "weather.condition." + raw ? entry.text("weather.condition.unknown") : value
    }

    private func degrees(_ weather: WidgetSnapshot.WeatherSection, _ celsius: Double) -> String {
        weather.display(celsius).formatted(.number.locale(entry.text.locale)) + "°"
    }

    /// "H:24° L:15°" (Turkish "Y:24° D:15°").
    private func range(_ weather: WidgetSnapshot.WeatherSection) -> String {
        let text = entry.text
        return [weather.highCelsius.map { text("widgetkit.highShort") + ":" + degrees(weather, $0) },
                weather.lowCelsius.map { text("widgetkit.lowShort") + ":" + degrees(weather, $0) }]
            .compactMap { $0 }.joined(separator: " ")
    }

    @ViewBuilder private func content(_ weather: WidgetSnapshot.WeatherSection) -> some View {
        let text = entry.text
        Group {
            switch context.family {
            case .systemSmall: small(weather)
            default: medium(weather)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text("widget.weather") + ", " + weather.city)
        .accessibilityValue(degrees(weather, weather.temperatureCelsius) + ", " + conditionName(weather.condition))
    }

    private func cityRow(_ weather: WidgetSnapshot.WeatherSection, showsTime: Bool) -> some View {
        HStack(spacing: 4) {
            Text(weather.city).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Image(systemName: "location.fill").font(.system(size: 9, weight: .bold)).opacity(0.9)
            Spacer(minLength: 2)
            staleMark(weather, showsTime: showsTime)
        }
        .frame(height: 17)
    }

    private func temperature(_ weather: WidgetSnapshot.WeatherSection, size: CGFloat) -> some View {
        Text(degrees(weather, weather.temperatureCelsius))
            .font(.system(size: size, weight: .light)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.7)
    }

    private func conditionSymbol(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name)
            .symbolRenderingMode(context.fullColor ? .multicolor : .monochrome)
            .font(.system(size: size))
            .frame(height: size + 2)
    }

    private func small(_ weather: WidgetSnapshot.WeatherSection) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cityRow(weather, showsTime: false)
            temperature(weather, size: 44)
            Spacer(minLength: 2)
            conditionSymbol(weather.symbolName, size: 17)
                .padding(.bottom, 3)
            Text(conditionName(weather.condition)).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            Text(range(weather)).font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func medium(_ weather: WidgetSnapshot.WeatherSection) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // The city gets the full width, so long names and the stale mark never squeeze the reading.
            cityRow(weather, showsTime: true)
            HStack(alignment: .center, spacing: 8) {
                temperature(weather, size: 42).layoutPriority(1)
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 5) {
                        conditionSymbol(weather.symbolName, size: 15)
                        Text(conditionName(weather.condition)).font(.system(size: 13, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                    Text(range(weather)).font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            hours(weather)
        }
    }

    /// The update time once the reading is well past its expiry (Nova closed or offline).
    @ViewBuilder private func staleMark(_ weather: WidgetSnapshot.WeatherSection, showsTime: Bool) -> some View {
        if weather.isStale(at: entry.date) {
            HStack(spacing: 3) {
                Image(systemName: "clock.arrow.circlepath")
                if showsTime { Text(entry.text.time(weather.updatedAt)).monospacedDigit() }
            }
            .font(.system(size: 11, weight: .semibold)).opacity(0.85).lineLimit(1).fixedSize()
            .accessibilityLabel(entry.text("weather.status.stale"))
        }
    }

    private func hours(_ weather: WidgetSnapshot.WeatherSection) -> some View {
        let zone = weather.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
        let upcoming = weather.hours.filter { $0.date > entry.date.addingTimeInterval(-1800) }.prefix(6)
        return HStack(spacing: 0) {
            ForEach(Array(upcoming), id: \.date) { hour in
                VStack(spacing: 4) {
                    Text(hour.date.formatted(Date.FormatStyle(locale: entry.text.locale, timeZone: zone).hour()))
                        .font(.system(size: 11, weight: .semibold)).opacity(0.85).lineLimit(1).minimumScaleFactor(0.8)
                    conditionSymbol(hour.symbolName, size: 15)
                    Text(degrees(weather, hour.temperatureCelsius)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
