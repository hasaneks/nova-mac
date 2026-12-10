import SwiftUI

// MARK: - Weather

/// Full-screen animated weather with the time; only drawn when a verified snapshot exists.
struct StandbyWeatherPage: View {
    @Bindable var store: AppStore
    var snapshot: WeatherSnapshot
    var metrics: StandbyMetrics

    private func temperature(_ celsius: Double) -> String { StandbyText.temperature(celsius, store: store) }
    private var zone: TimeZone { TimeZone(identifier: store.document.weather.timeZoneIdentifier) ?? .current }
    private var upcomingHours: [WeatherHourSnapshot] {
        Array(snapshot.hours.filter { $0.date > store.now.addingTimeInterval(-3600) }.prefix(metrics.aspect > 1.65 ? 7 : 6))
    }
    private var days: [WeatherDaySnapshot] { Array((snapshot.daily ?? []).prefix(5)) }

    var body: some View {
        let scale = metrics.scale
        ZStack {
            WeatherScene(snapshot: snapshot, now: store.now, animationsEnabled: store.document.weather.animationsEnabled)
            // Legibility scrims where the text sits.
            LinearGradient(colors: [.black.opacity(0.3), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3))
                .accessibilityHidden(true)
            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: UnitPoint(x: 0.5, y: 0.45), endPoint: .bottom)
                .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 48 * scale) {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4 * scale) {
                        Label(store.document.weather.city, systemImage: "location.fill")
                            .font(.system(size: 26 * scale, weight: .semibold))
                        Text(WeatherContext.conditionName(snapshot.condition))
                            .font(.system(size: 26 * scale, weight: .regular)).opacity(0.8)
                    }
                    Text(temperature(snapshot.temperatureCelsius))
                        .standbyNumerals(150 * scale)
                        .padding(.top, 4 * scale)
                    if let today = days.first {
                        Text("↑" + temperature(today.highCelsius) + "   ↓" + temperature(today.lowCelsius))
                            .font(.system(size: 24 * scale, weight: .medium)).monospacedDigit().opacity(0.85)
                            .accessibilityLabel(L("weather.high") + " " + temperature(today.highCelsius) + ", " + L("weather.low") + " " + temperature(today.lowCelsius))
                    }
                    Spacer(minLength: 0)
                    Text(StandbyText.weekdayAndDay(store))
                        .font(.system(size: 30 * scale, weight: .medium)).opacity(0.85)
                    StandbyTimeText(value: StandbyText.time(store), size: 190 * scale, accent: Color.white.opacity(0.55), color: .white)
                        .padding(.leading, -6 * scale)
                        .padding(.bottom, -14 * scale)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 18 * scale) {
                    if days.count > 1 { daily(scale: scale) }
                    Spacer(minLength: 0)
                    hourly(scale: scale)
                    WeatherSourceCredit(snapshot: snapshot, size: 13 * scale)
                }
                .frame(width: min(metrics.content.width * 0.42, 560 * scale + max(0, metrics.aspect - 1.6) * 300 * scale))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.25), radius: 12 * scale)
            .offset(metrics.drift)
            .padding(metrics.insets)
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
    }

    /// The next five days with a shared low–high range bar.
    private func daily(scale: CGFloat) -> some View {
        let low = days.map(\.lowCelsius).min() ?? 0
        let high = days.map(\.highCelsius).max() ?? 1
        let span = max(1, high - low)
        return VStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                HStack(spacing: 16 * scale) {
                    Text(day.date.formatted(Date.FormatStyle(locale: store.locale, timeZone: zone).weekday(.abbreviated)))
                        .font(.system(size: 21 * scale, weight: .semibold))
                        .frame(width: 84 * scale, alignment: .leading)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Image(systemName: day.symbolName).symbolRenderingMode(.multicolor)
                        .font(.system(size: 22 * scale))
                        .frame(width: 34 * scale)
                    Text(temperature(day.lowCelsius))
                        .font(.system(size: 21 * scale, weight: .medium)).monospacedDigit().opacity(0.7)
                        .frame(width: 52 * scale, alignment: .trailing)
                    GeometryReader { geometry in
                        let from = (day.lowCelsius - low) / span, to = (day.highCelsius - low) / span
                        Capsule().fill(Color.white.opacity(0.18))
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(LinearGradient(colors: [Color(red: 0.45, green: 0.8, blue: 1), Color(red: 1, green: 0.75, blue: 0.35)], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(6 * scale, geometry.size.width * (to - from)))
                                    .offset(x: geometry.size.width * from)
                            }
                    }
                    .frame(height: 6 * scale)
                    Text(temperature(day.highCelsius))
                        .font(.system(size: 21 * scale, weight: .semibold)).monospacedDigit()
                        .frame(width: 52 * scale, alignment: .trailing)
                }
                .padding(.vertical, 12 * scale)
                .accessibilityElement(children: .combine)
                if index < days.count - 1 { Divider().overlay(Color.white.opacity(0.12)) }
            }
        }
        .padding(.horizontal, 22 * scale).padding(.vertical, 8 * scale)
        .standbyPlate(cornerRadius: 26 * scale, opacity: 0.26)
    }

    private func hourly(scale: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(upcomingHours) { hour in
                VStack(spacing: 10 * scale) {
                    Text(hour.date.formatted(Date.FormatStyle(locale: store.locale, timeZone: zone).hour(.twoDigits(amPM: .omitted))))
                        .font(.system(size: 19 * scale, weight: .medium)).opacity(0.75)
                    Image(systemName: hour.symbolName).symbolRenderingMode(.multicolor)
                        .font(.system(size: 26 * scale)).frame(height: 32 * scale)
                    Text(temperature(hour.temperatureCelsius))
                        .font(.system(size: 22 * scale, weight: .semibold)).monospacedDigit()
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 16 * scale).padding(.horizontal, 8 * scale)
        .standbyPlate(cornerRadius: 26 * scale, opacity: 0.26)
    }
}

// MARK: - Calendar

/// Today's date large, the time, and the current month with today marked. Events come later.
struct StandbyCalendarPage: View {
    @Bindable var store: AppStore
    var metrics: StandbyMetrics
    private var accent: Color { store.sceneAppearance.accent.color }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = store.locale
        calendar.timeZone = .current
        return calendar
    }

    var body: some View {
        let scale = metrics.scale
        let gridWidth = min(metrics.content.width * 0.46, metrics.content.height * 0.86)
        HStack(spacing: 64 * scale) {
            VStack(alignment: .leading, spacing: 0) {
                Text(StandbyText.weekday(store))
                    .font(.system(size: 34 * scale, weight: .semibold)).foregroundStyle(accent)
                Text(store.now.formatted(Date.FormatStyle(locale: store.locale).day()))
                    .standbyNumerals(min(330 * scale, metrics.content.height * 0.42), weight: .thin)
                    .foregroundStyle(Color(white: 0.96))
                    .padding(.vertical, -30 * scale)
                    .padding(.leading, -10 * scale)
                Text(store.now.formatted(Date.FormatStyle(locale: store.locale).month(.wide).year()))
                    .font(.system(size: 34 * scale, weight: .regular)).foregroundStyle(Color(white: 0.62))
                Spacer(minLength: 0)
                StandbyTimeText(value: StandbyText.time(store), size: 96 * scale, accent: accent, weight: .light)
                StandbyInfoRow(store: store, scale: scale)
                    .padding(.top, 10 * scale)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .combine)
            StandbyMonthGrid(date: store.now, calendar: calendar, locale: store.locale, accent: accent, scale: scale)
                .frame(width: gridWidth)
                .frame(maxHeight: .infinity)
        }
        .offset(metrics.drift)
        .padding(metrics.insets)
        .frame(width: metrics.size.width, height: metrics.size.height)
        .background { StandbyGlow(color: accent, metrics: metrics) }
    }
}

/// The current month, weeks starting on the locale's first weekday; today in the accent.
private struct StandbyMonthGrid: View {
    var date: Date
    var calendar: Calendar
    var locale: Locale
    var accent: Color
    var scale: CGFloat

    private var cells: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: date),
              let count = calendar.range(of: .day, in: .month, for: date)?.count else { return [] }
        let first = calendar.component(.weekday, from: interval.start)
        let leading = (first - calendar.firstWeekday + 7) % 7
        let days = (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }
        let cells: [Date?] = Array(repeating: nil, count: leading) + days
        return cells + Array(repeating: nil, count: (7 - cells.count % 7) % 7)
    }

    private var symbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let start = calendar.firstWeekday - 1
        return Array(symbols[start...] + symbols[..<start])
    }

    /// Saturday and Sunday positions after the locale's rotation.
    private func isWeekend(column: Int) -> Bool {
        let weekday = (column + calendar.firstWeekday - 1) % 7 + 1
        return weekday == 1 || weekday == 7
    }

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        VStack(alignment: .leading, spacing: 22 * scale) {
            Text(date.formatted(Date.FormatStyle(locale: locale).month(.wide)).localizedCapitalized)
                .font(.system(size: 30 * scale, weight: .semibold))
                .foregroundStyle(accent)
            LazyVGrid(columns: columns, spacing: 10 * scale) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { column, symbol in
                    Text(symbol)
                        .font(.system(size: 18 * scale, weight: .semibold))
                        .foregroundStyle(Color(white: isWeekend(column: column) ? 0.4 : 0.55))
                        .frame(maxWidth: .infinity)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { index, day in
                    cell(day, column: index % 7)
                }
            }
        }
        .padding(34 * scale)
        .standbyPlate(cornerRadius: 40 * scale, opacity: 0.0)
        .background(RoundedRectangle(cornerRadius: 40 * scale, style: .continuous).fill(Color(white: 0.07)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(Date.FormatStyle(locale: locale).month(.wide).year()))
    }

    @ViewBuilder private func cell(_ day: Date?, column: Int) -> some View {
        let side = 52 * scale
        if let day {
            let today = calendar.isDate(day, inSameDayAs: date)
            Text(day.formatted(Date.FormatStyle(locale: locale).day()))
                .font(.system(size: 24 * scale, weight: today ? .bold : .regular)).monospacedDigit()
                .foregroundStyle(today ? Color.black : Color(white: isWeekend(column: column) ? 0.5 : 0.85))
                .frame(width: side, height: side)
                .background { if today { Circle().fill(accent) } }
                .opacity(!today && day < calendar.startOfDay(for: date) ? 0.55 : 1)
                .frame(maxWidth: .infinity)
        } else {
            Color.clear.frame(height: side)
        }
    }
}

// MARK: - Smart stack

/// An analog clock tile beside a tile that cycles through live widgets with real data.
struct StandbyStackPage: View {
    @Bindable var store: AppStore
    var metrics: StandbyMetrics
    @Environment(\.surfaceOnScreen) private var onScreen
    /// The card a covered page keeps: frozen when it went off screen, so the clock does not swap cards nobody sees.
    @State private var frozenDate = Date()

    private var kinds: [WidgetKind] {
        var kinds: [WidgetKind] = []
        if store.music.snapshot?.isPlaying == true { kinds.append(.music) }
        for kind in [WidgetKind.pomodoro, .water, .eye, .breathing]
        where kind.isAvailable(in: store.document.preferences) && RoutineDescriptor(kind: kind, store: store).running {
            kinds.append(kind)
        }
        if PrayerTimeline(store: store).next != nil { kinds.append(.prayer) }
        if store.document.weather.enabled, store.weather.snapshot != nil { kinds.append(.weather) }
        kinds.append(.system)
        return kinds
    }

    var body: some View {
        let scale = metrics.scale
        let gap = 32 * scale
        let tile = min(metrics.content.height - 20 * scale, (metrics.content.width - gap - 40 * scale) / 2)
        let radius = tile * 0.12
        HStack(spacing: gap) {
            StandbyAnalogFace(fallback: store.now, accent: store.sceneAppearance.accent.color)
                .padding(tile * 0.07)
                .frame(width: tile, height: tile)
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color(white: 0.055)))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.06)))
            Group {
                // Cycles only while the page is on screen; a covered preview keeps its card.
                if onScreen {
                    TimelineView(.periodic(from: .now, by: 12)) { context in
                        let _ = RenderProbe.tick("standby.stack")
                        cycle(at: context.date, tile: tile, radius: radius, scale: scale)
                    }
                } else {
                    cycle(at: frozenDate, tile: tile, radius: radius, scale: scale)
                }
            }
            .frame(height: tile)
            .onChange(of: onScreen) { _, visible in if !visible { frozenDate = Date() } }
        }
        .offset(metrics.drift)
        .padding(metrics.insets)
        .frame(width: metrics.size.width, height: metrics.size.height)
    }

    @ViewBuilder private func cycle(at date: Date, tile: CGFloat, radius: CGFloat, scale: CGFloat) -> some View {
        let kinds = kinds
        let index = Int(date.timeIntervalSince1970 / 12) % max(1, kinds.count)
        let natural: CGFloat = 340
        HStack(spacing: 18 * scale) {
            WidgetCard(widget: WidgetInstance(kind: kinds[index], theme: .dark), store: store, displayID: nil)
                .environment(\.colorScheme, .dark)
                .frame(width: natural, height: natural)
                .scaleEffect(tile / natural)
                .frame(width: tile, height: tile)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .id(kinds[index])
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            if kinds.count > 1 {
                VStack(spacing: 10 * scale) {
                    ForEach(kinds.indices, id: \.self) { page in
                        Capsule().fill(Color.white.opacity(page == index ? 0.9 : 0.25))
                            .frame(width: 7 * scale, height: (page == index ? 24 : 7) * scale)
                    }
                }.accessibilityHidden(true)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: index)
    }
}

/// Dark analog dial: minute track, bold hour bars, white hands and an accent seconds hand that
/// sweeps only while ambient animation is allowed.
struct StandbyAnalogFace: View {
    var fallback: Date
    var accent: Color
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if AnimationGate(environment: ambient, reduceMotion: reduceMotion).allowed {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let _ = RenderProbe.tick("standby.analogSeconds")
                    dial(context.date, seconds: true)
                }
            } else {
                dial(fallback, seconds: false)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(fallback.formatted(date: .omitted, time: .shortened))
    }

    private func dial(_ date: Date, seconds: Bool) -> some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2
            for tick in 0..<60 {
                let hour = tick % 5 == 0
                var mark = context
                mark.translateBy(x: center.x, y: center.y)
                mark.rotate(by: .degrees(Double(tick) * 6))
                let width = radius * (hour ? 0.022 : 0.008), length = radius * (hour ? 0.1 : 0.04)
                mark.fill(Path(roundedRect: CGRect(x: -width / 2, y: -radius, width: width, height: length), cornerRadius: width / 2),
                          with: .color(Color(white: hour ? 0.9 : 0.35)))
            }
            for number in [12, 3, 6, 9] {
                let angle = Double(number) * 30 * .pi / 180
                let point = CGPoint(x: center.x + sin(angle) * radius * 0.72, y: center.y - cos(angle) * radius * 0.72)
                context.draw(Text("\(number)").font(.system(size: radius * 0.2, weight: .medium)).foregroundStyle(Color(white: 0.92)), at: point)
            }
            let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
            let second = Double(parts.second ?? 0)
            let minute = Double(parts.minute ?? 0) + (seconds ? second / 60 : 0)
            let hour = (Double((parts.hour ?? 0) % 12) + minute / 60) * 30
            func hand(_ degrees: Double, length: CGFloat, width: CGFloat, color: Color) {
                var layer = context
                layer.translateBy(x: center.x, y: center.y)
                layer.rotate(by: .degrees(degrees))
                layer.fill(Path(roundedRect: CGRect(x: -width / 2, y: -length, width: width, height: length + width * 0.5), cornerRadius: width / 2),
                           with: .color(color))
            }
            hand(hour, length: radius * 0.5, width: radius * 0.055, color: .white)
            hand(minute * 6, length: radius * 0.82, width: radius * 0.04, color: .white)
            if seconds { hand(second * 6, length: radius * 0.9, width: radius * 0.012, color: accent) }
            let hub = radius * 0.07
            context.fill(Path(ellipseIn: CGRect(x: center.x - hub / 2, y: center.y - hub / 2, width: hub, height: hub)), with: .color(seconds ? accent : .white))
            let dot = radius * 0.025
            context.fill(Path(ellipseIn: CGRect(x: center.x - dot / 2, y: center.y - dot / 2, width: dot, height: dot)), with: .color(.black))
        }
    }
}

// MARK: - Photo

/// The scene wallpaper full-bleed with a slow Ken Burns drift and the time bottom-left.
struct StandbyPhotoPage: View {
    @Bindable var store: AppStore
    var metrics: StandbyMetrics
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var zoomed = false

    var body: some View {
        let scale = metrics.scale
        let accent = store.sceneAppearance.accent.color
        let animate = AnimationGate(environment: ambient, reduceMotion: reduceMotion).allowed
        ZStack(alignment: .bottomLeading) {
            backdrop
                .scaleEffect(animate && zoomed ? 1.08 : 1, anchor: UnitPoint(x: 0.62, y: 0.4))
                .frame(width: metrics.size.width, height: metrics.size.height)
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: UnitPoint(x: 0.5, y: 0.45), endPoint: .bottom)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                StandbyDateLine(store: store, metrics: metrics, accent: accent)
                StandbyTimeText(value: StandbyText.time(store), size: 190 * scale, accent: accent, color: .white)
                    .padding(.leading, -6 * scale)
                    .padding(.bottom, -12 * scale)
            }
            .shadow(color: .black.opacity(0.35), radius: 16 * scale)
            .offset(metrics.drift)
            .padding(metrics.insets)
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
        // The endless drift stops whenever ambient animation does (covered window, Reduce Motion, Low Power).
        .onChange(of: animate, initial: true) { _, animate in
            zoomed = false
            guard animate else { return }
            withAnimation(.linear(duration: 45).repeatForever(autoreverses: true)) { zoomed = true }
        }
    }

    @ViewBuilder private var backdrop: some View {
        if let wallpaper = store.wallpaperImage {
            Image(nsImage: wallpaper).resizable().scaledToFill()
                .accessibilityHidden(true)
        } else {
            NovaBackdrop(theme: .dark, appearance: landscapeAppearance)
        }
    }

    /// Without a chosen wallpaper the bundled landscape stands in.
    private var landscapeAppearance: SceneAppearance {
        var appearance = store.sceneAppearance
        appearance.background = .landscape
        return appearance
    }
}
