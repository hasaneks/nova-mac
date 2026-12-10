import SwiftUI

struct WeatherWidgetView: View {
    @Bindable var store: AppStore
    var size: CGSize
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if store.document.weather.enabled, let snapshot = store.weather.snapshot,
               store.weather.status == .ready || store.weather.status == .stale {
                if snapshot.resolvedSource == .openMeteo {
                    WeatherSnapshotContent(snapshot: snapshot, preferences: store.document.weather,
                        accessState: store.weather.status, locale: store.locale, now: store.now, mark: nil)
                } else {
                // Weather data is shown together with the exact mark returned by WeatherKit.
                AsyncImage(url: colorScheme == .dark ? snapshot.attributionMarkDarkURL : snapshot.attributionMarkLightURL) { phase in
                    switch phase {
                    case .success(let mark):
                        WeatherSnapshotContent(snapshot: snapshot, preferences: store.document.weather,
                            accessState: store.weather.status, locale: store.locale, now: store.now, mark: mark)
                    case .failure: Text(L("weather.attributionUnavailable")).foregroundStyle(.secondary)
                    default: ProgressView().controlSize(.small).accessibilityLabel(L("status.loading"))
                    }
                }
                }
            } else {
                WidgetEmptyState(kind: .weather, status: L("weather.status." + store.weather.status.rawValue), size: size)
            }
        }
    }
}

/// Production presentation only; provider access and attribution-image loading remain in WeatherWidgetView.
struct WeatherSnapshotContent: View {
    var snapshot: WeatherSnapshot
    var preferences: WeatherPreferences
    var accessState: WeatherAccessState
    var locale: Locale
    var now: Date
    /// WeatherKit's mark; nil for Open-Meteo, which is credited by name.
    var mark: Image?

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(snapshot, mark: mark)
            mediumContent(snapshot, mark: mark)
            compactContent(snapshot, mark: mark)
        }.background {
            WeatherAnimationView(condition: snapshot.condition, weatherEnabled: preferences.enabled,
                animationsEnabled: preferences.animationsEnabled, hasCurrentData: accessState == .ready,
                freshnessDeadline: min(snapshot.expiresAt, snapshot.date.addingTimeInterval(1800)))
        }.environment(\.locale, locale)
    }
    private func content(_ snapshot: WeatherSnapshot, mark: Image?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: snapshot.symbolName).symbolRenderingMode(.multicolor).font(.system(size: 34))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(temperature(snapshot.temperatureCelsius)).font(.system(size: 36, weight: .light, design: .rounded)).monospacedDigit()
                    Text(preferences.city).font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                staleIndicator
            }
            Text(condition(snapshot.condition)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            details(snapshot)
            HStack(spacing: 10) {
                ForEach(Array(snapshot.hours.filter { $0.date >= now.addingTimeInterval(-3600) }.prefix(3))) { hour in
                    VStack(spacing: 4) {
                        Text(hour.date, format: hourFormat).foregroundStyle(.secondary)
                        Image(systemName: hour.symbolName).symbolRenderingMode(.multicolor).accessibilityHidden(true)
                        Text(temperature(hour.temperatureCelsius)).monospacedDigit()
                        Label(hour.precipitationChance.formatted(.percent.locale(locale).precision(.fractionLength(0))), systemImage: "drop.fill")
                            .foregroundStyle(.secondary).accessibilityLabel(L("weather.precipitation") + " " + hour.precipitationChance.formatted(.percent.locale(locale)))
                    }.font(.system(size: 11)).frame(maxWidth: .infinity)
                }
            }
            attribution(snapshot, mark: mark).padding(.top, 3)
        }
    }
    private func mediumContent(_ snapshot: WeatherSnapshot, mark: Image?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: snapshot.symbolName).symbolRenderingMode(.multicolor).font(.title2).accessibilityHidden(true)
                Text(temperature(snapshot.temperatureCelsius)).font(.system(size: 28, weight: .light, design: .rounded)).monospacedDigit()
                Spacer(minLength: 0)
                staleIndicator
            }
            Text(preferences.city + " · " + condition(snapshot.condition)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            details(snapshot)
            attribution(snapshot, mark: mark)
        }
    }
    private func details(_ snapshot: WeatherSnapshot) -> some View {
        HStack(spacing: 10) {
            detail("thermometer.medium", key: "weather.feelsLike", value: temperature(snapshot.apparentTemperatureCelsius))
            detail("humidity", key: "weather.humidity", value: snapshot.humidity.formatted(.percent.locale(locale).precision(.fractionLength(0))))
            detail("wind", key: "weather.wind", value: snapshot.windKilometersPerHour.formatted(.number.locale(locale).precision(.fractionLength(0))) + " " + L("weather.windUnit"))
        }.font(.system(size: 11)).foregroundStyle(.secondary)
    }
    private func detail(_ symbol: String, key: String, value: String) -> some View {
        Label(value, systemImage: symbol).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityLabel(L(key)).accessibilityValue(value).help(L(key))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var staleIndicator: some View {
        if accessState == .stale {
            Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange)
                .accessibilityLabel(L("weather.status.stale")).help(L("weather.status.stale"))
        }
    }
    private func compactContent(_ snapshot: WeatherSnapshot, mark: Image?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: snapshot.symbolName).symbolRenderingMode(.multicolor).font(.title2).accessibilityHidden(true)
                Text(temperature(snapshot.temperatureCelsius)).font(.system(size: 28, weight: .light, design: .rounded)).monospacedDigit()
                Text(preferences.city).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                staleIndicator
            }
            attribution(snapshot, mark: mark)
        }
    }
    private func attribution(_ snapshot: WeatherSnapshot, mark: Image?) -> some View {
        HStack {
            if let mark {
                mark.resizable().scaledToFit().frame(maxWidth: 85, maxHeight: 15).accessibilityLabel("Apple Weather")
            } else {
                WeatherSourceCredit(snapshot: snapshot)
            }
            Spacer(minLength: 4)
            if mark != nil, let legal = snapshot.attributionLegalURL {
                Link(destination: legal) { Image(systemName: "info.circle") }
                    .font(.caption).foregroundStyle(.secondary).accessibilityLabel(L("weather.legal")).help(L("weather.legal"))
            }
        }
    }
    private var hourFormat: Date.FormatStyle {
        var format = Date.FormatStyle.dateTime.hour().locale(locale)
        format.timeZone = TimeZone(identifier: preferences.timeZoneIdentifier) ?? .gmt
        return format
    }
    private func temperature(_ celsius: Double) -> String {
        let value = preferences.fahrenheit ? celsius * 9 / 5 + 32 : celsius
        return value.formatted(.number.locale(locale).precision(.fractionLength(0))) + "°"
    }
    private func condition(_ rawValue: String) -> String {
        let key = "weather.condition." + rawValue
        let result = L(key)
        return result == key ? L("weather.condition.unknown") : result
    }
}
