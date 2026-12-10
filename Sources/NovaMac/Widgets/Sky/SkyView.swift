import SwiftUI

/// Sky for prayer, weather and standby: phase gradient, sun glow on its arc, moon with its real phase, stars at night.
struct SkyView: View {
    var phase: SkyPhase
    /// 0 at sunrise … 1 at sunset; nil while the sun is down.
    var sunProgress: Double?
    var moonPhase: Double
    /// Hides the moon and stars when clouds cover them.
    var clearSky = true
    /// Where the moon sits; callers move it clear of their own labels.
    var moonCenter = UnitPoint(x: 0.8, y: 0.24)
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let gate = AnimationGate(environment: ambient, reduceMotion: reduceMotion)
        ZStack {
            LinearGradient(colors: Self.colors(phase), startPoint: .top, endPoint: .bottom)
            if clearSky && starOpacity > 0 {
                if gate.allowed {
                    TimelineView(.animation(minimumInterval: 1 / 15)) { context in
                        let _ = RenderProbe.tick("sky.stars")
                        StarField(time: context.date.timeIntervalSinceReferenceDate, opacity: starOpacity)
                    }
                } else {
                    StarField(time: 0, opacity: starOpacity)
                }
            }
            GeometryReader { geometry in
                if let sunProgress {
                    let point = Self.arcPoint(sunProgress, in: geometry.size)
                    Circle()
                        .fill(RadialGradient(colors: [Color(red: 1, green: 0.93, blue: 0.7).opacity(0.95), Color(red: 1, green: 0.8, blue: 0.45).opacity(0.25), .clear],
                                             center: .center, startRadius: 0, endRadius: geometry.size.height * 0.32))
                        .frame(width: geometry.size.height * 0.64, height: geometry.size.height * 0.64)
                        .position(point)
                    Circle().fill(Color(red: 1, green: 0.96, blue: 0.82))
                        .frame(width: geometry.size.height * 0.11, height: geometry.size.height * 0.11)
                        .position(point)
                } else if clearSky, phase == .night || phase == .dusk || phase == .dawn {
                    MoonView(phase: moonPhase)
                        .frame(width: geometry.size.height * 0.14, height: geometry.size.height * 0.14)
                        .position(x: geometry.size.width * moonCenter.x, y: geometry.size.height * moonCenter.y)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var starOpacity: Double {
        switch phase {
        case .night: 1
        case .dusk: 0.45
        case .dawn: 0.3
        default: 0
        }
    }

    /// The sun rises bottom-left, peaks top-centre and sets bottom-right.
    nonisolated static func arcPoint(_ progress: Double, in size: CGSize) -> CGPoint {
        let clamped = min(1, max(0, progress))
        return CGPoint(x: size.width * (0.08 + 0.84 * clamped),
                       y: size.height * (0.72 - 0.56 * sin(clamped * .pi)))
    }

    static func colors(_ phase: SkyPhase) -> [Color] {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        switch phase {
        case .night: return [rgb(8, 12, 34), rgb(22, 32, 72)]
        case .dawn: return [rgb(40, 46, 104), rgb(196, 118, 140)]
        case .morning: return [rgb(70, 140, 216), rgb(240, 196, 160)]
        case .day: return [rgb(40, 120, 210), rgb(140, 196, 240)]
        case .golden: return [rgb(222, 146, 72), rgb(178, 86, 108)]
        case .sunset: return [rgb(238, 132, 74), rgb(100, 58, 120)]
        case .dusk: return [rgb(56, 42, 100), rgb(18, 26, 60)]
        }
    }
}

/// Deterministic star positions with a slow twinkle.
private struct StarField: View {
    var time: TimeInterval
    var opacity: Double
    var body: some View {
        Canvas { context, size in
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func next() -> Double {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Double(seed >> 33) / Double(UInt64(1) << 31)
            }
            let count = Int(min(90, size.width * size.height / 900))
            for index in 0..<count {
                let x = next() * size.width, y = next() * size.height * 0.7
                let radius = 0.5 + next() * 1.1
                let twinkle = 0.55 + 0.45 * sin(time * (0.6 + next()) + Double(index))
                let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(opacity * twinkle * (1 - y / size.height))))
            }
        }
    }
}

/// Moon disc lit according to its phase (0 new, 0.5 full).
struct MoonView: View {
    var phase: Double
    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.12)))
            let illumination = 1 - abs(phase - 0.5) * 2
            guard illumination > 0.02 else { return }
            // Lit part: a full disc masked by an offset dark disc; the offset shrinks as the moon fills.
            var lit = context
            lit.clip(to: Path(ellipseIn: rect))
            lit.fill(Path(ellipseIn: rect), with: .color(Color(red: 0.98, green: 0.95, blue: 0.84)))
            let offset = size.width * illumination * (phase < 0.5 ? -1 : 1)
            lit.blendMode = .destinationOut
            if illumination < 0.98 {
                lit.fill(Path(ellipseIn: rect.offsetBy(dx: offset, dy: 0)), with: .color(.black))
            }
        }
        .compositingGroup()
        .shadow(color: Color(red: 1, green: 0.95, blue: 0.8).opacity(0.5), radius: 8)
    }
}
