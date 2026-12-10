import SwiftUI
import WidgetKit

/// Digital time and date; medium adds an analog face or a row of world clocks, large a full analog face.
/// Works before Nova writes anything.
struct ClockWidgetView: View {
    let entry: NovaEntry
    @NovaWidgetContext private var context
    @Environment(\.colorScheme) private var colorScheme

    private var clock: WidgetSnapshot.ClockSection { entry.snapshot?.clock ?? .init() }
    private var text: WidgetText { entry.text }
    private var zones: [TimeZone] { clock.worldZones.compactMap(TimeZone.init(identifier:)) }

    var body: some View {
        Group {
            switch context.family {
            case .systemSmall: digital(size: 46)
            case .systemMedium:
                if zones.isEmpty {
                    HStack(spacing: 16) {
                        digital(size: 46)
                        AnalogFace(date: entry.date, zone: .current, accent: entry.accent, dark: colorScheme == .dark)
                            .frame(width: 132, height: 132)
                    }
                } else {
                    worldRow
                }
            default:
                VStack(spacing: 0) {
                    AnalogFace(date: entry.date, zone: .current, accent: entry.accent, dark: colorScheme == .dark)
                        .frame(maxWidth: zones.isEmpty ? 262 : 214, maxHeight: zones.isEmpty ? 262 : 214)
                    Spacer(minLength: 10)
                    dateLine
                    if !zones.isEmpty {
                        Spacer(minLength: 10)
                        HStack(spacing: 8) { ForEach(Array(zones.prefix(4)), id: \.identifier) { worldTile($0) } }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .environment(\.locale, text.locale)
        .novaWidgetBackground(entry.accent)
    }

    // MARK: Digital

    private var twentyFour: Bool {
        clock.use24Hour ?? (DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: text.locale)?.contains("H") ?? true)
    }

    private func digital(size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(entry.date.formatted(Date.FormatStyle(locale: text.locale).weekday(.wide)))
                .font(.system(size: 12, weight: .bold)).textCase(.uppercase)
                .foregroundStyle(context.tint(entry.accent)).widgetAccentable().lineLimit(1)
            Text(entry.date.formatted(Date.FormatStyle(locale: text.locale).day().month(.wide)))
                .font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            timeView(size: size)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text("widget.clock"))
        .accessibilityValue(text.time(entry.date, use24Hour: clock.use24Hour))
    }

    @ViewBuilder private func timeView(size: CGFloat) -> some View {
        if clock.showSeconds && twentyFour {
            // Counts up from local midnight: a live H:MM:SS clock without per-second reloads.
            Group {
                if context.isHarness {
                    Text(text.time(entry.date, use24Hour: true, seconds: true))
                } else {
                    Text(Calendar.current.startOfDay(for: entry.date), style: .timer)
                }
            }
            .font(WidgetStyle.number(size * 0.66, weight: .medium)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let parts = text.time(entry.date, use24Hour: clock.use24Hour).split(separator: " ", maxSplits: 1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(String(parts.first ?? "")).font(WidgetStyle.number(size, weight: .medium)).monospacedDigit()
                if parts.count > 1 {
                    Text(String(parts[1])).font(.system(size: size * 0.3, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    private var dateLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text.time(entry.date, use24Hour: clock.use24Hour)).font(WidgetStyle.number(26, weight: .semibold)).monospacedDigit()
            Text(entry.date.formatted(Date.FormatStyle(locale: text.locale).weekday(.wide).day().month(.wide)))
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
    }

    // MARK: World

    private func city(_ zone: TimeZone) -> String {
        zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone.identifier
    }

    /// "+3 sa" against this Mac's zone; "" when equal.
    private func offset(_ zone: TimeZone) -> String {
        let hours = Double(zone.secondsFromGMT(for: entry.date) - TimeZone.current.secondsFromGMT(for: entry.date)) / 3600
        guard hours != 0 else { return "" }
        let value = hours.formatted(.number.precision(.fractionLength(0...1)).sign(strategy: .always()).locale(text.locale))
        return value + " " + text("unit.hours")
    }

    private func isNight(_ zone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let hour = calendar.component(.hour, from: entry.date)
        return hour < 6 || hour >= 18
    }

    /// Up to four analog clocks in a row, this Mac's zone first: the macOS World Clock layout.
    private var worldRow: some View {
        let cities = [TimeZone.current] + zones.filter { $0.identifier != TimeZone.current.identifier }.prefix(3)
        return HStack(alignment: .top, spacing: 8) {
            ForEach(Array(cities.enumerated()), id: \.offset) { index, zone in
                VStack(spacing: 3) {
                    AnalogFace(date: entry.date, zone: zone, accent: entry.accent, dark: isNight(zone), numerals: false)
                        .frame(maxWidth: 78, maxHeight: 78)
                    Text(city(zone))
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.top, 3)
                    Text(index == 0 ? text.time(entry.date, zone: zone, use24Hour: clock.use24Hour) : offset(zone))
                        .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(city(zone))
                .accessibilityValue(text.time(entry.date, zone: zone, use24Hour: clock.use24Hour))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func worldTile(_ zone: TimeZone) -> some View {
        VStack(spacing: 1) {
            Text(city(zone)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            Text(text.time(entry.date, zone: zone, use24Hour: clock.use24Hour))
                .font(WidgetStyle.number(15)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 8)
        .background(WidgetPanel())
        .accessibilityElement(children: .combine)
    }
}

/// An analog face drawn for one minute (WidgetKit renders it once per timeline entry): a light face by day,
/// a dark one by night, numerals when there is room. Monochrome desktops get an outline face.
struct AnalogFace: View {
    var date: Date
    var zone: TimeZone
    var accent: Color
    var dark: Bool
    var numerals = true
    @NovaWidgetContext private var context

    var body: some View {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = Double(parts.minute ?? 0)
        let hour = Double((parts.hour ?? 0) % 12) + minute / 60
        let ink: Color = context.fullColor ? (dark ? .white : Color(white: 0.1)) : .primary
        return GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let showNumerals = numerals && side >= 150
            ZStack {
                if context.fullColor {
                    Circle().fill(dark ? Color(white: 0.11) : .white)
                        .shadow(color: .black.opacity(dark ? 0 : 0.12), radius: side * 0.03, y: side * 0.01)
                    Circle().strokeBorder(Color.primary.opacity(dark ? 0.18 : 0.06), lineWidth: 1)
                } else {
                    Circle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1.5)
                }
                ForEach(0..<60, id: \.self) { tick in
                    let major = tick % 5 == 0
                    // With numerals the hour marks are the numerals themselves: only fine minute ticks remain.
                    if (major && !showNumerals) || (!major && side >= 100) {
                        Capsule()
                            .fill(ink.opacity(major ? 0.7 : 0.25))
                            .frame(width: major ? max(1.2, side * 0.014) : max(0.8, side * 0.006),
                                   height: major ? side * (showNumerals ? 0.045 : 0.07) : side * 0.03)
                            .offset(y: -side * 0.455)
                            .rotationEffect(.degrees(Double(tick) * 6))
                    }
                }
                if showNumerals {
                    ForEach(1...12, id: \.self) { number in
                        let angle = Double(number) * .pi / 6
                        Text("\(number)")
                            .font(.system(size: side * 0.1, weight: .semibold, design: .rounded))
                            .foregroundStyle(ink)
                            .offset(x: sin(angle) * side * 0.37, y: -cos(angle) * side * 0.37)
                    }
                }
                hand(width: side * 0.04, length: side * 0.27, angle: hour * 30, color: ink)
                hand(width: side * 0.028, length: side * 0.4, angle: minute * 6, color: ink)
                Circle().fill(context.tint(accent)).frame(width: side * 0.07).widgetAccentable()
                Circle().fill(dark || !context.fullColor ? Color.black : .white).frame(width: side * 0.025)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func hand(width: CGFloat, length: CGFloat, angle: Double, color: Color) -> some View {
        Capsule().fill(color)
            .frame(width: width, height: length)
            .offset(y: -length / 2 + width / 2)
            .rotationEffect(.degrees(angle))
    }
}
