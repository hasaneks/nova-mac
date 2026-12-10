import SwiftUI

/// What one break session shows; times are absolute so every display counts down together.
struct RoutineSessionModel {
    enum Kind: Equatable { case eye, water, breathing, pomodoroBreak(PomodoroPhase) }
    var kind: Kind
    var start: Date
    var end: Date
    var inhaleSeconds: Double = 4
    var exhaleSeconds: Double = 6
    /// Breathing phases count from here so the session matches the routine's own cycle.
    var breathOrigin: Date
    var snoozeMinutes: Int = 5
    var restSeconds: Int = 20

    var routine: RoutineKind {
        switch kind { case .eye: .eye; case .water: .water; case .breathing: .breathing; case .pomodoroBreak: .pomodoro }
    }
    var tint: Color {
        switch kind {
        case .eye: Color(red: 0.42, green: 0.86, blue: 0.82)
        case .water: Color(red: 0.42, green: 0.70, blue: 1)
        case .breathing: Color(red: 0.50, green: 0.92, blue: 0.80)
        case .pomodoroBreak: Color(red: 1, green: 0.55, blue: 0.45)
        }
    }
    var symbol: String {
        switch kind { case .eye: "eye"; case .water: "drop.fill"; case .breathing: "wind"; case .pomodoroBreak: "cup.and.saucer.fill" }
    }
    func remaining(at date: Date) -> TimeInterval { max(0, end.timeIntervalSince(date)) }
    func progress(at date: Date) -> Double {
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return 1 }
        return min(1, max(0, date.timeIntervalSince(start) / total))
    }
    /// 0 fully exhaled ... 1 fully inhaled, eased like a natural breath.
    func breath(at date: Date) -> (value: Double, inhaling: Bool, phaseRemaining: Double) {
        let cycle = inhaleSeconds + exhaleSeconds
        let elapsed = max(0, date.timeIntervalSince(breathOrigin)).truncatingRemainder(dividingBy: cycle)
        if elapsed < inhaleSeconds {
            let t = elapsed / inhaleSeconds
            return ((1 - cos(.pi * t)) / 2, true, inhaleSeconds - elapsed)
        }
        let t = (elapsed - inhaleSeconds) / exhaleSeconds
        return ((1 + cos(.pi * t)) / 2, false, cycle - elapsed)
    }
}

struct RoutineSessionActions {
    var skip: () -> Void
    var snooze: (() -> Void)? = nil
    var acknowledge: (() -> Void)? = nil
}

private func clockText(_ seconds: TimeInterval) -> String {
    let value = Int(ceil(max(0, seconds)))
    return String(format: "%d:%02d", value / 60, value % 60)
}

/// Main-display content of a break session. The panel draws the blur; this view stays transparent.
struct RoutineSessionContent: View {
    var model: RoutineSessionModel
    var actions: RoutineSessionActions
    /// Gallery renders pass a fixed moment instead of a live timeline.
    var fixedDate: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let fixedDate {
            content(at: fixedDate)
        } else {
            TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 30)) { timeline in content(at: timeline.date) }
        }
    }

    private func content(at date: Date) -> some View {
        let motion = reduceMotion ? 0 : date.timeIntervalSince(model.start)
        return VStack(spacing: 0) {
            art(at: date, motion: motion).frame(width: 300, height: 300).accessibilityHidden(true)
            Spacer().frame(height: 34)
            Text(title(at: date))
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .contentTransition(.opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: title(at: date))
            Spacer().frame(height: 12)
            detail(at: date, motion: motion)
            Spacer().frame(height: 30)
            buttons
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: 520)
        .accessibilityElement(children: .contain)
    }

    private func title(at date: Date) -> String {
        switch model.kind {
        case .eye: L("routine.eyeRest")
        case .water: L("routine.waterReminder")
        case .breathing: L(model.breath(at: date).inhaling ? "routine.inhale" : "routine.exhale")
        case .pomodoroBreak(let phase): L("routine.phase.\(phase.rawValue)")
        }
    }

    @ViewBuilder private func art(at date: Date, motion: Double) -> some View {
        switch model.kind {
        case .eye:
            ZStack {
                SessionRing(progress: model.progress(at: date), tint: model.tint)
                FarHorizonArt(time: motion).clipShape(Circle()).padding(18)
            }
        case .water:
            ZStack {
                Circle().fill(model.tint.opacity(0.08)).padding(10)
                GlassArt(level: 0.12 + 0.72 * fillCurve(date.timeIntervalSince(model.start)), time: motion, tint: model.tint)
                    .frame(width: 150, height: 190)
            }
        case .breathing:
            let breath = reduceMotion ? 0.75 : model.breath(at: date).value
            ZStack {
                Circle().fill(model.tint.opacity(0.06 + 0.08 * breath)).scaleEffect(0.72 + 0.28 * breath)
                Circle().strokeBorder(model.tint.opacity(0.18), lineWidth: 1).scaleEffect(0.72 + 0.28 * breath)
                BloomArt(breath: breath, running: true).frame(width: 230, height: 230)
                    .transaction { $0.animation = nil }
            }
        case .pomodoroBreak:
            ZStack {
                SessionRing(progress: model.progress(at: date), tint: model.tint)
                VStack(spacing: 10) {
                    Image(systemName: model.symbol).font(.system(size: 34, weight: .medium)).foregroundStyle(model.tint)
                    Text(clockText(model.remaining(at: date)))
                        .font(.system(size: 56, weight: .light, design: .rounded)).monospacedDigit()
                }
            }
        }
    }

    /// Fills quickly at first, then settles, as when pouring.
    private func fillCurve(_ elapsed: TimeInterval) -> Double {
        if reduceMotion { return 1 }
        let t = min(1, max(0, elapsed / 7))
        return 1 - pow(1 - t, 3)
    }

    @ViewBuilder private func detail(at date: Date, motion: Double) -> some View {
        switch model.kind {
        case .eye:
            VStack(spacing: 18) {
                HStack(spacing: 10) {
                    LookingEye(time: motion).frame(width: 30, height: 18)
                    Text(L("routine.eyeCue"))
                }
                .font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Color.primary.opacity(0.07), in: Capsule())
                countdown(model.remaining(at: date), size: 44)
            }
        case .water:
            countdown(model.remaining(at: date), size: 17).foregroundStyle(.secondary)
        case .breathing:
            let breath = model.breath(at: date)
            HStack(spacing: 14) {
                Text("\(Int(ceil(breath.phaseRemaining)))")
                    .font(.system(size: 20, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(model.tint)
                    .frame(minWidth: 22)
                Capsule().fill(Color.primary.opacity(0.18)).frame(width: 1, height: 16)
                countdown(model.remaining(at: date), size: 17).foregroundStyle(.secondary)
            }
        case .pomodoroBreak:
            EmptyView()
        }
    }

    private func countdown(_ remaining: TimeInterval, size: CGFloat) -> some View {
        Text(clockText(remaining))
            .font(.system(size: size, weight: size > 30 ? .light : .medium, design: .rounded)).monospacedDigit()
            .accessibilityLabel(L("routine.duration"))
            .accessibilityValue(clockText(remaining))
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            switch model.kind {
            case .eye:
                SessionButton(title: L("routine.skip"), symbol: "forward.fill", action: actions.skip)
                    .keyboardShortcut(.cancelAction)
                if let snooze = actions.snooze {
                    SessionButton(title: "+\(model.snoozeMinutes) " + L("routine.minutes"), symbol: "clock.arrow.circlepath", action: snooze)
                        .accessibilityLabel(L("routine.snooze"))
                }
            case .water:
                if let acknowledge = actions.acknowledge {
                    SessionButton(title: L("routine.waterAcknowledge"), symbol: "checkmark", tint: model.tint, action: acknowledge)
                        .keyboardShortcut(.defaultAction)
                }
                if let snooze = actions.snooze {
                    SessionButton(title: L("routine.snooze"), symbol: "clock.arrow.circlepath", action: snooze)
                }
                // Esc closes like every other session: no snooze, no acknowledgement; the normal interval is already armed.
                SessionButton(title: L("routine.dismiss"), symbol: "xmark", action: actions.skip)
                    .keyboardShortcut(.cancelAction)
            case .breathing, .pomodoroBreak:
                SessionButton(title: L("routine.skip"), symbol: "forward.fill", action: actions.skip)
                    .keyboardShortcut(.cancelAction)
            }
        }
    }
}

/// Other displays only dim and blur; a small countdown keeps them in step with the main one.
struct RoutineSessionSecondary: View {
    var model: RoutineSessionModel
    var fixedDate: Date?
    var body: some View {
        if let fixedDate { pill(fixedDate) }
        else { TimelineView(.periodic(from: model.start, by: 1)) { timeline in pill(timeline.date) } }
    }
    private func pill(_ date: Date) -> some View {
        HStack(spacing: 8) {
            Image(systemName: model.symbol).foregroundStyle(model.tint)
            Text(clockText(model.remaining(at: date))).monospacedDigit()
        }
        .font(.system(size: 17, weight: .medium, design: .rounded))
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(Color.primary.opacity(0.08), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

private struct SessionButton: View {
    var title: String
    var symbol: String
    var tint: Color?
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .padding(.horizontal, 22).padding(.vertical, 12)
                .foregroundStyle(tint == nil ? Color.primary : Color.black.opacity(0.82))
                .background {
                    Capsule().fill(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(Color.primary.opacity(hovering ? 0.16 : 0.10)))
                }
                .overlay(Capsule().strokeBorder(Color.primary.opacity(tint == nil ? 0.12 : 0), lineWidth: 0.75))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}

/// Progress ring around the session art.
private struct SessionRing: View {
    var progress: Double
    var tint: Color
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.09), lineWidth: 5)
            Circle().trim(from: 0, to: max(0.001, 1 - progress))
                .stroke(AngularGradient(colors: [tint.opacity(0.55), tint], center: .center),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(2.5)
    }
}

/// A far landscape at dusk; distant ridges drift slowly so the gaze rests on the horizon.
private struct FarHorizonArt: View {
    var time: Double
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                LinearGradient(stops: [
                    .init(color: Color(red: 0.10, green: 0.13, blue: 0.29), location: 0),
                    .init(color: Color(red: 0.25, green: 0.38, blue: 0.56), location: 0.45),
                    .init(color: Color(red: 0.93, green: 0.72, blue: 0.58), location: 0.66),
                    .init(color: Color(red: 0.98, green: 0.86, blue: 0.70), location: 0.72)
                ], startPoint: .top, endPoint: .bottom)
                Circle().fill(RadialGradient(colors: [Color.white.opacity(0.95), Color(red: 1, green: 0.85, blue: 0.62).opacity(0.0)],
                                             center: .center, startRadius: 0, endRadius: size.width * 0.16))
                    .frame(width: size.width * 0.32, height: size.width * 0.32)
                    .position(x: size.width * 0.62, y: size.height * (0.6 - 0.012 * sin(time * 0.15)))
                Ridge(base: 0.66, height: 0.07, frequency: 1.6, phase: time * 0.03)
                    .fill(Color(red: 0.55, green: 0.60, blue: 0.72).opacity(0.85))
                Ridge(base: 0.73, height: 0.09, frequency: 2.3, phase: 1.4 + time * 0.06)
                    .fill(Color(red: 0.30, green: 0.38, blue: 0.52))
                Ridge(base: 0.83, height: 0.08, frequency: 3.1, phase: 2.9 + time * 0.11)
                    .fill(Color(red: 0.12, green: 0.19, blue: 0.27))
                Ridge(base: 0.93, height: 0.05, frequency: 4.2, phase: 0.6 + time * 0.18)
                    .fill(Color(red: 0.05, green: 0.09, blue: 0.13))
            }
        }
    }
}

/// A ridge line built from two sines; `base` and `height` are shares of the view height.
private struct Ridge: Shape {
    var base: Double
    var height: Double
    var frequency: Double
    var phase: Double
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        let steps = 60
        for step in 0...steps {
            let t = Double(step) / Double(steps)
            let wave = 0.6 * sin(t * .pi * frequency + phase) + 0.4 * sin(t * .pi * frequency * 2.3 + phase * 1.7)
            path.addLine(to: CGPoint(x: rect.minX + rect.width * t, y: rect.height * (base - height * (0.5 + 0.5 * wave))))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// A small eye whose gaze drifts slowly between near and far.
private struct LookingEye: View {
    var time: Double
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                EyeShape().fill(Color.primary.opacity(0.9))
                Circle().fill(Color(red: 0.05, green: 0.45, blue: 0.5))
                    .frame(width: size.height * 0.62)
                    .offset(x: size.width * 0.16 * sin(time * 0.6))
                    .clipShape(EyeShape())
            }
        }
    }
}

/// A clear glass filling with water; the surface keeps a slow wave.
private struct GlassArt: View {
    var level: Double
    var time: Double
    var tint: Color
    var body: some View {
        GeometryReader { geometry in
            let side = geometry.size
            ZStack {
                GlassShape().fill(Color.primary.opacity(0.05))
                WaveShape(level: level, phase: time * 1.4, amplitude: 0.022)
                    .fill(tint.opacity(0.45))
                    .clipShape(GlassShape())
                WaveShape(level: level - 0.015, phase: time * 1.9 + 1.7, amplitude: 0.018)
                    .fill(LinearGradient(colors: [tint, Color(red: 0.16, green: 0.42, blue: 0.92)], startPoint: .top, endPoint: .bottom))
                    .clipShape(GlassShape())
                ForEach(0..<5, id: \.self) { index in
                    let seed = Double(index) * 1.93
                    let rise = (time * (0.08 + 0.02 * Double(index)) + seed).truncatingRemainder(dividingBy: 1)
                    Circle().fill(Color.white.opacity(0.35 * (1 - rise)))
                        .frame(width: 4 + Double(index % 3) * 2)
                        .position(x: side.width * (0.3 + 0.1 * Double(index)),
                                  y: side.height * (0.95 - rise * level * 0.9))
                }
                .clipShape(GlassShape())
                GlassShape().stroke(Color.primary.opacity(0.45), lineWidth: 2.5)
                Capsule().fill(Color.white.opacity(0.3))
                    .frame(width: side.width * 0.045, height: side.height * 0.34)
                    .position(x: side.width * 0.22, y: side.height * 0.66)
            }
        }
    }
}

/// A tumbler: wide rim, slightly narrower rounded base.
private struct GlassShape: Shape {
    func path(in rect: CGRect) -> Path {
        let inset = rect.width * 0.1, radius = rect.width * 0.08
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - inset - radius, y: rect.maxY), control: CGPoint(x: rect.maxX - inset, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + inset + radius, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + inset, y: rect.maxY - radius), control: CGPoint(x: rect.minX + inset, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
