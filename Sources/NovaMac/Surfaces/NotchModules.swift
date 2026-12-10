import AppKit
import SwiftUI

/// Provider-confirmed live state shared by the compact wings, tab badges and cards.
@MainActor enum NotchLive {
    static let alertRed = Color(red: 1, green: 0.38, blue: 0.34)
    static let awaitingYellow = Color(red: 1, green: 0.78, blue: 0.26)
    static let downloadBlue = Color(red: 0.38, green: 0.68, blue: 1)

    static func routineKinds(_ store: AppStore) -> [WidgetKind] {
        [WidgetKind.pomodoro, .eye, .breathing, .water].filter { $0.isAvailable(in: store.document.preferences) }
    }
    /// User-started short timers first, then the long-running routine closest to its end.
    static func activeRoutine(_ store: AppStore) -> RoutineDescriptor? {
        if store.routines.focusRunning { return .focus(store) }
        let running = routineKinds(store).map { RoutineDescriptor(kind: $0, store: store) }.filter(\.running)
        return running.first { $0.kind == .pomodoro || $0.kind == .breathing }
            ?? running.min { $0.remaining < $1.remaining }
    }
    /// How much the running routine deserves the compact wings right now.
    static func routineSalience(_ store: AppStore, now: Date) -> NotchRoutineSalience? {
        guard let routine = activeRoutine(store) else { return nil }
        // This routine's own reminder is on screen (keyed, so another routine's notice does not count).
        let alerting = (routine.kind == .eye && store.routines.eyeResting)
            || store.moments.current?.key == NotchMoment.Key.routine(routine.routine)
        return NotchRoutineSalience(kind: routine.routine, remainingSeconds: routine.remaining, alerting: alerting, now: now)
    }
    /// The routine a summary card shows: a running one, then a paused focus timer, else the first enabled.
    static func featuredRoutine(_ store: AppStore) -> RoutineDescriptor? {
        if let running = activeRoutine(store) { return running }
        if store.routines.focus.phase == .paused { return .focus(store) }
        return routineKinds(store).first.map { RoutineDescriptor(kind: $0, store: store) }
    }
    static func musicPlaying(_ store: AppStore) -> Bool {
        store.music.status == .ready && store.music.snapshot?.isPlaying == true
    }
    static func downEndpoints(_ store: AppStore) -> [HealthEndpoint] {
        store.document.healthEndpoints.filter { $0.enabled && store.health.states[$0.id]?.state == .down }
    }
    static func healthDown(_ store: AppStore) -> Bool { !downEndpoints(store).isEmpty }
    static func agentSessions(_ store: AppStore) -> [AgentSnapshot] {
        guard store.document.integrations.aiEnabled else { return [] }
        // Closed sessions and ones quiet for 30 minutes are history, not activity.
        return store.agents.snapshots.filter { $0.isVisible(at: store.now) }.enumerated().sorted { lhs, rhs in
            let left = AgentSessionGroups.needsUser(lhs.element.effectiveState(at: store.now))
            let right = AgentSessionGroups.needsUser(rhs.element.effectiveState(at: store.now))
            return left == right ? lhs.offset < rhs.offset : left
        }.map(\.element)
    }
    static func agentAwaiting(_ store: AppStore) -> Bool {
        agentSessions(store).contains { AgentSessionGroups.needsUser($0.effectiveState(at: store.now)) }
    }
    static func systemAvailable(_ store: AppStore) -> Bool {
        guard let value = store.system.snapshot else { return false }
        // Presentation clock may intentionally tick every 15s while sampling updates every 3s.
        let age = Date().timeIntervalSince(value.sampledAt)
        return age.isFinite && (-1...15).contains(age) && value.totalMemoryBytes > 0
            && value.usedMemoryBytes <= value.totalMemoryBytes
            && value.cpuPercent.map { $0.isFinite && (0...100).contains($0) } != false
            && value.batteryPercent.map { $0.isFinite && (0...100).contains($0) } != false
    }
    static func symbol(_ content: NotchContent) -> String {
        switch content {
        case .automatic: "capsule"
        case .music: "music.note"
        case .ai: "sparkles"
        case .health: "waveform.path.ecg"
        case .prayer: "moon.stars"
        case .routines: "timer"
        case .clock: "clock"
        case .system: "cpu"
        case .audio: "speaker.wave.2.fill"
        case .shelf: "tray.fill"
        case .calendar: "calendar"
        case .clipboard: "doc.on.clipboard"
        case .revenue: NotchRevenueModule.symbol
        case .home: HomeText.symbol
        case .todo: "checklist"
        }
    }
    static func agentColor(_ state: AgentActivityState) -> Color {
        switch state {
        case .awaitingApproval, .awaitingInput: awaitingYellow
        case .working: Color(red: 0.45, green: 0.68, blue: 1)
        case .completed: Color(red: 0.42, green: 0.82, blue: 0.5)
        case .failed: alertRed
        case .idle, .unknown, .ended: Color.white.opacity(0.4)
        }
    }
    static func providerName(_ provider: AgentProviderKind) -> String {
        // Product names are not translated.
        switch provider {
        case .codex: "Codex"
        case .claude: "Claude Code"
        case .cursor: "Cursor"
        case .antigravity: "Antigravity"
        }
    }
    /// Live numbers (percentages, levels) roll to their new value; Reduce Motion swaps them.
    static var numberAnimation: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : NovaMotion.snappy
    }
    static func percent(_ value: Double, locale: Locale) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }
    /// VoiceOver value for the collapsed notch; mirrors exactly what the wings show.
    static func compactSummary(_ store: AppStore, activity: NotchCompactActivity, isPrivate: Bool) -> String? {
        switch activity.primary {
        case .routine:
            guard let routine = activeRoutine(store) else { return nil }
            return routine.name + ", " + routine.compactDuration
        case .music:
            // Private: the state and the player instead of the track, so hidden reads as intentional.
            let player = store.music.playerName
            if isPrivate { return [L("notch.musicPlaying"), player].filter { !$0.isEmpty }.joined(separator: ", ") }
            return L("widget.music") + ", " + L("notch.musicPlaying")
        case .health: return L("widget.health") + ", " + L("health.state.down")
        case .agent:
            let input = agentSessions(store).first { AgentSessionGroups.needsUser($0.effectiveState(at: store.now)) }?.effectiveState(at: store.now) == .awaitingInput
            return L("widget.ai") + ", " + L(input ? "ai.state.awaitingInput" : "ai.state.awaitingApproval")
        case .keepAwake: return L("keepAwake.title") + ", " + NotchKeepAwakeText.remaining(store)
        case .download: return L("download.title") + ", " + NotchDownloadText.amount(DownloadMonitor.shared.state, locale: store.locale)
        case nil: return nil
        }
    }
}

/// Average artwork color, brightened for small marks on black. One cached image at a time.
@MainActor enum ArtworkTint {
    private static var cached: (image: CGImage, color: Color)?
    static let fallback = Color(red: 0.77, green: 0.71, blue: 1)

    static func color(for image: CGImage?) -> Color {
        guard let image else { return fallback }
        if let cached, cached.image === image { return cached.color }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn = pixel.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return fallback }
        let average = NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                              blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let color = saturation < 0.08
            ? Color(white: 0.92)
            : Color(hue: hue, saturation: min(0.75, max(0.35, saturation * 1.25)), brightness: max(0.85, brightness))
        cached = (image, color)
        return color
    }

    /// Two colors of a cover for the ambient glow: the most present hue and a distinct second one.
    struct Palette: Hashable {
        var dominant: Color
        var secondary: Color
    }
    static let fallbackPalette = Palette(dominant: fallback, secondary: Color(red: 0.48, green: 0.6, blue: 1))
    /// Computed once per artwork image; the last few covers stay cached for track skips back and forth.
    private static var palettes: [(image: CGImage, palette: Palette)] = []

    static func palette(for image: CGImage?) -> Palette {
        guard let image else { return fallbackPalette }
        if let hit = palettes.first(where: { $0.image === image }) { return hit.palette }
        let palette = extractPalette(image) ?? fallbackPalette
        palettes.insert((image, palette), at: 0)
        if palettes.count > 6 { palettes.removeLast() }
        return palette
    }

    /// 16×16 samples bucketed into 12 hue bins, weighted by saturation and brightness so a
    /// small vivid area can still lead over a large dull one. Gray covers glow a cool white.
    private static func extractPalette(_ image: CGImage) -> Palette? {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        let bins = 12
        var weight = [Double](repeating: 0, count: bins)
        var sums = [(h: Double, s: Double, b: Double)](repeating: (0, 0, 0), count: bins)
        var gray = 0.0, total = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let color = NSColor(srgbRed: CGFloat(pixels[index]) / 255, green: CGFloat(pixels[index + 1]) / 255,
                                blue: CGFloat(pixels[index + 2]) / 255, alpha: 1)
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
            color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            total += 1
            guard saturation > 0.12, brightness > 0.12 else { gray += 1; continue }
            let bin = min(bins - 1, Int(Double(hue) * Double(bins)))
            let w = Double(saturation) * (0.3 + Double(brightness))
            weight[bin] += w
            sums[bin].h += Double(hue) * w; sums[bin].s += Double(saturation) * w; sums[bin].b += Double(brightness) * w
        }
        func glow(_ bin: Int) -> Color {
            let w = max(weight[bin], .ulpOfOne)
            return Color(hue: sums[bin].h / w, saturation: min(0.8, max(0.42, sums[bin].s / w * 1.2)),
                         brightness: max(0.82, min(1, sums[bin].b / w * 1.25)))
        }
        let ranked = (0..<bins).filter { weight[$0] > 0 }.sorted { weight[$0] > weight[$1] }
        guard let first = ranked.first, gray / total < 0.85 else {
            return Palette(dominant: Color(white: 0.9), secondary: Color(red: 0.62, green: 0.72, blue: 0.95))
        }
        // A second hue at least 60° away that carries a real share; otherwise a neighbor-shifted lead.
        func distance(_ a: Int, _ b: Int) -> Int { min(abs(a - b), bins - abs(a - b)) }
        let second = ranked.first { distance($0, first) >= 2 && weight[$0] >= weight[first] * 0.12 }
        let dominant = glow(first)
        guard let second else {
            let hue = sums[first].h / max(weight[first], .ulpOfOne)
            return Palette(dominant: dominant, secondary: Color(hue: (hue + 0.07).truncatingRemainder(dividingBy: 1),
                                                                saturation: 0.5, brightness: 0.9))
        }
        return Palette(dominant: dominant, secondary: glow(second))
    }
}

/// Four-bar level meter. Animates only while music plays, the notch is on screen and Reduce Motion is off.
struct NotchWaveform: View {
    var playing: Bool
    var color: Color
    var height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.ambientAnimation) private var ambient
    private var moving: Bool { playing && !reduceMotion && ambient }

    private static let rest: [CGFloat] = [0.45, 0.85, 0.6, 0.95]
    private static let speeds: [Double] = [5.3, 7.1, 4.4, 6.2]
    private static let phases: [Double] = [0, 1.3, 2.4, 0.7]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !moving)) { context in
            let _ = RenderProbe.tick("notch.waveform")
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: max(2, height * 0.16)) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(color)
                        .frame(width: max(2.5, height * 0.17), height: height * level(index, time))
                }
            }
            .frame(height: height)
        }
        .opacity(playing ? 1 : 0.55)
        .accessibilityHidden(true)
    }

    private func level(_ index: Int, _ time: Double) -> CGFloat {
        guard moving else { return Self.rest[index] * (playing ? 1 : 0.5) }
        let wave = sin(time * Self.speeds[index] + Self.phases[index]) * (0.6 + 0.4 * sin(time * 1.9 + Double(index)))
        return 0.28 + 0.72 * CGFloat(abs(wave))
    }
}

// MARK: - Compact wings

struct NotchCompactWing: View {
    let store: AppStore
    let activity: NotchCompactActivity
    let leading: Bool
    let isPrivate: Bool
    let height: CGFloat
    /// Shared with the peek row so the live glyph grows into it.
    var namespace: Namespace.ID?

    private var glyph: CGFloat { max(14, min(22, height - 12)) }

    var body: some View {
        HStack(spacing: 6) {
            if leading { leadingContent.notchMorph("notch-lead", in: namespace) }
            else { trailingContent.notchMorph("notch-trail", in: namespace); alerts }
        }
        .padding(.horizontal, 8)
        .frame(height: height)
    }

    @ViewBuilder private var leadingContent: some View {
        switch activity.primary {
        case .routine:
            if let routine = NotchLive.activeRoutine(store) {
                NovaRing(progress: routine.progress, color: routine.color, lineWidth: 2.6) {
                    Image(systemName: routine.symbol).font(.system(size: glyph * 0.38, weight: .bold))
                        .foregroundStyle(routine.color)
                }
                .frame(width: glyph, height: glyph)
                .notchGlow(routine.color)
            }
        case .music:
            if !isPrivate, let image = store.music.artworkImage {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .frame(width: glyph + 2, height: glyph + 2)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .notchGlow(ArtworkTint.palette(for: image).dominant, radius: 5)
            } else {
                Image(systemName: "music.note").font(.system(size: glyph * 0.62, weight: .semibold))
                    .foregroundStyle(ArtworkTint.color(for: isPrivate ? nil : store.music.artworkImage))
            }
        case .health:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: glyph * 0.66, weight: .semibold))
                .foregroundStyle(NotchLive.alertRed)
        case .agent:
            Image(systemName: "sparkles").font(.system(size: glyph * 0.66, weight: .semibold))
                .foregroundStyle(NotchLive.awaitingYellow)
        case .keepAwake:
            Image(systemName: "cup.and.saucer.fill").font(.system(size: glyph * 0.6, weight: .semibold))
                .foregroundStyle(NotchSystemPalette.coffee)
        case .download:
            NovaRing(progress: DownloadMonitor.shared.state.fraction ?? 0, color: NotchLive.downloadBlue, lineWidth: 2.6) {
                Image(systemName: "arrow.down").font(.system(size: glyph * 0.4, weight: .bold))
                    .foregroundStyle(NotchLive.downloadBlue)
            }
            .frame(width: glyph, height: glyph)
            .notchGlow(NotchLive.downloadBlue)
        case nil: EmptyView()
        }
    }

    @ViewBuilder private var trailingContent: some View {
        switch activity.primary {
        case .routine:
            if let routine = NotchLive.activeRoutine(store) {
                Text(routine.compactDuration)
                    .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(routine.color)
                    .fixedSize()
                    .contentTransition(.numericText(countsDown: !routine.countsUp))
            }
        case .music:
            let tint = ArtworkTint.color(for: isPrivate ? nil : store.music.artworkImage)
            // No glow on the moving bars: a shadow re-rendered every frame costs far more than it shows.
            NotchWaveform(playing: true, color: tint, height: glyph * 0.72)
        case .health:
            Text(NotchLive.downEndpoints(store).count.formatted(.number.locale(store.locale)))
                .font(.system(size: 11, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(.black)
                .padding(.horizontal, 6).frame(height: 16)
                .background(NotchLive.alertRed, in: Capsule())
        case .agent:
            Circle().fill(NotchLive.awaitingYellow).frame(width: 8, height: 8)
        case .keepAwake:
            // Minute-granular, so the wings redraw with the store's minute clock, not every second.
            Group {
                if let countdown = NotchKeepAwakeText.countdown(store) { Text(countdown).fixedSize() }
                else { Image(systemName: "infinity") }
            }
            .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
            .foregroundStyle(NotchSystemPalette.coffee)
        case .download:
            Text(NotchDownloadText.amount(DownloadMonitor.shared.state, locale: store.locale))
                .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(NotchLive.downloadBlue)
                .fixedSize()
                .contentTransition(.numericText())
        case nil: EmptyView()
        }
    }

    private var alerts: some View {
        HStack(spacing: 6) {
            ForEach(Array(activity.alerts.enumerated()), id: \.offset) { _, alert in
                Circle().fill(alert == .health ? NotchLive.alertRed : NotchLive.awaitingYellow)
                    .frame(width: 6, height: 6)
            }
            // Camera and microphone in use, after the activity's own alerts.
            let privacy = PrivacyIndicators.shared
            if privacy.microphoneActive || privacy.cameraActive {
                NotchPrivacyDots(microphone: privacy.microphoneActive, camera: privacy.cameraActive)
            }
        }
    }
}

// MARK: - Building blocks

/// A faint light halo in the content's color around a small live mark (the wings, the peek lead).
/// Off with Reduce Transparency or Increase Contrast.
private struct NotchGlow: ViewModifier {
    var color: Color
    var radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.novaReduceTransparencyPreview) private var reduceTransparencyPreview
    func body(content: Content) -> some View {
        if NovaTransparencyStyle.reduced(system: reduceTransparency, preview: reduceTransparencyPreview) || contrast == .increased {
            content
        } else {
            content.shadow(color: color.opacity(0.55), radius: radius)
        }
    }
}

extension View {
    func notchGlow(_ color: Color, radius: CGFloat = 4) -> some View { modifier(NotchGlow(color: color, radius: radius)) }

    @ViewBuilder func notchMorph(_ id: String, in namespace: Namespace.ID?) -> some View {
        if let namespace { matchedGeometryEffect(id: id, in: namespace) } else { self }
    }
}

/// A layered card on the notch: a translucent, top-lit fill that lets the ambient glow through,
/// a hairline highlight brighter at the top edge, and a faint shade at the bottom.
/// Reduce Transparency and Increase Contrast draw a flat opaque card with a clear border.
struct NotchCardBackground: View {
    var radius: CGFloat = 20
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.novaReduceTransparencyPreview) private var reduceTransparencyPreview

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if NovaTransparencyStyle.reduced(system: reduceTransparency, preview: reduceTransparencyPreview) || contrast == .increased {
                shape.fill(Color(white: 0.1))
                    .overlay { shape.strokeBorder(Color.white.opacity(contrast == .increased ? 0.4 : 0.16), lineWidth: 1) }
            } else {
                shape.fill(LinearGradient(colors: [Color.white.opacity(0.095), Color.white.opacity(0.055)],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay {
                        shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.2), Color.white.opacity(0.05),
                                                                   Color.white.opacity(0.07)],
                                                          startPoint: .top, endPoint: .bottom), lineWidth: 0.5)
                    }
            }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    func notchCard(padding: CGFloat = 14, radius: CGFloat = 20, alignment: Alignment = .topLeading) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .background(NotchCardBackground(radius: radius))
    }
}

/// Round icon control used inside notch cards. Settings and gallery previews draw it live but never act.
struct NotchIconButton: View {
    var symbol: String
    var label: String
    var size: CGFloat = 30
    var iconSize: CGFloat = 12
    var fill: Color? = Color.white.opacity(0.1)
    var foreground: Color = .white
    var action: () -> Void
    @Environment(\.notchControls) private var controls

    var body: some View {
        Button { if !controls.previewOnly { action() } } label: {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(foreground)
                // Play and pause (and any toggled glyph) morph instead of swapping.
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(fill ?? .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(NotchControlStyle(shape: .circle))
        .focusable(controls.keyboardActive)
        .onKeyPress(.space) {
            guard controls.keyboardActive, !controls.previewOnly else { return .ignored }
            action(); return .handled
        }
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Truthful empty state inside a card: family icon, name and the real status.
struct NotchUnavailable: View {
    var symbol: String
    var title: String
    var status: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.6))
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
                Text(status).font(.system(size: 14, weight: .medium)).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

struct NotchNoticeCard: View {
    var symbol: String
    var title: String
    var text: String
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 46, height: 46)
                .background(Color.accentColor.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.white.opacity(0.6)).lineLimit(1)
                Text(text).font(.system(size: 16, weight: .medium)).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .notchCard(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Overview

struct NotchOverview: View {
    let store: AppStore
    let enabled: [NotchContent]
    let isPrivate: Bool
    let open: (NotchContent) -> Void

    private var showsMusic: Bool { enabled.contains(.music) }
    private var showsRoutines: Bool { enabled.contains(.routines) }
    private var summaries: [NotchContent] { Self.summaries(enabled) }
    /// The summary cards the overview draws, in order.
    static func summaries(_ enabled: [NotchContent]) -> [NotchContent] {
        Array(enabled.filter { [.calendar, .prayer, .ai, .health, .system, .clock].contains($0) }.prefix(4))
    }

    var body: some View {
        VStack(spacing: 10) {
            if showsMusic || showsRoutines {
                HStack(spacing: 10) {
                    if showsMusic {
                        NotchMusicCard(store: store, isPrivate: isPrivate, large: false)
                    }
                    if showsRoutines {
                        if showsMusic {
                            NotchRoutineSummaryCard(store: store).frame(width: 196)
                        } else {
                            NotchRoutineStrip(store: store, ring: 56)
                        }
                    }
                }
                .frame(height: 132)
            }
            if !summaries.isEmpty {
                HStack(spacing: 10) {
                    ForEach(summaries, id: \.self) { module in
                        NotchSummaryCard(store: store, module: module, isPrivate: isPrivate) { open(module) }
                    }
                }
                .frame(height: 64)
            }
            if enabled.isEmpty { NotchClockModule(store: store) }
        }
    }
}

/// One-line card that opens its module tab.
struct NotchSummaryCard: View {
    let store: AppStore
    let module: NotchContent
    let isPrivate: Bool
    let open: () -> Void
    @Environment(\.notchControls) private var controls

    var body: some View {
        Button { open() } label: {
            content
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(NotchCardBackground(radius: 18))
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(NotchCardButtonStyle())
        .focusable(controls.keyboardActive)
        .onKeyPress(.space) {
            guard controls.keyboardActive else { return .ignored }
            open(); return .handled
        }
        .accessibilityLabel(L("notch.content." + module.rawValue))
    }

    @ViewBuilder private var content: some View {
        switch module {
        case .prayer: prayer
        case .ai: agents
        case .health: health
        case .system: system
        case .calendar: NotchCalendarSummary(store: store, isPrivate: isPrivate)
        case .clock:
            VStack(alignment: .leading, spacing: 0) {
                Text(store.now.formatted(.dateTime.hour().minute().locale(store.locale)))
                    .font(.novaNumber(22, weight: .regular)).monospacedDigit()
                Text(store.now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).locale(store.locale)))
                    .font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
            }
        default: EmptyView()
        }
    }

    private func row(icon: some View, title: String, value: String, valueColor: Color = Color.white.opacity(0.55)) -> some View {
        HStack(spacing: 8) {
            icon.frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(value).font(.system(size: 11, weight: .medium)).foregroundStyle(valueColor).lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var prayer: some View {
        let timeline = PrayerTimeline(store: store)
        let accent = store.sceneAppearance.accent.color
        if let next = timeline.next {
            row(icon: Image(systemName: "moon.stars.fill").font(.system(size: 16)).foregroundStyle(accent),
                title: L("prayer." + next.prayer.rawValue) + " " + PrayerTimeline.time(next.date, zone: next.schedule.timeZoneIdentifier, locale: store.locale),
                value: PrayerTimeline.remainingText(minutes: timeline.minutesRemaining), valueColor: accent)
        } else {
            row(icon: Image(systemName: "moon.stars").font(.system(size: 16)).foregroundStyle(Color.white.opacity(0.6)),
                title: L("widget.prayer"), value: store.summary(for: .prayer))
        }
    }

    @ViewBuilder private var agents: some View {
        let groups = AgentSessionGroups(NotchLive.agentSessions(store), now: store.now)
        // The most pressing state and how many share it; ready sessions only when nothing else is going on.
        if let headline = groups.headline, let lead = groups.active.first ?? groups.ready.first {
            let color = headline.state == .idle ? Color.white.opacity(0.6) : NotchLive.agentColor(headline.state)
            row(icon: Circle().fill(color).frame(width: 9, height: 9),
                title: isPrivate ? L("widget.ai") : NotchLive.providerName(lead.provider),
                value: headline.state == .idle ? AgentStyle.readySummary(headline.count)
                    : L("ai.state." + headline.state.rawValue) + (headline.count > 1 ? " · \(headline.count)" : ""),
                valueColor: color)
        } else {
            row(icon: Image(systemName: "sparkles").font(.system(size: 15)).foregroundStyle(Color.white.opacity(0.6)),
                title: L("widget.ai"), value: L(store.document.integrations.aiEnabled ? "status.noData" : "status.notConfigured"))
        }
    }

    @ViewBuilder private var health: some View {
        let snapshot = HealthCardSnapshot(store: store)
        let color = snapshot.entries.isEmpty ? Color.white.opacity(0.6) : HealthWidget.color(snapshot.summaryState)
        // Name the service: the one in trouble first, otherwise the first one plus how many more.
        let lead = snapshot.entries.first
        let title: String = {
            guard let lead, !isPrivate else { return L("widget.health") }
            return snapshot.entries.count > 1 ? lead.endpoint.name + " +\(snapshot.entries.count - 1)" : lead.endpoint.name
        }()
        let value = lead.map { L($0.state.localizationKey) + (snapshot.entries.count > 1 ? " · \(snapshot.healthyCount)/\(snapshot.entries.count)" : "") }
            ?? snapshot.summary
        row(icon: Image(systemName: "waveform.path.ecg").font(.system(size: 15, weight: .semibold)).foregroundStyle(color),
            title: title, value: value,
            valueColor: snapshot.entries.isEmpty ? Color.white.opacity(0.55) : color)
    }

    @ViewBuilder private var system: some View {
        if NotchLive.systemAvailable(store), let snapshot = store.system.snapshot {
            let memory = Double(snapshot.usedMemoryBytes) / Double(snapshot.totalMemoryBytes) * 100
            VStack(spacing: 6) {
                meter(L("system.cpu"), value: snapshot.cpuPercent, color: NotchSystemModule.cpuColor)
                meter(L("system.memory"), value: memory, color: NotchSystemModule.memoryColor)
            }
        } else {
            row(icon: Image(systemName: "cpu").font(.system(size: 15)).foregroundStyle(Color.white.opacity(0.6)),
                title: L("widget.system"), value: L("status.noData"))
        }
    }

    private func meter(_ title: String, value: Double?, color: Color) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title).foregroundStyle(Color.white.opacity(0.55))
                Spacer(minLength: 4)
                Text(value.map { NotchLive.percent($0, locale: store.locale) } ?? "—").monospacedDigit()
                    .contentTransition(.numericText(value: value ?? 0))
            }
            .font(.system(size: 10, weight: .semibold))
            .animation(NotchLive.numberAnimation, value: value)
            GeometryReader { proxy in
                Capsule().fill(Color.white.opacity(0.12))
                    .overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: proxy.size.width * min(1, max(0, (value ?? 0) / 100)))
                    }
            }
            .frame(height: 4)
        }
    }
}

struct NotchCardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        CardBody(configuration: configuration, reduceMotion: reduceMotion)
    }
    private struct CardBody: View {
        let configuration: ButtonStyle.Configuration
        let reduceMotion: Bool
        @State private var hovered = false
        var body: some View {
            configuration.label
                .brightness(hovered ? 0.04 : 0)
                .scaleEffect(!reduceMotion && configuration.isPressed ? 0.97 : 1)
                .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.75), value: configuration.isPressed)
                .animation(reduceMotion ? nil : .smooth(duration: 0.15), value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

// MARK: - Modules

/// Modules with a finished notch view. Others stay out of the tabs and settings until built.
enum NotchModuleRegistry {
    static func isImplemented(_ module: NotchContent) -> Bool {
        switch module {
        case .automatic: false
        case .music, .system, .health, .ai, .routines, .prayer, .clock, .audio, .shelf, .calendar, .clipboard, .revenue, .home, .todo: true
        }
    }
}

struct NotchModuleView: View {
    let store: AppStore
    let module: NotchContent
    let isPrivate: Bool

    var body: some View {
        switch module {
        case .music: NotchMusicCard(store: store, isPrivate: isPrivate, large: true)
        case .routines:
            NotchFocusModule(store: store)
        case .prayer: NotchPrayerModule(store: store, isPrivate: isPrivate)
        case .ai: NotchAgentsModule(store: store, isPrivate: isPrivate)
        case .health: NotchHealthModule(store: store, isPrivate: isPrivate)
        case .system: NotchSystemModule(store: store)
        case .clock: NotchClockModule(store: store)
        case .audio: NotchAudioModule(store: store, isPrivate: isPrivate)
        case .shelf: NotchShelfModule(store: store, isPrivate: isPrivate)
        case .calendar: NotchCalendarModule(store: store, isPrivate: isPrivate)
        case .clipboard: NotchClipboardModule(store: store, isPrivate: isPrivate)
        case .revenue: NotchRevenueModule(store: store, isPrivate: isPrivate)
        case .home: NotchHomeModule(store: store, isPrivate: isPrivate)
        case .todo: NotchTodoModule(store: store, isPrivate: isPrivate)
        case .automatic: EmptyView()
        }
    }
}

struct NotchMusicCard: View {
    let store: AppStore
    let isPrivate: Bool
    let large: Bool
    @State private var outputsOpen = false
    @Environment(\.notchControls) private var controls
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.novaReduceTransparencyPreview) private var reduceTransparencyPreview
    private var flatCards: Bool {
        NovaTransparencyStyle.reduced(system: reduceTransparency, preview: reduceTransparencyPreview) || contrast == .increased
    }

    var body: some View {
        if let snapshot = store.music.snapshot, store.music.status == .ready {
            let track = NotchTrackKey(snapshot)
            Group {
                if large { player(snapshot, track: track) } else { compact(snapshot, track: track) }
            }
            .frame(maxWidth: .infinity, maxHeight: large ? nil : .infinity, alignment: .topLeading)
            .background {
                // The cover's light washes the translucent card from the leading edge; the panel glow shows through.
                if !isPrivate, !flatCards {
                    NotchSwap(key: NotchArtworkKey(track: track, loaded: store.music.artworkImage != nil), transition: .opacity) {
                        NotchArtworkWash(image: store.music.artworkImage)
                    }
                }
                NotchCardBackground()
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("widget.music"))
        } else if large {
            VStack(alignment: .leading, spacing: 12) {
                unavailable
                NotchChipRow { launchChips }
            }
            .notchCard()
        } else {
            unavailable.notchCard()
        }
    }

    private var unavailable: some View {
        NotchUnavailable(symbol: "music.note", title: L("widget.music"),
                         status: L(store.music.status == .ready ? "music.noTrack" : "provider." + store.music.status.rawValue))
    }

    // MARK: Music tab

    private func player(_ snapshot: MusicSnapshot, track: NotchTrackKey) -> some View {
        let side: CGFloat = 112
        let tint = ArtworkTint.color(for: isPrivate ? nil : store.music.artworkImage)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 16) {
                // A new track crossfades its artwork and pushes its title in.
                NotchSwap(key: isPrivate ? nil : track, transition: .opacity) { artwork(side: side) }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 10) {
                        NotchSwap(key: isPrivate ? nil : track, transition: .push(from: .bottom)) { titles(snapshot) }
                        Spacer(minLength: 0)
                        NotchWaveform(playing: snapshot.isPlaying, color: tint, height: 14).padding(.top, 3)
                    }
                    Spacer(minLength: 6)
                    if snapshot.duration ?? 0 > 0 {
                        NotchSeekBar(snapshot: snapshot, seekable: store.music.canSeek) { store.music.control(.seek($0)) }
                    }
                    Spacer(minLength: 4)
                    HStack {
                        Spacer(minLength: 0)
                        controls(snapshot)
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: side)
            }
            volumeRow
            if outputsOpen {
                NotchOutputPicker(store: store, isPrivate: isPrivate) { outputsOpen = false }
                    .transition(.opacity)
            } else if hasShortcuts {
                NotchChipRow { shortcutChips }
                    .transition(.opacity)
            }
        }
        .padding(16)
        .animation(.snappy(duration: 0.22), value: outputsOpen)
        .onAppear {
            OutputDeviceController.shared.viewAppeared()
            store.music.loadPlaylistsIfNeeded(isPrivate: isPrivate)
        }
        .onDisappear { OutputDeviceController.shared.viewDisappeared() }
        .onChange(of: store.music.activePlayer) { store.music.loadPlaylistsIfNeeded(isPrivate: isPrivate) }
        // A read that just gained access, or a new track; the minute cache keeps this light.
        .onChange(of: track) { store.music.loadPlaylistsIfNeeded(isPrivate: isPrivate) }
        .onChange(of: isPrivate) { store.music.loadPlaylistsIfNeeded(isPrivate: isPrivate) }
    }

    @ViewBuilder private func titles(_ snapshot: MusicSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Group {
                if isPrivate {
                    Label(L(snapshot.isPlaying ? "notch.musicPlaying" : "notch.musicPaused"), systemImage: "eye.slash")
                        .labelStyle(NotchPrivateTitleStyle())
                } else {
                    Text(snapshot.title)
                }
            }
            .font(.system(size: 17, weight: .semibold)).lineLimit(1)
            let line = isPrivate ? store.music.playerName : [snapshot.artist, snapshot.album].filter { !$0.isEmpty }.joined(separator: " · ")
            if !line.isEmpty {
                Text(line).font(.system(size: 12.5)).foregroundStyle(Color.white.opacity(0.62)).lineLimit(1)
            }
        }
    }

    /// Mute, the system volume and the current output; the output chip opens the device list in place.
    private var volumeRow: some View {
        let output = OutputDeviceController.shared
        let level = output.muted ? 0 : output.volume
        let name = output.current?.displayName(isPrivate: isPrivate) ?? L("audio.output")
        return HStack(spacing: 10) {
            NotchIconButton(symbol: output.levelSymbol, label: L(output.muted ? "volume.unmute" : "volume.mute"),
                            size: 24, iconSize: 11, fill: nil,
                            foreground: output.muted ? NotchLive.alertRed : Color.white.opacity(0.75)) { output.toggleMute() }
                .disabled(!output.canMute)
            NotchVolumeBar(value: Binding(get: { level }, set: { if !controls.previewOnly { output.setVolume($0) } }), muted: output.muted,
                           label: L("audio.output") + ", " + name,
                           valueText: NotchLive.percent(level * 100, locale: store.locale), thickness: 6)
                .disabled(!output.canSetVolume)
            NotchChip(symbol: output.current?.symbol ?? "speaker.wave.2", title: name, selected: outputsOpen,
                      trailing: "chevron.down", label: L("audio.output")) { outputsOpen.toggle() }
                .frame(maxWidth: 200)
                .fixedSize()
        }
        .frame(height: 30)
    }

    // MARK: Shortcuts

    private var music: MusicProvider { store.music }
    private var otherSources: [MusicPlayer] { music.sources.filter { $0 != music.activePlayer } }
    private var shownPlaylists: [MusicPlaylist] { music.activePlayer == .appleMusic && !isPrivate ? music.playlists : [] }
    private var hasShortcuts: Bool { music.activePlayer != nil }

    @ViewBuilder private var shortcutChips: some View {
        if let active = music.activePlayer {
            NotchChip(icon: NotchPlayerIcon.image(active), title: active.displayName, trailing: "arrow.up.right",
                      label: L("music.open") + ", " + active.displayName) { music.openPlayer(active) }
        }
        ForEach(otherSources) { source in
            NotchChip(icon: NotchPlayerIcon.image(source), title: music.sourceName(source), leading: "arrow.left.arrow.right",
                      label: L("music.follow") + ", " + music.sourceName(source)) { music.follow(source) }
        }
        ForEach(shownPlaylists) { playlist in
            NotchChip(symbol: "music.note.list", title: playlist.name, label: L("music.playlist") + ", " + playlist.name) {
                music.play(playlist)
            }
            .frame(maxWidth: 150)
        }
    }

    /// Empty state: open an installed player.
    @ViewBuilder private var launchChips: some View {
        ForEach([MusicPlayer.appleMusic, .spotify].filter { NotchPlayerIcon.installed($0) }) { player in
            NotchChip(icon: NotchPlayerIcon.image(player), title: player == .appleMusic ? L("music.app") : player.displayName,
                      trailing: "arrow.up.right", label: L("music.open") + ", " + player.displayName) { music.openPlayer(player) }
        }
    }

    // MARK: Overview

    private func compact(_ snapshot: MusicSnapshot, track: NotchTrackKey) -> some View {
        let side: CGFloat = 100
        let tint = ArtworkTint.color(for: isPrivate ? nil : store.music.artworkImage)
        return HStack(spacing: 14) {
            NotchSwap(key: isPrivate ? nil : track, transition: .opacity) { artwork(side: side) }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    let source = store.music.playerName
                    if !source.isEmpty {
                        Text(source).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white.opacity(0.6))
                    }
                    Spacer(minLength: 0)
                    NotchWaveform(playing: snapshot.isPlaying, color: tint, height: 14)
                }
                Spacer(minLength: 4)
                NotchSwap(key: isPrivate ? nil : track, transition: .push(from: .bottom)) {
                    VStack(alignment: .leading, spacing: 0) {
                        Group {
                            if isPrivate {
                                Label(L(snapshot.isPlaying ? "notch.musicPlaying" : "notch.musicPaused"), systemImage: "eye.slash")
                                    .labelStyle(NotchPrivateTitleStyle())
                            } else {
                                Text(snapshot.title)
                            }
                        }
                        .font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        if !isPrivate {
                            Text(snapshot.artist)
                                .font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.62)).lineLimit(1)
                                .padding(.top, 2)
                        }
                    }
                }
                Spacer(minLength: 8)
                controls(snapshot)
            }
            .frame(maxHeight: side)
        }
        .padding(14)
    }

    @ViewBuilder private func controls(_ snapshot: MusicSnapshot) -> some View {
        if snapshot.canControl { playerButtons(snapshot) }
        else if let player = store.music.javaScriptOffPlayer { NotchJavaScriptButton(player: player) }
        else { BrowserControlHint() }
    }

    private func playerButtons(_ snapshot: MusicSnapshot) -> some View {
        HStack(spacing: large ? 22 : 10) {
            NotchIconButton(symbol: "backward.fill", label: L("music.previous"), size: 30, iconSize: large ? 16 : 14, fill: nil) {
                store.music.control(.previous)
            }
            NotchIconButton(symbol: snapshot.isPlaying ? "pause.fill" : "play.fill",
                            label: L(snapshot.isPlaying ? "music.pause" : "music.play"),
                            size: large ? 40 : 34, iconSize: large ? 16 : 14, fill: .white, foreground: .black) {
                store.music.control(.playPause)
            }
            NotchIconButton(symbol: "forward.fill", label: L("music.next"), size: 30, iconSize: large ? 16 : 14, fill: nil) {
                store.music.control(.next)
            }
        }
    }

    @ViewBuilder private func artwork(side: CGFloat) -> some View {
        Group {
            if !isPrivate, let image = store.music.artworkImage {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.1)
                    .overlay(Image(systemName: "music.note").font(.system(size: side * 0.3)).foregroundStyle(Color.white.opacity(0.7)))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.14, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .accessibilityHidden(true)
    }
}

/// Track position with elapsed and remaining time. Ticks once a second only while playing on screen;
/// drag (or arrows / VoiceOver, 10 s steps) seeks when the player allows it.
struct NotchSeekBar: View {
    let snapshot: MusicSnapshot
    let seekable: Bool
    let seek: (TimeInterval) -> Void
    @State private var dragFraction: Double?
    @State private var hovered = false
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.notchControls) private var controls

    #if DEBUG
    /// Gallery only: draws the bar mid-drag at this fraction.
    @MainActor static var galleryDrag: Double?
    #endif

    init(snapshot: MusicSnapshot, seekable: Bool, seek: @escaping (TimeInterval) -> Void) {
        self.snapshot = snapshot; self.seekable = seekable; self.seek = seek
        #if DEBUG
        _dragFraction = State(initialValue: Self.galleryDrag)
        #endif
    }

    var body: some View {
        let duration = snapshot.duration ?? 0
        TimelineView(.animation(minimumInterval: 1, paused: !(snapshot.isPlaying && ambient) || dragFraction != nil)) { context in
            let position = dragFraction.map { $0 * duration } ?? snapshot.position(at: context.date) ?? 0
            VStack(spacing: 4) {
                bar(MusicSeek.fraction(position: position, duration: duration))
                HStack {
                    Text(MusicSeek.clock(position))
                    Spacer()
                    Text(MusicSeek.remaining(position: position, duration: duration))
                }
                .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(Color.white.opacity(dragFraction == nil ? 0.5 : 0.85))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("music.progress"))
            .accessibilityValue(MusicSeek.clock(position) + " / " + MusicSeek.clock(duration))
            // Adjustable only when the player can seek; otherwise VoiceOver reads a plain value.
            .modifier(NotchSeekAdjustable(enabled: seekable) { step(position, $0) })
            .focusable(seekable && controls.keyboardActive)
            .onKeyPress(.leftArrow) { guard seekable else { return .ignored }; step(position, -10); return .handled }
            .onKeyPress(.rightArrow) { guard seekable else { return .ignored }; step(position, 10); return .handled }
        }
    }

    private func bar(_ fraction: Double) -> some View {
        let active = seekable && (dragFraction != nil || hovered)
        return GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                Capsule().fill(Color.white.opacity(seekable ? 0.95 : 0.7))
                    .frame(width: max(0, width * fraction))
                if active {
                    Circle().fill(.white)
                        .frame(width: 11, height: 11)
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .offset(x: min(max(0, width * fraction - 5.5), width - 11))
                        .transition(.opacity)
                }
            }
            .frame(height: active ? 6 : 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gesture in
                    guard seekable, !controls.previewOnly else { return }
                    dragFraction = min(1, max(0, gesture.location.x / max(1, width)))
                }
                .onEnded { gesture in
                    guard seekable, !controls.previewOnly else { return }
                    let fraction = min(1, max(0, gesture.location.x / max(1, width)))
                    if let target = MusicSeek.target(fraction: fraction, duration: snapshot.duration) { seek(target) }
                    dragFraction = nil
                })
        }
        .frame(height: 12)
        .onHover { hovered = $0 }
        .animation(.snappy(duration: 0.18), value: active)
    }

    private func step(_ position: TimeInterval, _ delta: TimeInterval) {
        guard !controls.previewOnly, let duration = snapshot.duration, duration > 0 else { return }
        seek(MusicSeek.clamp(position + delta, duration: duration))
    }
}

/// VoiceOver increment/decrement (10 s steps), attached only while seeking is possible.
private struct NotchSeekAdjustable: ViewModifier {
    let enabled: Bool
    let step: (TimeInterval) -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(10)
                case .decrement: step(-10)
                @unknown default: break
                }
            }
        } else {
            content
        }
    }
}

/// Small capsule shortcut: an SF Symbol or app icon, a short title, an optional trailing glyph.
struct NotchChip: View {
    var symbol: String? = nil
    var icon: NSImage? = nil
    let title: String
    var selected = false
    var leading: String? = nil
    var trailing: String? = nil
    let label: String
    let action: () -> Void
    @Environment(\.notchControls) private var controls

    var body: some View {
        Button { if !controls.previewOnly { action() } } label: {
            HStack(spacing: 5) {
                if let leading {
                    Image(systemName: leading).font(.system(size: 9, weight: .bold)).foregroundStyle(Color.white.opacity(0.55))
                }
                if let icon {
                    Image(nsImage: icon).resizable().frame(width: 15, height: 15)
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
                }
                Text(title).lineLimit(1).truncationMode(.tail)
                if let trailing {
                    Image(systemName: trailing).font(.system(size: 8, weight: .bold)).foregroundStyle(Color.white.opacity(0.5))
                        .rotationEffect(.degrees(trailing == "chevron.down" && selected ? 180 : 0))
                }
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Color.white.opacity(selected ? 0.24 : 0.12), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .focusable(controls.keyboardActive)
        .help(title)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One line of chips at their natural width; those that do not fit are left out rather than squeezed.
struct NotchChipRow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        NotchChipLayout(spacing: 6) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 26)
    }
}

private struct NotchChipLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width + spacing }
        return CGSize(width: width, height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width <= bounds.maxX + 0.5 {
                subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
                x += size.width + spacing
            } else {
                // Out of room: parked out of sight with no size.
                subview.place(at: CGPoint(x: bounds.maxX + 10_000, y: bounds.midY), anchor: .leading, proposal: .zero)
                x = bounds.maxX + 1
            }
        }
    }
}

/// Player app icons for the shortcut chips, read once per player.
@MainActor enum NotchPlayerIcon {
    private static var cache: [MusicPlayer: NSImage] = [:]

    static func installed(_ player: MusicPlayer) -> Bool { MusicProvider.applicationURL(player) != nil }

    static func image(_ player: MusicPlayer) -> NSImage? {
        if let cached = cache[player] { return cached }
        guard let url = MusicProvider.applicationURL(player) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[player] = image
        return image
    }
}

/// A browser track without "Allow JavaScript from Apple Events": a small button with the menu path.
struct NotchJavaScriptButton: View {
    let player: MusicPlayer
    @State private var showsSteps = false

    private var steps: [String] {
        switch player.family {
        case .safari: [L("music.howto.safari.1"), L("music.howto.safari.2")]
        default: [player.displayName + " › " + L("music.howto.chromium")]
        }
    }

    var body: some View {
        Button { showsSteps.toggle() } label: {
            Label(L("music.jsAccess"), systemImage: "curlybraces")
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10).frame(height: 24)
                .background(Color.white.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .help(L("music.player.how"))
        .accessibilityLabel(L("music.jsAccess"))
        .accessibilityHint(L("music.player.how"))
        .popover(isPresented: $showsSteps, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Label(L("music.player.how"), systemImage: "curlybraces").font(.headline)
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(String(index + 1)).font(.caption.weight(.semibold)).frame(width: 18, height: 18)
                            .background(.tint.opacity(0.15), in: Circle())
                            .accessibilityHidden(true)
                        Text(step).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16)
            .frame(width: 320, alignment: .leading)
        }
    }
}

/// The cover's two colors washing a music card from the artwork side: light, not a blown-up blurred copy
/// of the cover (a small bright detail would otherwise turn into a large muddy disc).
struct NotchArtworkWash: View {
    let image: CGImage?
    var body: some View {
        Group {
            if let image {
                let palette = ArtworkTint.palette(for: image)
                ZStack {
                    LinearGradient(colors: [palette.dominant.opacity(0.34), palette.secondary.opacity(0.16), palette.secondary.opacity(0.06)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [palette.dominant.opacity(0.28), .clear], center: UnitPoint(x: 0.08, y: 0.85),
                                   startRadius: 0, endRadius: 320)
                }
            } else {
                Color.clear
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// What identifies a track for transitions: the player's identifier, else title and artist.
struct NotchTrackKey: Hashable {
    let id: String
    init(_ snapshot: MusicSnapshot) { id = snapshot.trackIdentifier ?? snapshot.title + "\u{1F}" + snapshot.artist }
}

/// A track's artwork tile: changes with the track and once more when its cover arrives.
struct NotchArtworkKey: Hashable {
    let track: NotchTrackKey?
    let loaded: Bool
}

/// Content keyed by `key`: on a change the old copy leaves and the new one enters in the same place.
/// Reduce Motion keeps a short crossfade.
struct NotchSwap<Key: Hashable, Content: View>: View {
    let key: Key
    var transition: AnyTransition
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            content
                .id(key)
                .transition(reduceMotion ? .opacity : transition.combined(with: .opacity))
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.9), value: key)
    }
}

/// Featured routine as a ring with its primary actions (overview, beside music).
struct NotchRoutineSummaryCard: View {
    let store: AppStore
    var body: some View {
        if let routine = NotchLive.featuredRoutine(store) {
            VStack(spacing: 8) {
                NovaRing(progress: routine.progress, color: routine.color, lineWidth: 6) {
                    VStack(spacing: 0) {
                        Text(routine.duration).font(.novaNumber(17, weight: .medium)).monospacedDigit()
                            .contentTransition(.numericText(countsDown: !routine.countsUp))
                        Text(routine.phase).font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .padding(8)
                }
                .frame(width: 72, height: 72)
                NotchRoutineActions(store: store, routine: routine, compact: true)
            }
            .notchCard(padding: 12, alignment: .center)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(routine.name)
            .accessibilityValue(routine.duration + ", " + routine.phase)
        } else {
            NotchUnavailable(symbol: "timer", title: L("settings.routines"), status: L("status.notConfigured")).notchCard()
        }
    }
}

/// Every enabled routine side by side.
struct NotchRoutineStrip: View {
    let store: AppStore
    let ring: CGFloat
    var body: some View {
        HStack(spacing: 10) {
            ForEach(NotchLive.routineKinds(store), id: \.self) { kind in
                tile(RoutineDescriptor(kind: kind, store: store))
            }
        }
    }

    private func tile(_ routine: RoutineDescriptor) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: routine.symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(routine.color)
                Text(routine.name).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.7)).lineLimit(1)
                Spacer(minLength: 0)
                if let cycle = routine.pomodoroCycle, ring >= 64 {
                    Text(cycle).font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(Color.white.opacity(0.45))
                }
            }
            Spacer(minLength: 0)
            NovaRing(progress: routine.progress, color: routine.color, lineWidth: ring * 0.085) {
                VStack(spacing: 0) {
                    Text(routine.duration).font(.novaNumber(ring * 0.23, weight: .medium)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .contentTransition(.numericText(countsDown: !routine.countsUp))
                    if ring >= 64 {
                        Text(routine.phase).font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .padding(ring * 0.1)
            }
            .frame(width: ring, height: ring)
            Spacer(minLength: 0)
            NotchRoutineActions(store: store, routine: routine, compact: ring < 64)
        }
        .notchCard(padding: 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(routine.name)
        .accessibilityValue(routine.duration + ", " + routine.phase)
    }
}

struct NotchRoutineActions: View {
    let store: AppStore
    let routine: RoutineDescriptor
    var compact: Bool
    var body: some View {
        HStack(spacing: 6) {
            NotchIconButton(symbol: routine.running ? "pause.fill" : "play.fill",
                            label: routine.name + ", " + L(routine.actionKey),
                            size: 28, iconSize: 11, fill: routine.color, foreground: .black) { routine.toggle() }
            if routine.kind == .water && !compact {
                NotchIconButton(symbol: "drop.fill", label: routine.name + ", " + L("routine.waterAcknowledge"),
                                size: 28, iconSize: 11) { store.routines.acknowledgeWater() }
                    .disabled(!routine.running)
            }
            NotchIconButton(symbol: "arrow.counterclockwise", label: routine.name + ", " + L("timer.reset"),
                            size: 28, iconSize: 11) { routine.reset() }
        }
    }
}

struct NotchHealthModule: View {
    let store: AppStore
    let isPrivate: Bool
    var body: some View {
        let snapshot = HealthCardSnapshot(store: store)
        if snapshot.entries.isEmpty {
            NotchUnavailable(symbol: "waveform.path.ecg", title: L("widget.health"), status: L("status.notConfigured")).notchCard()
        } else {
            VStack(spacing: 6) {
                ForEach(Array(snapshot.entries.prefix(4))) { entry in
                    let color = HealthWidget.color(entry.state)
                    HStack(spacing: 12) {
                        Image(systemName: "waveform.path.ecg").font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                            .accessibilityHidden(true)
                        Text(isPrivate ? L("widget.health") : entry.endpoint.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(L(entry.state.localizationKey)).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
                            .padding(.horizontal, 10).frame(height: 22)
                            .background(color.opacity(0.15), in: Capsule())
                    }
                    .padding(.horizontal, 14).frame(height: 44)
                    .background(NotchCardBackground(radius: 16))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

struct NotchSystemModule: View {
    let store: AppStore
    static let cpuColor = NovaMetricColor.cpuOnBlack
    static let memoryColor = NovaMetricColor.memoryOnBlack
    static let pillHeight: CGFloat = 50
    static let detailHeight: CGFloat = 96

    /// What the row has opened below it: one metric's chart, the keep-awake chips or the brightness sliders.
    enum Focus: Hashable { case cpu, memory, disk, network, battery, keepAwake, brightness }

    /// Gallery stills only: an opened pill, a fixed reading (the no-battery variant) and a full minute of trend.
    static var galleryFocus: Focus?
    static var gallerySnapshot: SystemSnapshot?
    static var galleryHistory: SystemHistory?

    @State private var focus: Focus? = NotchSystemModule.galleryFocus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.notchControls) private var controls

    /// One slim row: CPU, RAM, network, battery (where there is one), disk, a thermal badge only when
    /// the Mac is not cool, then brightness and keep awake. Tapping a pill opens it below; tapping again closes.
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                if let snapshot {
                    pills(snapshot)
                } else {
                    NotchUnavailable(symbol: "cpu", title: L("widget.system"), status: L("status.noData"))
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: Self.pillHeight)
                        .background(NotchCardBackground(radius: 14))
                }
                if !DisplayDimmer.shared.targets.isEmpty { brightnessPill }
                keepAwakePill
            }
            if let focus = shownFocus {
                detail(focus)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .animation(reduceMotion ? nil : NovaMotion.island, value: shownFocus)
    }

    private var snapshot: SystemSnapshot? {
        if let fixture = Self.gallerySnapshot { return fixture }
        return NotchLive.systemAvailable(store) ? store.system.snapshot : nil
    }

    /// A metric focus needs a reading; a stale one closes rather than drawing an empty chart.
    private var shownFocus: Focus? {
        guard let focus else { return nil }
        switch focus {
        case .keepAwake: return focus
        case .brightness: return DisplayDimmer.shared.targets.isEmpty ? nil : focus
        case .battery: return snapshot?.batteryPercent == nil ? nil : focus
        default: return snapshot == nil ? nil : focus
        }
    }

    private func toggle(_ value: Focus) { focus = focus == value ? nil : value }

    private var history: SystemHistory { Self.galleryHistory ?? store.system.history }

    // MARK: Row

    @ViewBuilder private func pills(_ snapshot: SystemSnapshot) -> some View {
        let locale = store.locale
        let cpu = snapshot.cpuPercent.map { NotchLive.percent($0, locale: locale) } ?? "—"
        NotchSystemPill(symbol: "cpu", color: Self.cpuColor, fraction: snapshot.cpuPercent.map { $0 / 100 },
                        lines: [.init(text: cpu)],
                        selected: focus == .cpu, label: L("system.cpu"),
                        accessibilityValue: cpu) { toggle(.cpu) }
        let memory = snapshot.memoryPercent.map { NotchLive.percent($0, locale: locale) } ?? "—"
        // Warning and critical pressure tint the pill; normal keeps the memory blue.
        let pressure = snapshot.memoryPressure
        NotchSystemPill(symbol: "memorychip", color: pressure.map { $0 == .normal ? Self.memoryColor : Self.pressureColor($0) } ?? Self.memoryColor,
                        fraction: snapshot.memoryPercent.map { $0 / 100 },
                        lines: [.init(text: memory)],
                        selected: focus == .memory, label: L("system.memory"),
                        accessibilityValue: [memory, SystemText.memory(snapshot.usedMemoryBytes, locale: locale),
                                             pressure.flatMap { $0 == .normal ? nil : L("memory.pressure") + " " + L($0.localizationKey) }]
                            .compactMap { $0 }.joined(separator: ", ")) {
            toggle(.memory)
        }
        let down = SystemText.shortRate(snapshot.networkDownRate, locale: locale)
        let up = SystemText.shortRate(snapshot.networkUpRate, locale: locale)
        NotchSystemPill(symbol: "network", color: NotchSystemPalette.down, fraction: nil,
                        lines: [.init(text: down, symbol: "arrow.down", color: NotchSystemPalette.down),
                                .init(text: up, symbol: "arrow.up", color: NotchSystemPalette.up)],
                        selected: focus == .network, label: L("system.network"),
                        accessibilityValue: L("system.download") + " " + SystemText.rate(snapshot.networkDownRate, locale: locale)
                            + ", " + L("system.upload") + " " + SystemText.rate(snapshot.networkUpRate, locale: locale)) {
            toggle(.network)
        }
        if let level = snapshot.batteryPercent {
            let phase = snapshot.batteryPhase ?? (snapshot.isCharging == true ? .charging : .onBattery)
            let value = NotchLive.percent(level, locale: locale)
            // Beside the percentage the note takes turns: the plug state, then the time to full or empty.
            TimelineView(.periodic(from: .now, by: 4)) { context in
                NotchSystemPill(symbol: Self.batterySymbol(phase), color: batteryColor(level, phase: phase),
                                fraction: level / 100, lines: [.init(text: value)],
                                note: batteryNote(phase, minutes: snapshot.batteryMinutes, at: context.date),
                                selected: focus == .battery,
                                label: L("system.battery"),
                                accessibilityValue: [value, phase.localizationKey.map(L), batteryTime(snapshot)]
                                    .compactMap { $0 }.joined(separator: ", ")) {
                    toggle(.battery)
                }
            }
        }
        let storage = snapshot.storage
        let free = snapshot.diskFreeBytes.map { SystemText.bytes(Double($0), locale: locale) } ?? "—"
        NotchSystemPill(symbol: "internaldrive", color: diskColor(storage), fraction: storage?.usedFraction,
                        lines: [.init(text: free)],
                        selected: focus == .disk, label: L("system.disk"),
                        accessibilityValue: [snapshot.diskFreeBytes.map { SystemText.free($0, locale: locale) } ?? "—",
                                             storage?.isLow == true ? L("system.lowSpace") : nil].compactMap { $0 }.joined(separator: ", ")) {
            toggle(.disk)
        }
        if snapshot.thermal != .normal { thermalBadge(snapshot.thermal) }
    }

    /// Only when the Mac is warm or hotter; opens CPU, where the state is spelled out.
    private func thermalBadge(_ level: ThermalLevel) -> some View {
        let color = NotchSystemPalette.thermal(level)
        return Button { focus = .cpu } label: {
            Image(systemName: "thermometer.medium").font(.system(size: 12, weight: .bold)).foregroundStyle(color)
                .frame(width: 30, height: Self.pillHeight)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(NotchControlStyle(shape: .rounded))
        .focusable(controls.keyboardActive)
        .onKeyPress(.space) { spaceKey { focus = .cpu } }
        .accessibilityLabel(L("system.thermal"))
        .accessibilityValue(L(level.localizationKey))
        .help(L("system.thermal") + ": " + L(level.localizationKey))
    }

    private var brightnessPill: some View {
        let dimmer = DisplayDimmer.shared
        let dimmed = dimmer.targets.contains { dimmer.level(for: $0.id) > 0 }
        let selected = focus == .brightness
        return Button { toggle(.brightness) } label: {
            Image(systemName: dimmed ? "sun.min.fill" : "sun.max.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(dimmed || selected ? Color.white : Color.white.opacity(0.7))
                .frame(width: 40, height: Self.pillHeight)
                .background(NotchSystemPillBackground(selected: selected, color: .white))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(NotchControlStyle(shape: .rounded))
        .focusable(controls.keyboardActive)
        .onKeyPress(.space) { spaceKey { toggle(.brightness) } }
        .accessibilityLabel(L("dimming.title"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(L("dimming.title"))
    }

    /// Off: a cup. Running: a lit capsule with the countdown (or ∞). Either way a tap opens the chips.
    private var keepAwakePill: some View {
        let active = store.keepAwake.session != nil
        let selected = focus == .keepAwake
        return Button { toggle(.keepAwake) } label: {
            HStack(spacing: 5) {
                Image(systemName: active ? "cup.and.saucer.fill" : "cup.and.saucer").font(.system(size: 12, weight: .semibold))
                if active {
                    Group {
                        if let countdown = NotchKeepAwakeText.countdown(store) { Text(countdown) }
                        else { Image(systemName: "infinity").font(.system(size: 11, weight: .bold)) }
                    }
                    .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                }
            }
            .foregroundStyle(active ? Color.black : selected ? NotchSystemPalette.coffee : Color.white.opacity(0.7))
            .padding(.horizontal, active ? 12 : 0)
            .frame(minWidth: 40)
            .frame(height: Self.pillHeight)
            .background {
                if active { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(NotchSystemPalette.coffee) }
                else { NotchSystemPillBackground(selected: selected, color: NotchSystemPalette.coffee) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(NotchControlStyle(shape: .rounded))
        .focusable(controls.keyboardActive)
        .onKeyPress(.space) { spaceKey { toggle(.keepAwake) } }
        .accessibilityLabel(L("keepAwake.title"))
        .accessibilityValue(active ? NotchKeepAwakeText.remaining(store) : L("keepAwake.off"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(L("keepAwake.title"))
    }

    /// Space opens the focused pill, as clicking does, only while the panel takes keyboard input.
    private func spaceKey(_ action: () -> Void) -> KeyPress.Result {
        guard controls.keyboardActive else { return .ignored }
        action()
        return .handled
    }

    // MARK: Opened

    @ViewBuilder private func detail(_ focus: Focus) -> some View {
        switch focus {
        case .keepAwake: NotchKeepAwakeTile(store: store, strip: true)
        case .brightness: NotchDimmingCard(store: store)
        default:
            if let snapshot { metricDetail(focus, snapshot: snapshot) }
        }
    }

    @ViewBuilder private func metricDetail(_ focus: Focus, snapshot: SystemSnapshot) -> some View {
        let locale = store.locale
        let now = snapshot.sampledAt
        switch focus {
        case .cpu:
            let value = snapshot.cpuPercent.map { NotchLive.percent($0, locale: locale) } ?? "—"
            let peak = NotchLive.percent(history.peak([\.cpu], now: now, floor: 0), locale: locale)
            let gpu = snapshot.gpuPercent.map { NotchLive.percent($0, locale: locale) }
            let thermal = L(snapshot.thermal.localizationKey)
            let stats: [NotchSystemStat] = [
                .init(label: L("system.peak"), value: peak),
                gpu.map { .init(label: L("system.gpu"), value: $0, color: NotchSystemPalette.gpu) },
                .init(label: L("system.thermal"), value: thermal, color: NotchSystemPalette.thermal(snapshot.thermal))
            ].compactMap { $0 }
            let series: [NotchSparkline.Series] = [.init(runs: history.segments(\.cpu, now: now), color: Self.cpuColor)]
                + (snapshot.gpuPercent == nil ? [] : [.init(runs: history.segments(\.gpu, now: now), color: NotchSystemPalette.gpu)])
            NotchSystemDetail(title: L("system.cpu"), symbol: "cpu", color: Self.cpuColor, value: value, stats: stats,
                              accessibilityValue: summary(value, stats)) {
                NotchSparkline(series: series, maximum: 100)
            }
        case .memory:
            let value = snapshot.memoryPercent.map { NotchLive.percent($0, locale: locale) } ?? "—"
            let used = SystemText.memory(snapshot.usedMemoryBytes, locale: locale)
                + " / " + SystemText.memory(snapshot.totalMemoryBytes, locale: locale)
            let peak = NotchLive.percent(history.peak([\.memory], now: now, floor: 0), locale: locale)
            let pressure: NotchSystemStat? = snapshot.memoryPressure.map {
                .init(label: L("memory.pressure"), value: L($0.localizationKey), color: Self.pressureColor($0))
            }
            let swap: NotchSystemStat? = snapshot.swapUsedBytes.map {
                .init(label: L("memory.swap"), value: SystemText.memory($0, locale: locale))
            }
            // Three numbers fit beside the chart; the peak gives way to pressure and swap when both are known.
            let known: [NotchSystemStat] = [.init(label: nil, value: used, color: Color.white.opacity(0.8))] + [pressure, swap].compactMap { $0 }
            let stats = known.count < 3 ? known + [.init(label: L("system.peak"), value: peak)] : known
            VStack(spacing: 8) {
                NotchSystemDetail(title: L("system.memory"), symbol: "memorychip", color: Self.memoryColor, value: value, stats: stats,
                                  accessibilityValue: summary(value, stats)) {
                    NotchSparkline(series: [.init(runs: history.segments(\.memory, now: now), color: Self.memoryColor)], maximum: 100)
                }
                NotchMemoryApps(store: store)
            }
        case .network:
            let metrics: [KeyPath<SystemSample, Double?>] = [\.networkDown, \.networkUp]
            let peak = history.peak(metrics, now: now, floor: 100_000)
            let stats: [NotchSystemStat] = [
                .init(label: L("system.download"), value: SystemText.rate(snapshot.networkDownRate, locale: locale),
                      color: NotchSystemPalette.down, symbol: "arrow.down"),
                .init(label: L("system.upload"), value: SystemText.rate(snapshot.networkUpRate, locale: locale),
                      color: NotchSystemPalette.up, symbol: "arrow.up"),
                .init(label: L("system.peak"), value: SystemText.rate(history.peak(metrics, now: now, floor: 0), locale: locale))
            ]
            NotchSystemDetail(title: L("system.network"), symbol: "network", color: NotchSystemPalette.down, value: nil, stats: stats,
                              accessibilityValue: summary(nil, stats)) {
                NotchSparkline(series: [.init(runs: history.segments(\.networkDown, now: now), color: NotchSystemPalette.down),
                                        .init(runs: history.segments(\.networkUp, now: now), color: NotchSystemPalette.up)],
                               maximum: peak)
            }
        case .disk:
            let metrics: [KeyPath<SystemSample, Double?>] = [\.diskRead, \.diskWrite]
            let free = snapshot.diskFreeBytes.map { SystemText.free($0, locale: locale) }
            let stats: [NotchSystemStat] = [
                .init(label: L("system.read"), value: SystemText.rate(snapshot.diskReadRate, locale: locale),
                      color: NotchSystemPalette.diskRead, symbol: "arrow.down"),
                .init(label: L("system.write"), value: SystemText.rate(snapshot.diskWriteRate, locale: locale),
                      color: NotchSystemPalette.diskWrite, symbol: "arrow.up")
            ]
            let storage = snapshot.storage
            let capacity: [NotchSystemStat] = storage.map { storage in
                [.init(label: L("system.used"), value: SystemText.capacity(storage.usedBytes, locale: locale), color: diskColor(storage)),
                 .init(label: L("system.capacity"), value: SystemText.capacity(storage.totalBytes, locale: locale))]
            } ?? []
            VStack(spacing: 8) {
                NotchSystemDetail(title: L("system.disk"), symbol: "internaldrive", color: diskColor(storage), value: free,
                                  stats: capacity + stats, accessibilityValue: summary(free, capacity + stats)) {
                    NotchSparkline(series: [.init(runs: history.segments(\.diskRead, now: now), color: NotchSystemPalette.diskRead),
                                            .init(runs: history.segments(\.diskWrite, now: now), color: NotchSystemPalette.diskWrite)],
                                   maximum: history.peak(metrics, now: now, floor: 100_000))
                }
                NotchStorageCleanupRow(scanner: .shared)
            }
        case .battery:
            let level = snapshot.batteryPercent ?? 0
            let phase = snapshot.batteryPhase ?? (snapshot.isCharging == true ? .charging : .onBattery)
            let color = batteryColor(level, phase: phase)
            let value = NotchLive.percent(level, locale: locale)
            let stats: [NotchSystemStat] = [
                phase.localizationKey.map { .init(label: nil, value: L($0), color: color) },
                batteryTime(snapshot).map { .init(label: nil, value: $0, color: Color.white.opacity(0.8)) },
                // Health only once it is worn; "Good" would be noise.
                snapshot.batteryHealth == "Good" ? nil
                    : SystemText.health(snapshot.batteryHealth).map { .init(label: L("system.health"), value: $0) }
            ].compactMap { $0 }
            NotchSystemDetail(title: L("system.battery"), symbol: phase == .onBattery ? "battery.75percent" : "battery.100percent.bolt",
                              color: color, value: value, stats: stats,
                              accessibilityValue: ([value] + stats.map { [$0.label, $0.value].compactMap { $0 }.joined(separator: " ") })
                                  .joined(separator: ", ")) {
                NotchBatteryBar(level: level, color: color, height: 10, alignment: .center)
            }
        case .keepAwake, .brightness:
            EmptyView()
        }
    }

    /// VoiceOver reads the reading, then each number with its label.
    private func summary(_ value: String?, _ stats: [NotchSystemStat]) -> String {
        ([value].compactMap { $0 } + stats.map { [$0.label, $0.value].compactMap { $0 }.joined(separator: " ") }).joined(separator: ", ")
    }

    private func batteryTime(_ snapshot: SystemSnapshot) -> String? {
        guard let minutes = snapshot.batteryMinutes else { return nil }
        return String(format: L(snapshot.isCharging == true ? "system.timeToFull" : "system.timeLeft"), SystemText.minutes(minutes))
    }

    private func batteryColor(_ value: Double, phase: BatteryPhase) -> Color {
        phase != .onBattery ? Self.cpuColor : value < 20 ? NotchLive.alertRed : NovaMetricColor.batteryOnBlack
    }

    static func batterySymbol(_ phase: BatteryPhase) -> String {
        switch phase {
        case .onBattery: "battery.75percent"
        case .charging: "bolt.fill"
        case .charged: "battery.100percent.bolt"
        case .pluggedIn: "powerplug.fill"
        }
    }

    /// Reduce Motion keeps one note still: the plug state when there is one, otherwise the time.
    private func batteryNote(_ phase: BatteryPhase, minutes: Int?, at date: Date) -> String? {
        let note = reduceMotion ? phase.notes(minutes: minutes).first : phase.note(minutes: minutes, at: date)
        switch note {
        case .phase: return phase.localizationKey.map(L)
        case .minutes(let value): return SystemText.minutes(value)
        case nil: return nil
        }
    }

    private func diskColor(_ storage: StorageSummary?) -> Color {
        storage?.isLow == true ? NotchLive.alertRed : NotchSystemPalette.diskRead
    }

    static func pressureColor(_ level: MemoryPressureLevel) -> Color {
        switch level {
        case .normal: cpuColor
        case .warning: NotchSystemPalette.thermal(.warm)
        case .critical: NotchLive.alertRed
        }
    }
}

/// The heaviest regular apps while the memory detail is open, each with a two-step quit. The list is read
/// only while this view is on screen, every three seconds; a quit that does not land offers force quit.
/// Opens the storage window; shows the last reclaimable size once a scan has run.
struct NotchStorageCleanupRow: View {
    @Bindable var scanner: StorageScanner
    @Environment(\.notchControls) private var controls

    private var bytes: Int64? { scanner.hasScanned && !scanner.isScanning ? scanner.reclaimable : scanner.lastReclaimable }

    var body: some View {
        Button { StorageWindow.show() } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold)).foregroundStyle(NotchSystemPalette.diskRead)
                Text(bytes.map { String(format: L("storage.chip"), StorageText.bytes($0)) } ?? L("storage.title"))
                    .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Color.white)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.white.opacity(0.5))
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(NotchCardBackground(radius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(NotchControlStyle(shape: .rounded))
        .focusable(controls.keyboardActive)
        .onKeyPress(.space) {
            guard controls.keyboardActive else { return .ignored }
            StorageWindow.show(); return .handled
        }
        .accessibilityLabel(L("storage.title"))
    }
}

struct NotchMemoryApps: View {
    let store: AppStore
    /// Gallery stills only: fixture rows instead of this Mac's apps.
    static var galleryRows: [MemoryHogReader.Row]?
    static var galleryConfirming: Int32?

    @State private var rows: [MemoryHogReader.Row] = NotchMemoryApps.galleryRows ?? []
    @State private var confirming: Int32? = NotchMemoryApps.galleryConfirming
    @State private var quitRequested: Set<Int32> = []
    @Environment(\.notchControls) private var controls

    var body: some View {
        Group {
            if !rows.isEmpty {
                VStack(spacing: 2) {
                    ForEach(rows) { row in rowView(row) }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(NotchCardBackground(radius: 16))
            }
        }
        .task {
            guard Self.galleryRows == nil else { return }
            while !Task.isCancelled {
                await refresh()
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
        // An unanswered confirmation falls back after a few seconds.
        .task(id: confirming) {
            guard confirming != nil, Self.galleryRows == nil else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            confirming = nil
        }
    }

    private func refresh() async {
        let fresh = await MemoryHogReader.heaviest()
        guard !Task.isCancelled else { return }
        rows = fresh
        quitRequested.formIntersection(fresh.map(\.id))
    }

    private func rowView(_ row: MemoryHogReader.Row) -> some View {
        let size = SystemText.memory(row.hog.footprintBytes, locale: store.locale)
        return HStack(spacing: 8) {
            Group {
                if let icon = row.icon { Image(nsImage: icon).resizable().interpolation(.high) }
                else { Image(systemName: "app.dashed").resizable().foregroundStyle(Color.white.opacity(0.5)) }
            }
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
            Text(row.hog.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            Text(size).font(.system(size: 11.5, weight: .medium, design: .rounded)).monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.7))
            quitButton(row)
        }
        .frame(height: 24)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.hog.name + ", " + size)
    }

    @ViewBuilder private func quitButton(_ row: MemoryHogReader.Row) -> some View {
        let pid = row.hog.pid
        let force = quitRequested.contains(pid)
        let confirm = confirming == pid
        Button {
            if force { quit(pid, force: true) }
            else if confirm { quit(pid, force: false) }
            else { confirming = pid }
        } label: {
            Group {
                if force || confirm {
                    Text(L(force ? "memory.forceQuit" : "memory.quitConfirm"))
                        .font(.system(size: 10.5, weight: .semibold)).lineLimit(1).fixedSize()
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8).frame(height: 20)
                        .background(NotchLive.alertRed.opacity(force ? 0.9 : 0.7), in: Capsule())
                } else {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .focusable(controls.keyboardActive)
        .accessibilityLabel(L(force ? "memory.forceQuit" : confirm ? "memory.quitConfirm" : "memory.quit") + ", " + row.hog.name)
        .help(L(force ? "memory.forceQuit" : "memory.quit"))
    }

    private func quit(_ pid: Int32, force: Bool) {
        confirming = nil
        guard !controls.previewOnly, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return }
        if force {
            app.forceTerminate()
        } else {
            app.terminate()
        }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            // Still running after a polite quit (an unsaved document, a hung app): offer force quit next.
            if !force, !app.isTerminated { quitRequested.insert(pid) }
            await refresh()
        }
    }
}

/// Per-display software dimming. Labeled "Karartma"/"Dimming", never brightness.
struct NotchDimmingCard: View {
    let store: AppStore
    @Environment(\.notchControls) private var controls
    private var dimmer: DisplayDimmer { DisplayDimmer.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L("dimming.title"), systemImage: "sun.max.fill")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white.opacity(0.55))
            ForEach(dimmer.targets) { target in
                let level = dimmer.level(for: target.id)
                HStack(spacing: 12) {
                    Image(systemName: "display").font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.6))
                        .accessibilityHidden(true)
                    Text(target.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .frame(maxWidth: 110, alignment: .leading)
                    // Shown as brightness (100% = untouched); stored as the dimming level.
                    NotchSlider(value: Binding(get: { 1 - level }, set: { value in
                        if !controls.previewOnly { dimmer.setLevel(1 - value, for: target.id) }
                    }), range: (1 - DisplayDimming.maximumLevel)...1,
                    label: L("dimming.title") + ", " + target.name, valueText: DimmingText.value(level, locale: store.locale))
                    Text(DimmingText.value(level, locale: store.locale))
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(Color.white.opacity(level > 0 ? 0.9 : 0.6))
                        .frame(width: 44, alignment: .trailing)
                }
            }
        }
        .notchCard(padding: 12, radius: 16)
    }
}

/// Drawn slider matching the notch's black surface; keyboard and VoiceOver adjust in 10% steps.
struct NotchSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var label: String
    var valueText: String
    @Environment(\.notchControls) private var controls
    private let knob: CGFloat = 16

    private var fraction: CGFloat {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? CGFloat(min(1, max(0, (value - range.lowerBound) / span))) : 0
    }

    var body: some View {
        GeometryReader { proxy in
            let travel = max(1, proxy.size.width - knob)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14)).frame(height: 6)
                Capsule().fill(Color.white.opacity(0.85)).frame(width: knob / 2 + travel * fraction, height: 6)
                Circle().fill(.white).frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                    .offset(x: travel * fraction)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                let position = min(1, max(0, (gesture.location.x - knob / 2) / travel))
                value = range.lowerBound + Double(position) * (range.upperBound - range.lowerBound)
            })
        }
        .frame(height: 20)
        .focusable(controls.keyboardActive)
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(valueText)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private func step(_ direction: Double) {
        let next = ((value * 10).rounded() + direction) / 10
        value = min(range.upperBound, max(range.lowerBound, next))
    }
}

@MainActor enum DimmingText {
    static func value(_ level: Double, locale: Locale) -> String {
        (1 - level).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }
}

struct NotchClockModule: View {
    let store: AppStore
    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 14) {
            Text(store.now.formatted(.dateTime.hour().minute().locale(store.locale)))
                .font(.novaNumber(56)).monospacedDigit()
            Text(store.now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(store.locale)))
                .font(.system(size: 15, weight: .medium)).foregroundStyle(Color.white.opacity(0.6))
            Spacer(minLength: 0)
        }
        .notchCard(padding: 16)
        .accessibilityElement(children: .combine)
    }
}

/// Wings and peek text for running downloads: "42 %", or the count while any size is unknown.
enum NotchDownloadText {
    @MainActor static func amount(_ state: DownloadActivityState, locale: Locale) -> String {
        if let percent = DownloadActivityState.percent(state.fraction) {
            return (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
        }
        return state.items.count.formatted(.number.locale(locale)) + " ↓"
    }
}
