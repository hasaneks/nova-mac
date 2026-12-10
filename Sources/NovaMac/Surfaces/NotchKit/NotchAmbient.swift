import AppKit
import SwiftUI

/// The content-aware glow under the open panel and the peek row: two or three soft light pools
/// in the content's own colors. Value type, so a change of content (tab, track, artwork, sky phase)
/// is one comparison and one cross-fade, never a per-frame recomputation.
struct NotchAmbient: Hashable {
    /// Lead color first; the glow places it bottom-leading, the second bottom-trailing.
    var colors: [Color]
    /// Peak opacity of the lead pool; the others scale from it.
    var strength: Double = 0.3

    init(_ colors: [Color], strength: Double = 0.3) {
        self.colors = colors.isEmpty ? [Color(red: 0.77, green: 0.71, blue: 1)] : colors
        self.strength = strength
    }

    var lead: Color { colors[0] }
    var second: Color { colors.count > 1 ? colors[1] : colors[0] }
    var third: Color { colors.count > 2 ? colors[2] : lead }
}

/// What glows for each piece of notch content. Every color comes from provider-confirmed state
/// that is already on screen; private mode never derives a color from the artwork.
@MainActor enum NotchAmbientSource {
    static let claude = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
    static let claudeLight = Color(red: 0xF0 / 255, green: 0xA4 / 255, blue: 0x82 / 255)
    static let codex = Color(red: 0.46, green: 0.62, blue: 1)
    static let codexLight = Color(red: 0.84, green: 0.9, blue: 1)
    static let charging = Color(red: 0.36, green: 0.86, blue: 0.48)
    static let device = Color(red: 0.36, green: 0.6, blue: 1)

    static func provider(_ provider: AgentProviderKind) -> [Color] {
        switch provider {
        case .claude: [claude, claudeLight]
        case .codex, .cursor: [codex, codexLight]
        case .antigravity: [Color(red: 0.36, green: 0.52, blue: 0.98), Color(red: 0.7, green: 0.8, blue: 1)]
        }
    }

    private static func accent(_ store: AppStore) -> Color { store.sceneAppearance.accent.color }

    /// The open panel on `tab`.
    static func panel(_ tab: NotchTab, store: AppStore, isPrivate: Bool, enabled: [NotchContent]) -> NotchAmbient {
        switch tab {
        case .overview: overview(store, isPrivate: isPrivate, enabled: enabled)
        case .module(let module): self.module(module, store: store, isPrivate: isPrivate)
        }
    }

    static func module(_ module: NotchContent, store: AppStore, isPrivate: Bool) -> NotchAmbient {
        switch module {
        case .music: return music(store, isPrivate: isPrivate) ?? NotchAmbient([accent(store)], strength: 0.18)
        case .prayer: return prayer(store)
        case .ai: return ai(store)
        case .routines:
            if let routine = NotchLive.featuredRoutine(store) {
                return NotchAmbient([routine.color, accent(store)], strength: routine.running ? 0.3 : 0.22)
            }
            return NotchAmbient([accent(store)], strength: 0.2)
        case .health:
            // Nothing configured is not "healthy": a neutral glow until a service reports.
            guard store.document.healthEndpoints.contains(where: \.enabled) else { return NotchAmbient([accent(store)], strength: 0.16) }
            return NotchLive.healthDown(store)
                ? NotchAmbient([NotchLive.alertRed, NotchLive.awaitingYellow], strength: 0.28)
                : NotchAmbient([NotchSystemModule.cpuColor, accent(store)], strength: 0.2)
        case .system: return NotchAmbient([accent(store), NotchSystemModule.memoryColor], strength: 0.24)
        case .audio: return NotchAmbient([accent(store), NotchSystemModule.memoryColor], strength: 0.24)
        case .calendar:
            let event = isPrivate ? nil : CalendarProvider.shared.events.first.map { Color(nsColor: $0.color) }
            return NotchAmbient([event ?? accent(store), accent(store)], strength: 0.22)
        case .shelf, .clock, .clipboard, .revenue, .home, .todo, .automatic: return NotchAmbient([accent(store)], strength: 0.2)
        }
    }

    /// The featured content blended: playing music leads, then a running routine or the sky.
    static func overview(_ store: AppStore, isPrivate: Bool, enabled: [NotchContent]) -> NotchAmbient {
        var colors: [Color] = []
        if enabled.contains(.music), let music = music(store, isPrivate: isPrivate) { colors += music.colors.prefix(2) }
        if enabled.contains(.routines), let routine = NotchLive.activeRoutine(store) { colors.append(routine.color) }
        if enabled.contains(.prayer) { colors.append(PrayerSky(store: store).tint[0]) }
        colors.append(accent(store))
        return NotchAmbient(Array(colors.prefix(3)), strength: 0.26)
    }

    static func music(_ store: AppStore, isPrivate: Bool) -> NotchAmbient? {
        guard store.music.status == .ready, store.music.snapshot != nil else { return nil }
        let palette = ArtworkTint.palette(for: isPrivate ? nil : store.music.artworkImage)
        return NotchAmbient([palette.dominant, palette.secondary], strength: 0.32)
    }

    static func prayer(_ store: AppStore) -> NotchAmbient {
        NotchAmbient(PrayerSky(store: store).tint, strength: 0.28)
    }

    static func ai(_ store: AppStore) -> NotchAmbient {
        guard let lead = NotchLive.agentSessions(store).first else { return NotchAmbient(provider(.claude), strength: 0.2) }
        return NotchAmbient(provider(lead.provider), strength: 0.28)
    }

    /// The peek row: the moment's own color, else the live activity's.
    static func peek(store: AppStore, activity: NotchCompactActivity, isPrivate: Bool, notice: Bool,
                     pausedMusic: Bool) -> NotchAmbient? {
        if notice, let moment = store.moments.current {
            switch moment.kind {
            case .hud: return nil
            case .music: return music(store, isPrivate: isPrivate)
            case .ai:
                let provider = store.notchNoticeImage.flatMap(AgentStyle.provider(mark:)) ?? .claude
                return NotchAmbient(self.provider(provider), strength: 0.3)
            case .device:
                if moment.isCharging { return NotchAmbient([charging, charging], strength: 0.3) }
                switch moment.tone {
                case .caution: return NotchAmbient([NotchLive.awaitingYellow, charging], strength: 0.26)
                case .warning: return NotchAmbient([NotchLive.alertRed, device], strength: 0.26)
                default: return NotchAmbient([device, Color(red: 0.55, green: 0.8, blue: 1)], strength: 0.28)
                }
            case .health: return NotchAmbient([NotchLive.alertRed, NotchLive.alertRed], strength: 0.26)
            case .routine:
                let color = NotchLive.activeRoutine(store)?.color ?? accent(store)
                return NotchAmbient([color, color], strength: 0.26)
            case .general:
                if moment.symbol.hasPrefix("moon") { return prayer(store) }
                return NotchAmbient([accent(store)], strength: 0.24)
            }
        }
        switch activity.primary {
        case .music: return music(store, isPrivate: isPrivate)
        case .routine:
            return NotchLive.activeRoutine(store).map { NotchAmbient([$0.color, $0.color], strength: 0.26) }
        case .health: return NotchAmbient([NotchLive.alertRed, NotchLive.alertRed], strength: 0.26)
        case .agent:
            let lead = NotchLive.agentSessions(store).first?.provider ?? .claude
            return NotchAmbient(provider(lead), strength: 0.28)
        case .keepAwake:
            if pausedMusic { return music(store, isPrivate: isPrivate) }
            return NotchAmbient([NotchSystemPalette.coffee, NotchSystemPalette.coffee], strength: 0.2)
        case .download: return NotchAmbient([NotchLive.downloadBlue, NotchLive.downloadBlue], strength: 0.22)
        case nil: return pausedMusic ? music(store, isPrivate: isPrivate) : nil
        }
    }
}

/// Soft light pools rising from the bottom of the panel. The band under the camera stays pure black,
/// so the panel still reads as one surface with the hardware notch. Reduce Transparency and Increase
/// Contrast draw nothing; the slow drift runs only when `drift` is on (open, visible, motion allowed).
struct NotchAmbientGlow: View, Animatable {
    /// Two glows and the blend between them (0 = `from`, 1 = `to`). Each pool blends its color and strength
    /// in place, so a change never passes through a dark frame. A missing side is the other at zero strength.
    let from: NotchAmbient?
    let to: NotchAmbient?
    var progress: Double = 1
    /// Height kept pure black at the top (the camera band), then a short ramp.
    let blackTop: CGFloat
    var ramp: CGFloat = 44
    let drift: Bool

    init(ambient: NotchAmbient, blackTop: CGFloat, ramp: CGFloat = 44, drift: Bool) {
        self.init(from: nil, to: ambient, progress: 1, blackTop: blackTop, ramp: ramp, drift: drift)
    }

    init(from: NotchAmbient?, to: NotchAmbient?, progress: Double, blackTop: CGFloat, ramp: CGFloat, drift: Bool) {
        self.from = from; self.to = to; self.progress = progress
        self.blackTop = blackTop; self.ramp = ramp; self.drift = drift
    }

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !drift)) { context in
            let _ = RenderProbe.tick("notch.ambient")
            // A fixed phase when still, so stills and Reduce Motion always draw the same composition.
            let time = drift ? context.date.timeIntervalSinceReferenceDate : 0
            Canvas(rendersAsynchronously: false) { canvas, size in
                draw(in: &canvas, size: size, time: time)
            }
        }
        .mask {
            GeometryReader { proxy in
                let height = max(1, proxy.size.height)
                let start = min(0.95, blackTop / height)
                let end = min(1, (blackTop + ramp) / height)
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: start),
                                       .init(color: .black, location: end), .init(color: .black, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Periods of 13–23 s: slow enough to read as ambient light, never as motion.
    private func draw(in canvas: inout GraphicsContext, size: CGSize, time: Double) {
        func wave(_ period: Double, _ phase: Double) -> Double { sin(time * 2 * .pi / period + phase) }
        let w = size.width, h = size.height
        let reach = max(w * 0.42, h * 1.1)
        guard let any = to ?? from else { return }
        let t = min(1, max(0, progress))
        let source = from ?? NotchAmbient(any.colors, strength: 0)
        let target = to ?? NotchAmbient(any.colors, strength: 0)
        func blend(_ old: Color, _ new: Color) -> Color { t >= 1 ? new : t <= 0 ? old : old.mix(with: new, by: t) }
        let strength = source.strength + (target.strength - source.strength) * t
        guard strength > 0.001 else { return }
        let pools: [(Color, CGPoint, CGFloat, Double)] = [
            (blend(source.lead, target.lead), CGPoint(x: w * (0.2 + 0.05 * wave(17, 0)), y: h * (1.02 + 0.06 * wave(13, 1.1))), reach, 1),
            (blend(source.second, target.second), CGPoint(x: w * (0.8 + 0.05 * wave(19, 2.3)), y: h * (0.98 + 0.07 * wave(23, 0.4))), reach * 0.95, 0.85),
            (blend(source.third, target.third), CGPoint(x: w * (0.5 + 0.08 * wave(21, 4.1)), y: h * (1.18 + 0.05 * wave(15, 3))), reach * 0.75, 0.55),
        ]
        for (color, center, radius, weight) in pools {
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            let peak = strength * weight
            let gradient = Gradient(stops: [.init(color: color.opacity(peak), location: 0),
                                            .init(color: color.opacity(peak * 0.45), location: 0.45),
                                            .init(color: color.opacity(0), location: 1)])
            canvas.fill(Path(ellipseIn: rect), with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius))
        }
    }
}

/// Black panel fill with the ambient glow blending between contents inside one layer (no opacity dip).
struct NotchAmbientBackground<S: Shape>: View {
    let shape: S
    let ambient: NotchAmbient?
    let blackTop: CGFloat
    var ramp: CGFloat = 44
    let drift: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.novaReduceTransparencyPreview) private var reduceTransparencyPreview
    @Environment(\.colorSchemeContrast) private var contrast
    /// Two slots the glow blends between: `mix` 0 shows `slotA`, 1 shows `slotB`. A change fills the slot
    /// the blend is leaving and animates toward it, so the animation always runs from the drawn value.
    @State private var slotA: NotchAmbient?
    @State private var slotB: NotchAmbient?
    @State private var mix: Double = 1
    @State private var started = false

    private var glowAllowed: Bool {
        !NovaTransparencyStyle.reduced(system: reduceTransparency, preview: reduceTransparencyPreview) && contrast != .increased
    }

    var body: some View {
        ZStack {
            shape.fill(.black)
            // Until the first appearance (stills, the first frame) the glow is the current content as is.
            let from = started ? slotA : nil, to = started ? slotB : ambient
            if glowAllowed, from != nil || to != nil {
                NotchAmbientGlow(from: from, to: to, progress: started ? mix : 1, blackTop: blackTop, ramp: ramp, drift: drift)
            }
        }
        .onAppear { slotA = nil; slotB = ambient; mix = 1; started = true }
        .onChange(of: ambient) { _, next in blend(to: next) }
        .accessibilityHidden(true)
    }

    private func blend(to next: NotchAmbient?) {
        let towardB = mix < 0.5
        if towardB { slotB = next } else { slotA = next }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : NovaMotion.island.speed(0.6)) {
            mix = towardB ? 1 : 0
        } completion: {
            // Settled: drop the faded slot so a vanished glow stops drawing.
            guard mix == (towardB ? 1 : 0) else { return }
            if towardB { if slotB == next { slotA = nil } } else if slotA == next { slotB = nil }
        }
    }
}
