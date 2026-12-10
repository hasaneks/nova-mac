import SwiftUI

extension NotchMoment {
    /// HUD, device and new-track moments draw their own rows; others use the notice row.
    var drawsOwnRow: Bool { kind == .hud || kind == .device || kind == .music || level != nil }

    /// The charger and a full battery use the battery glyph row.
    var isCharging: Bool {
        switch event {
        case .charging, .full: true
        default: false
        }
    }

    @MainActor var toneColor: Color {
        switch tone {
        case .neutral: .white
        case .positive: Color(red: 0.42, green: 0.85, blue: 0.5)
        case .caution: NotchLive.awaitingYellow
        case .warning: NotchLive.alertRed
        }
    }
}

/// Volume or brightness change: icon, level bar and percent, in one slim row under the camera.
struct NotchHUDRow: View {
    let moment: NotchMoment
    let namespace: Namespace.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let height: CGFloat = 38
    static let width: CGFloat = 340

    private var isSpeaker: Bool { moment.symbol.hasPrefix("speaker") }
    private var muted: Bool { moment.symbol == "speaker.slash.fill" }

    var body: some View {
        let level = min(1, max(0, moment.level ?? 0))
        HStack(spacing: 12) {
            icon(level)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(moment.tone == .neutral ? Color.white : moment.toneColor)
                .contentTransition(.symbolEffect(.replace))
                // A bounce marks mute and unmute; level steps only fill the waves.
                .symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? false : muted)
                .frame(width: 24)
                .notchMorph("notch-lead", in: namespace)
                .accessibilityHidden(true)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16))
                    Capsule().fill(moment.tone == .caution ? Color.white.opacity(0.35) : Color.white)
                        .frame(width: max(level > 0 ? 6 : 0, proxy.size.width * level))
                }
            }
            .frame(height: 6)
            .animation(reduceMotion ? nil : NovaMotion.level, value: level)
            .notchMorph("notch-trail", in: namespace)
            Text(moment.text)
                .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.85))
                .contentTransition(.numericText(value: level))
                .animation(reduceMotion ? nil : NovaMotion.level, value: level)
                .frame(width: 40, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(moment.title)
        .accessibilityValue(moment.text)
    }

    /// The speaker fills its waves with the level, as the system HUD does.
    @ViewBuilder private func icon(_ level: Double) -> some View {
        if isSpeaker && !muted {
            Image(systemName: "speaker.wave.3.fill", variableValue: level)
        } else {
            Image(systemName: moment.symbol)
        }
    }
}

/// Device moment: a Bluetooth connection or a battery level. Once the peek shell has opened, the
/// device's own symbol springs in with a bounce, its name slides in, then its battery ring fills; a
/// device that reports no battery sends out connection waves instead. A disconnect drains the symbol
/// away. Reduce Motion and still renders draw the final state.
struct NotchDeviceMomentRow: View {
    let moment: NotchMoment
    let isPrivate: Bool
    let locale: Locale
    let namespace: Namespace.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.notchControls) private var controls
    @State private var entered = false
    @State private var ringState: Double = 0
    /// The percent appears with the fill; before it the ring would read a false "0%".
    @State private var filling = false
    @State private var bounce = 0
    @State private var goneState = false

    /// The peek shell's reveal runs first; the row's own entrance follows it.
    static let entranceDelay: Duration = .milliseconds(250)

    private var isBattery: Bool { moment.symbol.hasPrefix("battery") || moment.symbol.hasPrefix("leaf") }
    private var disconnected: Bool { moment.event == .disconnected }
    /// A connection without a battery reading (most third-party headsets publish none).
    private var waves: Bool { moment.event == .connected && moment.level == nil }
    private var animated: Bool { !reduceMotion && !controls.stillFrame }
    // Without motion every value is its final state from the first frame.
    private var shown: Bool { entered || !animated }
    private var gone: Bool { animated ? goneState : disconnected }
    private var ring: Double { animated ? ringState : (moment.level ?? 0) }
    /// A private notch keeps the product family ("AirPods Pro"), never a personal device name.
    private var title: String {
        guard isPrivate, !isBattery else { return moment.title }
        return moment.event == nil ? L("bluetooth.device") : (moment.privateText ?? L("bluetooth.device"))
    }
    private var text: String { isPrivate && moment.event == nil ? (moment.privateText ?? moment.text) : moment.text }
    private var tint: Color { moment.tone == .neutral ? Color.white.opacity(0.8) : moment.toneColor }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if disconnected {
                    // What stays once the symbol drains away.
                    Image(systemName: moment.symbol).foregroundStyle(Color.white.opacity(0.28))
                }
                Image(systemName: moment.symbol)
                    .foregroundStyle(tint)
                    .symbolEffect(.bounce, options: .nonRepeating, value: bounce)
                    .symbolEffect(.disappear.down, isActive: gone)
            }
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 40, height: 40)
            .background((moment.tone == .neutral ? Color.white : moment.toneColor).opacity(disconnected ? 0.08 : 0.14), in: Circle())
            .scaleEffect(shown ? (gone ? 0.88 : 1) : 0.4)
            .opacity(shown ? 1 : 0)
            .notchMorph("notch-lead", in: namespace)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    .foregroundStyle(moment.tone == .neutral ? Color.white.opacity(0.6) : moment.toneColor)
            }
            // The name slides in beside the symbol.
            .opacity(shown ? 1 : 0)
            .offset(x: shown || !animated ? 0 : -14)
            .animation(animated ? NovaMotion.staggered(1, base: 0.06) : nil, value: shown)
            Spacer(minLength: 0)
            if waves {
                if shown {
                    NotchConnectionWaves(color: tint, animated: animated)
                        .frame(width: 40, height: 40)
                        .transition(.opacity)
                        .notchMorph("notch-trail", in: namespace)
                        .accessibilityHidden(true)
                } else {
                    Color.clear.frame(width: 40, height: 40).accessibilityHidden(true)
                }
            } else if let level = moment.level {
                NovaRing(progress: ring, color: moment.tone == .neutral ? .white : moment.toneColor, lineWidth: 3.5) {
                    Text(NotchLive.percent(ring * 100, locale: locale))
                        .font(.system(size: 10, weight: .bold)).monospacedDigit()
                        .contentTransition(.numericText(value: ring))
                        .lineLimit(1).minimumScaleFactor(0.6).padding(4)
                        .opacity(filling || !animated ? 1 : 0)
                }
                .frame(width: 40, height: 40)
                .notchStagger(shown, index: 2, animated: animated)
                .notchMorph("notch-trail", in: namespace)
                .accessibilityHidden(true)
                // A reading that arrives after the entrance (re-read a few seconds after connecting) fills at once.
                .onAppear { if entered { fill(level) } }
            }
        }
        .onChange(of: moment.level) { _, level in if entered, let level { fill(level) } }
        .onAppear(perform: enter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([text, moment.level.map { NotchLive.percent($0 * 100, locale: locale) }]
            .compactMap { $0 }.joined(separator: ", "))
    }

    private func enter() {
        guard animated else { return }
        Task { @MainActor in
            try? await Task.sleep(for: Self.entranceDelay)
            withAnimation(NovaMotion.pop) { entered = true }
            bounce += 1
            if let level = moment.level { fill(level) }
            guard disconnected else { return }
            try? await Task.sleep(for: .milliseconds(420))
            withAnimation(.easeIn(duration: 0.3)) { goneState = true }
        }
    }

    private func fill(_ level: Double) {
        guard animated else { return }
        withAnimation(NovaMotion.fill(0.6).delay(0.18)) { ringState = level; filling = true }
    }
}

/// A connected device without a battery reading: rings spread out from a dot, twice, then the dot stays.
/// Still renders and Reduce Motion draw the rings at rest.
struct NotchConnectionWaves: View {
    let color: Color
    let animated: Bool
    @State private var spread = false

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { ring in
                let rest = Double(ring + 1) / 3
                Circle()
                    .stroke(color, lineWidth: 1.6)
                    .scaleEffect(animated ? (spread ? 1 : 0.28) : 0.3 + 0.7 * rest)
                    .opacity(animated ? (spread ? 0 : 0.9) : 0.95 - 0.6 * rest)
                    .animation(animated ? .easeOut(duration: 1.2).repeatCount(2, autoreverses: false).delay(Double(ring) * 0.28) : nil,
                               value: spread)
            }
            Circle().fill(color).frame(width: 8, height: 8)
        }
        .onAppear { if animated { spread = true } }
    }
}

/// The charger connected (or the battery filled): a bolt bounces in and the battery glyph fills from the
/// previous level to the current one. Green while charging, amber when low; a full battery glows once.
struct NotchChargingMomentRow: View {
    let moment: NotchMoment
    let locale: Locale
    let namespace: Namespace.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.notchControls) private var controls
    @State private var entered = false
    /// Starts at the previous level, so the first frame already shows where the fill comes from.
    @State private var fillState: Double
    @State private var bounce = 0
    @State private var glow = false

    init(moment: NotchMoment, locale: Locale, namespace: Namespace.ID?) {
        self.moment = moment; self.locale = locale; self.namespace = namespace
        _fillState = State(initialValue: Self.start(moment))
    }

    static let green = Color(red: 0.32, green: 0.86, blue: 0.45)
    static let amber = Color(red: 1, green: 0.74, blue: 0.2)

    private var level: Double { min(1, max(0, moment.level ?? 0)) }
    private var full: Bool { moment.event == .full || level >= 1 }
    private static func start(_ moment: NotchMoment) -> Double {
        if case .charging(let from?) = moment.event { return min(moment.level ?? 0, max(0, from)) }
        return 0
    }
    private var color: Color { !full && level <= 0.2 ? Self.amber : Self.green }
    private var state: String { L(full ? "battery.full" : "battery.charging") }
    private var animated: Bool { !reduceMotion && !controls.stillFrame }
    private var shown: Bool { entered || !animated }
    private var fillLevel: Double { animated ? fillState : level }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(color)
                .symbolEffect(.bounce, options: .nonRepeating, value: bounce)
                .frame(width: 40, height: 40)
                .background(color.opacity(0.16), in: Circle())
                .scaleEffect(shown ? 1 : 0.3)
                .opacity(shown ? 1 : 0)
                .notchMorph("notch-lead", in: namespace)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(moment.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
                Text(state).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            }
            .notchStagger(shown, index: 1, animated: animated)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Text(NotchLive.percent(fillLevel * 100, locale: locale))
                    .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(color)
                    .contentTransition(.numericText(value: fillLevel))
                    .fixedSize()
                NotchChargeBar(level: fillLevel, color: color)
                    .frame(width: 44, height: 20)
                    .shadow(color: color.opacity(glow ? 0.9 : 0), radius: glow ? 9 : 0)
            }
            .notchStagger(shown, index: 2, animated: animated)
            .notchMorph("notch-trail", in: namespace)
            .accessibilityHidden(true)
        }
        .onAppear(perform: enter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(moment.title)
        .accessibilityValue(state + ", " + NotchLive.percent(level * 100, locale: locale))
    }

    private func enter() {
        guard animated else { return }
        withAnimation(NovaMotion.pop) { entered = true }
        bounce += 1
        withAnimation(NovaMotion.fill(0.8).delay(0.15)) { fillState = level }
        guard full else { return }
        // One short glow once the fill lands.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation(.easeOut(duration: 0.25)) { glow = true }
            try? await Task.sleep(for: .milliseconds(320))
            withAnimation(.easeIn(duration: 0.45)) { glow = false }
        }
    }
}

/// Horizontal battery: outline, cap and a fill whose width animates with `level`.
struct NotchChargeBar: View {
    var level: Double
    var color: Color

    var body: some View {
        GeometryReader { proxy in
            let cap: CGFloat = 2.5
            let shell = CGSize(width: proxy.size.width - cap - 1, height: proxy.size.height)
            HStack(spacing: 1) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: shell.height * 0.3, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.45), lineWidth: 1.2)
                    RoundedRectangle(cornerRadius: shell.height * 0.18, style: .continuous)
                        .fill(color)
                        .frame(width: max(0, (shell.width - 5) * min(1, max(0, level))))
                        .padding(2.5)
                }
                .frame(width: shell.width, height: shell.height)
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Color.white.opacity(0.45))
                    .frame(width: cap, height: shell.height * 0.38)
            }
        }
    }
}

extension View {
    /// Secondary content of a moment row, after its lead: a short rise and fade, by index.
    func notchStagger(_ shown: Bool, index: Int, animated: Bool) -> some View {
        self.opacity(shown ? 1 : 0)
            .offset(y: shown || !animated ? 0 : -6)
            .animation(animated ? NovaMotion.staggered(index, base: 0.04) : nil, value: shown)
    }
}

/// Orange microphone and green camera dots, as macOS draws them, for the compact wing.
struct NotchPrivacyDots: View {
    let microphone: Bool
    let camera: Bool
    static let orange = Color(red: 1, green: 0.62, blue: 0.04)
    static let green = Color(red: 0.2, green: 0.84, blue: 0.29)

    var body: some View {
        HStack(spacing: 4) {
            if camera { Circle().fill(Self.green).frame(width: 6, height: 6) }
            if microphone { Circle().fill(Self.orange).frame(width: 6, height: 6) }
        }
        .accessibilityElement()
        .accessibilityLabel([camera ? L("privacy.camera") : nil, microphone ? L("privacy.microphone") : nil]
            .compactMap { $0 }.joined(separator: ", "))
    }
}

/// One-line moment for places that keep their own content: the open panel's header strip and the second
/// row of a hover peek that already shows the track. Every moment kind uses its symbol (or AI tool mark),
/// its title and one line, private-aware through `notice`.
struct NotchMomentLine: View {
    let store: AppStore
    let isPrivate: Bool
    let notice: (symbol: String, title: String, text: String)
    /// Glyph side; the strip is slimmer than the peek's second row.
    var lead: CGFloat = 28
    /// Ends the moment early (the strip's close button).
    var dismiss: (() -> Void)?

    private var moment: NotchMoment? { store.moments.current }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                leadGlyph
                switch NotchPeekRow.textNotice(store: store, isPrivate: isPrivate, notice: notice) {
                case .agent(_, let title, let detail): lines(title: title, text: detail ?? "")
                case .symbol(_, let title, let text): lines(title: title, text: text)
                case nil: lines(title: notice.title, text: notice.text)
                }
                Spacer(minLength: 4)
                // A HUD moment's text is its level already.
                if let level = moment?.level, moment?.kind != .hud {
                    Text(NotchLive.percent(level * 100, locale: store.locale))
                        .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.7))
                }
            }
            .accessibilityElement(children: .combine)
            if let dismiss {
                NotchIconButton(symbol: "xmark", label: L("action.close"), size: 22, iconSize: 9, fill: nil, action: dismiss)
            }
        }
    }

    @ViewBuilder private var leadGlyph: some View {
        if let image = store.notchNoticeImage, let provider = AgentStyle.provider(mark: image) {
            AgentMarkTile(provider: provider, side: lead)
        } else {
            Image(systemName: notice.symbol).font(.system(size: lead * 0.46, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: lead, height: lead)
                .background(Color.accentColor.opacity(0.2), in: Circle())
                .accessibilityHidden(true)
        }
    }

    private func lines(title: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white.opacity(0.55))
                .lineLimit(1).layoutPriority(0)
            if !text.isEmpty {
                Text(text).font(.system(size: 13, weight: .medium)).lineLimit(1).layoutPriority(1)
            }
        }
    }
}
