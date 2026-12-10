import SwiftUI

// Visual pieces of the Standby page: page thumbnails, clock face cards, the night ring and display sketches.

// MARK: - Page thumbnail

/// One page drawn by the real standby view at the main display's proportions, scaled down.
struct StandbyPageThumbnail: View {
    var store: AppStore
    var layout: StandbyLayout
    var cornerRadius: CGFloat = 8
    static let natural = CGSize(width: 1512, height: 982)
    static let aspect = natural.height / natural.width

    var body: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / Self.natural.width
            ZStack {
                Color.black
                StandbyPageView(store: store, layout: layout, displayID: store.selectedDisplayID,
                                metrics: StandbyMetrics(size: Self.natural, safeTop: 0))
            }
            .frame(width: Self.natural.width, height: Self.natural.height)
            .environment(\.colorScheme, .dark)
            .environment(\.widgetPalette, WidgetPalette(dark: true, matte: false))
            .environment(\.locale, store.locale)
            .environment(\.ambientAnimation, false)
            .labelStyle(.titleAndIcon)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: geometry.size.width, height: Self.natural.height * scale, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .allowsHitTesting(false)
        }
        .aspectRatio(1 / Self.aspect, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

// MARK: - Clock faces

/// The four clock faces as small drawn screens showing the current time.
struct StandbyClockFacePicker: View {
    var store: AppStore
    @Binding var selection: StandbyClockFace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            ForEach(StandbyClockFace.allCases, id: \.self) { face in
                let selected = face == selection
                let name = L("standby.clockFace." + face.rawValue)
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.72)) { selection = face }
                } label: {
                    VStack(spacing: 9) {
                        StandbyClockFaceSketch(face: face, date: store.now, accent: store.sceneAppearance.accent.color,
                                               language: store.locale.language.languageCode?.identifier == "tr" ? "tr" : "en")
                            .aspectRatio(1.5, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.1)), lineWidth: selected ? 2.5 : 0.75)
                            }
                            .scaleEffect(selected ? 1 : 0.96)
                        StandbyCheckTitle(title: name, selected: selected)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("standby.clockFace"))
    }
}

/// A tiny drawing of one clock face on black.
struct StandbyClockFaceSketch: View {
    let face: StandbyClockFace
    let date: Date
    let accent: Color
    let language: String

    private var parts: (hour: Int, minute: Int) {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0, parts.minute ?? 0)
    }

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            ZStack {
                Color.black
                RadialGradient(colors: [accent.opacity(0.22), .clear], center: .topLeading, startRadius: 0, endRadius: geometry.size.width * 0.8)
                switch face {
                case .digital: digital(height)
                case .swiss: swiss(height)
                case .flip: flip(height)
                case .words: words(height)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }

    private func digital(_ height: CGFloat) -> some View {
        Text("\(Text(String(format: "%02d", parts.hour)))\(Text(":").foregroundStyle(accent))\(Text(String(format: "%02d", parts.minute)))")
            .font(.system(size: height * 0.38, weight: .thin)).monospacedDigit()
            .tracking(-height * 0.01)
            .foregroundStyle(Color(white: 0.96))
            .lineLimit(1).minimumScaleFactor(0.5)
    }

    private func swiss(_ height: CGFloat) -> some View {
        Canvas { context, size in
            let side = min(size.width, size.height) * 0.78
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2
            context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: side, height: side)), with: .color(Color(white: 0.94)))
            for tick in 0..<12 {
                var mark = context
                mark.translateBy(x: center.x, y: center.y)
                mark.rotate(by: .degrees(Double(tick) * 30))
                mark.fill(Path(CGRect(x: -radius * 0.03, y: -radius * 0.9, width: radius * 0.06, height: radius * 0.18)), with: .color(Color(white: 0.1)))
            }
            let minute = Double(parts.minute), hour = Double(parts.hour % 12) + minute / 60
            func hand(_ degrees: Double, length: CGFloat, width: CGFloat, color: Color) {
                var layer = context
                layer.translateBy(x: center.x, y: center.y)
                layer.rotate(by: .degrees(degrees))
                layer.fill(Path(CGRect(x: -width / 2, y: -length, width: width, height: length + radius * 0.12)), with: .color(color))
            }
            hand(hour * 30, length: radius * 0.55, width: radius * 0.09, color: Color(white: 0.1))
            hand(minute * 6, length: radius * 0.82, width: radius * 0.065, color: Color(white: 0.1))
            let red = Color(red: 0.8, green: 0.1, blue: 0.1)
            hand(200, length: radius * 0.6, width: radius * 0.025, color: red)
            var tip = context
            tip.translateBy(x: center.x, y: center.y)
            tip.rotate(by: .degrees(200))
            tip.fill(Path(ellipseIn: CGRect(x: -radius * 0.08, y: -radius * 0.68, width: radius * 0.16, height: radius * 0.16)), with: .color(red))
        }
    }

    private func flip(_ height: CGFloat) -> some View {
        HStack(spacing: height * 0.05) {
            flipCard(String(format: "%02d", parts.hour), height: height * 0.56)
            flipCard(String(format: "%02d", parts.minute), height: height * 0.56)
        }
    }

    private func flipCard(_ text: String, height: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: height * 0.1, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.18), Color(white: 0.1)], startPoint: .top, endPoint: .bottom))
            Text(text).font(.system(size: height * 0.62, weight: .semibold)).monospacedDigit().foregroundStyle(Color(white: 0.93))
            Rectangle().fill(Color.black).frame(height: max(1, height * 0.025))
        }
        .frame(width: height * 0.86, height: height)
    }

    private func words(_ height: CGFloat) -> some View {
        let lines = WordClock.phrase(hour: parts.hour, minute: parts.minute, language: language).words
        return VStack(alignment: .leading, spacing: -height * 0.02) {
            ForEach(Array(lines.prefix(3).enumerated()), id: \.offset) { index, word in
                Text(word)
                    .font(.system(size: height * 0.17, weight: .bold))
                    .foregroundStyle(index == 1 ? accent : Color(white: 0.95))
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, height * 0.16)
    }
}

// MARK: - Night ring

/// A 24-hour dial with the night window as a glowing arc; the arc springs to new times.
struct StandbyNightRing: View {
    let start: Int
    let end: Int
    let enabled: Bool
    let now: Date
    let locale: Locale

    private var length: Int { (end - start + 1440) % 1440 }
    private var nowMinute: Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let line = side * 0.085
            let radius = side / 2 - line / 2
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: line)
                ForEach(0..<24, id: \.self) { hour in
                    Capsule()
                        .fill(Color.primary.opacity(hour % 6 == 0 ? 0.35 : 0.14))
                        .frame(width: hour % 6 == 0 ? 2 : 1, height: hour % 6 == 0 ? side * 0.05 : side * 0.03)
                        .offset(y: -(radius - line / 2 - side * 0.035))
                        .rotationEffect(.degrees(Double(hour) * 15))
                }
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    let angle = Double(hour) / 24 * 2 * .pi
                    let distance = radius - line / 2 - side * 0.11
                    Text(String(format: "%02d", hour))
                        .font(.system(size: side * 0.055, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .offset(x: sin(angle) * distance, y: -cos(angle) * distance)
                }
                StandbyNightArc(start: Double(start) / 1440, length: Double(length) / 1440)
                    .stroke(AngularGradient(colors: [Color(red: 0.45, green: 0.42, blue: 0.95), Color(red: 0.86, green: 0.3, blue: 0.32), Color(red: 1, green: 0.62, blue: 0.3)],
                                            center: .center, startAngle: .degrees(Double(start) / 4 - 90), endAngle: .degrees(Double(start + max(1, length)) / 4 - 90)),
                            style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .shadow(color: Color(red: 0.6, green: 0.3, blue: 0.7).opacity(enabled ? 0.45 : 0), radius: line * 0.6)
                endpoint("moon.fill", minute: start, radius: radius, size: line * 0.95)
                endpoint("sun.max.fill", minute: end, radius: radius, size: line * 0.95)
                // Now, as a small accent dot just outside the track.
                Circle().fill(.tint).frame(width: line * 0.42, height: line * 0.42)
                    .offset(y: -(radius + line * 0.75))
                    .rotationEffect(.degrees(Double(nowMinute) / 4))
                VStack(spacing: 2) {
                    Text(StandbyFormat.clock(start) + "–" + StandbyFormat.clock(end))
                        .font(.system(size: side * 0.072, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text(length == 0 ? "—" : StandbyFormat.minutes(length, locale: locale))
                        .font(.system(size: side * 0.058, weight: .medium)).monospacedDigit()
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("standby.night"))
        .accessibilityValue(StandbyFormat.clock(start) + " – " + StandbyFormat.clock(end))
    }

    private func endpoint(_ symbol: String, minute: Int, radius: CGFloat, size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.52, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .rotationEffect(.degrees(-Double(minute) / 4))
            .offset(y: -radius)
            .rotationEffect(.degrees(Double(minute) / 4))
    }
}

/// An arc from `start` over `length` (both shares of a day), midnight at the top; animatable.
struct StandbyNightArc: Shape {
    var start: Double
    var length: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(start, length) }
        set { start = newValue.first; length = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        guard length > 0.0005 else { return path }
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: radius,
                    startAngle: .degrees(start * 360 - 90), endAngle: .degrees((start + length) * 360 - 90), clockwise: false)
        return path
    }
}

// MARK: - Displays

/// A laptop and a monitor; standby lights both, or only the main one.
struct StandbyDisplaysSketch: View {
    let option: StandbyDisplays
    let accent: Color

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.86), Color(red: 0.62, green: 0.4, blue: 0.78)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(alignment: .bottom, spacing: 14) {
                VStack(spacing: 0) {
                    screen(lit: true, width: 66, height: 42)
                    UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3).fill(Color(white: 0.82)).frame(width: 80, height: 4)
                }
                VStack(spacing: 0) {
                    screen(lit: option == .all, width: 84, height: 52)
                    Rectangle().fill(Color(white: 0.75)).frame(width: 8, height: 9)
                    Capsule().fill(Color(white: 0.75)).frame(width: 30, height: 3)
                }
            }
        }
        .frame(height: 104)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }

    private func screen(lit: Bool, width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(Color.black)
            .overlay {
                if lit {
                    Text("\(Text("10").foregroundStyle(.white))\(Text(":").foregroundStyle(accent))\(Text("09").foregroundStyle(.white))")
                        .font(.system(size: height * 0.36, weight: .thin)).monospacedDigit()
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.white.opacity(lit ? 0.35 : 0.15), lineWidth: 1.5))
            .opacity(lit ? 1 : 0.55)
            .frame(width: width, height: height)
    }
}
