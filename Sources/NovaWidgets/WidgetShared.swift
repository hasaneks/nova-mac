import Foundation
import SwiftUI
import WidgetKit

// MARK: - Shared container

/// The snapshot as a widget sees it.
enum SnapshotState: Sendable {
    case ready(WidgetSnapshot)
    /// Nova has not written one yet (never opened since install, or the container is unreachable).
    case missing
    /// Written by a newer Nova than this extension.
    case newer
}

/// Reads the app's snapshot and queues taps, both in the App Group container.
enum SharedStore {
    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSharedContainer.groupIdentifier)
    }
    private static var commandsDirectory: URL? {
        container?.appendingPathComponent(WidgetSharedContainer.commandsDirectoryName, isDirectory: true)
    }

    static func load(now: Date = Date()) -> SnapshotState {
        guard let url = container?.appendingPathComponent(WidgetSharedContainer.snapshotFileName),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= WidgetSharedContainer.maxSnapshotBytes,
              let data = try? Data(contentsOf: url) else { return .missing }
        switch WidgetSnapshot.decode(data) {
        case .snapshot(let snapshot): return .ready(snapshot.applying(pendingCommands(now: now)))
        case .newerVersion: return .newer
        case .unreadable: return .missing
        }
    }

    /// Commands Nova has not picked up yet; shown at once so a tap never looks ignored.
    static func pendingCommands(now: Date) -> [WidgetCommand] {
        guard let directory = commandsDirectory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        let commands = files.filter { $0.pathExtension == "json" }.prefix(200).compactMap { url in
            (try? Data(contentsOf: url)).flatMap(WidgetCommand.decode)
        }
        return WidgetCommand.pending(commands, now: now)
    }

    /// Writes the command atomically and wakes Nova if it is running; otherwise Nova applies it at launch.
    static func enqueue(_ action: WidgetCommand.Action) throws {
        guard let directory = commandsDirectory else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let command = WidgetCommand(action: action, issuedAt: Date())
        try command.encoded().write(to: directory.appendingPathComponent(command.fileName), options: .atomic)
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(WidgetSharedContainer.commandNotificationName), object: nil, userInfo: nil, deliverImmediately: true)
    }
}

// MARK: - Timeline

struct NovaEntry: TimelineEntry, Sendable {
    let date: Date
    let state: SnapshotState
    var snapshot: WidgetSnapshot? { if case .ready(let value) = state { value } else { nil } }
    var text: WidgetText { WidgetText(language: snapshot?.language) }
    var accent: Color { NovaWidgetStyle.accent(snapshot?.accent) }
}

/// One provider for every kind; only the redraw dates differ. Nova reloads a kind when its data changes,
/// and dated entries carry clocks, prayer boundaries and timer ends in between.
struct NovaProvider: TimelineProvider {
    let kind: NativeWidgetKind

    func placeholder(in context: Context) -> NovaEntry { NovaEntry(date: Date(), state: .missing) }

    func getSnapshot(in context: Context, completion: @escaping (NovaEntry) -> Void) {
        completion(NovaEntry(date: Date(), state: SharedStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NovaEntry>) -> Void) {
        if kind.isHome {
            let plan = HomeTimeline.entries()
            completion(Timeline(entries: plan.entries, policy: .after(plan.refresh)))
            return
        }
        let now = Date()
        let state = SharedStore.load(now: now)
        let plan = Self.plan(kind, state: state, now: now)
        completion(Timeline(entries: plan.dates.map { NovaEntry(date: $0, state: state) }, policy: .after(plan.refresh)))
    }

    static func plan(_ kind: NativeWidgetKind, state: SnapshotState, now: Date) -> (dates: [Date], refresh: Date) {
        let snapshot: WidgetSnapshot? = if case .ready(let value) = state { value } else { nil }
        switch kind {
        case .clock:
            // One entry per minute for an hour.
            let minute = Date(timeIntervalSinceReferenceDate: floor(now.timeIntervalSinceReferenceDate / 60) * 60)
            let dates = [now] + (1...60).map { minute.addingTimeInterval(Double($0) * 60) }
            return (dates, dates.last!)
        case .prayer:
            guard let prayer = snapshot?.prayer else { return ([now], now.addingTimeInterval(1800)) }
            let boundaries = prayer.timelineDates(from: now)
            guard let last = boundaries.last, last > now else { return ([now], now.addingTimeInterval(1800)) }
            // The bar to the next prayer is a fixed bar redrawn every five minutes, six hours at a time.
            let horizon = min(last, now.addingTimeInterval(6 * 3600))
            let steps = WidgetBarSteps.dates(from: now, to: horizon, every: 300, limit: 72)
            let dates = WidgetBarSteps.merged(boundaries.filter { $0 <= horizon }, steps)
            return (dates, dates.last!.addingTimeInterval(1))
        case .routines:
            let ends = [snapshot?.routines?.pomodoro?.timer.endDate, snapshot?.routines?.water?.endDate].compactMap { $0 }.filter { $0 > now }
            // Each running timer's bar is redrawn at most sixty times on its way down, never faster than every 30 s.
            let refresh = now.addingTimeInterval(3600)
            let steps = ends.flatMap { end in
                WidgetBarSteps.dates(from: now, to: min(end, refresh), every: max(30, end.timeIntervalSince(now) / 60), limit: 60)
            }
            return (WidgetBarSteps.merged([now], ends, steps), refresh)
        case .weather, .system, .todo:
            // Nova reloads on change; this only refreshes the age marks.
            return ([now], now.addingTimeInterval(kind == .system ? 600 : 1800))
        case .home, .homeDevice, .homeRoom, .homeScenes:
            // Dated per entry by HomeTimeline (queued taps expire, tiles turn "not current").
            return ([now], now.addingTimeInterval(1800))
        }
    }
}

// MARK: - Language

/// Labels in Nova's own language (the bundled catalog), falling back to English, then to the key.
struct WidgetText: Sendable {
    let code: String

    init(language: String?) {
        if let language, ["tr", "en"].contains(language) { code = language }
        else { code = Locale.preferredLanguages.first?.hasPrefix("tr") == true ? "tr" : "en" }
    }

    var locale: Locale { Locale(identifier: code) }

    func callAsFunction(_ key: String) -> String {
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"), let bundle = Bundle(path: path) {
            let value = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
            if value != key { return value }
        }
        if let path = Bundle.main.path(forResource: "en", ofType: "lproj"), let bundle = Bundle(path: path) {
            return bundle.localizedString(forKey: key, value: key, table: "Localizable")
        }
        return key
    }

    func prayer(_ name: String) -> String { name == WidgetSnapshot.PrayerMoment.sunrise ? self("prayer.sunrise") : self("prayer." + name) }

    /// "14:05" in the given zone; "2:05 PM" style when the language uses a 12-hour clock.
    func time(_ date: Date, zone: TimeZone? = nil, use24Hour: Bool? = nil, seconds: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = zone ?? .current
        let twentyFour = use24Hour ?? (DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale)?.contains("H") ?? true)
        formatter.dateFormat = (twentyFour ? "HH:mm" : "h:mm") + (seconds ? ":ss" : "") + (twentyFour ? "" : " a")
        return formatter.string(from: date)
    }

    func duration(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.up)))
        return seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}


extension WidgetText {
    /// What a live `Text(timerInterval:)` reads at `interval`: "1:05:09", "5:09".
    static func timerString(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.down)))
        return seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - Render context

/// Set only by the render harness (scripts/WidgetRenderHarness): WidgetKit's `widgetFamily` cannot be set outside
/// WidgetKit, and live timers, live progress and container backgrounds do not draw offscreen. With it set, the
/// views draw static equivalents laid out exactly like the live ones.
struct WidgetRenderOverrides: Sendable, Equatable {
    var family: WidgetFamily
}

private struct WidgetRenderOverridesKey: EnvironmentKey {
    static let defaultValue: WidgetRenderOverrides? = nil
}

extension EnvironmentValues {
    var novaWidgetOverrides: WidgetRenderOverrides? {
        get { self[WidgetRenderOverridesKey.self] }
        set { self[WidgetRenderOverridesKey.self] = newValue }
    }
}

/// The family and rendering mode a widget draws for.
struct WidgetContext {
    var family: WidgetFamily
    var renderingMode: WidgetRenderingMode
    var isHarness: Bool

    /// False on a monochrome (vibrant) or accented desktop: the background is gone and color carries nothing.
    var fullColor: Bool { renderingMode == .fullColor }
    /// The color itself in full color; the primary label color otherwise, so tinted text stays readable.
    func tint(_ color: Color) -> Color { fullColor ? color : .primary }
}

@propertyWrapper struct NovaWidgetContext: DynamicProperty {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.novaWidgetOverrides) private var overrides

    init() {}

    var wrappedValue: WidgetContext {
        WidgetContext(family: overrides?.family ?? family, renderingMode: renderingMode, isHarness: overrides != nil)
    }
}

// MARK: - Style

/// One type and spacing scale for every Nova widget.
enum WidgetStyle {
    /// Gaps between blocks, rows and icon-label pairs.
    static let blockSpacing: CGFloat = 8
    static let rowSpacing: CGFloat = 4
    static let iconSpacing: CGFloat = 5

    static let header = Font.system(size: 12, weight: .semibold)
    static let caption = Font.system(size: 11, weight: .medium)
    static let captionStrong = Font.system(size: 11, weight: .semibold)
    static let body = Font.system(size: 13, weight: .medium)
    static let bodyStrong = Font.system(size: 13, weight: .semibold)
    static func title(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .rounded) }
    static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font { .system(size: size, weight: weight, design: .rounded) }
}

enum NovaWidgetStyle {
    static func accent(_ name: String?) -> Color {
        switch name {
        case "purple": .purple
        case "mint": .mint
        case "orange": .orange
        default: .blue
        }
    }
    static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
    static let cpu = rgb(52, 199, 89)
    static let memory = rgb(10, 132, 255)
    static let battery = rgb(255, 179, 0)

    static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font { WidgetStyle.number(size, weight: weight) }
}

/// Nova's card surface: the system's plain widget colors with a soft tinted glow from the top corner.
struct NovaWidgetBackground: View {
    var tint: Color
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            LinearGradient(colors: dark ? [Color(white: 0.15), Color(white: 0.09)] : [Color(white: 1), Color(white: 0.955)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [tint.opacity(dark ? 0.26 : 0.12), .clear], center: .topLeading, startRadius: 0, endRadius: 300)
        }
    }
}

private struct NovaContainerBackground<Background: View>: ViewModifier {
    var background: Background
    @NovaWidgetContext private var context

    func body(content: Content) -> some View {
        if context.isHarness {
            // The harness lays the content out inside the standard margins; the surface fills the whole widget.
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if context.fullColor { background.padding(-WidgetHarnessMetrics.contentMargin) }
                }
        } else {
            content.containerBackground(for: .widget) { background }
        }
    }
}

/// The harness's stand-in for WidgetKit's default content margins on the macOS desktop.
enum WidgetHarnessMetrics {
    static let contentMargin: CGFloat = 16
}

extension View {
    /// WidgetKit's container background; drawn behind the margins by the render harness.
    func novaContainerBackground<Background: View>(@ViewBuilder _ background: () -> Background) -> some View {
        modifier(NovaContainerBackground(background: background()))
    }

    func novaWidgetBackground(_ tint: Color) -> some View {
        novaContainerBackground { NovaWidgetBackground(tint: tint) }
    }
}

/// An inner panel concentric with the widget's corners.
struct WidgetPanel: View {
    var tint: Color = .primary
    var strength: Double = 1
    @NovaWidgetContext private var context

    var body: some View {
        ContainerRelativeShape()
            .fill(context.fullColor ? tint.opacity((tint == .primary ? 0.06 : 0.14) * strength) : Color.primary.opacity(0.1 * strength))
    }
}

/// Icon and short title on top of a widget.
struct WidgetHeader: View {
    var symbol: String
    var title: String
    var tint: Color
    var trailing: String? = nil
    var trailingSymbol: String? = nil
    @NovaWidgetContext private var context

    var body: some View {
        HStack(spacing: WidgetStyle.iconSpacing) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(context.tint(tint))
                .widgetAccentable()
            Text(title)
                .font(WidgetStyle.header)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if let trailing {
                HStack(spacing: 3) {
                    if let trailingSymbol { Image(systemName: trailingSymbol) }
                    Text(trailing).monospacedDigit()
                }
                .font(WidgetStyle.captionStrong)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
            }
        }
        .frame(height: 15)
        .accessibilityElement(children: .combine)
    }
}

/// A live countdown to `end` that never widens its row: WidgetKit sizes a timer text for its widest value,
/// so the text takes the full width and aligns inside it.
struct WidgetCountdown: View {
    var now: Date
    var end: Date
    var alignment: TextAlignment = .leading
    @NovaWidgetContext private var context

    var body: some View {
        Group {
            if context.isHarness {
                Text(WidgetText.timerString(end.timeIntervalSince(now)))
            } else {
                Text(timerInterval: now...max(now, end), countsDown: true)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .multilineTextAlignment(alignment)
        .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : alignment == .trailing ? .trailing : .leading)
    }
}

/// A thin capsule bar for a fixed value.
struct WidgetBar: View {
    var value: Double
    var tint: Color
    var height: CGFloat = 5
    @NovaWidgetContext private var context

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(context.fullColor ? 0.12 : 0.2))
                if value > 0 {
                    Capsule().fill(context.tint(tint))
                        .frame(width: max(height, proxy.size.width * min(1, value)))
                        .widgetAccentable()
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A bar for the share of `start`...`end` that has passed at `now`. It is fixed: the timeline carries the
/// redraw dates (`WidgetBarSteps`). A self-animating `ProgressView(timerInterval:)` kept the widget host
/// drawing every frame.
struct WidgetLiveBar: View {
    var start: Date
    var end: Date
    var now: Date
    var tint: Color
    var countsDown = false

    var body: some View {
        let done = end > start ? min(1, max(0, now.timeIntervalSince(start) / end.timeIntervalSince(start))) : 1
        WidgetBar(value: countsDown ? 1 - done : done, tint: tint)
    }
}

/// An honest empty state: what is missing, never sample data.
struct WidgetEmptyView: View {
    var symbol: String
    var title: String
    var message: String
    var tint: Color
    @NovaWidgetContext private var context

    var body: some View {
        VStack(alignment: .leading, spacing: WidgetStyle.blockSpacing) {
            WidgetHeader(symbol: symbol, title: title, tint: tint)
            Spacer(minLength: 0)
            emptyMark
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Glyph and message, centred in the space under the header.
    private var emptyMark: some View {
        VStack(alignment: .leading, spacing: WidgetStyle.blockSpacing) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(context.tint(tint))
                .frame(width: 40, height: 40)
                .background(Circle().fill(context.fullColor ? tint.opacity(0.15) : Color.primary.opacity(0.12)))
                .widgetAccentable()
            Text(message)
                .font(WidgetStyle.bodyStrong)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 15)
    }
}

/// The empty state every widget shows when Nova has written nothing it can use.
struct WidgetUnavailableView: View {
    var entry: NovaEntry
    var symbol: String
    var titleKey: String
    var missingKey: String

    var body: some View {
        let text = entry.text
        WidgetEmptyView(symbol: symbol, title: text(titleKey),
                        message: text(entryIsNewer ? "widgetkit.updateNova" : missingKey), tint: entry.accent)
    }
    private var entryIsNewer: Bool { if case .newer = entry.state { true } else { false } }
}
