import SwiftUI

/// The big clock page in the chosen face.
struct StandbyClockPage: View {
    @Bindable var store: AppStore
    var face: StandbyClockFace
    var metrics: StandbyMetrics
    private var accent: Color { store.sceneAppearance.accent.color }

    var body: some View {
        Group {
            switch face {
            case .digital: digital
            case .swiss: swiss
            case .flip: flip
            case .words: words
            }
        }
        .padding(metrics.insets)
        .frame(width: metrics.size.width, height: metrics.size.height)
        .background { StandbyGlow(color: accent, metrics: metrics) }
    }

    // MARK: Digital

    private var digital: some View {
        let scale = metrics.scale
        let size = min(metrics.content.height * 0.5, metrics.content.width * 0.3)
        return VStack(spacing: 0) {
            StandbyDateLine(store: store, metrics: metrics, accent: accent)
            StandbyTimeText(value: StandbyText.time(store), size: size, accent: accent)
                .padding(.top, -size * 0.04)
            StandbyInfoRow(store: store, scale: scale)
                .padding(.top, 4 * scale)
        }
        .offset(metrics.drift)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Swiss

    private var swiss: some View {
        let side = min(metrics.content.height * 0.9, metrics.content.width * 0.52)
        return ZStack {
            StandbyStationClock(fallback: store.now)
                .frame(width: side, height: side)
                .offset(metrics.drift)
            cornerLabels
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: Flip

    private var flip: some View {
        let scale = metrics.scale
        let parts = Calendar.current.dateComponents([.hour, .minute], from: store.now)
        let use24 = !Self.uses12Hour(store.locale)
        let hour = use24 ? (parts.hour ?? 0) : ((parts.hour ?? 0) + 11) % 12 + 1
        let height = min(metrics.content.height * 0.64, metrics.content.width * 0.44 / 0.86)
        return VStack(spacing: 40 * scale) {
            HStack(spacing: height * 0.08) {
                StandbyFlipCard(text: String(format: use24 ? "%02d" : "%d", hour), height: height)
                StandbyFlipCard(text: String(format: "%02d", parts.minute ?? 0), height: height)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(StandbyText.time(store))
            VStack(spacing: 14 * scale) {
                StandbyDateLine(store: store, metrics: metrics, accent: accent)
                StandbyInfoRow(store: store, scale: scale)
            }
        }
        .offset(metrics.drift)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    static func uses12Hour(_ locale: Locale) -> Bool {
        let pattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "H"
        return pattern.contains("h") || pattern.contains("K")
    }

    // MARK: Words

    private var words: some View {
        let scale = metrics.scale
        let parts = Calendar.current.dateComponents([.hour, .minute], from: store.now)
        let language = store.locale.language.languageCode?.identifier == "tr" ? "tr" : "en"
        let phrase = WordClock.phrase(hour: parts.hour ?? 0, minute: parts.minute ?? 0, language: language)
        let lines = phrase.words
        let longest = CGFloat(lines.map(\.count).max() ?? 4)
        let available = metrics.content.height - 150 * scale
        let size = min(available / CGFloat(max(3, lines.count)) * 0.84, metrics.content.width / max(5, longest) * 1.45)
        return VStack(alignment: .leading, spacing: 0) {
            StandbyDateLine(store: store, metrics: metrics, accent: accent)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: -size * 0.1) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, word in
                    Text(word)
                        .font(.system(size: size, weight: .bold))
                        .tracking(-size * 0.01)
                        .foregroundStyle(index == 1 ? accent : Color(white: 0.95))
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(StandbyText.time(store))
            HStack(spacing: size * 0.16) {
                ForEach(0..<4, id: \.self) { dot in
                    Circle().fill(dot < phrase.extraMinutes ? accent : Color(white: 0.2))
                        .frame(width: size * 0.13, height: size * 0.13)
                }
            }
            .padding(.top, size * 0.2)
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            StandbyInfoRow(store: store, scale: scale)
        }
        .offset(metrics.drift)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// Weekday and date top-left, info bottom-left: used by faces that fill the centre.
    private var cornerLabels: some View {
        VStack(alignment: .leading, spacing: 0) {
            StandbyDateStack(store: store, metrics: metrics, accent: accent)
            Spacer(minLength: 0)
            StandbyInfoRow(store: store, scale: metrics.scale)
        }
        .offset(metrics.drift)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// "Pazar  18 Ekim" on one line: weekday in the accent.
struct StandbyDateLine: View {
    @Bindable var store: AppStore
    var metrics: StandbyMetrics
    var accent: Color
    var body: some View {
        HStack(spacing: 12 * metrics.scale) {
            Text(StandbyText.weekday(store)).foregroundStyle(accent).fontWeight(.semibold)
            Text(StandbyText.day(store)).foregroundStyle(Color(white: 0.62))
        }
        .font(.system(size: 30 * metrics.scale, weight: .medium))
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Weekday over the date, for corners.
struct StandbyDateStack: View {
    @Bindable var store: AppStore
    var metrics: StandbyMetrics
    var accent: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 4 * metrics.scale) {
            Text(StandbyText.weekday(store)).font(.system(size: 30 * metrics.scale, weight: .semibold)).foregroundStyle(accent)
            Text(StandbyText.day(store)).font(.system(size: 30 * metrics.scale, weight: .regular)).foregroundStyle(Color(white: 0.62))
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// A faint accent light from the top-left corner that keeps black pages from feeling flat.
struct StandbyGlow: View {
    var color: Color
    var metrics: StandbyMetrics
    var body: some View {
        let radius = max(metrics.size.width, metrics.size.height) * 0.55
        RadialGradient(colors: [color.opacity(0.14), color.opacity(0.04), .clear], center: .topLeading, startRadius: 0, endRadius: radius)
            .accessibilityHidden(true)
    }
}

// MARK: - Station clock

/// Swiss railway clock for standby: warm white dial, bar indices, square black hands and the red
/// seconds hand with its disc. Seconds tick only while ambient animation is allowed.
struct StandbyStationClock: View {
    var fallback: Date
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if AnimationGate(environment: ambient, reduceMotion: reduceMotion).allowed {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let _ = RenderProbe.tick("standby.clockSeconds")
                StandbyStationDial(date: context.date, seconds: true)
            }
        } else {
            StandbyStationDial(date: fallback, seconds: false)
        }
    }
}

private struct StandbyStationDial: View {
    var date: Date
    var seconds: Bool

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2
            let disc = CGRect(x: center.x - radius, y: center.y - radius, width: side, height: side)
            context.fill(Path(ellipseIn: disc), with: .color(Color(white: 0.16)))
            let inner = disc.insetBy(dx: radius * 0.035, dy: radius * 0.035)
            context.fill(Path(ellipseIn: inner), with: .radialGradient(
                Gradient(colors: [Color(white: 0.97), Color(red: 0.9, green: 0.89, blue: 0.87)]),
                center: center, startRadius: 0, endRadius: radius))
            let face = radius * 0.965
            for tick in 0..<60 {
                let hour = tick % 5 == 0
                let length = face * (hour ? 0.2 : 0.055)
                let width = face * (hour ? 0.06 : 0.022)
                var marker = context
                marker.translateBy(x: center.x, y: center.y)
                marker.rotate(by: .degrees(Double(tick) * 6))
                marker.fill(Path(CGRect(x: -width / 2, y: -face * 0.93, width: width, height: length)), with: .color(Color(white: 0.08)))
            }
            let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
            let second = Double(parts.second ?? 0)
            let minute = Double(parts.minute ?? 0) + (seconds ? second / 60 : 0)
            let hourAngle = (Double((parts.hour ?? 0) % 12) + minute / 60) * 30
            var shadow = context
            shadow.addFilter(.shadow(color: .black.opacity(0.28), radius: face * 0.02, x: 0, y: face * 0.012))
            func hand(_ layer: inout GraphicsContext, _ degrees: Double, length: CGFloat, tail: CGFloat, width: CGFloat, color: Color) {
                var hand = layer
                hand.translateBy(x: center.x, y: center.y)
                hand.rotate(by: .degrees(degrees))
                hand.fill(Path(CGRect(x: -width / 2, y: -length, width: width, height: length + tail)), with: .color(color))
            }
            hand(&shadow, hourAngle, length: face * 0.6, tail: face * 0.16, width: face * 0.09, color: Color(white: 0.08))
            hand(&shadow, minute * 6, length: face * 0.88, tail: face * 0.16, width: face * 0.07, color: Color(white: 0.08))
            if seconds {
                let red = Color(red: 0.8, green: 0.1, blue: 0.1)
                hand(&shadow, second * 6, length: face * 0.6, tail: face * 0.26, width: face * 0.022, color: red)
                var tip = shadow
                tip.translateBy(x: center.x, y: center.y)
                tip.rotate(by: .degrees(second * 6))
                let dot = face * 0.16
                tip.fill(Path(ellipseIn: CGRect(x: -dot / 2, y: -face * 0.6 - dot / 2, width: dot, height: dot)), with: .color(red))
                let hub = face * 0.04
                context.fill(Path(ellipseIn: CGRect(x: center.x - hub / 2, y: center.y - hub / 2, width: hub, height: hub)), with: .color(red))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Flip card

/// One split-flap card: two halves around a hinge; a change folds the top leaf over when allowed.
struct StandbyFlipCard: View {
    var text: String
    var height: CGFloat
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: String?
    @State private var folding = false

    var body: some View {
        let width = height * 0.86
        let radius = height * 0.07
        let value = shown ?? text
        ZStack {
            half(value, top: true, width: width, radius: radius)
            half(value, top: false, width: width, radius: radius)
            if folding {
                half(text, top: true, width: width, radius: radius)
                    .rotation3DEffect(.degrees(-90), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.4)
                    .transition(.identity)
            }
            Rectangle().fill(Color.black).frame(width: width, height: max(1.5, height * 0.008))
            HStack {
                hinge
                Spacer()
                hinge
            }
            .frame(width: width + height * 0.012)
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(0.5), radius: height * 0.04, y: height * 0.02)
        .onAppear { shown = text }
        .onChange(of: text) { _, value in
            guard AnimationGate(environment: ambient, reduceMotion: reduceMotion).allowed else { shown = value; return }
            folding = true
            withAnimation(.easeIn(duration: 0.22)) { shown = value }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(240))
                folding = false
            }
        }
    }

    private var hinge: some View {
        RoundedRectangle(cornerRadius: height * 0.006)
            .fill(Color(white: 0.06))
            .frame(width: height * 0.016, height: height * 0.07)
    }

    private func half(_ value: String, top: Bool, width: CGFloat, radius: CGFloat) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: top ? radius : 0, bottomLeadingRadius: top ? 0 : radius,
                                           bottomTrailingRadius: top ? 0 : radius, topTrailingRadius: top ? radius : 0,
                                           style: .continuous)
        return ZStack {
            shape.fill(LinearGradient(colors: top ? [Color(white: 0.17), Color(white: 0.13)] : [Color(white: 0.12), Color(white: 0.09)],
                                      startPoint: .top, endPoint: .bottom))
            Text(value)
                .font(.system(size: height * 0.6, weight: .semibold)).monospacedDigit()
                .tracking(-height * 0.02)
                .foregroundStyle(Color(white: 0.93))
                .frame(width: width, height: height)
                .offset(y: top ? height / 4 : -height / 4)
        }
        .frame(width: width, height: height / 2)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(top ? 0.07 : 0.03), lineWidth: 1))
        .frame(width: width, height: height, alignment: top ? .top : .bottom)
    }
}
