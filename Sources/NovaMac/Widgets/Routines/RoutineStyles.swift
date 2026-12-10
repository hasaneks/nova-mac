import SwiftUI

/// Routine family entry (Pomodoro, water, eye, breathing): "ring" keeps the shared ring card,
/// every other style draws the routine's own illustration.
struct RoutineStyledWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color

    var body: some View {
        if widget.resolvedStyle == "ring" {
            RoutineWidget(kind: widget.kind, store: store, size: size)
        } else {
            RoutineArtWidget(kind: widget.kind, store: store, size: size)
        }
    }
}

/// Layouts shared by the illustrated styles; the art itself depends on the routine.
private struct RoutineArtWidget: View {
    var kind: WidgetKind
    @Bindable var store: AppStore
    var size: CGSize

    private var routine: RoutineDescriptor { RoutineDescriptor(kind: kind, store: store) }

    var body: some View {
        let sizeClass = WidgetSizeClass(size)
        Group {
            switch sizeClass {
            case .tiny: tiny
            case .small: small
            case .medium, .large:
                if size.width > size.height * 1.35 { wide } else { square }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(kind.localizedName)
        .accessibilityValue(routine.duration + ", " + routine.phase)
    }

    private func art(_ side: CGFloat) -> some View {
        RoutineArt(kind: kind, store: store, progress: routine.progress, running: routine.running)
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }

    private var caption: some View {
        WidgetCaption(title: kind.localizedName, symbol: kind.symbol, tint: routine.color, trailing: routine.pomodoroCycle)
    }

    private var tiny: some View {
        Menu { Text(routine.duration + " · " + routine.phase); menuActions } label: {
            art(min(size.width, size.height))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .help(routine.duration + " · " + routine.phase)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                art(min(44, size.height * 0.42))
                Spacer(minLength: 0)
                Menu { menuActions } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(L("action.more") + ", " + kind.localizedName)
            }
            Spacer(minLength: 0)
            Text(routine.duration).font(.novaNumber(min(28, max(14, size.width * 0.24))))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(routine.phase).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// Art centered under the caption; time on the left and play/reset on the right underneath.
    private var square: some View {
        let side = max(50, min(size.width, size.height - 76))
        return VStack(spacing: 6) {
            caption
            art(side).frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(routine.duration).font(.novaNumber(24)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Text(routine.phase).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                playButton
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Art fills the height on the left; the time and every action on the right.
    private var wide: some View {
        let side = min(size.height, size.width * 0.45)
        return HStack(spacing: 20) {
            art(side)
            VStack(alignment: .leading, spacing: 4) {
                caption
                Spacer(minLength: 0)
                Text(routine.duration).font(.novaNumber(min(48, size.height * 0.3))).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(routine.phase).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var playButton: some View {
        Button { routine.toggle() } label: {
            Image(systemName: routine.running ? "pause.fill" : "play.fill")
                .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(routine.color, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.widgetPress)
        .accessibilityLabel(L(routine.actionKey))
        .help(L(routine.actionKey))
        .contextMenu { menuActions }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            WidgetIconButton(symbol: routine.running ? "pause.fill" : "play.fill", label: L(routine.actionKey), prominent: routine.color) { routine.toggle() }
            if kind == .water {
                WidgetIconButton(symbol: "drop.fill", label: L("routine.waterAcknowledge")) { store.routines.acknowledgeWater() }
                    .disabled(!routine.running)
            }
            if (kind == .eye || kind == .water) && size.width >= 400 {
                WidgetIconButton(symbol: "clock.arrow.circlepath", label: L("routine.snooze")) {
                    if kind == .eye { store.routines.snoozeEye() } else { store.routines.snoozeWater() }
                }.disabled(!routine.running)
            }
            WidgetIconButton(symbol: "arrow.counterclockwise", label: L("timer.reset")) { routine.reset() }
        }
    }

    @ViewBuilder private var menuActions: some View {
        Button { routine.toggle() } label: { Label(L(routine.actionKey), systemImage: routine.running ? "pause.fill" : "play.fill") }
        Button { routine.reset() } label: { Label(L("timer.reset"), systemImage: "arrow.counterclockwise") }
        if kind == .eye {
            Button { store.routines.snoozeEye() } label: { Label(L("routine.snooze"), systemImage: "clock.arrow.circlepath") }.disabled(!routine.running)
        }
        if kind == .water {
            Button { store.routines.acknowledgeWater() } label: { Label(L("routine.waterAcknowledge"), systemImage: "drop.fill") }.disabled(!routine.running)
            Button { store.routines.snoozeWater() } label: { Label(L("routine.snooze"), systemImage: "clock.arrow.circlepath") }.disabled(!routine.running)
        }
    }
}

/// The illustration for each routine.
private struct RoutineArt: View {
    var kind: WidgetKind
    @Bindable var store: AppStore
    var progress: Double
    var running: Bool

    var body: some View {
        switch kind {
        case .pomodoro: TomatoArt(remaining: 1 - progress)
        case .water: WaterDropArt(level: 1 - progress, running: running)
        case .eye: EyeArt(resting: store.routines.eyeResting && running, running: running, progress: progress)
        default: BloomArt(breath: running ? store.routines.breathingProgress : 0, running: running)
        }
    }
}

// MARK: - Tomato

/// A tomato that empties from the top as the focus interval passes.
private struct TomatoArt: View {
    var remaining: Double
    @Environment(\.widgetPalette) private var palette

    private static let red = [Color(red: 1, green: 0.42, blue: 0.32), Color(red: 0.86, green: 0.17, blue: 0.14)]
    private static let leaf = [Color(red: 0.42, green: 0.80, blue: 0.36), Color(red: 0.17, green: 0.55, blue: 0.22)]

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let body = CGRect(x: side * 0.04, y: side * 0.18, width: side * 0.92, height: side * 0.78)
            let level = min(1, max(0, remaining))
            ZStack(alignment: .topLeading) {
                TomatoShape().fill(Self.red[1].opacity(palette.dark ? 0.22 : 0.14))
                    .frame(width: body.width, height: body.height).offset(x: body.minX, y: body.minY)
                TomatoShape()
                    .fill(LinearGradient(colors: Self.red, startPoint: .top, endPoint: .bottom))
                    .frame(width: body.width, height: body.height)
                    .mask(alignment: .bottom) { Rectangle().frame(height: body.height * level) }
                    .offset(x: body.minX, y: body.minY)
                    .animation(.smooth(duration: 0.6), value: level)
                // Highlight on the skin.
                Ellipse().fill(Color.white.opacity(level > 0.6 ? 0.35 : 0.12))
                    .frame(width: body.width * 0.18, height: body.height * 0.11)
                    .rotationEffect(.degrees(-28))
                    .offset(x: body.minX + body.width * 0.2, y: body.minY + body.height * 0.22)
                TomatoCalyx(colors: Self.leaf)
                    .frame(width: side * 0.5, height: side * 0.24)
                    .offset(x: side * 0.25, y: side * 0.1)
                Capsule().fill(Self.leaf[1])
                    .frame(width: side * 0.045, height: side * 0.14)
                    .rotationEffect(.degrees(14))
                    .offset(x: side * 0.5, y: side * 0.02)
            }
            .frame(width: side, height: side)
            .shadow(color: Self.red[1].opacity(0.25), radius: side * 0.06, y: side * 0.03)
        }
    }
}

/// Slightly flattened round with a soft dimple at the stem.
private struct TomatoShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, x = rect.minX, y = rect.minY
        var path = Path()
        path.move(to: CGPoint(x: x + w * 0.5, y: y + h * 0.1))
        path.addCurve(to: CGPoint(x: x + w, y: y + h * 0.48),
                      control1: CGPoint(x: x + w * 0.72, y: y - h * 0.04), control2: CGPoint(x: x + w, y: y + h * 0.1))
        path.addCurve(to: CGPoint(x: x + w * 0.5, y: y + h),
                      control1: CGPoint(x: x + w, y: y + h * 0.82), control2: CGPoint(x: x + w * 0.8, y: y + h))
        path.addCurve(to: CGPoint(x: x, y: y + h * 0.48),
                      control1: CGPoint(x: x + w * 0.2, y: y + h), control2: CGPoint(x: x, y: y + h * 0.82))
        path.addCurve(to: CGPoint(x: x + w * 0.5, y: y + h * 0.1),
                      control1: CGPoint(x: x, y: y + h * 0.1), control2: CGPoint(x: x + w * 0.28, y: y - h * 0.04))
        path.closeSubpath()
        return path
    }
}

/// Five pointed sepals spreading from the stem over the shoulders of the fruit; each leaf is filled on its own.
private struct TomatoCalyx: View {
    var colors: [Color]
    var body: some View {
        ZStack {
            ForEach([172.0, 128, 90, 52, 8], id: \.self) { angle in
                Sepal(angle: angle, reach: angle == 90 ? 0.55 : 1)
                    .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            }
            GeometryReader { geometry in
                Ellipse().fill(colors[1])
                    .frame(width: geometry.size.width * 0.18, height: geometry.size.height * 0.4)
                    .position(x: geometry.size.width / 2, y: geometry.size.height * 0.35)
            }
        }
    }
}

private struct Sepal: Shape {
    var angle: Double
    var reach: Double
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.35)
        let radians = angle * .pi / 180
        let tip = CGPoint(x: center.x + cos(radians) * rect.width * 0.5 * reach,
                          y: center.y + sin(radians) * rect.height * 0.65 * reach)
        let normal = CGVector(dx: -sin(radians), dy: cos(radians))
        let width = rect.width * 0.09
        let mid = CGPoint(x: (center.x + tip.x) / 2, y: (center.y + tip.y) / 2)
        var path = Path()
        path.move(to: center)
        path.addQuadCurve(to: tip, control: CGPoint(x: mid.x + normal.dx * width, y: mid.y + normal.dy * width))
        path.addQuadCurve(to: center, control: CGPoint(x: mid.x - normal.dx * width, y: mid.y - normal.dy * width))
        path.closeSubpath()
        return path
    }
}

// MARK: - Water

/// A drop holding the water left until the next glass; its surface waves while the timer runs.
private struct WaterDropArt: View {
    var level: Double
    var running: Bool
    @Environment(\.widgetPalette) private var palette
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let water = [Color(red: 0.42, green: 0.74, blue: 1), Color(red: 0.16, green: 0.45, blue: 0.95)]

    var body: some View {
        let animated = running && AnimationGate(environment: ambient, reduceMotion: reduceMotion).allowed
        Group {
            if animated {
                TimelineView(.animation(minimumInterval: 1 / 24)) { timeline in drop(phase: timeline.date.timeIntervalSinceReferenceDate) }
            } else {
                drop(phase: 0.6)
            }
        }
    }

    private func drop(phase: Double) -> some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let fill = 0.08 + 0.72 * min(1, max(0, level))
            ZStack {
                DropShape().fill(Self.water[1].opacity(palette.dark ? 0.2 : 0.12))
                WaveShape(level: fill, phase: phase * 1.6, amplitude: 0.035)
                    .fill(Self.water[0].opacity(0.55))
                    .clipShape(DropShape())
                WaveShape(level: fill - 0.02, phase: phase * 2.2 + 1.8, amplitude: 0.03)
                    .fill(LinearGradient(colors: Self.water, startPoint: .top, endPoint: .bottom))
                    .clipShape(DropShape())
                DropShape().stroke(Self.water[0].opacity(0.55), lineWidth: max(1, side * 0.018))
                Ellipse().fill(Color.white.opacity(0.4))
                    .frame(width: side * 0.07, height: side * 0.16)
                    .rotationEffect(.degrees(18))
                    .offset(x: -side * 0.15, y: side * 0.12)
            }
            .frame(width: side * 0.78, height: side)
            .frame(width: geometry.size.width, height: geometry.size.height)
            .shadow(color: Self.water[1].opacity(0.25), radius: side * 0.05, y: side * 0.03)
        }
    }
}

private struct DropShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, x = rect.minX, y = rect.minY
        var path = Path()
        path.move(to: CGPoint(x: x + w * 0.5, y: y))
        path.addCurve(to: CGPoint(x: x + w, y: y + h - w * 0.5),
                      control1: CGPoint(x: x + w * 0.62, y: y + h * 0.2), control2: CGPoint(x: x + w, y: y + h * 0.38))
        path.addArc(center: CGPoint(x: x + w * 0.5, y: y + h - w * 0.5), radius: w * 0.5,
                    startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        path.addCurve(to: CGPoint(x: x + w * 0.5, y: y),
                      control1: CGPoint(x: x, y: y + h * 0.38), control2: CGPoint(x: x + w * 0.38, y: y + h * 0.2))
        path.closeSubpath()
        return path
    }
}

/// Water body whose top edge is a sine wave; `level` is the filled share of the height.
struct WaveShape: Shape {
    var level: Double
    var phase: Double
    var amplitude: Double

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let surface = rect.maxY - rect.height * level
        let amp = rect.height * amplitude
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        let steps = 40
        for step in 0...steps {
            let t = Double(step) / Double(steps)
            let x = rect.minX + rect.width * t
            path.addLine(to: CGPoint(x: x, y: surface + amp * sin(t * 2 * .pi * 1.3 + phase)))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Eye

/// An eye that blinks now and then while the timer runs and closes during the rest.
private struct EyeArt: View {
    var resting: Bool
    var running: Bool
    var progress: Double
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let blinking = running && !resting && AnimationGate(environment: ambient, reduceMotion: reduceMotion).allowed
        if blinking {
            // One soft blink every few seconds; between blinks nothing redraws.
            TimelineView(.periodic(from: .now, by: 4.5)) { timeline in
                eye(openness: 1)
                    .keyframeAnimator(initialValue: 1.0, trigger: timeline.date) { content, openness in
                        content.scaleEffect(x: 1, y: openness, anchor: .center)
                    } keyframes: { _ in
                        KeyframeTrack {
                            CubicKeyframe(1, duration: 0.05)
                            CubicKeyframe(0.06, duration: 0.11)
                            CubicKeyframe(1, duration: 0.18)
                        }
                    }
            }
        } else {
            eye(openness: resting ? 0.06 : 1)
        }
    }

    private func eye(openness: Double) -> some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let width = side * 0.92, height = side * 0.56
            let teal = [Color(red: 0.36, green: 0.85, blue: 0.82), Color(red: 0.05, green: 0.55, blue: 0.6)]
            ZStack {
                if openness < 0.2 {
                    // Closed: a relaxed lid line with lashes.
                    LidShape().stroke(teal[1], style: StrokeStyle(lineWidth: side * 0.05, lineCap: .round))
                        .frame(width: width, height: height * 0.5)
                } else {
                    ZStack {
                        EyeShape().fill(Color.white)
                        Circle().fill(RadialGradient(colors: [teal[0], teal[1]], center: .center, startRadius: 0, endRadius: height * 0.42))
                            .frame(width: height * 0.82)
                        Circle().fill(Color.black.opacity(0.85)).frame(width: height * 0.36)
                        Circle().fill(Color.white.opacity(0.9)).frame(width: height * 0.13)
                            .offset(x: height * 0.12, y: -height * 0.12)
                    }
                    .clipShape(EyeShape())
                    .overlay(EyeShape().stroke(teal[1].opacity(0.8), lineWidth: side * 0.035))
                    .frame(width: width, height: height)
                    .scaleEffect(x: 1, y: openness)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .shadow(color: teal[1].opacity(0.25), radius: side * 0.05, y: side * 0.02)
        }
    }
}

struct EyeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.midY), control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.5))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.midY), control: CGPoint(x: rect.midX, y: rect.maxY + rect.height * 0.5))
        path.closeSubpath()
        return path
    }
}

/// A closed lid curving down, with three short lashes.
private struct LidShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX, y: rect.maxY * 1.4))
        for t in [0.3, 0.5, 0.7] {
            let x = rect.minX + rect.width * t
            let y = rect.minY + (rect.maxY * 1.4 - rect.minY) * 2 * t * (1 - t)
            path.move(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x + (t - 0.5) * rect.width * 0.2, y: y + rect.height * 0.45))
        }
        return path
    }
}

// MARK: - Bloom

/// Overlapping petals that open on the inhale and close on the exhale.
struct BloomArt: View {
    var breath: Double
    var running: Bool
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let animated = AnimationGate(environment: ambient, reduceMotion: reduceMotion).allowed
        // Without motion the flower holds half open instead of pulsing.
        let open = running ? (animated ? 0.3 + 0.7 * breath : 0.75) : 0.75
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let petal = side * 0.5
            ZStack {
                ForEach(0..<7, id: \.self) { index in
                    Ellipse()
                        .fill(LinearGradient(colors: [Color(red: 0.45, green: 0.95, blue: 0.80).opacity(0.7),
                                                      Color(red: 0.22, green: 0.62, blue: 0.95).opacity(0.55)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: petal * 0.62, height: petal)
                        .offset(y: -petal * 0.5 * open)
                        .rotationEffect(.degrees(Double(index) * 360 / 7 + 25 * open))
                }
                Circle().fill(Color.white.opacity(0.85)).frame(width: side * 0.07)
            }
            .scaleEffect(0.7 + 0.3 * open)
            .frame(width: geometry.size.width, height: geometry.size.height)
            .animation(running && animated ? .easeInOut(duration: 0.9) : nil, value: open)
            .compositingGroup()
            .shadow(color: Color(red: 0.2, green: 0.7, blue: 0.7).opacity(0.3), radius: side * 0.06)
        }
    }
}
