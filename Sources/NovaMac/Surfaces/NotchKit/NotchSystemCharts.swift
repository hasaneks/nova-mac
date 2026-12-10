import SwiftUI

/// Live system readings for the notch: a slim row of pills, and one opened chart drawn with a single Canvas.
/// Nothing here animates on its own; views redraw when the provider publishes.
@MainActor enum NotchSystemPalette {
    static let gpu = Color(red: 0.78, green: 0.62, blue: 1)
    static let diskRead = Color(red: 1, green: 0.66, blue: 0.34)
    static let diskWrite = Color(red: 1, green: 0.86, blue: 0.45)
    static let down = Color(red: 0.38, green: 0.86, blue: 0.9)
    static let up = Color(red: 1, green: 0.56, blue: 0.72)
    static let coffee = Color(red: 0.93, green: 0.7, blue: 0.47)

    static func thermal(_ level: ThermalLevel) -> Color {
        switch level {
        case .normal: NotchSystemModule.cpuColor
        case .warm: Color(red: 1, green: 0.84, blue: 0.35)
        case .hot: Color(red: 1, green: 0.58, blue: 0.25)
        case .critical: NotchLive.alertRed
        }
    }
}

@MainActor enum SystemText {
    static func bytes(_ value: Double, locale: Locale) -> String {
        Int64(max(0, value)).formatted(.byteCount(style: .decimal, allowedUnits: [.kb, .mb, .gb], spellsOutZero: false).locale(locale))
    }
    static func rate(_ value: Double?, locale: Locale) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: L("system.rate"), bytes(value, locale: locale))
    }
    /// "14,9 GB": one decimal in binary gigabytes, as Activity Monitor shows memory.
    static func memory(_ value: UInt64, locale: Locale) -> String {
        (Double(value) / 1_073_741_824).formatted(.number.precision(.fractionLength(1)).locale(locale)) + " GB"
    }
    /// "245 GB" or "1,2 TB", in Finder's decimal units.
    static func capacity(_ value: Int64, locale: Locale) -> String {
        let gigabytes = Double(value) / 1e9
        return gigabytes >= 1_000
            ? (gigabytes / 1_000).formatted(.number.precision(.fractionLength(1)).locale(locale)) + " TB"
            : gigabytes.formatted(.number.precision(.fractionLength(0)).locale(locale)) + " GB"
    }
    /// "245 GB boş" or "1,2 TB boş".
    static func free(_ value: Int64, locale: Locale) -> String {
        String(format: L("system.free"), capacity(value, locale: locale))
    }
    /// "2:15" hours:minutes.
    static func minutes(_ value: Int) -> String { String(format: "%d:%02d", value / 60, value % 60) }
    static func health(_ value: String?) -> String? {
        switch value {
        case "Good": L("system.health.good")
        case "Fair": L("system.health.fair")
        case "Poor": L("system.health.poor")
        default: nil
        }
    }
}

/// One-minute sparkline. The first series gets a soft area fill; values scale to `maximum`.
/// Each unbroken run of readings is its own line, so a pause never draws a straight bridge.
struct NotchSparkline: View {
    struct Series {
        var runs: [[(x: Double, value: Double)]]
        var color: Color
    }
    var series: [Series]
    var maximum: Double

    var body: some View {
        Canvas { context, size in
            let top = maximum > 0 ? maximum : 1
            func point(_ entry: (x: Double, value: Double)) -> CGPoint {
                CGPoint(x: entry.x * size.width, y: size.height - min(1, max(0, entry.value / top)) * (size.height - 1.5) - 0.75)
            }
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: size.height - 0.25))
            baseline.addLine(to: CGPoint(x: size.width, y: size.height - 0.25))
            context.stroke(baseline, with: .color(.white.opacity(0.1)), lineWidth: 0.5)
            for (index, line) in series.enumerated() {
                for run in line.runs where !run.isEmpty {
                    let points = run.map(point)
                    if points.count == 1, let only = points.first {
                        context.fill(Path(ellipseIn: CGRect(x: only.x - 1.5, y: only.y - 1.5, width: 3, height: 3)), with: .color(line.color))
                        continue
                    }
                    var path = Path()
                    path.addLines(points)
                    if index == 0, let first = points.first, let last = points.last {
                        var area = path
                        area.addLine(to: CGPoint(x: last.x, y: size.height))
                        area.addLine(to: CGPoint(x: first.x, y: size.height))
                        area.closeSubpath()
                        context.fill(area, with: .linearGradient(Gradient(colors: [line.color.opacity(0.3), line.color.opacity(0)]),
                                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    }
                    context.stroke(path, with: .color(line.color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct NotchTileLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon.font(.system(size: 9, weight: .bold)); configuration.title }
    }
}

/// Battery level as a bar; the line chart of a battery over a minute would be flat.
struct NotchBatteryBar: View {
    var level: Double
    var color: Color
    var height: CGFloat = 5
    var alignment: Alignment = .bottom
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Color.white.opacity(0.1))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: max(5, proxy.size.width * min(1, max(0, level / 100))))
                }
        }
        .frame(height: height)
        .frame(maxHeight: .infinity, alignment: alignment)
        .accessibilityHidden(true)
    }
}

// MARK: - Keep awake

@MainActor enum NotchKeepAwakeText {
    /// "0:14", or nil while indefinite. Reads `store.now` so views refresh with the minute clock,
    /// but counts from the real time: the store clock may lag the session start.
    static func countdown(_ store: AppStore) -> String? {
        _ = store.now
        return store.keepAwake.session?.compactRemaining(at: Date())
    }
    /// What is left, for VoiceOver: "0:14 kaldı" or "Süresiz".
    static func remaining(_ store: AppStore) -> String {
        countdown(store).map { String(format: L("system.timeLeft"), $0) } ?? L("keepAwake.indefinite")
    }
    /// The chosen hold: "30 dakika", "Bitiş 23:00" or "Süresiz".
    static func detail(_ store: AppStore) -> String {
        guard let session = store.keepAwake.session else { return L("keepAwake.off") }
        guard let end = session.end else { return L("keepAwake.indefinite") }
        switch session.duration {
        case .minutes(let minutes): return String(format: L("keepAwake.minutes"), minutes)
        default:
            return String(format: L("keepAwake.until"), end.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(store.locale)))
        }
    }
}

/// Keep-awake controls: indefinite, 15/30/60 minutes, or until a half-hour mark. The chosen chip
/// is lit; choosing it again stops. Settings and gallery previews draw it but never act.
/// As a grid tile the chips sit under the title; as a full-width strip they sit beside it.
struct NotchKeepAwakeTile: View {
    let store: AppStore
    var strip = false
    @Environment(\.notchControls) private var controls
    /// The clock chip swaps the presets for the half-hour choices.
    @State private var choosingUntil = NotchKeepAwakeTile.galleryChoosingUntil
    /// Gallery only: the tile opens with the half-hour choices showing.
    static var galleryChoosingUntil = false
    private var keepAwake: KeepAwakeController { store.keepAwake }
    static let stripHeight: CGFloat = 44
    private static let stripChipWidth: CGFloat = 54

    var body: some View {
        Group {
            if strip {
                HStack(spacing: 10) {
                    header
                    Spacer(minLength: 8)
                    chips.frame(width: Self.stripChipWidth * 5 + 4 * 6)
                }
                .padding(.horizontal, 12)
                .frame(height: Self.stripHeight)
                .background(NotchCardBackground(radius: 14))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    header
                    Spacer(minLength: 0)
                    chips
                }
                .notchCard(padding: 10, radius: 14)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("keepAwake.title"))
    }

    private var header: some View {
        let session = keepAwake.session
        return HStack(spacing: 6) {
            Label(L("keepAwake.title"), systemImage: session == nil ? "cup.and.saucer" : "cup.and.saucer.fill")
                .labelStyle(NotchTileLabelStyle())
                .font(.system(size: strip ? 11 : 10, weight: .semibold))
                .foregroundStyle(session == nil ? Color.white.opacity(0.6) : NotchSystemPalette.coffee).lineLimit(1)
            if !strip { Spacer(minLength: 2) }
            if session != nil {
                Group {
                    if let countdown = NotchKeepAwakeText.countdown(store) { Text(countdown) }
                    else { Image(systemName: "infinity") }
                }
                .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(NotchSystemPalette.coffee)
                .accessibilityLabel(NotchKeepAwakeText.remaining(store))
            }
        }
    }

    @ViewBuilder private var chips: some View {
        if choosingUntil { untilChoices } else { presets }
    }

    private var presets: some View {
        let session = keepAwake.session
        return HStack(spacing: strip ? 6 : 4) {
            chip(selected: session?.duration == .indefinite, label: L("keepAwake.indefinite")) {
                Image(systemName: "infinity").font(.system(size: 10, weight: .bold))
            } action: { toggle(.indefinite) }
            ForEach(KeepAwakeDuration.presets, id: \.self) { minutes in
                chip(selected: session?.duration == .minutes(minutes), label: String(format: L("keepAwake.minutes"), minutes)) {
                    Text(minutes.formatted(.number.locale(store.locale))).font(.system(size: 11, weight: .semibold, design: .rounded))
                } action: { toggle(.minutes(minutes)) }
            }
            untilChip(selected: { if case .until = session?.duration { true } else { false } }())
        }
    }

    private func toggle(_ duration: KeepAwakeDuration) {
        guard !controls.previewOnly else { return }
        if keepAwake.session?.duration == duration { keepAwake.stop() } else { keepAwake.start(duration) }
    }

    private func chip<Content: View>(selected: Bool, label: String, @ViewBuilder content: () -> Content,
                                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            content()
                .foregroundStyle(selected ? Color.black : Color.white.opacity(0.85))
                .frame(maxWidth: .infinity, minHeight: 24)
                .background(selected ? NotchSystemPalette.coffee : Color.white.opacity(0.08), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(label)
    }

    /// The clock chip: opens the half-hour choices in place of the presets (a SwiftUI menu is unreliable
    /// in the non-activating notch panel).
    private func untilChip(selected: Bool) -> some View {
        chip(selected: selected, label: L("keepAwake.untilMenu")) {
            Image(systemName: "clock").font(.system(size: 10, weight: .bold))
        } action: {
            guard !controls.previewOnly else { return }
            withAnimation(.snappy(duration: 0.18)) { choosingUntil = true }
        }
    }

    /// Close chip, then the next half-hour marks in a horizontal scroll; the running end time is lit.
    private var untilChoices: some View {
        let running: Date? = { if case .until(let date) = keepAwake.session?.duration { date } else { nil } }()
        // The running end time keeps its place among the half-hour marks even when it is not one of them.
        let marks = KeepAwakeSession.untilChoices(after: Date(), calendar: .current)
        let choices = running.map { marks.contains($0) ? marks : (marks + [$0]).sorted() } ?? marks
        return HStack(spacing: strip ? 6 : 4) {
            chip(selected: false, label: L("action.close")) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            } action: {
                withAnimation(.snappy(duration: 0.18)) { choosingUntil = false }
            }
            .frame(width: 30)
            NotchScroll(axis: .horizontal) {
                HStack(spacing: strip ? 6 : 4) {
                    ForEach(choices, id: \.self) { date in untilTimeChip(date, selected: date == running) }
                }
            }
            .frame(height: 24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("keepAwake.untilMenu"))
    }

    private func untilTimeChip(_ date: Date, selected: Bool) -> some View {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(store.locale))
        return chip(selected: selected, label: String(format: L("keepAwake.until"), time)) {
            Text(time).font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1)
                .padding(.horizontal, 8)
        } action: {
            guard !controls.previewOnly else { return }
            if selected { keepAwake.stop() } else { keepAwake.start(.until(date)) }
            withAnimation(.snappy(duration: 0.18)) { choosingUntil = false }
        }
        .fixedSize()
    }
}

// MARK: - Slim row

extension SystemText {
    /// Rate without the "/s" suffix, for the slim row: "8 kB", "25,6 MB".
    static func shortRate(_ value: Double?, locale: Locale) -> String {
        guard let value, value.isFinite else { return "—" }
        return bytes(value, locale: locale)
    }
}

/// The pill's leading mark: a thin ring filled to `fraction` around the symbol, or a faint disc when there is no level.
struct NotchSystemRing: View {
    var symbol: String
    var color: Color
    var fraction: Double?
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(fraction == nil ? 0 : 0.12), lineWidth: 2.5)
            if fraction == nil { Circle().fill(color.opacity(0.14)) }
            if let fraction {
                Circle().trim(from: 0, to: min(1, max(0.02, fraction)))
                    .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(NotchLive.numberAnimation, value: fraction)
            }
            Image(systemName: symbol).font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(fraction == nil ? color : Color.white.opacity(0.85))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// One metric in the slim row: ring, then a value or two short lines, and an optional note. The whole pill is one button.
struct NotchSystemPill: View {
    struct Line {
        var text: String
        var symbol: String? = nil
        var color: Color = .white
    }
    var symbol: String
    var color: Color
    var fraction: Double?
    var lines: [Line]
    /// A quiet trailing note (the battery's plug state or time left); a new note fades in.
    var note: String? = nil
    var selected: Bool
    var label: String
    var accessibilityValue: String
    var action: () -> Void
    @Environment(\.notchControls) private var controls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                NotchSystemRing(symbol: symbol, color: color, fraction: fraction)
                // A narrow pill moves the note under the reading, then drops it; the reading never truncates.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        reading
                        Spacer(minLength: 4)
                        if let note { noteText(note) }
                    }
                    if let note, lines.count == 1 {
                        HStack(spacing: 0) {
                            VStack(alignment: .leading, spacing: -1) {
                                reading
                                noteText(note)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    HStack(spacing: 0) {
                        reading
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.leading, 9).padding(.trailing, 10)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: note)
            .frame(maxWidth: .infinity)
            .frame(height: NotchSystemModule.pillHeight)
            .background(NotchSystemPillBackground(selected: selected, color: color))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(NotchControlStyle(shape: .rounded))
        .focusable(controls.keyboardActive)
        .onKeyPress(.space) {
            guard controls.keyboardActive else { return .ignored }
            action(); return .handled
        }
        .accessibilityLabel(label)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(label)
    }

    private func noteText(_ note: String) -> some View {
        Text(note).font(.system(size: 10.5, weight: .medium, design: .rounded)).monospacedDigit()
            .foregroundStyle(Color.white.opacity(0.5)).lineLimit(1).fixedSize()
            .id(note).transition(.opacity)
    }

    private var reading: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(spacing: 2) {
                    if let symbol = line.symbol {
                        Image(systemName: symbol).font(.system(size: 7.5, weight: .heavy)).foregroundStyle(line.color)
                    }
                    Text(line.text)
                }
                .font(lines.count > 1 ? .system(size: 10.5, weight: .semibold, design: .rounded)
                                      : .system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1)
            }
        }
        .foregroundStyle(Color.white)
        .fixedSize()
    }
}

struct NotchSystemPillBackground: View {
    var selected: Bool
    var color: Color
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        NotchCardBackground(radius: 14)
            .overlay { if selected { shape.fill(color.opacity(0.1)) } }
            .overlay { if selected { shape.strokeBorder(color.opacity(0.65), lineWidth: 1) } }
            .accessibilityHidden(true)
    }
}

/// One labeled number beside the opened chart. A symbol tints only itself; without one the value takes the color.
struct NotchSystemStat {
    var label: String?
    var value: String
    var color: Color = .white
    var symbol: String? = nil
}

/// The opened metric: a larger one-minute chart beside the reading and up to three numbers.
struct NotchSystemDetail<Chart: View>: View {
    var title: String
    var symbol: String
    var color: Color
    var value: String?
    var stats: [NotchSystemStat]
    var accessibilityValue: String
    @ViewBuilder var chart: Chart

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Label(title, systemImage: symbol)
                    .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(color).lineLimit(1)
                if let value {
                    Text(value).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
                    HStack(spacing: 6) {
                        if let label = stat.label {
                            Text(label).foregroundStyle(Color.white.opacity(0.5))
                            Spacer(minLength: 4)
                        }
                        HStack(spacing: 2) {
                            if let symbol = stat.symbol {
                                Image(systemName: symbol).font(.system(size: 7.5, weight: .heavy)).foregroundStyle(stat.color)
                            }
                            Text(stat.value).foregroundStyle(stat.symbol == nil ? stat.color : Color.white)
                        }
                        .monospacedDigit()
                    }
                    .font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(width: 150, alignment: .leading)
            chart.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(height: NotchSystemModule.detailHeight)
        .background(NotchCardBackground(radius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue)
    }
}
