import SwiftUI

/// Slideshow state shared by every standby window of one session, so all displays show the
/// same page. Rotation runs here; swipes, arrow keys and accessibility actions step it.
@MainActor @Observable final class StandbySession {
    private(set) var pageIndex = 0
    /// +1 when moving forward, -1 backward; shapes the page transition.
    private(set) var direction = 1
    /// Bumps on every page change or user input; the page dots show for a moment after each bump.
    private(set) var activity = 0
    @ObservationIgnored private var rotation: Task<Void, Never>?
    @ObservationIgnored private weak var store: AppStore?
    /// Night mode holds the page; rotation resumes when it ends.
    @ObservationIgnored private var paused = false

    func start(store: AppStore) {
        self.store = store
        schedule()
    }

    func stop() {
        rotation?.cancel()
        rotation = nil
    }

    /// Moves `delta` pages, wrapping around, and restarts the page's full duration.
    func step(_ delta: Int) {
        let count = pages.count
        guard count > 1, delta != 0 else { touch(); return }
        pageIndex = ((pageIndex + delta) % count + count) % count
        direction = delta > 0 ? 1 : -1
        activity &+= 1
        schedule()
    }

    /// Shows page `index` of the visible pages (a settings preview jumping to a tapped page).
    func show(_ index: Int) {
        let count = pages.count
        guard count > 0 else { return }
        step(index - pageIndex % count)
    }

    /// Input that does not change the page still reveals the page dots.
    func touch() { activity &+= 1 }

    /// Windows showing this session (one per display) and the ones that ask it to hold. It holds only when every
    /// window does, so one covered display does not freeze the others.
    @ObservationIgnored private var holders: [UUID: Bool] = [:]

    func setHold(_ id: UUID, _ value: Bool?) {
        holders[id] = value
        let hold = !holders.isEmpty && holders.values.allSatisfy { $0 }
        guard paused != hold else { return }
        paused = hold
        schedule()
    }

    /// Called when the playlist, durations or available data change while standby is visible.
    func restart() {
        if pageIndex >= pages.count { pageIndex = 0 }
        schedule()
    }

    private var pages: [StandbyPage] { store.map(StandbyPlaylist.pages) ?? [] }

    private func schedule() {
        rotation?.cancel()
        guard let store, !paused else { return }
        let pages = StandbyPlaylist.pages(store)
        guard pages.count > 1 else { return }
        let seconds = store.document.standby.duration(of: pages[pageIndex % pages.count])
        rotation = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.step(1)
        }
    }
}

/// The pages standby actually shows: pages of features that are off leave the rotation; pages whose
/// feature is on but has no data yet stay and draw an honest empty state (never demo data).
@MainActor enum StandbyPlaylist {
    static func pages(_ store: AppStore) -> [StandbyPage] {
        store.document.standby.visiblePages { state(of: $0, store: store) }
    }

    static func state(of layout: StandbyLayout, store: AppStore) -> StandbyPageState {
        switch layout.dataSource {
        case .prayer: .resolve(enabled: store.document.prayer.enabled, hasData: PrayerTimeline(store: store).next != nil)
        case .weather: .resolve(enabled: store.document.weather.enabled, hasData: store.weather.snapshot != nil)
        case nil: .ready
        }
    }
}

/// Geometry shared by every standby page: the 1440×900 base scale, content insets that clear
/// the camera housing, and the slow burn-in drift applied to foreground content.
struct StandbyMetrics {
    var size: CGSize
    var safeTop: CGFloat
    var drift: CGSize = .zero

    var scale: CGFloat { max(0.5, min(size.width / 1440, size.height / 900)) }
    var aspect: CGFloat { size.width / max(1, size.height) }
    /// Side margin: grows a little on wider screens so content keeps its proportions.
    var margin: CGFloat { 80 * scale + max(0, size.width - size.height * 1.6) * 0.12 }
    var top: CGFloat { safeTop + 64 * scale }
    var bottom: CGFloat { 60 * scale }
    var insets: EdgeInsets { EdgeInsets(top: top, leading: margin, bottom: bottom, trailing: margin) }
    /// Inner size after the content insets.
    var content: CGSize { CGSize(width: size.width - margin * 2, height: size.height - top - bottom) }

    /// One type scale for every page.
    func font(_ role: StandbyFontRole) -> Font {
        switch role {
        case .eyebrow: .system(size: 17 * scale, weight: .semibold)
        case .caption: .system(size: 20 * scale, weight: .regular)
        case .body: .system(size: 26 * scale, weight: .medium)
        case .title: .system(size: 40 * scale, weight: .light)
        }
    }
}

enum StandbyFontRole { case eyebrow, caption, body, title }

extension View {
    /// Thin hero numerals with tight tracking; `size` is the point size before minimum scaling.
    func standbyNumerals(_ size: CGFloat, weight: Font.Weight = .thin) -> some View {
        font(.system(size: size, weight: weight))
            .monospacedDigit()
            .tracking(-size * 0.025)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
    }

    /// Translucent plate for text over skies and photos. Drawn with fills, not a material,
    /// so it reads the same in snapshots and on screen.
    func standbyPlate(cornerRadius: CGFloat, opacity: Double = 0.34) -> some View {
        background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.black.opacity(opacity))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.white.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        }
    }
}

// MARK: - Text

@MainActor enum StandbyText {
    static func time(_ store: AppStore) -> String { time(store.now, store: store) }

    static func time(_ date: Date, store: AppStore) -> String {
        date.formatted(Date.FormatStyle(locale: store.locale).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    static func weekday(_ store: AppStore) -> String {
        store.now.formatted(Date.FormatStyle(locale: store.locale).weekday(.wide)).localizedCapitalized
    }

    /// "18 Ekim" / "October 18".
    static func day(_ store: AppStore) -> String {
        store.now.formatted(Date.FormatStyle(locale: store.locale).day().month(.wide))
    }

    static func weekdayAndDay(_ store: AppStore) -> String { weekday(store) + ", " + day(store) }

    /// The time split around its first separator so the separator can be tinted.
    static func timeParts(_ value: String) -> (String, String, String)? {
        guard let index = value.firstIndex(where: { !$0.isNumber }) else { return nil }
        return (String(value[..<index]), String(value[index]), String(value[value.index(after: index)...]))
    }

    static func temperature(_ celsius: Double, store: AppStore) -> String {
        let value = store.document.weather.fahrenheit ? celsius * 9 / 5 + 32 : celsius
        let rounded = value.rounded()
        return (rounded == 0 ? 0 : rounded).formatted(.number.locale(store.locale).precision(.fractionLength(0))) + "°"
    }
}

/// Hero time with an accent separator.
struct StandbyTimeText: View {
    var value: String
    var size: CGFloat
    var accent: Color
    var color: Color = Color(white: 0.96)
    var weight: Font.Weight = .thin

    var body: some View {
        Group {
            if let (hour, separator, minute) = StandbyText.timeParts(value) {
                Text("\(Text(hour).foregroundStyle(color))\(Text(separator).foregroundStyle(accent))\(Text(minute).foregroundStyle(color))")
            } else {
                Text(value).foregroundStyle(color)
            }
        }
        .standbyNumerals(size, weight: weight)
        .accessibilityLabel(value)
    }
}

/// Weather, battery and the running routine, each shown only when it has real data.
struct StandbyInfoRow: View {
    @Bindable var store: AppStore
    var scale: CGFloat
    var tint: Color? = nil

    var body: some View {
        HStack(spacing: 30 * scale) {
            if store.document.weather.enabled, let weather = store.weather.snapshot,
               store.weather.status == .ready || store.weather.status == .stale {
                item {
                    Image(systemName: weather.symbolName).symbolRenderingMode(tint == nil ? .multicolor : .monochrome)
                    Text(StandbyText.temperature(weather.temperatureCelsius, store: store)).foregroundStyle(tint ?? .white)
                    Text(store.document.weather.city)
                }
            }
            if let system = store.system.snapshot, let battery = system.batteryPercent {
                item {
                    Image(systemName: system.isCharging == true ? "battery.100percent.bolt" : "battery.75percent")
                        .foregroundStyle(tint ?? (system.isCharging == true ? Color.green : Color(white: 0.63)))
                    Text(battery.formatted(.number.precision(.fractionLength(0)).locale(store.locale)) + "%")
                        .monospacedDigit()
                }
            }
            if let routine = runningRoutine {
                item {
                    Image(systemName: routine.symbol).foregroundStyle(tint ?? routine.color)
                    Text(routine.name + " · " + routine.duration).monospacedDigit()
                }
            }
        }
        .font(.system(size: 21 * scale, weight: .regular))
        .foregroundStyle(tint ?? Color(white: 0.6))
    }

    private var runningRoutine: RoutineDescriptor? {
        if store.routines.focusRunning { return .focus(store) }
        return [WidgetKind.pomodoro, .water, .eye, .breathing]
            .filter { $0.isAvailable(in: store.document.preferences) }
            .map { RoutineDescriptor(kind: $0, store: store) }
            .first { $0.running }
    }

    private func item<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 10 * scale) { content() }.lineLimit(1).accessibilityElement(children: .combine)
    }
}

/// Slideshow position as an iOS page control: equal dots on a dark capsule, the current one lit.
struct StandbyPageDots: View {
    var count: Int
    var index: Int
    var scale: CGFloat

    var body: some View {
        let dot = 8 * scale
        HStack(spacing: 10 * scale) {
            ForEach(0..<count, id: \.self) { page in
                Circle()
                    .fill(Color.white.opacity(page == index ? 1 : 0.3))
                    .frame(width: dot, height: dot)
                    .scaleEffect(page == index ? 1.12 : 1)
            }
        }
        .padding(.horizontal, 14 * scale).padding(.vertical, 10 * scale)
        .background {
            Capsule().fill(Color.black.opacity(0.36))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: max(0.5, scale)))
        }
        .accessibilityHidden(true)
    }
}
