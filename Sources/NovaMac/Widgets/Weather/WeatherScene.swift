import SwiftUI

/// Animated background for one weather condition over the location's real sky.
/// Purely visual: it draws the condition it is given and never fetches or invents weather.
struct WeatherScene: View {
    var kind: WeatherSceneKind
    var phase: SkyPhase
    /// 0 at sunrise … 1 at sunset; nil while the sun is down.
    var sunProgress: Double?
    var moonPhase: Double
    var animationsEnabled: Bool
    /// Renders a still frame at this instant (gallery and snapshots).
    var fixedDate: Date? = nil
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(kind: WeatherSceneKind, phase: SkyPhase, sunProgress: Double?, moonPhase: Double,
         animationsEnabled: Bool, fixedDate: Date? = nil) {
        self.kind = kind; self.phase = phase; self.sunProgress = sunProgress
        self.moonPhase = moonPhase; self.animationsEnabled = animationsEnabled; self.fixedDate = fixedDate
    }

    init(snapshot: WeatherSnapshot, now: Date, animationsEnabled: Bool, fixedDate: Date? = nil) {
        let phase = snapshot.skyPhase(at: now)
        let progress = snapshot.sunTimes(around: now).flatMap { SkyPhase.sunProgress(now, times: $0) }
            ?? (snapshot.isDaytime(at: now) && phase != .night ? 0.7 : nil)
        self.init(kind: WeatherSceneKind(condition: snapshot.condition), phase: phase, sunProgress: progress,
                  moonPhase: SkyPhase.moonPhase(at: now), animationsEnabled: animationsEnabled, fixedDate: fixedDate)
    }

    private var night: Bool { phase == .night || phase == .dusk || (phase == .dawn && sunProgress == nil) }

    var body: some View {
        let animating = fixedDate == nil && animationsEnabled
            && AnimationGate(environment: ambient, reduceMotion: reduceMotion).allowed
        ZStack {
            SkyView(phase: phase, sunProgress: kind.clearSky ? sunProgress : nil, moonPhase: moonPhase, clearSky: kind.clearSky)
                .environment(\.ambientAnimation, animating)
            if let tint = WeatherScenePalette.overcast(kind, night: night) {
                LinearGradient(colors: tint, startPoint: .top, endPoint: .bottom)
            }
            if animating {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let _ = RenderProbe.tick("weather.scene")
                    effects(time: timeline.date.timeIntervalSinceReferenceDate, live: true)
                }
            } else {
                effects(time: (fixedDate ?? Self.restingDate).timeIntervalSinceReferenceDate, live: false)
            }
            // Keeps light text legible over bright skies and snow.
            LinearGradient(colors: [.black.opacity(kind == .snow || kind == .fog ? 0.24 : 0.16), .clear, .black.opacity(0.22)], startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let restingDate = Date(timeIntervalSinceReferenceDate: 812_345_678)

    private func effects(time: Double, live: Bool) -> some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            guard size.width > 1, size.height > 1 else { return }
            let painter = WeatherScenePainter(kind: kind, night: night, sunProgress: sunProgress, time: time, size: size, live: live)
            painter.draw(in: &context)
        }
    }
}

/// Sky tints laid over the phase gradient; clear skies keep the phase colors untouched.
enum WeatherScenePalette {
    static func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Color {
        Color(red: r / 255, green: g / 255, blue: b / 255).opacity(a)
    }

    static func overcast(_ kind: WeatherSceneKind, night: Bool) -> [Color]? {
        switch (kind, night) {
        case (.clear, _), (.partlyCloudy, _): nil
        case (.cloudy, false): [rgb(118, 134, 156, 0.92), rgb(86, 100, 120, 0.92)]
        case (.cloudy, true): [rgb(30, 36, 50, 0.9), rgb(18, 22, 32, 0.9)]
        case (.fog, false): [rgb(150, 160, 172, 0.94), rgb(118, 128, 142, 0.94)]
        case (.fog, true): [rgb(44, 50, 62, 0.92), rgb(26, 30, 40, 0.92)]
        case (.drizzle, false), (.rain, false): [rgb(84, 100, 124, 0.94), rgb(52, 64, 82, 0.94)]
        case (.drizzle, true), (.rain, true): [rgb(22, 28, 40, 0.94), rgb(12, 16, 24, 0.94)]
        case (.heavyRain, false), (.thunderstorm, false): [rgb(54, 60, 78, 0.96), rgb(28, 32, 44, 0.96)]
        case (.heavyRain, true), (.thunderstorm, true): [rgb(16, 18, 28, 0.96), rgb(8, 9, 14, 0.96)]
        case (.snow, false): [rgb(128, 146, 170, 0.92), rgb(92, 110, 136, 0.92)]
        case (.snow, true): [rgb(34, 42, 60, 0.92), rgb(20, 26, 40, 0.92)]
        }
    }

    /// Calm two-stop gradient for the still styles (card, minimal, weekly).
    static func calm(_ kind: WeatherSceneKind, phase: SkyPhase) -> [Color] {
        let night = phase == .night || phase == .dusk
        switch kind {
        case .clear, .partlyCloudy:
            switch phase {
            case .night, .dusk: return [rgb(16, 24, 56), rgb(36, 50, 96)]
            case .dawn: return [rgb(56, 70, 128), rgb(176, 122, 150)]
            case .golden, .sunset: return [rgb(70, 112, 182), rgb(214, 146, 112)]
            default: return kind == .clear ? [rgb(38, 116, 206), rgb(104, 170, 232)] : [rgb(66, 128, 196), rgb(124, 168, 212)]
            }
        case .cloudy, .fog:
            return night ? [rgb(34, 40, 54), rgb(56, 64, 80)] : [rgb(100, 118, 142), rgb(140, 156, 176)]
        case .drizzle, .rain:
            return night ? [rgb(24, 30, 44), rgb(44, 54, 70)] : [rgb(70, 88, 114), rgb(108, 124, 146)]
        case .heavyRain, .thunderstorm:
            return night ? [rgb(16, 18, 28), rgb(36, 40, 54)] : [rgb(46, 54, 72), rgb(82, 90, 110)]
        case .snow:
            return night ? [rgb(30, 40, 62), rgb(58, 70, 96)] : [rgb(108, 132, 166), rgb(160, 178, 202)]
        }
    }
}

/// Cloud silhouettes in unit space (width 1, height ≈ 0.5): overlapping puffs on a flat base.
private enum CloudShapes {
    static let all: [Path] = [
        shape([(0.02, 0.24, 0.26), (0.20, 0.08, 0.36), (0.48, 0.02, 0.34), (0.70, 0.16, 0.28)]),
        shape([(0.00, 0.20, 0.30), (0.24, 0.04, 0.40), (0.56, 0.12, 0.30), (0.76, 0.22, 0.24)]),
        shape([(0.04, 0.18, 0.24), (0.22, 0.00, 0.32), (0.44, 0.06, 0.30), (0.62, 0.10, 0.26), (0.80, 0.24, 0.20)])
    ]
    private static func shape(_ puffs: [(Double, Double, Double)]) -> Path {
        var path = Path()
        for (x, y, d) in puffs { path.addEllipse(in: CGRect(x: x, y: y, width: d, height: d)) }
        path.addRoundedRect(in: CGRect(x: 0.06, y: 0.26, width: 0.88, height: 0.2), cornerSize: CGSize(width: 0.1, height: 0.1))
        return path
    }
}

/// Stateless frame painter: every particle comes from a fixed index-based seed, so nothing is allocated or
/// remembered between frames beyond the per-layer paths.
private struct WeatherScenePainter {
    let kind: WeatherSceneKind
    let night: Bool
    let sunProgress: Double?
    let time: Double
    let size: CGSize
    let live: Bool

    private var scale: Double { max(0.6, size.height / 200) }
    private var area: Double { max(0.35, size.width * size.height / (340 * 200)) }

    func draw(in context: inout GraphicsContext) {
        switch kind {
        case .clear:
            if let sunProgress { sunRays(&context, progress: sunProgress) } else { moonGlow(&context) }
        case .partlyCloudy:
            clouds(&context, layers: [(4, 0.34, 0.06, 0.32, 0.5, 3.2, 2.2), (3, 0.52, 0.16, 0.44, 0.72, 1.8, 4.0), (2, 0.7, 0.3, 0.5, 0.72, 1.4, 6.5)])
        case .cloudy:
            clouds(&context, layers: [(5, 0.6, -0.04, 0.2, 0.55, 4, 1.6), (5, 0.7, 0.08, 0.36, 0.7, 2.4, 3.0), (4, 0.9, 0.28, 0.6, 0.85, 1.4, 5.0)])
        case .fog:
            clouds(&context, layers: [(4, 0.7, -0.06, 0.16, 0.4, 5, 1.4)])
            fog(&context)
        case .drizzle:
            clouds(&context, layers: [(5, 0.66, -0.08, 0.14, 0.6, 3, 2.0), (4, 0.8, 0.02, 0.26, 0.7, 1.6, 3.4)])
            rain(&context, density: 0.45, speed: 0.75, length: 0.6, splashes: false)
        case .rain:
            clouds(&context, layers: [(5, 0.66, -0.1, 0.12, 0.7, 3, 2.4), (4, 0.84, 0.0, 0.24, 0.8, 1.6, 4.0)])
            rain(&context, density: 1, speed: 1, length: 1, splashes: true)
        case .heavyRain, .thunderstorm:
            if kind == .thunderstorm { lightning(&context) }
            clouds(&context, layers: [(6, 0.7, -0.12, 0.1, 0.8, 3, 3.0), (5, 0.9, -0.02, 0.22, 0.9, 1.6, 5.0)])
            rain(&context, density: 1.9, speed: 1.2, length: 1.15, splashes: true)
        case .snow:
            clouds(&context, layers: [(5, 0.66, -0.1, 0.12, 0.6, 3, 1.4), (4, 0.84, 0.0, 0.22, 0.7, 1.8, 2.4)])
            snow(&context)
        }
    }

    // MARK: Sun and moon

    private func sunRays(_ context: inout GraphicsContext, progress: Double) {
        let center = SkyView.arcPoint(progress, in: size)
        let reach = max(size.width, size.height) * 1.1
        let pulse = 0.85 + 0.15 * sin(time * 0.6)
        var layer = context
        layer.blendMode = .plusLighter
        let glow = size.height * 0.75
        layer.fill(Path(ellipseIn: CGRect(x: center.x - glow, y: center.y - glow, width: glow * 2, height: glow * 2)),
                   with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.92, blue: 0.7).opacity(0.32 * pulse), .clear]),
                                         center: center, startRadius: 0, endRadius: glow))
        let rays = 16
        let rotation = time * 0.025
        var path = Path()
        for index in 0..<rays {
            let angle = rotation + Double(index) / Double(rays) * 2 * .pi
            let spread = (index.isMultiple(of: 2) ? 0.05 : 0.028)
            let length = reach * (index.isMultiple(of: 2) ? 1 : 0.7)
            path.move(to: center)
            path.addLine(to: CGPoint(x: center.x + cos(angle - spread) * length, y: center.y + sin(angle - spread) * length))
            path.addLine(to: CGPoint(x: center.x + cos(angle + spread) * length, y: center.y + sin(angle + spread) * length))
            path.closeSubpath()
        }
        layer.fill(path, with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.95, blue: 0.8).opacity(0.3 * pulse), .clear]),
                                               center: center, startRadius: size.height * 0.04, endRadius: reach * 0.75))
    }

    private func moonGlow(_ context: inout GraphicsContext) {
        let center = CGPoint(x: size.width * 0.8, y: size.height * 0.24)
        let radius = size.height * 0.42
        var layer = context
        layer.blendMode = .plusLighter
        layer.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                   with: .radialGradient(Gradient(colors: [Color(red: 0.75, green: 0.8, blue: 1).opacity(0.16 + 0.03 * sin(time * 0.4)), .clear]),
                                         center: center, startRadius: 0, endRadius: radius))
    }

    // MARK: Clouds

    /// Each layer: (count, width as fraction of card, top y, bottom y, opacity, blur, drift points per second).
    private func clouds(_ context: inout GraphicsContext, layers: [(Int, Double, Double, Double, Double, Double, Double)]) {
        let dark = kind == .heavyRain || kind == .thunderstorm
        let grey = kind != .partlyCloudy
        let top: Color, bottom: Color
        switch (night, dark, grey) {
        case (false, false, false): (top, bottom) = (.white, Color(red: 0.86, green: 0.9, blue: 0.96))
        case (false, false, true): (top, bottom) = (Color(red: 0.86, green: 0.89, blue: 0.93), Color(red: 0.64, green: 0.69, blue: 0.76))
        case (false, true, _): (top, bottom) = (Color(red: 0.5, green: 0.53, blue: 0.6), Color(red: 0.26, green: 0.28, blue: 0.34))
        case (true, false, _): (top, bottom) = (Color(red: 0.42, green: 0.46, blue: 0.56), Color(red: 0.2, green: 0.23, blue: 0.3))
        case (true, true, _): (top, bottom) = (Color(red: 0.24, green: 0.26, blue: 0.32), Color(red: 0.1, green: 0.11, blue: 0.15))
        }
        let shading = GraphicsContext.Shading.linearGradient(Gradient(colors: [top, bottom]), startPoint: CGPoint(x: 0, y: 0.02), endPoint: CGPoint(x: 0, y: 0.48))
        for (depth, layer) in layers.enumerated() {
            let (count, widthFraction, topY, bottomY, opacity, blur, drift) = layer
            context.drawLayer { canvas in
                if blur > 0 { canvas.addFilter(.blur(radius: blur * scale)) }
                canvas.opacity = opacity
                for index in 0..<count {
                    let salt = depth * 97 + index
                    let width = size.width * widthFraction * (0.8 + 0.4 * seed(salt, 3))
                    let span = size.width + width
                    let start = seed(salt, 5) * span + Double(index) * span / Double(max(1, count))
                    let x = wrapped(start + time * drift * scale, span) - width
                    let y = size.height * (topY + (bottomY - topY) * seed(salt, 7))
                    var cloud = canvas
                    cloud.translateBy(x: x, y: y)
                    cloud.scaleBy(x: width, y: width)
                    cloud.fill(CloudShapes.all[salt % CloudShapes.all.count], with: shading)
                }
            }
        }
    }

    // MARK: Rain

    private func rain(_ context: inout GraphicsContext, density: Double, speed: Double, length: Double, splashes: Bool) {
        // (count, fall speed, streak length, line width, opacity) from far to near.
        let layers: [(Double, Double, Double, Double, Double)] = [(46, 360, 9, 0.6, 0.28), (30, 520, 14, 0.9, 0.42), (14, 720, 22, 1.3, 0.6)]
        let slant = 0.2
        for (depth, layer) in layers.enumerated() {
            let count = Int(layer.0 * density * area)
            let fall = layer.1 * speed * scale, streak = layer.2 * length * scale
            var path = Path()
            for index in 0..<count {
                let salt = depth * 1013 + index
                let travel = size.height + streak
                let y = wrapped(seed(salt, 11) * travel + time * fall * (0.9 + 0.2 * seed(salt, 13)), travel) - streak
                let x = wrapped(seed(salt, 17) * (size.width + 40) - y * slant, size.width + 40) - 20
                path.move(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x - streak * slant, y: y + streak))
            }
            let color = night ? Color(red: 0.7, green: 0.78, blue: 0.95) : Color(red: 0.86, green: 0.92, blue: 1)
            context.stroke(path, with: .color(color.opacity(layer.4)), style: StrokeStyle(lineWidth: layer.3 * scale, lineCap: .round))
        }
        guard splashes else { return }
        var splash = Path()
        let spots = Int(16 * density * min(2, area))
        for index in 0..<spots {
            let period = 0.55 + seed(index, 23) * 0.6
            let cycle = (time + seed(index, 29) * period) / period
            let life = cycle - cycle.rounded(.down)
            guard life < 0.3 else { continue }
            let generation = Int(cycle.rounded(.down)) & 0xFFFF
            let x = seed(index &* 31 &+ generation, 37) * size.width
            let y = size.height - (2 + seed(index, 41) * 8) * scale
            let grow = life / 0.3
            let spread = (2 + 4 * grow) * scale, rise = (1 + 4 * sin(grow * .pi)) * scale
            splash.move(to: CGPoint(x: x - 1, y: y)); splash.addLine(to: CGPoint(x: x - spread, y: y - rise))
            splash.move(to: CGPoint(x: x + 1, y: y)); splash.addLine(to: CGPoint(x: x + spread, y: y - rise))
            splash.addEllipse(in: CGRect(x: x - spread * 1.2, y: y - 0.6, width: spread * 2.4, height: 1.2 * scale))
        }
        context.stroke(splash, with: .color(.white.opacity(0.42)), lineWidth: 0.7 * scale)
    }

    // MARK: Lightning

    private func lightning(_ context: inout GraphicsContext) {
        guard live else { return }
        let period = 7.0
        let index = Int((time / period).rounded(.down))
        let offset = seed(index & 0xFFFF, 43) * 4
        let elapsed = time - Double(index) * period - offset
        guard elapsed >= 0, elapsed < 0.6 else { return }
        let intensity = max(0, 1 - elapsed / 0.12) + 0.7 * max(0, 1 - abs(elapsed - 0.24) / 0.1)
        guard intensity > 0.01 else { return }
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.85, green: 0.88, blue: 1).opacity(0.28 * min(1, intensity))))
        guard seed(index & 0xFFFF, 47) > 0.35 else { return }
        var bolt = Path()
        var point = CGPoint(x: size.width * (0.2 + 0.6 * seed(index & 0xFFFF, 53)), y: 0)
        bolt.move(to: point)
        let steps = 9
        for step in 1...steps {
            let jitter = (seed(index & 0xFFFF &+ step &* 7, 59) - 0.5) * 24 * scale
            point = CGPoint(x: point.x + jitter, y: size.height * 0.68 * Double(step) / Double(steps))
            bolt.addLine(to: point)
        }
        var glow = context
        glow.addFilter(.blur(radius: 4 * scale))
        glow.stroke(bolt, with: .color(Color(red: 0.75, green: 0.8, blue: 1).opacity(0.8 * min(1, intensity))), lineWidth: 4 * scale)
        context.stroke(bolt, with: .color(.white.opacity(min(1, intensity))), style: StrokeStyle(lineWidth: 1.4 * scale, lineJoin: .round))
    }

    // MARK: Snow

    private func snow(_ context: inout GraphicsContext) {
        // (count, fall speed, radius range, opacity, blur) from far to near.
        let layers: [(Double, Double, ClosedRange<Double>, Double, Double)] = [(44, 12, 0.7...1.3, 0.5, 0), (26, 20, 1.3...2.1, 0.75, 0), (12, 32, 2.2...3.4, 0.9, 1.1)]
        for (depth, layer) in layers.enumerated() {
            let count = Int(layer.0 * area)
            let fall = layer.1 * scale
            context.drawLayer { canvas in
                if layer.4 > 0 { canvas.addFilter(.blur(radius: layer.4 * scale)) }
                var path = Path()
                for index in 0..<count {
                    let salt = depth * 2003 + index
                    let radius = (layer.2.lowerBound + (layer.2.upperBound - layer.2.lowerBound) * seed(salt, 61)) * scale
                    let travel = size.height + radius * 4
                    let y = wrapped(seed(salt, 67) * travel + time * fall * (0.8 + 0.4 * seed(salt, 71)), travel) - radius * 2
                    let sway = sin(time * (0.5 + seed(salt, 73) * 0.7) + seed(salt, 79) * 6.28) * (4 + 6 * seed(salt, 83)) * scale
                    let x = wrapped(seed(salt, 89) * size.width + sway + time * 3 * scale, size.width)
                    path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                }
                canvas.fill(path, with: .color(.white.opacity(layer.3)))
            }
        }
    }

    // MARK: Fog

    private func fog(_ context: inout GraphicsContext) {
        let tone = night ? Color(red: 0.62, green: 0.66, blue: 0.74) : Color(red: 0.94, green: 0.95, blue: 0.97)
        let bands = 6
        for band in 0..<bands {
            let y = size.height * (0.22 + 0.76 * Double(band) / Double(bands - 1))
            let thickness = size.height * (0.16 + 0.1 * seed(band, 97))
            let direction: Double = band.isMultiple(of: 2) ? 1 : -1
            let drift = time * (3 + 5 * seed(band, 101)) * direction * scale
            let opacity = 0.18 + 0.2 * Double(band) / Double(bands)
            for puff in 0..<3 {
                let width = size.width * (0.7 + 0.4 * seed(band * 3 + puff, 103))
                let span = size.width + width
                let x = wrapped(seed(band * 3 + puff, 107) * span + Double(puff) * span / 3 + drift, span) - width / 2
                var blob = context
                blob.translateBy(x: x, y: y)
                blob.scaleBy(x: width / thickness, y: 1)
                let radius = thickness / 2
                blob.fill(Path(ellipseIn: CGRect(x: -radius, y: -radius, width: thickness, height: thickness)),
                          with: .radialGradient(Gradient(colors: [tone.opacity(opacity), tone.opacity(opacity * 0.5), .clear]),
                                                center: .zero, startRadius: 0, endRadius: radius))
            }
        }
        context.fill(Path(CGRect(x: 0, y: size.height * 0.55, width: size.width, height: size.height * 0.45)),
                     with: .linearGradient(Gradient(colors: [.clear, tone.opacity(0.32)]),
                                           startPoint: CGPoint(x: 0, y: size.height * 0.55), endPoint: CGPoint(x: 0, y: size.height)))
    }

    // MARK: Helpers

    private func seed(_ index: Int, _ salt: Int) -> Double {
        var value = UInt64(truncatingIfNeeded: index) &* 0x9E3779B97F4A7C15 &+ UInt64(truncatingIfNeeded: salt) &* 0xBF58476D1CE4E5B9
        value ^= value >> 31
        value = value &* 0x94D049BB133111EB
        value ^= value >> 29
        return Double(value >> 11) / Double(UInt64(1) << 53)
    }

    private func wrapped(_ value: Double, _ modulus: Double) -> Double {
        guard modulus > 0 else { return 0 }
        let remainder = value.truncatingRemainder(dividingBy: modulus)
        return remainder < 0 ? remainder + modulus : remainder
    }
}
