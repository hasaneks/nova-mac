import SwiftUI

// MARK: - Clock + prayer

/// Time and date on the left; the prayer panel with Ulu Cami sky, the next prayer in a countdown
/// ring and the day's times on a plate on the right.
struct StandbyClockPrayerPage: View {
    @Bindable var store: AppStore
    var metrics: StandbyMetrics
    private var accent: Color { store.sceneAppearance.accent.color }

    var body: some View {
        let scale = metrics.scale
        let panelWidth = min(metrics.content.width * 0.44, metrics.content.height * 0.74)
        let timeWidth = metrics.content.width - panelWidth - 56 * scale
        HStack(spacing: 56 * scale) {
            VStack(alignment: .leading, spacing: 0) {
                StandbyDateStack(store: store, metrics: metrics, accent: accent)
                Spacer(minLength: 0)
                StandbyTimeText(value: StandbyText.time(store), size: min(timeWidth * 0.36, metrics.content.height * 0.36), accent: accent)
                    .padding(.leading, -6 * scale)
                Spacer(minLength: 0)
                StandbyInfoRow(store: store, scale: scale)
            }
            .offset(metrics.drift)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            StandbyPrayerPanel(store: store, metrics: metrics, accent: accent)
                .frame(width: panelWidth)
        }
        .padding(EdgeInsets(top: metrics.top, leading: metrics.margin, bottom: metrics.bottom, trailing: metrics.margin * 0.7))
        .frame(width: metrics.size.width, height: metrics.size.height)
        .background { StandbyGlow(color: accent, metrics: metrics) }
    }
}

private struct StandbyPrayerPanel: View {
    @Bindable var store: AppStore
    var metrics: StandbyMetrics
    var accent: Color

    var body: some View {
        let scale = metrics.scale
        let timeline = PrayerTimeline(store: store)
        let sky = PrayerSky(store: store)
        let radius = 44 * scale
        GeometryReader { geometry in
            let ring = min(geometry.size.width * 0.66, geometry.size.height * 0.46)
            VStack(spacing: 0) {
                HStack {
                    Label(store.document.prayer.city, systemImage: "location.fill")
                    Spacer()
                    if timeline.next != nil { Text(L("prayer.next")).foregroundStyle(Color.white.opacity(0.6)) }
                }
                .font(.system(size: 19 * scale, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))
                .lineLimit(1)
                if let next = timeline.next {
                    Spacer(minLength: 0)
                    StandbyCountdownRing(progress: timeline.progress, colors: sky.tint, lineWidth: 12 * scale) {
                        VStack(spacing: 2 * scale) {
                            Text(L("prayer." + next.prayer.rawValue))
                                .font(.system(size: ring * 0.1, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.9))
                            Text(PrayerTimeline.time(next.date, zone: next.schedule.timeZoneIdentifier, locale: store.locale))
                                .standbyNumerals(ring * 0.27, weight: .light)
                                .foregroundStyle(.white)
                            Text(PrayerTimeline.remainingText(minutes: timeline.minutesRemaining))
                                .font(.system(size: ring * 0.07, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(accent)
                        }
                        .padding(ring * 0.1)
                    }
                    .frame(width: ring, height: ring)
                    Spacer(minLength: 0)
                    // Above the minaret tips, so no time crosses the silhouette.
                    StandbyPrayerStrip(store: store, timeline: timeline, accent: accent, scale: scale * 0.92)
                        .padding(.bottom, max(0, geometry.size.height * Self.silhouetteShare + 16 * scale - 30 * scale))
                } else {
                    Spacer()
                    StandbyEmptyCard(content: StandbyEmptyContent(source: .prayer, store: store), scale: scale * 0.85)
                    Spacer()
                }
            }
            .padding(30 * scale)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background {
            ZStack {
                Color(red: 0.07, green: 0.067, blue: 0.063)
                if timeline.next != nil {
                    PrayerSilhouetteScene(sky: sky, arrived: timeline.arrived, silhouetteShare: Self.silhouetteShare, anchor: 0.5, showsSunAndMoon: false)
                    LinearGradient(colors: [.black.opacity(0.25), .black.opacity(0.05), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                    StandbyCornerSky(sky: sky, scale: scale)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
        .accessibilityElement(children: .combine)
    }

    private static let silhouetteShare: CGFloat = 0.2
}

/// Sun or moon in the panel's top-left corner, below the city and clear of the countdown ring.
private struct StandbyCornerSky: View {
    var sky: PrayerSky
    var scale: CGFloat

    var body: some View {
        let disc = 34 * scale
        Group {
            if sky.sunProgress != nil {
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [Color(red: 1, green: 0.93, blue: 0.7).opacity(0.7), Color(red: 1, green: 0.8, blue: 0.45).opacity(0.18), .clear],
                                             center: .center, startRadius: 0, endRadius: disc * 1.6))
                        .frame(width: disc * 3.2, height: disc * 3.2)
                    Circle().fill(Color(red: 1, green: 0.96, blue: 0.82)).frame(width: disc, height: disc)
                }
                .frame(width: disc, height: disc)
            } else if sky.phase == .night || sky.phase == .dusk || sky.phase == .dawn {
                MoonView(phase: sky.moonPhase).frame(width: disc, height: disc)
            }
        }
        .padding(.leading, 40 * scale)
        .padding(.top, 96 * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// Elapsed share of the interval to the next prayer, drawn in the sky's tint.
struct StandbyCountdownRing<Center: View>: View {
    var progress: Double
    var colors: [Color]
    var lineWidth: CGFloat
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.28))
            Circle().stroke(Color.white.opacity(0.12), lineWidth: lineWidth)
            Circle().trim(from: 0, to: min(1, max(0.005, progress)))
                .stroke(AngularGradient(colors: colors + [colors.last ?? .white], center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * max(0.05, progress))),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: (colors.last ?? .white).opacity(0.5), radius: lineWidth * 0.6)
            center
        }
        .padding(lineWidth / 2)
    }
}

/// The next prayer's day on a translucent plate; the next time is lifted in the accent.
struct StandbyPrayerStrip: View {
    @Bindable var store: AppStore
    var timeline: PrayerTimeline
    var accent: Color
    var scale: CGFloat
    var showsSymbols = false

    var body: some View {
        let zone = timeline.next?.schedule.timeZoneIdentifier ?? TimeZone.current.identifier
        HStack(spacing: 4 * scale) {
            ForEach(Array(timeline.dayEntries.enumerated()), id: \.offset) { _, entry in
                VStack(spacing: 6 * scale) {
                    if showsSymbols {
                        Image(systemName: PrayerTimeline.symbol(entry.prayer))
                            .font(.system(size: 18 * scale, weight: .medium))
                            .frame(height: 22 * scale)
                    }
                    Text(entry.name)
                        .font(.system(size: 15 * scale, weight: entry.isNext ? .semibold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(PrayerTimeline.time(entry.date, zone: zone, locale: store.locale))
                        .font(.system(size: 21 * scale, weight: entry.isNext ? .semibold : .regular)).monospacedDigit()
                }
                .foregroundStyle(entry.isNext ? Color.black.opacity(0.85) : Color.white.opacity(entry.isPast ? 0.45 : 0.85))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12 * scale)
                .background {
                    if entry.isNext { RoundedRectangle(cornerRadius: 16 * scale, style: .continuous).fill(accent) }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(6 * scale)
        .standbyPlate(cornerRadius: 22 * scale, opacity: 0.42)
    }
}

// MARK: - Prayer scene

/// Full-screen sky for the current phase with Ulu Cami along the bottom; the next prayer in the centre.
struct StandbyPrayerScenePage: View {
    @Bindable var store: AppStore
    var metrics: StandbyMetrics
    private var accent: Color { store.sceneAppearance.accent.color }

    var body: some View {
        let scale = metrics.scale
        let timeline = PrayerTimeline(store: store)
        let sky = PrayerSky(store: store)
        let share: CGFloat = metrics.aspect > 1.65 ? 0.36 : 0.32
        let silhouette = metrics.size.height * share
        // The dome field and its finials rise to `rooflineShare` of the silhouette; the strip sits just above
        // that roofline, between the minarets.
        let roofline = silhouette * UluCamiSilhouette.rooflineShare
        let hallWidth = UluCamiSilhouette.hallWidth(width: metrics.size.width, height: silhouette)
        ZStack {
            PrayerSilhouetteScene(sky: sky, arrived: timeline.arrived, silhouetteShare: share, anchor: 0.5)
            LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.4))
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4 * scale) {
                        Label(store.document.prayer.city, systemImage: "location.fill")
                            .font(.system(size: 26 * scale, weight: .semibold))
                        Text(StandbyText.weekdayAndDay(store))
                            .font(.system(size: 26 * scale, weight: .regular)).opacity(0.75)
                    }
                    Spacer()
                    StandbyTimeText(value: StandbyText.time(store), size: 64 * scale, accent: Color.white.opacity(0.5), color: .white, weight: .light)
                }
                Spacer(minLength: 0)
                if let next = timeline.next {
                    VStack(spacing: 6 * scale) {
                        Text(L("prayer.next").uppercased(with: store.locale))
                            .font(.system(size: 18 * scale, weight: .semibold)).tracking(2.4 * scale)
                            .opacity(0.7)
                        Text(L("prayer." + next.prayer.rawValue))
                            .font(.system(size: 52 * scale, weight: .medium))
                        Text(PrayerTimeline.time(next.date, zone: next.schedule.timeZoneIdentifier, locale: store.locale))
                            .standbyNumerals(190 * scale)
                            .padding(.vertical, -18 * scale)
                        HStack(spacing: 10 * scale) {
                            Image(systemName: "hourglass")
                            Text(PrayerTimeline.remainingText(minutes: timeline.minutesRemaining)).monospacedDigit()
                        }
                        .font(.system(size: 22 * scale, weight: .semibold))
                        .padding(.horizontal, 20 * scale).padding(.vertical, 10 * scale)
                        .background(Capsule().fill(accent.opacity(0.9)))
                        .foregroundStyle(Color.black.opacity(0.85))
                    }
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 0)
                Spacer(minLength: 0)
                StandbyPrayerStrip(store: store, timeline: timeline, accent: accent, scale: scale, showsSymbols: true)
                    .frame(maxWidth: min(980 * scale, hallWidth * 0.86))
                    .padding(.bottom, max(0, roofline - metrics.bottom))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.3), radius: 14 * scale)
            .offset(metrics.drift)
            .padding(metrics.insets)
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
    }
}
