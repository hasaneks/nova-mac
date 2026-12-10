import SwiftUI

/// Prayer family entry: picks the style stored on the widget.
struct PrayerStyledWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color

    var body: some View {
        let timeline = PrayerTimeline(store: store)
        if let next = timeline.next {
            let context = PrayerContext(store: store, timeline: timeline, next: next, sky: PrayerSky(store: store))
            Group {
                if WidgetSizeClass(size) == .tiny {
                    Text(context.nextTime)
                        .font(.system(size: min(14, max(8, size.height * 0.4)), weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    switch widget.resolvedStyle {
                    case "ring": PrayerRingStyle(context: context, size: size)
                    case "list": PrayerListStyle(context: context, size: size)
                    case "minimal": PrayerMinimalStyle(context: context, size: size)
                    default: PrayerWidget(context: context, size: size)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("prayer.next"))
            .accessibilityValue(context.summary)
        } else {
            WidgetEmptyState(kind: .prayer, status: store.summary(for: .prayer), size: size)
        }
    }
}

/// Card surface for styles that paint their own sky; ring and list keep the standard card.
struct PrayerStyledBackground: View {
    @Bindable var store: AppStore
    var style: String

    static func paintsSky(_ style: String) -> Bool { style == "silhouette" || style == "minimal" }

    var body: some View {
        let sky = PrayerSky(store: store)
        if style == "minimal" {
            PrayerMinimalBackdrop(sky: sky)
        } else {
            PrayerSilhouetteScene(sky: sky, arrived: PrayerTimeline(store: store).arrived, widgetLayout: true)
        }
    }
}

/// Values every prayer style shows, in the location's time zone.
@MainActor struct PrayerContext {
    let store: AppStore
    let timeline: PrayerTimeline
    let next: PrayerTimeline.Moment
    let sky: PrayerSky

    var zone: String { next.schedule.timeZoneIdentifier }
    var city: String { store.document.prayer.placeName }
    /// The row's mark on its own day (the card's privacy shield covers it when sensitive data is hidden).
    func mark(_ entry: PrayerTimeline.Entry) -> PrayerMark? {
        guard store.prayerTrackingEnabled, let prayer = entry.prayer else { return nil }
        return store.prayerMark(prayer, on: next.schedule.day)
    }
    var name: String { L("prayer." + next.prayer.rawValue) }
    var nextTime: String { time(next.date) }
    var remaining: String { PrayerTimeline.remainingText(minutes: timeline.minutesRemaining) }
    var summary: String { "\(name) \(nextTime), \(remaining)" }
    func time(_ date: Date) -> String { PrayerTimeline.time(date, zone: zone, locale: store.locale) }

    /// `count` consecutive entries of the day with the next prayer second (or as close as the day allows).
    func window(_ count: Int) -> [PrayerTimeline.Entry] {
        let entries = timeline.dayEntries
        guard count < entries.count else { return entries }
        let index = entries.firstIndex(where: \.isNext) ?? 0
        let start = min(max(0, index - 1), entries.count - count)
        return Array(entries[start..<(start + count)])
    }
}

// MARK: - Silhouette

extension PrayerSilhouetteScene {
    /// Wide cards: right of the time and its chip, below the top-right caption. Square cards: the top-right
    /// corner beside the city, above the name row and its chip. Tall cards keep the default spot.
    static func widgetMoonCenter(_ size: CGSize) -> UnitPoint {
        if size.width > size.height * 1.5 { return UnitPoint(x: 0.88, y: 0.4) }
        if size.height > size.width * 1.05 && size.height >= 260 { return UnitPoint(x: 0.8, y: 0.24) }
        return UnitPoint(x: 0.88, y: 0.12)
    }
}

/// Sky for the current phase with Ulu Camii standing against it; a soft pulse when a prayer time arrives.
struct PrayerSilhouetteScene: View {
    var sky: PrayerSky
    var arrived = false
    /// Share of the height the silhouette takes; nil picks one from the aspect ratio.
    var silhouetteShare: CGFloat? = nil
    /// Horizontal centre of the building; nil leans it right on wide frames.
    var anchor: CGFloat? = nil
    /// False leaves the sun and moon to the caller, who places them clear of foreground content.
    var showsSunAndMoon = true
    /// Under `PrayerWidget`: the moon moves out of its label areas (the "next" caption top-right on wide
    /// cards, the remaining-time chip beside the name on square ones).
    var widgetLayout = false

    static let ink = Color(red: 0.03, green: 0.035, blue: 0.065)

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let wide = size.width > size.height * 1.5
            let height = size.height * (silhouetteShare ?? (wide ? 0.46 : size.height > size.width * 1.05 ? 0.3 : 0.42))
            ZStack(alignment: .bottom) {
                if showsSunAndMoon {
                    SkyView(phase: sky.phase, sunProgress: sky.sunProgress, moonPhase: sky.moonPhase,
                            moonCenter: widgetLayout ? Self.widgetMoonCenter(size) : UnitPoint(x: 0.8, y: 0.24))
                } else {
                    SkyView(phase: sky.phase, sunProgress: nil, moonPhase: sky.moonPhase, clearSky: false)
                }
                LinearGradient(colors: [.black.opacity(0.22), .clear], startPoint: .top, endPoint: .center)
                if arrived {
                    PrayerArrivalGlow(color: sky.tint[1])
                        .frame(width: size.width, height: height * 1.6)
                }
                PrayerMosque(sky: sky, anchor: anchor ?? (wide ? 0.64 : 0.5), height: height)
                    .frame(width: size.width, height: height)
                LinearGradient(colors: [.clear, Self.ink.opacity(0.4)], startPoint: .top, endPoint: .bottom)
                    .frame(height: height * 0.3)
            }
            .frame(width: size.width, height: size.height)
        }
        .accessibilityHidden(true)
    }
}

/// Ulu Camii in layers: rear domes a step lighter (atmospheric depth), the front mass in ink, a thin rim
/// of sky light along the top edges, faint stone articulation and, after dusk, warm lit windows.
struct PrayerMosque: View {
    var sky: PrayerSky
    var anchor: CGFloat
    var height: CGFloat

    /// How lit the windows are: fully at night, a little at the edges of the day, dark in daylight.
    static func windowLight(_ phase: SkyPhase) -> Double {
        switch phase {
        case .night, .dusk: 1
        case .dawn, .sunset: 0.55
        case .morning, .day, .golden: 0
        }
    }

    var body: some View {
        let ink = PrayerSilhouetteScene.ink
        let rim = max(0.6, height * 0.006)
        let light = Self.windowLight(sky.phase)
        let front = UluCamiSilhouette(anchor: anchor, layer: .front)
        let windows = UluCamiSilhouette(anchor: anchor, layer: .windows)
        let warm = Color(red: 1, green: 0.78, blue: 0.46)
        ZStack {
            // Rear rows, farthest first: each a step lighter toward the sky, each with its own rim.
            ForEach([UluCamiSilhouette.Layer.rear3, .rear2, .rear1], id: \.self) { layer in
                let row = UluCamiSilhouette(anchor: anchor, layer: layer)
                let depth = layer == .rear3 ? 0.36 : layer == .rear2 ? 0.27 : 0.18
                row.fill(sky.tint[1].opacity(0.4)).offset(y: -rim * 0.7)
                row.fill(ink).overlay(row.fill(sky.tint[0].opacity(depth)))
            }
            // Front mass with its own rim light.
            front.fill(sky.tint[0].opacity(0.75)).offset(y: -rim).blur(radius: rim * 0.3)
            front.fill(ink)
            UluCamiSilhouette(anchor: anchor, layer: .details).fill(Color.white.opacity(0.055))
            if light > 0 {
                windows.fill(warm.opacity(0.55 * light)).blur(radius: max(1, height * 0.012))
                windows.fill(warm.opacity(0.92 * light))
            }
        }
        .compositingGroup()
        .accessibilityHidden(true)
    }
}

/// Warm light rising behind the mosque; it breathes only while ambient animation is allowed.
private struct PrayerArrivalGlow: View {
    var color: Color
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if AnimationGate(environment: ambient, reduceMotion: reduceMotion).allowed {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let _ = RenderProbe.tick("prayer.glow")
                glow(0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 1.6))
            }
        } else {
            glow(0.6)
        }
    }

    private func glow(_ level: Double) -> some View {
        GeometryReader { geometry in
            Ellipse()
                .fill(RadialGradient(colors: [color.opacity(0.35 + 0.35 * level), color.opacity(0.12), .clear],
                                     center: .center, startRadius: 0, endRadius: geometry.size.width * 0.5))
                .frame(width: geometry.size.width, height: geometry.size.height * 1.4)
                .position(x: geometry.size.width / 2, y: geometry.size.height)
        }
    }
}

/// Default style: city, next prayer and its time over the sky; wide and large cards add the day.
struct PrayerWidget: View {
    let context: PrayerContext
    var size: CGSize

    var body: some View {
        let sizeClass = WidgetSizeClass(size)
        let wide = size.width > size.height * 1.5
        let tall = size.height > size.width * 1.05 && size.height >= 260
        let showsDay = (wide || tall) && size.width >= 260 && size.height >= 140
        let timeSize = sizeClass == .small ? min(34, size.width * 0.28) : tall ? min(64, size.width * 0.21) : wide ? 42 : min(46, size.width * 0.3)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "location.fill").font(.system(size: 9, weight: .bold))
                Text(context.city).lineLimit(1)
                Spacer(minLength: 4)
                if wide && sizeClass > .small { Text(L("prayer.next")).opacity(0.7) }
            }
            .font(.system(size: 12, weight: .semibold))
            .opacity(0.92)
            if sizeClass > .small && !wide {
                Text(L("prayer.next")).font(.system(size: 11, weight: .medium)).opacity(0.65).lineLimit(1).padding(.top, 2)
            }
            Spacer(minLength: 0).frame(maxHeight: tall ? 12 : sizeClass == .small ? 2 : 8)
            if wide || tall {
                Text(context.name).font(.system(size: tall ? 20 : 16, weight: .semibold)).lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    time(timeSize)
                    if !tall { pill }
                }
                if tall { pill.padding(.top, 2) }
            } else {
                HStack(spacing: 6) {
                    Text(context.name).font(.system(size: sizeClass == .small ? 14 : 16, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if sizeClass > .small { pill }
                }
                time(timeSize)
                if sizeClass == .small && size.height >= 128 { pill }
            }
            if tall {
                Spacer(minLength: 8).frame(maxHeight: 12)
                PrayerDayRow(context: context, symbols: true, onSky: true, floating: true)
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                if showsDay { PrayerDayRow(context: context, onSky: true) }
            }
        }
        .foregroundStyle(.primary)
        .shadow(color: .black.opacity(0.18), radius: 6, y: 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func time(_ fontSize: CGFloat) -> some View {
        Text(context.nextTime)
            .font(.system(size: fontSize, weight: .semibold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
    }

    private var pill: some View {
        Text(context.remaining)
            .font(.system(size: 11, weight: .semibold)).monospacedDigit()
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color.primary.opacity(0.18), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
            .lineLimit(1).fixedSize()
    }
}

/// The day's times like an hourly forecast, the next one lifted.
struct PrayerDayRow: View {
    let context: PrayerContext
    var symbols = false
    /// Light text on the painted sky; otherwise the card's semantic colors and a sky-tinted highlight.
    var onSky = false
    /// Sits mid-sky on its own soft plate instead of the bottom fade.
    var floating = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(context.timeline.dayEntries.enumerated()), id: \.offset) { _, entry in
                VStack(spacing: symbols ? 6 : 3) {
                    Text(entry.name).font(.system(size: 10.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                        .opacity(entry.isNext ? 1 : 0.72)
                    if symbols {
                        Image(systemName: PrayerTimeline.symbol(entry.prayer))
                            .font(.system(size: 14, weight: .medium)).symbolRenderingMode(.hierarchical)
                            .frame(height: 16)
                    }
                    Text(context.time(entry.date)).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(entry.isNext && !onSky ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .opacity(entry.isPast && !entry.isNext ? (onSky ? 0.62 : 0.5) : 1)
                // Minarets rise behind the bottom row; a soft shadow keeps the times legible over them.
                .shadow(color: onSky && !floating ? PrayerSilhouetteScene.ink.opacity(0.7) : .clear, radius: 3)
                .frame(maxWidth: .infinity).padding(.vertical, symbols ? 8 : 5)
                .background {
                    if entry.isNext {
                        RoundedRectangle(cornerRadius: WidgetMetrics.tileRadius(compact: true), style: .continuous)
                            .fill(onSky ? AnyShapeStyle(Color.primary.opacity(0.2))
                                  : AnyShapeStyle(LinearGradient(colors: context.sky.tint, startPoint: .topLeading, endPoint: .bottomTrailing)))
                    }
                }
            }
        }
        .padding(floating ? 4 : 0)
        .background {
            if floating {
                RoundedRectangle(cornerRadius: WidgetMetrics.tileRadius(compact: false), style: .continuous).fill(PrayerSilhouetteScene.ink.opacity(0.2))
            } else if onSky {
                LinearGradient(colors: [.clear, PrayerSilhouetteScene.ink.opacity(0.5)], startPoint: .top, endPoint: .bottom)
                    .padding(.horizontal, -40).padding(.top, -28).padding(.bottom, -40)
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Ring

/// Progress from the previous to the next prayer drawn in the sky's colors.
struct PrayerSkyRing<Center: View>: View {
    var progress: Double
    var colors: [Color]
    var lineWidth: CGFloat
    @ViewBuilder var center: Center
    @Environment(\.widgetPalette) private var palette

    var body: some View {
        let value = min(1, max(0.001, progress))
        ZStack {
            Circle().stroke(palette.track, lineWidth: lineWidth)
            Circle().trim(from: 0, to: value)
                .stroke(AngularGradient(colors: colors, center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * value)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            GeometryReader { geometry in
                let radius = min(geometry.size.width, geometry.size.height) / 2
                Circle().fill(.white)
                    .frame(width: lineWidth * 0.5, height: lineWidth * 0.5)
                    .shadow(color: (colors.last ?? .white).opacity(0.9), radius: lineWidth * 0.5)
                    .offset(y: -radius)
                    .rotationEffect(.degrees(360 * value))
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
            center
        }
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }
}

struct PrayerRingStyle: View {
    let context: PrayerContext
    var size: CGSize

    var body: some View {
        let wide = size.width >= size.height * 1.35
        let tall = size.height > size.width * 1.05 && size.height >= 260
        if wide {
            HStack(spacing: 18) {
                ring(diameter: size.height)
                VStack(alignment: .leading, spacing: 8) {
                    WidgetCaption(title: context.city, symbol: "location.fill", tint: context.sky.tint[0])
                    Spacer(minLength: 0)
                    let rightWidth = size.width - size.height - 18
                    if rightWidth >= 260 {
                        Text(L("prayer.next")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                        Text(context.remaining).font(.system(size: 24, weight: .semibold)).monospacedDigit().lineLimit(1)
                        Spacer(minLength: 0)
                        PrayerDayRow(context: context)
                    } else {
                        let count = min(6, max(3, Int((size.height - 26) / 22)))
                        PrayerRows(context: context, entries: context.window(count), rowHeight: (size.height - 26) / CGFloat(count),
                                   fontSize: 12, countdown: false, symbols: false)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else if tall {
            VStack(spacing: 14) {
                WidgetCaption(title: context.city, symbol: "location.fill", tint: context.sky.tint[0])
                ring(diameter: min(size.width * 0.78, size.height - 120))
                Spacer(minLength: 0)
                PrayerDayRow(context: context)
            }
        } else {
            ring(diameter: min(size.width, size.height))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func ring(diameter: CGFloat) -> some View {
        let line = max(6, diameter * 0.075)
        let inner = diameter - line * 2
        return PrayerSkyRing(progress: context.timeline.progress, colors: context.sky.tint + [context.sky.tint[1]], lineWidth: line) {
            VStack(spacing: inner * 0.02) {
                HStack(spacing: 4) {
                    Image(systemName: PrayerTimeline.symbol(context.next.prayer)).symbolRenderingMode(.hierarchical)
                    Text(context.name).lineLimit(1)
                }
                .font(.system(size: max(10, inner * 0.11), weight: .semibold))
                .foregroundStyle(.secondary)
                Text(context.nextTime)
                    .font(.system(size: inner * 0.27, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(context.remaining)
                    .font(.system(size: max(9, inner * 0.085), weight: .semibold)).monospacedDigit()
                    .foregroundStyle(LinearGradient(colors: context.sky.tint, startPoint: .leading, endPoint: .trailing))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, line)
        }
        .frame(width: diameter, height: diameter)
    }
}

// MARK: - List

/// Rows of the day: past ones dimmed, the next one lifted in a sky-tinted pill.
struct PrayerRows: View {
    let context: PrayerContext
    var entries: [PrayerTimeline.Entry]
    var rowHeight: CGFloat
    var fontSize: CGFloat
    var countdown: Bool
    var symbols = true

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                HStack(spacing: fontSize * 0.6) {
                    if symbols {
                        Image(systemName: PrayerTimeline.symbol(entry.prayer))
                            .font(.system(size: fontSize * 0.9, weight: .medium)).symbolRenderingMode(.hierarchical)
                            .frame(width: fontSize * 1.4)
                            .foregroundStyle(entry.isNext ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    }
                    Text(entry.name).font(.system(size: fontSize, weight: entry.isNext ? .semibold : .medium)).lineLimit(1)
                    Spacer(minLength: 2)
                    if entry.isNext && countdown {
                        Text(context.remaining).font(.system(size: fontSize * 0.85, weight: .semibold)).monospacedDigit()
                            .opacity(0.85).lineLimit(1).fixedSize()
                    }
                    Text(context.time(entry.date)).font(.system(size: fontSize, weight: .semibold)).monospacedDigit().lineLimit(1)
                    if let mark = context.mark(entry) {
                        Image(systemName: mark == .missed ? "xmark.circle" : mark == .qada ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill")
                            .font(.system(size: fontSize * 0.95, weight: .semibold))
                            .foregroundStyle(entry.isNext ? AnyShapeStyle(.white) : mark == .missed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(context.sky.tint[0]))
                            .accessibilityLabel(L("prayer.mark." + mark.rawValue))
                    }
                }
                .padding(.horizontal, symbols ? fontSize * 0.7 : fontSize * 0.55)
                .frame(height: rowHeight)
                .foregroundStyle(entry.isNext ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background {
                    if entry.isNext {
                        Capsule(style: .continuous)
                            .fill(LinearGradient(colors: context.sky.tint, startPoint: .leading, endPoint: .trailing))
                            .padding(.vertical, min(3, rowHeight * 0.08))
                            .shadow(color: context.sky.tint[0].opacity(0.35), radius: 6, y: 2)
                    }
                }
                .opacity(entry.isPast && !entry.isNext ? 0.4 : 1)
            }
        }
    }
}

struct PrayerListStyle: View {
    let context: PrayerContext
    var size: CGSize

    var body: some View {
        let sizeClass = WidgetSizeClass(size)
        let wide = size.width >= 300 && size.height < 300
        if sizeClass == .small {
            let rowHeight = min(30, size.height / 3)
            PrayerRows(context: context, entries: context.window(3), rowHeight: rowHeight, fontSize: min(13, rowHeight * 0.48), countdown: false,
                       symbols: size.width >= 140)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if wide {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    WidgetCaption(title: context.city, symbol: "location.fill", tint: context.sky.tint[0])
                    Spacer(minLength: 0)
                    Text(context.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                    Text(context.nextTime).font(.system(size: 38, weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(context.remaining).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(context.sky.tint[0]).lineLimit(1)
                }
                .frame(width: min(180, size.width * 0.38), alignment: .leading)
                rows(height: size.height, countdown: false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let hero = size.height >= 300
            VStack(alignment: .leading, spacing: 8) {
                WidgetCaption(title: context.city, symbol: "location.fill", tint: context.sky.tint[0],
                              trailing: size.width < 240 ? context.remaining : nil)
                if hero {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(context.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                        Text(context.nextTime).font(.system(size: 48, weight: .semibold)).monospacedDigit().lineLimit(1)
                    }
                    .padding(.bottom, 4)
                }
                rows(height: size.height - 26 - (hero ? 84 : 0), countdown: size.width >= 240)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func rows(height: CGFloat, countdown: Bool) -> some View {
        let count = min(6, max(3, Int(height / 22)))
        let rowHeight = min(40, height / CGFloat(count))
        return PrayerRows(context: context, entries: context.window(count), rowHeight: rowHeight,
                          fontSize: min(15, max(11, rowHeight * 0.5)), countdown: countdown)
            .frame(maxHeight: .infinity, alignment: .center)
    }
}

// MARK: - Minimal

/// Phase gradient with a soft bloom of the sky's own light; no sun, moon or stars.
struct PrayerMinimalBackdrop: View {
    var sky: PrayerSky
    var body: some View {
        ZStack {
            SkyView(phase: sky.phase, sunProgress: nil, moonPhase: sky.moonPhase, clearSky: false)
            RadialGradient(colors: [sky.tint[1].opacity(0.45), .clear], center: .topTrailing, startRadius: 0, endRadius: 320)
            RadialGradient(colors: [sky.tint[0].opacity(0.3), .clear], center: .bottomLeading, startRadius: 0, endRadius: 260)
        }
        .accessibilityHidden(true)
    }
}

struct PrayerMinimalStyle: View {
    let context: PrayerContext
    var size: CGSize

    var body: some View {
        let sizeClass = WidgetSizeClass(size)
        let huge = min(size.height * (sizeClass == .small ? 0.42 : 0.5), size.width * 0.32)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: PrayerTimeline.symbol(context.next.prayer)).symbolRenderingMode(.hierarchical)
                Text(context.name).lineLimit(1)
            }
            .font(.system(size: sizeClass == .small ? 13 : 15, weight: .semibold))
            .opacity(0.88)
            Spacer(minLength: 0)
            Text(context.nextTime)
                .font(.system(size: huge, weight: .semibold)).monospacedDigit()
                .tracking(-huge * 0.02)
                .lineLimit(1).minimumScaleFactor(0.5)
            Text(context.remaining)
                .font(.system(size: sizeClass == .small ? 11 : 14, weight: .semibold)).monospacedDigit()
                .opacity(0.72).lineLimit(1)
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
