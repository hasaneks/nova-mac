import SwiftUI

/// Full-screen standby content for one display: the playlist as a slideshow, or the dimmed
/// night clock inside the night window. Pages size themselves from the screen so the same
/// composition reads on a 14" notch display and a 4K monitor.
struct StandbyRoot: View {
    @Bindable var store: AppStore
    var displayID: String
    var safeInsets: NSEdgeInsets
    var preview = false
    /// Shared by every window of one standby session; previews run their own.
    var session: StandbySession? = nil
    @State private var ownSession = StandbySession()
    @State private var dotsVisible = true
    @State private var holdID = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceOnScreen) private var onScreen

    private var activeSession: StandbySession { session ?? ownSession }
    private var preferences: StandbyPreferences { store.document.standby }
    private var minuteOfDay: Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: store.now)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
    private var night: Bool { !preview && preferences.isNight(minuteOfDay: minuteOfDay) }

    var body: some View {
        GeometryReader { geometry in
            let metrics = StandbyMetrics(size: geometry.size, safeTop: safeInsets.top, drift: burnInOffset(scale: StandbyMetrics(size: geometry.size, safeTop: 0).scale))
            let pages = StandbyPlaylist.pages(store)
            let index = activeSession.pageIndex % max(1, pages.count)
            ZStack(alignment: .bottom) {
                Color.black
                if night {
                    StandbyNightView(store: store, metrics: metrics)
                } else if let page = pages[safe: index] {
                    StandbyPageView(store: store, layout: page.layout, displayID: displayID, metrics: metrics)
                        .id(page.id)
                        .transition(transition)
                        .zIndex(Double(activeSession.activity))
                }
                if !night && pages.count > 1 {
                    // The prayer scene lights the mosque's portal at bottom centre: its dots move to the corner.
                    let corner = pages[safe: index]?.layout == .prayerScene
                    StandbyPageDots(count: pages.count, index: index, scale: metrics.scale)
                        .frame(maxWidth: .infinity, alignment: corner ? .trailing : .center)
                        .padding(.horizontal, corner ? 40 * metrics.scale : 0)
                        .padding(.bottom, 22 * metrics.scale)
                        .opacity(dotsVisible ? 1 : 0)
                        .animation(onScreen ? .easeInOut(duration: 0.5) : nil, value: dotsVisible)
                }
            }
            .animation(pageAnimation, value: activeSession.pageIndex)
            .animation(reduceMotion ? nil : .easeInOut(duration: 2), value: minuteOfDay)
            .clipped()
        }
        .ignoresSafeArea()
        // Hosts such as Settings restyle labels; standby always draws plain title-and-icon labels.
        .labelStyle(.titleAndIcon)
        .environment(\.colorScheme, .dark)
        .environment(\.widgetPalette, WidgetPalette(dark: true, matte: false))
        .environment(\.locale, store.locale)
        .tint(store.sceneAppearance.accent.color)
        .novaBackdropDemand(store: store, presentation: .init(displayIDs: [displayID], kinds: [.system, .music]))
        .task(id: activeSession.activity) {
            dotsVisible = true
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { dotsVisible = false }
        }
        .onAppear { if session == nil { ownSession.start(store: store) } }
        .onDisappear { if session == nil { ownSession.stop() } }
        .onChange(of: StandbyPlaylist.pages(store)) { activeSession.restart() }
        // The slideshow holds its page at night and while its window shows nothing (a covered Studio preview).
        .onChange(of: night || !onScreen, initial: true) { _, hold in activeSession.setHold(holdID, hold) }
        .onDisappear { activeSession.setHold(holdID, nil) }
        .onChange(of: preferences.rotationSeconds) { activeSession.restart() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("standby.title"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: activeSession.step(1)
            case .decrement: activeSession.step(-1)
            @unknown default: break
            }
        }
    }

    /// The incoming page settles from a soft focus with a short push; the outgoing one recedes.
    /// Reduce Motion keeps only the fade.
    private var transition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let push = 36.0 * Double(activeSession.direction)
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 1.025)).combined(with: .offset(x: push))
                .combined(with: .modifier(active: StandbyFocusBlur(radius: 10), identity: StandbyFocusBlur(radius: 0))),
            removal: .opacity.combined(with: .scale(scale: 0.98)).combined(with: .offset(x: -push * 0.4))
                .combined(with: .modifier(active: StandbyFocusBlur(radius: 6), identity: StandbyFocusBlur(radius: 0))))
    }

    /// Fast start, long gentle settle, like iOS page moves.
    private var pageAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.5) : .timingCurve(0.2, 0.9, 0.25, 1, duration: 1.05)
    }

    /// Slow drift keeps static pixels from holding the same position for hours.
    private func burnInOffset(scale: CGFloat) -> CGSize {
        let step = Double(minuteOfDay / 3)
        return CGSize(width: sin(step) * 10 * scale, height: cos(step * 0.7) * 8 * scale)
    }
}

/// Blur used only while a page moves in or out; at rest the radius is 0 and nothing is drawn.
private struct StandbyFocusBlur: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View {
        content.blur(radius: radius, opaque: false)
    }
}

fileprivate extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// One playlist page. Prayer and weather pages without data draw an honest empty state.
struct StandbyPageView: View {
    @Bindable var store: AppStore
    var layout: StandbyLayout
    var displayID: String
    var metrics: StandbyMetrics

    var body: some View {
        switch layout {
        case .clock: clock
        case .clockPrayer: StandbyClockPrayerPage(store: store, metrics: metrics)
        case .prayerScene:
            if PrayerTimeline(store: store).next != nil { StandbyPrayerScenePage(store: store, metrics: metrics) } else {
                StandbyEmptyPage(store: store, source: .prayer, metrics: metrics)
            }
        case .weather:
            if store.document.weather.enabled, let snapshot = store.weather.snapshot {
                StandbyWeatherPage(store: store, snapshot: snapshot, metrics: metrics)
            } else { StandbyEmptyPage(store: store, source: .weather, metrics: metrics) }
        case .calendar: StandbyCalendarPage(store: store, metrics: metrics)
        case .stack: StandbyStackPage(store: store, metrics: metrics)
        case .photo: StandbyPhotoPage(store: store, metrics: metrics)
        case .scene:
            ZStack {
                NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance, wallpaper: store.wallpaperImage)
                WidgetCanvas(store: store, displayID: displayID, interactive: false, showsBackdrop: false)
            }
        }
    }

    private var clock: some View { StandbyClockPage(store: store, face: store.document.standby.clockFace, metrics: metrics) }
}

// MARK: - Night

/// Dimmed red clock for the night window: no sky, no photos, minimal light.
private struct StandbyNightView: View {
    @Bindable var store: AppStore
    var metrics: StandbyMetrics
    private let tone = Color(red: 0.62, green: 0.16, blue: 0.13)

    var body: some View {
        let scale = metrics.scale
        VStack(spacing: 26 * scale) {
            StandbyTimeText(value: StandbyText.time(store), size: min(metrics.content.height * 0.42, metrics.content.width * 0.26),
                            accent: tone.opacity(0.6), color: tone, weight: .ultraLight)
            HStack(spacing: 24 * scale) {
                Text(StandbyText.weekdayAndDay(store))
                if let next = PrayerTimeline(store: store).next {
                    Circle().frame(width: 5 * scale, height: 5 * scale).accessibilityHidden(true)
                    Label(L("prayer." + next.prayer.rawValue) + " "
                          + PrayerTimeline.time(next.date, zone: next.schedule.timeZoneIdentifier, locale: store.locale),
                          systemImage: "moon.stars")
                }
            }
            .font(.system(size: 24 * scale)).opacity(0.75)
        }
        .foregroundStyle(tone)
        .offset(metrics.drift)
        .padding(metrics.insets)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Analog clock (also used by the clock widget's analog face)

struct AnalogClock: View {
    var date: Date
    var accent: Color

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            let minute = Double(parts.minute ?? 0)
            let hour = Double((parts.hour ?? 0) % 12) + minute / 60
            ZStack {
                Circle().fill(Color(white: 0.085))
                ForEach(0..<12, id: \.self) { tick in
                    Capsule().fill(Color(white: tick % 3 == 0 ? 0.55 : 0.24))
                        .frame(width: side * (tick % 3 == 0 ? 0.012 : 0.008), height: side * 0.035)
                        .offset(y: -side * 0.44)
                        .rotationEffect(.degrees(Double(tick) * 30))
                }
                hand(length: side * 0.25, width: side * 0.024, color: .white).rotationEffect(.degrees(hour * 30))
                hand(length: side * 0.38, width: side * 0.014, color: .white).rotationEffect(.degrees(minute * 6))
                Circle().fill(accent).frame(width: side * 0.04, height: side * 0.04)
                Circle().fill(.black).frame(width: side * 0.014, height: side * 0.014)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement()
        .accessibilityLabel(date.formatted(date: .omitted, time: .shortened))
    }

    private func hand(length: CGFloat, width: CGFloat, color: Color) -> some View {
        Capsule().fill(color).frame(width: width, height: length)
            .offset(y: -length / 2)
    }
}
