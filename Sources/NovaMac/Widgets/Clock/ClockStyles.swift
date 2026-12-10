import SwiftUI

/// Clock family entry: picks the style stored on the widget.
struct ClockStyledWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color

    var body: some View {
        switch widget.resolvedStyle {
        case "swiss": ClockFaceLayout(widget: widget, store: store, size: size, accent: accent) { date, calendar, seconds, dateLabel in
            SwissClockFace(date: date, calendar: calendar, showsSeconds: seconds, dateLabel: dateLabel) }
        case "minimal": ClockFaceLayout(widget: widget, store: store, size: size, accent: accent) { date, calendar, seconds, dateLabel in
            MinimalClockFace(date: date, calendar: calendar, accent: accent, showsSeconds: seconds, dateLabel: dateLabel) }
        case "flip": FlipClockWidget(widget: widget, store: store, size: size, accent: accent)
        case "words": WordClockWidget(widget: widget, store: store, size: size, accent: accent)
        case "world": WorldClockWidget(widget: widget, store: store, size: size, accent: accent)
        default: ClockWidget(widget: widget, store: store, size: size, accent: accent)
        }
    }
}

/// Shared helpers for clock styles: the widget's own time zone, hour cycle and date strings.
@MainActor struct ClockContext {
    let widget: WidgetInstance
    let store: AppStore
    var zone: TimeZone { widget.clock.resolvedTimeZone(deviceTimeZone: .current) }
    var calendar: Calendar { Self.calendar(zone) }
    var showsSeconds: Bool { widget.clock.showsSeconds(defaultShowSeconds: store.document.preferences.showSeconds) }
    var showsDate: Bool { widget.clock.showDate }
    var uses24Hour: Bool { Self.uses24Hour(widget.clock.format, locale: store.locale) }

    func weekday(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: store.locale, timeZone: zone).weekday(.wide)).localizedCapitalized
    }
    func shortWeekday(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: store.locale, timeZone: zone).weekday(.abbreviated)).localizedUppercase
    }
    func day(_ date: Date) -> String { date.formatted(Date.FormatStyle(locale: store.locale, timeZone: zone).day().month(.wide)) }
    /// Short dial label, e.g. "PAZ 18".
    func dialLabel(_ date: Date) -> String {
        shortWeekday(date) + " " + date.formatted(Date.FormatStyle(locale: store.locale, timeZone: zone).day())
    }
    /// Spoken/accessible time with the document's seconds default.
    func time(_ date: Date) -> String {
        widget.clock.time(date: date, locale: store.locale, deviceTimeZone: .current,
                          defaultShowSeconds: store.document.preferences.showSeconds)
    }
    /// Display digits and an optional day-period label, so styles can set the period smaller.
    func parts(_ date: Date, zone: TimeZone? = nil, seconds: Bool = false) -> (digits: String, period: String?) {
        Self.parts(date, zone: zone ?? self.zone, uses24: uses24Hour, seconds: seconds, locale: store.locale)
    }

    nonisolated static func calendar(_ zone: TimeZone) -> Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = zone; return value
    }
    nonisolated static func uses24Hour(_ format: ClockFormat, locale: Locale) -> Bool {
        switch format {
        case .h24: true
        case .h12: false
        case .system:
            DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale).map { $0.contains("H") || $0.contains("k") } ?? true
        }
    }
    nonisolated static func parts(_ date: Date, zone: TimeZone, uses24: Bool, seconds: Bool, locale: Locale) -> (digits: String, period: String?) {
        let calendar = calendar(zone)
        let format: Date.FormatString
        switch (uses24, seconds) {
        case (true, true): format = "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)"
        case (true, false): format = "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)"
        case (false, true): format = "\(hour: .defaultDigits(clock: .twelveHour, hourCycle: .oneBased)):\(minute: .twoDigits):\(second: .twoDigits)"
        case (false, false): format = "\(hour: .defaultDigits(clock: .twelveHour, hourCycle: .oneBased)):\(minute: .twoDigits)"
        }
        let digits = date.formatted(Date.VerbatimFormatStyle(format: format, locale: locale, timeZone: zone, calendar: calendar))
        guard !uses24 else { return (digits, nil) }
        let period = date.formatted(Date.VerbatimFormatStyle(format: "\(dayPeriod: .standard(.abbreviated))",
                                                             locale: locale, timeZone: zone, calendar: calendar))
        return (digits, period)
    }
}

/// City label for a time zone identifier: last path component, underscores as spaces.
enum ClockCityName {
    static func of(_ identifier: String) -> String {
        (identifier.split(separator: "/").last.map(String.init) ?? identifier).replacingOccurrences(of: "_", with: " ")
    }
}

// MARK: - Theme tones

/// Clock surfaces resolved from the card theme: dark, light or matte paper.
struct ClockTones {
    var palette: WidgetPalette

    private var paper: Bool { palette.matte && !palette.dark }

    // Railway dial
    var dial: [Color] {
        if palette.matte && palette.dark { return [Color(red: 0.21, green: 0.20, blue: 0.18), Color(red: 0.17, green: 0.16, blue: 0.145)] }
        if paper { return [Color(red: 0.985, green: 0.968, blue: 0.93), Color(red: 0.95, green: 0.928, blue: 0.885)] }
        return palette.dark ? [Color(white: 0.19), Color(white: 0.105)] : [Color.white, Color(white: 0.965)]
    }
    var ink: Color {
        if paper { return Color(red: 0.17, green: 0.145, blue: 0.12) }
        return palette.dark ? Color(white: 0.94) : Color(white: 0.07)
    }
    var dialRim: Color {
        if paper { return Color(red: 0.45, green: 0.36, blue: 0.26).opacity(0.22) }
        return palette.dark ? Color.white.opacity(0.12) : Color.black.opacity(0.1)
    }
    var dialShadow: Color { .black.opacity(palette.matte ? 0.1 : palette.dark ? 0.5 : 0.16) }
    var railwayRed: Color { palette.dark ? Color(red: 0.93, green: 0.2, blue: 0.17) : Color(red: 0.84, green: 0.11, blue: 0.11) }

    // Split-flap leaves
    var leafTop: [Color] {
        if paper { return [Color(red: 0.985, green: 0.972, blue: 0.94), Color(red: 0.958, green: 0.943, blue: 0.905)] }
        return palette.dark ? [Color(white: 0.215), Color(white: 0.175)] : [Color.white, Color(white: 0.972)]
    }
    var leafBottom: [Color] {
        if paper { return [Color(red: 0.935, green: 0.915, blue: 0.87), Color(red: 0.91, green: 0.89, blue: 0.842)] }
        return palette.dark ? [Color(white: 0.155), Color(white: 0.12)] : [Color(white: 0.948), Color(white: 0.922)]
    }
    var leafInk: Color {
        if paper { return Color(red: 0.2, green: 0.17, blue: 0.14) }
        return palette.dark ? Color(white: 0.96) : Color(white: 0.12)
    }
    var hinge: Color {
        if paper { return Color(red: 0.35, green: 0.26, blue: 0.17).opacity(0.22) }
        return palette.dark ? Color.black.opacity(0.65) : Color.black.opacity(0.13)
    }
    var leafEdge: Color { palette.dark ? Color.white.opacity(0.06) : Color.black.opacity(paper ? 0.07 : 0.06) }
    var leafShadow: Color { .black.opacity(palette.matte ? 0.07 : palette.dark ? 0.4 : 0.1) }

    // World rows
    var rowFill: Color { paper ? Color(red: 0.45, green: 0.36, blue: 0.24).opacity(0.075) : palette.chip }
    var day: Color { palette.dark ? Color(red: 1, green: 0.8, blue: 0.32) : Color(red: 0.9, green: 0.56, blue: 0.04) }
    var night: Color { palette.dark ? Color(red: 0.64, green: 0.68, blue: 1) : Color(red: 0.36, green: 0.38, blue: 0.78) }
}

// MARK: - Analog faces

/// Analog styles: a face alone, beside the date and time on wide cards, or above them on tall cards.
private struct ClockFaceLayout<Face: View>: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color
    @ViewBuilder var face: (Date, Calendar, Bool, String?) -> Face

    var body: some View {
        let context = ClockContext(widget: widget, store: store)
        let date = store.now
        let seconds = context.showsSeconds
        Group {
            if size.width > size.height * 1.5 {
                wide(context, date: date, seconds: seconds)
            } else if size.height > size.width * 1.05 && size.height >= 220 {
                tall(context, date: date, seconds: seconds)
            } else {
                face(date, context.calendar, seconds, context.showsDate && size.width >= 110 ? context.dialLabel(date) : nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("widget.clock"))
        .accessibilityValue(context.time(date))
    }

    private func wide(_ context: ClockContext, date: Date, seconds: Bool) -> some View {
        let column = size.width - size.height - 22
        let text = context.parts(date)
        let timeSize = min(size.height * 0.46, column / (CGFloat(text.digits.count) * 0.58 + (text.period == nil ? 0 : 1.1)))
        return HStack(spacing: 22) {
            face(date, context.calendar, seconds, nil).frame(width: size.height, height: size.height)
            VStack(alignment: .leading, spacing: 3) {
                if context.showsDate {
                    Text(context.weekday(date)).font(.system(size: min(17, size.height * 0.1), weight: .semibold)).novaAccentForeground(accent)
                    Text(context.day(date)).font(.system(size: min(17, size.height * 0.1), weight: .medium)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                timeLine(text, size: timeSize)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func tall(_ context: ClockContext, date: Date, seconds: Bool) -> some View {
        let text = context.parts(date)
        let stacked = size.width < 260
        let below: CGFloat = stacked ? (context.showsDate ? 76 : 50) : 64
        let side = min(size.width, size.height - below - 14)
        let column = stacked ? size.width : size.width * 0.58
        let timeSize = min(stacked ? 40 : 36, column / (CGFloat(text.digits.count) * 0.6 + (text.period == nil ? 0 : 1.1)))
        return VStack(spacing: 14) {
            face(date, context.calendar, seconds, nil).frame(width: side, height: side)
            Spacer(minLength: 0)
            if stacked {
                VStack(spacing: 2) {
                    if context.showsDate {
                        HStack(spacing: 5) {
                            Text(context.weekday(date)).novaAccentForeground(accent)
                            Text(context.day(date)).foregroundStyle(.secondary)
                        }.font(.system(size: 13, weight: .semibold)).minimumScaleFactor(0.8)
                    }
                    timeLine(text, size: timeSize)
                }.lineLimit(1)
            } else {
                HStack(alignment: .lastTextBaseline) {
                    if context.showsDate {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(context.weekday(date)).novaAccentForeground(accent)
                            Text(context.day(date)).foregroundStyle(.secondary)
                        }.font(.system(size: 14, weight: .semibold))
                    }
                    Spacer(minLength: 8)
                    timeLine(text, size: timeSize)
                }.lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func timeLine(_ text: (digits: String, period: String?), size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: size * 0.12) {
            Text(text.digits).font(.system(size: size, weight: .semibold)).monospacedDigit().tracking(-size * 0.02)
            if let period = text.period {
                Text(period).font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .minimumScaleFactor(0.5)
    }
}

private struct HandAngles {
    let hour: Double, minute: Double, second: Double
    init(_ date: Date, calendar: Calendar) {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        let second = Double(parts.second ?? 0)
        let minute = Double(parts.minute ?? 0) + second / 60
        self.second = second * 6
        self.minute = minute * 6
        hour = (Double((parts.hour ?? 0) % 12) + minute / 60) * 30
    }
}

/// Swiss railway clock: bar indices, square hands, red seconds hand with a disc tip. Dial follows the theme.
struct SwissClockFace: View {
    var date: Date
    var calendar: Calendar
    var showsSeconds: Bool
    var dateLabel: String? = nil
    @Environment(\.widgetPalette) private var palette

    var body: some View {
        let tones = ClockTones(palette: palette)
        let dial = tones.dial, ink = tones.ink, rim = tones.dialRim, red = tones.railwayRed
        let angles = HandAngles(date, calendar: calendar)
        let seconds = showsSeconds, label = dateLabel
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2
            let disc = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: side, height: side))
            context.fill(disc, with: .linearGradient(Gradient(colors: dial), startPoint: CGPoint(x: center.x, y: center.y - radius),
                                                     endPoint: CGPoint(x: center.x, y: center.y + radius)))
            context.stroke(Path(ellipseIn: CGRect(x: center.x - radius + 0.75, y: center.y - radius + 0.75, width: side - 1.5, height: side - 1.5)),
                           with: .color(rim), lineWidth: 1.5)
            for tick in 0..<60 where !(label != nil && tick == 15) {
                let hour = tick % 5 == 0
                let length = radius * (hour ? 0.2 : 0.055)
                let width = radius * (hour ? 0.065 : 0.022)
                var marker = context
                marker.translateBy(x: center.x, y: center.y)
                marker.rotate(by: .degrees(Double(tick) * 6))
                marker.fill(Path(CGRect(x: -width / 2, y: -radius * 0.9, width: width, height: length)), with: .color(ink))
            }
            if let label {
                ClockDateWindow.draw(label, in: context, center: center, radius: radius, ink: ink.opacity(0.75),
                                     fill: .color(dial[dial.count - 1]), rim: rim)
            }
            func hand(_ degrees: Double, length: CGFloat, tail: CGFloat, width: CGFloat, tip: CGFloat, color: Color) {
                var layer = context
                layer.translateBy(x: center.x, y: center.y)
                layer.rotate(by: .degrees(degrees))
                var path = Path()
                path.move(to: CGPoint(x: -width / 2, y: tail))
                path.addLine(to: CGPoint(x: width / 2, y: tail))
                path.addLine(to: CGPoint(x: tip / 2, y: -length))
                path.addLine(to: CGPoint(x: -tip / 2, y: -length))
                path.closeSubpath()
                layer.fill(path, with: .color(color))
            }
            var shaded = context
            shaded.addFilter(.shadow(color: .black.opacity(0.22), radius: radius * 0.025, x: 0, y: radius * 0.015))
            func shadedHand(_ degrees: Double, length: CGFloat, tail: CGFloat, width: CGFloat, tip: CGFloat) {
                var layer = shaded
                layer.translateBy(x: center.x, y: center.y)
                layer.rotate(by: .degrees(degrees))
                var path = Path()
                path.move(to: CGPoint(x: -width / 2, y: tail))
                path.addLine(to: CGPoint(x: width / 2, y: tail))
                path.addLine(to: CGPoint(x: tip / 2, y: -length))
                path.addLine(to: CGPoint(x: -tip / 2, y: -length))
                path.closeSubpath()
                layer.fill(path, with: .color(ink))
            }
            shadedHand(angles.hour, length: radius * 0.6, tail: radius * 0.2, width: radius * 0.11, tip: radius * 0.085)
            shadedHand(angles.minute, length: radius * 0.86, tail: radius * 0.2, width: radius * 0.085, tip: radius * 0.06)
            if seconds {
                hand(angles.second, length: radius * 0.6, tail: radius * 0.3, width: radius * 0.026, tip: radius * 0.026, color: red)
                var tipLayer = shaded
                tipLayer.translateBy(x: center.x, y: center.y)
                tipLayer.rotate(by: .degrees(angles.second))
                let size = radius * 0.17
                tipLayer.fill(Path(ellipseIn: CGRect(x: -size / 2, y: -radius * 0.6 - size / 2, width: size, height: size)), with: .color(red))
                context.fill(Path(ellipseIn: CGRect(x: center.x - radius * 0.035, y: center.y - radius * 0.035, width: radius * 0.07, height: radius * 0.07)),
                             with: .color(red))
            } else {
                context.fill(Path(ellipseIn: CGRect(x: center.x - radius * 0.03, y: center.y - radius * 0.03, width: radius * 0.06, height: radius * 0.06)),
                             with: .color(ink))
            }
        }
        .shadow(color: tones.dialShadow, radius: 8, y: 4)
    }
}

/// Clean dial: hairline ticks, thin hands, the accent marking the seconds on the rim.
struct MinimalClockFace: View {
    var date: Date
    var calendar: Calendar
    var accent: Color
    var showsSeconds: Bool
    var dateLabel: String? = nil
    @Environment(\.widgetPalette) private var palette

    var body: some View {
        let angles = HandAngles(date, calendar: calendar)
        let seconds = showsSeconds, label = dateLabel, accent = accent
        let windowFill = ClockTones(palette: palette).rowFill
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2
            context.stroke(Path(ellipseIn: CGRect(x: center.x - radius + 1, y: center.y - radius + 1, width: side - 2, height: side - 2)),
                           with: .style(.secondary.opacity(0.3)), lineWidth: max(1, radius * 0.012))
            for tick in 0..<12 where !(label != nil && tick == 3) {
                let quarter = tick % 3 == 0
                var mark = context
                mark.translateBy(x: center.x, y: center.y)
                mark.rotate(by: .degrees(Double(tick) * 30))
                let width = quarter ? max(2, radius * 0.03) : max(1, radius * 0.014)
                let length = radius * (quarter ? 0.11 : 0.06)
                mark.fill(Path(roundedRect: CGRect(x: -width / 2, y: -radius * 0.88, width: width, height: length), cornerRadius: width / 2),
                          with: quarter ? .style(.primary) : .style(.secondary.opacity(0.6)))
            }
            if let label {
                ClockDateWindow.draw(label, in: context, center: center, radius: radius, ink: .secondary,
                                     fill: .color(windowFill), rim: .secondary.opacity(0.25))
            }
            func hand(_ degrees: Double, length: CGFloat, width: CGFloat) {
                var layer = context
                layer.translateBy(x: center.x, y: center.y)
                layer.rotate(by: .degrees(degrees))
                layer.fill(Path(roundedRect: CGRect(x: -width / 2, y: -length, width: width, height: length + width), cornerRadius: width / 2),
                           with: .style(.primary))
            }
            hand(angles.hour, length: radius * 0.5, width: max(2.5, radius * 0.055))
            hand(angles.minute, length: radius * 0.78, width: max(1.8, radius * 0.035))
            if seconds {
                var layer = context
                layer.translateBy(x: center.x, y: center.y)
                layer.rotate(by: .degrees(angles.second))
                layer.fill(Path(roundedRect: CGRect(x: -0.6, y: -radius * 0.84, width: 1.2, height: radius * 0.96), cornerRadius: 0.6), with: .color(accent))
                let dot = radius * 0.07
                layer.fill(Path(ellipseIn: CGRect(x: -dot / 2, y: -radius * 0.84 - dot / 2, width: dot, height: dot)), with: .color(accent))
            }
            let cap = radius * 0.09
            context.fill(Path(ellipseIn: CGRect(x: center.x - cap / 2, y: center.y - cap / 2, width: cap, height: cap)), with: .color(accent))
        }
    }
}

/// Classic date window at 3 o'clock with a recessed dial-colored backing, clear of the hands' hub.
private enum ClockDateWindow {
    static func draw(_ label: String, in context: GraphicsContext, center: CGPoint, radius: CGFloat,
                     ink: some ShapeStyle, fill: GraphicsContext.Shading, rim: some ShapeStyle) {
        let text = context.resolve(Text(label).font(.system(size: max(7, radius * 0.1), weight: .semibold))
            .tracking(radius * 0.006).foregroundStyle(ink))
        let measured = text.measure(in: CGSize(width: radius, height: radius))
        let padding = CGSize(width: max(3, radius * 0.045), height: max(1.5, radius * 0.02))
        let width = measured.width + padding.width * 2, height = measured.height + padding.height * 2
        // Centered near 0.55r, kept inside the minute track.
        let x = min(center.x + radius * 0.55, center.x + radius * 0.82 - width / 2)
        let box = CGRect(x: x - width / 2, y: center.y - height / 2, width: width, height: height)
        let shape = Path(roundedRect: box, cornerRadius: min(height * 0.3, radius * 0.05), style: .continuous)
        context.fill(shape, with: fill)
        context.stroke(shape, with: .style(rim), lineWidth: max(0.75, radius * 0.01))
        context.draw(text, at: CGPoint(x: x, y: center.y))
    }
}

/// Small analog companion for the digital card: filled dial, the widget's own time zone.
struct CompanionClockFace: View {
    var date: Date
    var calendar: Calendar
    var accent: Color
    var showsSeconds: Bool
    @Environment(\.widgetPalette) private var palette

    var body: some View {
        let fill = ClockTones(palette: palette).rowFill
        MinimalClockFace(date: date, calendar: calendar, accent: accent, showsSeconds: showsSeconds)
            .padding(6)
            .background(Circle().fill(fill))
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

// MARK: - Flip

/// Split-flap display: hour and minute leaves, a smaller seconds pair, the day period and the date.
private struct FlipClockWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color

    private static let ratio: CGFloat = 0.84

    var body: some View {
        let context = ClockContext(widget: widget, store: store)
        let date = store.now
        let parts = context.calendar.dateComponents([.hour, .minute, .second], from: date)
        let use24 = context.uses24Hour
        let hour = use24 ? (parts.hour ?? 0) : ((parts.hour ?? 0) + 11) % 12 + 1
        let seconds = context.showsSeconds
        let period = context.parts(date).period
        let showsDate = context.showsDate && size.width >= 110 && size.height >= 90
        let beside = showsDate && size.width > size.height * 2
        let dateWidth = beside ? min(150, size.width * 0.26) : 0
        let hasExtra = seconds || period != nil
        // Narrow and tall cards put seconds and the period under the leaves instead of beside them.
        let tall = size.height >= 220 && size.height > size.width * 1.05
        let under = hasExtra && !beside && (size.width < 160 || tall)
        let hasSide = hasExtra && !under
        let rowFactor: CGFloat = under ? (seconds ? 0.36 : 0.2) + 0.08 : 0
        // Width per unit of leaf height: two leaves, gaps and the side column.
        let sideFactor: CGFloat = seconds ? Self.ratio * 0.52 : (period != nil ? 0.32 : 0)
        let widthFactor = 2 * Self.ratio + 0.06 + (hasSide ? 0.06 + sideFactor : 0)
        let availableWidth = size.width - (beside ? dateWidth + 20 : 0)
        let availableHeight = size.height - (showsDate && !beside ? 30 : 0)
        let height = max(20, min(availableHeight / (1 + rowFactor), availableWidth / widthFactor))
        let gap = height * 0.06

        Group {
            if beside {
                HStack(spacing: 20) {
                    leaves(hour: hour, use24: use24, parts: parts, seconds: seconds, period: period, height: height, gap: gap)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.weekday(date)).font(.system(size: 18, weight: .semibold)).novaAccentForeground(accent)
                        Text(context.day(date)).font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: dateWidth, alignment: .leading)
                }
            } else {
                VStack(spacing: 10) {
                    if under {
                        VStack(spacing: height * 0.08) {
                            leaves(hour: hour, use24: use24, parts: parts, seconds: false, period: nil, height: height, gap: gap)
                            HStack(alignment: .center, spacing: height * 0.08) {
                                if seconds {
                                    FlipCard(text: String(format: "%02d", parts.second ?? 0), height: height * 0.36, ratio: Self.ratio)
                                }
                                if let period {
                                    Text(period).font(.system(size: max(10, height * (seconds ? 0.16 : 0.18)), weight: .bold))
                                        .foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    } else {
                        leaves(hour: hour, use24: use24, parts: parts, seconds: seconds, period: period, height: height, gap: gap)
                    }
                    if showsDate {
                        HStack(spacing: 6) {
                            Text(context.weekday(date)).novaAccentForeground(accent)
                            Text(context.day(date)).foregroundStyle(.secondary)
                        }.font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("widget.clock"))
        .accessibilityValue(context.time(date))
    }

    private func leaves(hour: Int, use24: Bool, parts: DateComponents, seconds: Bool, period: String?, height: CGFloat, gap: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: gap) {
            FlipCard(text: String(format: use24 ? "%02d" : "%d", hour), height: height, ratio: Self.ratio)
            FlipCard(text: String(format: "%02d", parts.minute ?? 0), height: height, ratio: Self.ratio)
            if seconds || period != nil {
                VStack(alignment: .leading, spacing: 0) {
                    if let period {
                        Text(period).font(.system(size: max(9, height * 0.13), weight: .bold)).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .padding(.top, height * 0.04)
                    }
                    Spacer(minLength: 0)
                    if seconds {
                        FlipCard(text: String(format: "%02d", parts.second ?? 0), height: height * 0.52, ratio: Self.ratio)
                    }
                }
                .frame(height: height, alignment: .leading)
            }
        }
    }
}

private struct FlipCard: View {
    var text: String
    var height: CGFloat
    var ratio: CGFloat
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.widgetPalette) private var palette
    @State private var shown: String?
    @State private var previous = ""
    @State private var angle: Double = 0
    @State private var folding = false

    var body: some View {
        let tones = ClockTones(palette: palette)
        let width = height * ratio
        let radius = height * 0.11
        let current = shown ?? text
        ZStack {
            half(current, top: true, width: width, radius: radius, tones: tones)
            half(current, top: false, width: width, radius: radius, tones: tones)
            if folding {
                // The old top leaf falls over the new digits.
                half(previous, top: true, width: width, radius: radius, tones: tones)
                    .rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), anchor: .center, perspective: 0.4)
            }
            Rectangle().fill(tones.hinge).frame(width: width, height: max(1, height * 0.014))
            RoundedRectangle(cornerRadius: radius).strokeBorder(tones.leafEdge, lineWidth: 0.75)
        }
        .frame(width: width, height: height)
        .compositingGroup()
        .shadow(color: tones.leafShadow, radius: height * 0.06, y: height * 0.03)
        .onChange(of: text) { old, value in
            guard AnimationGate(environment: ambient, reduceMotion: reduceMotion).allowed else { shown = value; return }
            previous = old
            shown = value
            angle = 0
            folding = true
            withAnimation(.easeIn(duration: 0.22)) { angle = -90 } completion: { folding = false }
        }
    }

    private func half(_ value: String, top: Bool, width: CGFloat, radius: CGFloat, tones: ClockTones) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: top ? radius : 0, bottomLeadingRadius: top ? 0 : radius,
                                           bottomTrailingRadius: top ? 0 : radius, topTrailingRadius: top ? radius : 0)
        return ZStack {
            shape.fill(LinearGradient(colors: top ? tones.leafTop : tones.leafBottom, startPoint: .top, endPoint: .bottom))
            Text(value)
                .font(.system(size: min(height * 0.64, width * 0.6), weight: .bold, design: .rounded)).monospacedDigit()
                .tracking(-width * 0.01)
                .foregroundStyle(tones.leafInk)
                .frame(width: width, height: height)
                .offset(y: top ? height / 4 : -height / 4)
        }
        .frame(width: width, height: height / 2)
        .clipShape(shape)
        .frame(width: width, height: height, alignment: top ? .top : .bottom)
    }
}

// MARK: - Word clock

private struct WordClockWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color

    var body: some View {
        let context = ClockContext(widget: widget, store: store)
        let date = store.now
        let wide = size.width > size.height * 1.5
        Group {
            if wide {
                let side = min(size.height, size.width * 0.34)
                HStack(spacing: 20) {
                    words(context, date: date, size: CGSize(width: size.width - side - 20, height: size.height))
                    VStack(alignment: .trailing, spacing: 8) {
                        MinimalClockFace(date: date, calendar: context.calendar, accent: accent, showsSeconds: false)
                            .frame(width: side * (context.showsDate ? 0.6 : 0.9), height: side * (context.showsDate ? 0.6 : 0.9))
                            .opacity(0.9)
                        if context.showsDate {
                            Spacer(minLength: 0)
                            Text(context.weekday(date)).font(.system(size: 15, weight: .semibold)).novaAccentForeground(accent)
                            Text(context.day(date)).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: side, height: size.height, alignment: context.showsDate ? .topTrailing : .trailing)
                }
            } else {
                let caption = context.showsDate && size.height >= 120
                VStack(alignment: .leading, spacing: 6) {
                    if caption {
                        HStack(spacing: 6) {
                            Text(context.weekday(date)).novaAccentForeground(accent)
                            Text(context.day(date)).foregroundStyle(.secondary)
                        }
                        .font(.system(size: min(15, size.width * 0.07), weight: .semibold)).lineLimit(1)
                    }
                    words(context, date: date, size: CGSize(width: size.width, height: size.height - (caption ? 26 : 0)))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("widget.clock"))
        .accessibilityValue(context.time(date))
    }

    private func words(_ context: ClockContext, date: Date, size: CGSize) -> some View {
        let parts = context.calendar.dateComponents([.hour, .minute], from: date)
        let language = store.locale.language.languageCode?.identifier == "tr" ? "tr" : "en"
        let phrase = WordClock.phrase(hour: parts.hour ?? 0, minute: parts.minute ?? 0, language: language)
        let lines = phrase.words
        let longest = CGFloat(lines.map(\.count).max() ?? 4)
        let fontSize = max(10, min(size.height / (CGFloat(lines.count) * 1.12 + 0.5), size.width / max(4, longest) * 1.45))
        return VStack(alignment: .leading, spacing: fontSize * 0.04) {
            Spacer(minLength: 0)
            ForEach(Array(lines.enumerated()), id: \.offset) { index, word in
                Text(word)
                    .font(.system(size: fontSize, weight: index == lines.count - 1 ? .heavy : .bold))
                    .foregroundStyle(index == 1 && lines.count == 3 ? AnyShapeStyle(accent) : AnyShapeStyle(.primary))
                    .tracking(fontSize * 0.01)
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            HStack(spacing: fontSize * 0.16) {
                ForEach(0..<4, id: \.self) { dot in
                    Circle().fill(dot < phrase.extraMinutes ? AnyShapeStyle(accent) : AnyShapeStyle(.quaternary))
                        .frame(width: max(5, fontSize * 0.13), height: max(5, fontSize * 0.13))
                }
            }
            .padding(.top, fontSize * 0.12)
            .padding(.bottom, max(3, fontSize * 0.1))
            .accessibilityHidden(true)
        }
        .frame(width: size.width, height: size.height, alignment: .bottomLeading)
    }
}

// MARK: - World clocks

private struct WorldClockWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color
    @Environment(\.widgetPalette) private var palette

    private struct Zone: Identifiable {
        let id: String
        let zone: TimeZone
        let local: Bool
    }

    private var cities: [Zone] {
        widget.clock.worldZones.prefix(ClockPreferences.maxWorldZones).compactMap { identifier in
            TimeZone(identifier: identifier).map { Zone(id: identifier, zone: $0, local: false) }
        }
    }
    private var local: Zone { Zone(id: "local", zone: .current, local: true) }
    private var uses24: Bool { ClockContext.uses24Hour(widget.clock.format, locale: store.locale) }

    var body: some View {
        let tones = ClockTones(palette: palette)
        Group {
            if size.width >= size.height * 2.2 && size.width >= 420 && !cities.isEmpty {
                wide(tones)
            } else {
                list(tones)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("widget.clock"))
    }

    // Local time large on the left, cities as tiles on the right.
    private func wide(_ tones: ClockTones) -> some View {
        let date = store.now
        let text = ClockContext.parts(date, zone: local.zone, uses24: uses24, seconds: false, locale: store.locale)
        let tiles = cities
        let columns = tiles.count == 4 ? 2 : tiles.count
        let rows = tiles.count == 4 ? 2 : 1
        let leftWidth = size.width * 0.36
        // One name size for every tile, so a long city does not shrink alone.
        let tileText = (size.width - leftWidth - 14 - 8 * CGFloat(columns - 1)) / CGFloat(columns) - 20 - 11 * 1.3 - 6
        let font = ClockFont(weight: .semibold, design: .default)
        let widest = tiles.map { font.unitWidth(ClockCityName.of($0.id), digits: false, reference: 12) }.max() ?? 1
        let nameSize = max(9, min(12, tileText / widest))
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    icon(local.zone, tones: tones, size: 14)
                    Text(L("clock.local")).font(.system(size: 14, weight: .semibold))
                }
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(text.digits).font(.system(size: min(54, size.height * 0.36), weight: .semibold)).monospacedDigit()
                        .tracking(-1).foregroundStyle(accent)
                    if let period = text.period { Text(period).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary) }
                }.minimumScaleFactor(0.5)
                Text(date.formatted(Date.FormatStyle(locale: store.locale, timeZone: local.zone).weekday(.wide)).localizedCapitalized + ", "
                     + date.formatted(Date.FormatStyle(locale: store.locale, timeZone: local.zone).day().month(.wide)))
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(width: leftWidth, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<rows, id: \.self) { row in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            let index = row * columns + column
                            if index < tiles.count { tile(tiles[index], tones: tones, nameSize: nameSize) } else { Color.clear }
                        }
                    }
                }
            }
        }
    }

    private func tile(_ zone: Zone, tones: ClockTones, nameSize: CGFloat) -> some View {
        let date = store.now
        let text = ClockContext.parts(date, zone: zone.zone, uses24: uses24, seconds: false, locale: store.locale)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(ClockCityName.of(zone.id)).font(.system(size: nameSize, weight: .semibold))
                    .minimumScaleFactor(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                icon(zone.zone, tones: tones, size: 11)
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(text.digits).font(.system(size: 26, weight: .semibold)).monospacedDigit()
                if let period = text.period { Text(period).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary) }
            }
            Text(offset(zone.zone)).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: WidgetMetrics.tileRadius(compact: false), style: .continuous).fill(tones.rowFill))
        .accessibilityElement(children: .combine)
    }

    private func list(_ tones: ClockTones) -> some View {
        let spacing: CGFloat = size.height >= 150 ? 5 : 4
        let capacity = max(1, Int((size.height + spacing) / (28 + spacing)))
        let rows = Array(([local] + cities).prefix(capacity))
        let rowHeight = min(58, (size.height - spacing * CGFloat(rows.count - 1)) / CGFloat(rows.count))
        return VStack(spacing: spacing) {
            ForEach(rows) { zone in row(zone, height: rowHeight, tones: tones) }
        }
    }

    private func row(_ zone: Zone, height: CGFloat, tones: ClockTones) -> some View {
        let date = store.now
        let text = ClockContext.parts(date, zone: zone.zone, uses24: uses24, seconds: false, locale: store.locale)
        let stacked = height >= 40
        let narrow = size.width < 220
        let tiny = size.width < 150
        let timeSize = min(tiny ? 15 : zone.local ? 24 : 20, height * (zone.local ? 0.62 : 0.55))
        let name = zone.local ? L("clock.local") : ClockCityName.of(zone.id)
        return HStack(spacing: tiny ? 4 : 8) {
            if !tiny { icon(zone.zone, tones: tones, size: min(13, height * 0.4)) }
            if stacked && !zone.local && !narrow {
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.system(size: 13, weight: .semibold))
                    Text(offset(zone.zone)).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                }
            } else {
                Text(name).font(.system(size: min(tiny ? 11 : 13, height * 0.45), weight: .semibold))
                if !zone.local && !narrow {
                    Text(offset(zone.zone)).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(text.digits).font(.system(size: timeSize, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(zone.local ? AnyShapeStyle(accent) : AnyShapeStyle(.primary))
                if let period = text.period {
                    Text(period).font(.system(size: narrow ? 7.5 : max(8, timeSize * 0.45), weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .fixedSize().layoutPriority(1)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, tiny ? 6 : narrow ? 7 : 10)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
        .background(RoundedRectangle(cornerRadius: min(12, height * 0.3), style: .continuous).fill(tones.rowFill))
        .accessibilityElement(children: .combine)
    }

    private func icon(_ zone: TimeZone, tones: ClockTones, size: CGFloat) -> some View {
        let hour = ClockContext.calendar(zone).component(.hour, from: store.now)
        let daytime = (7..<19).contains(hour)
        return Image(systemName: daytime ? "sun.max.fill" : "moon.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(daytime ? tones.day : tones.night)
            .frame(width: size * 1.3)
            .accessibilityHidden(true)
    }

    /// Hour difference from local time; the weekday is added when the city is on another day.
    private func offset(_ zone: TimeZone) -> String {
        let date = store.now
        let hours = Double(zone.secondsFromGMT(for: date) - TimeZone.current.secondsFromGMT(for: date)) / 3600
        let difference = hours == 0 ? "±0" : hours.formatted(.number.sign(strategy: .always()).locale(store.locale)) + " " + L("unit.hours")
        let localDay = ClockContext.calendar(.current).component(.day, from: date)
        guard ClockContext.calendar(zone).component(.day, from: date) != localDay else { return difference }
        return difference + " · " + date.formatted(Date.FormatStyle(locale: store.locale, timeZone: zone).weekday(.abbreviated))
    }
}
