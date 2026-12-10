import AppKit
import SwiftUI

/// Per-app volume in the style of the Control Center sound module: one rounded section,
/// a header, then one row per app with its icon, live level, a 0–200 % slider, EQ and mute.
/// Menu bar panel and settings; the notch Sound tab draws its own rows.
struct AppVolumeView: View {
    var compact = false
    /// Slot under the header for an output-device row.
    var header: AnyView?
    /// Draws the section's own rounded fill; the menu bar panel turns it off and wraps the view in its card.
    var card = true
    /// The app whose EQ strip is open; set by tapping its EQ button (the gallery passes one).
    @State var openEqualizer: String?
    private let controller = AppAudioController.shared
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var width: CGFloat = 320

    init(compact: Bool = false, header: AnyView? = nil, card: Bool = true, openEqualizer: String? = nil) {
        self.compact = compact
        self.header = header
        self.card = card
        _openEqualizer = State(initialValue: openEqualizer)
    }

    static let rowHeight: CGFloat = 34
    static let rowSpacing: CGFloat = 4
    static let equalizerHeight: CGFloat = 46
    static let visibleRows = 5
    private var radius: CGFloat { compact ? 16 : 14 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            standardTitleRow
            if let header { header }
            content
        }
        .padding(card ? 12 : 0)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            if card {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.35 : 0.07), lineWidth: 1)
                    }
                    .accessibilityHidden(true)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(.snappy(duration: 0.2), value: controller.apps.map(\.bundleID))
        .animation(.snappy(duration: 0.2), value: controller.permissionDenied)
        .animation(.snappy(duration: 0.22), value: openEqualizer)
        .onAppear { controller.setVisible(true) }
        .onDisappear { controller.setVisible(false) }
    }

    private var standardTitleRow: some View {
        HStack(spacing: 8) {
            if compact {
                NovaIconTile(symbol: "speaker.wave.2.fill", color: .pink, size: 20)
            } else {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityHidden(true)
            }
            Text(L("volume.title"))
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var content: some View {
        if compact, controller.permissionDenied {
            // Without access the rows cannot change anything, so the panel shows only the way to grant it.
            AppVolumePermissionCard { controller.openPrivacySettings() }
        } else {
            standardContent
        }
    }

    @ViewBuilder private var standardContent: some View {
        if controller.permissionDenied {
            AppVolumeStateRow(symbol: "lock.fill", tint: .orange, text: L("volume.permission"),
                              action: (L("settings.systemSettings"), { controller.openPrivacySettings() }))
        }
        if controller.apps.isEmpty {
            if !controller.permissionDenied {
                AppVolumeStateRow(symbol: "speaker.slash.fill", tint: .secondary, text: L("volume.empty"), action: nil)
            }
        } else if controller.apps.count > Self.visibleRows {
            let open = controller.apps.contains { $0.bundleID == openEqualizer }
            ScrollView(.vertical) { rows }
                .scrollIndicators(.automatic)
                .frame(height: CGFloat(Self.visibleRows) * Self.rowHeight + CGFloat(Self.visibleRows - 1) * Self.rowSpacing
                       + (open ? Self.equalizerHeight + Self.rowSpacing : 0))
        } else {
            rows
        }
    }

    private var rows: some View {
        VStack(spacing: Self.rowSpacing) {
            ForEach(controller.apps) { app in
                AppVolumeRow(app: app, compact: compact, nameWidth: min(150, max(72, width * (compact ? 0.35 : 0.3))),
                             equalizerOpen: openEqualizer == app.bundleID) {
                    openEqualizer = openEqualizer == app.bundleID ? nil : app.bundleID
                }
                if openEqualizer == app.bundleID {
                    AppEqualizerStrip(bundleID: app.bundleID, appName: app.name)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }
}

/// Menu bar panel: the missing audio permission as one block, a lock tile, the reason and the way to fix it.
private struct AppVolumePermissionCard: View {
    let open: () -> Void
    @Environment(\.notchControls) private var controls

    var body: some View {
        HStack(spacing: 10) {
            NovaIconTile(symbol: "lock.fill", color: .orange, size: 28)
            Text(L("volume.permission"))
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button { if !controls.previewOnly { open() } } label: {
                Text(L("settings.systemSettings"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Color.orange, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
        .padding(10)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// One-line empty, permission or error state: icon, text and an optional action.
private struct AppVolumeStateRow: View {
    let symbol: String
    let tint: Color
    let text: String
    let action: (title: String, run: () -> Void)?
    @Environment(\.notchControls) private var controls

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            if let action {
                Button { if !controls.previewOnly { action.run() } } label: {
                    Text(action.title)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(Color.primary.opacity(0.1), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(minHeight: AppVolumeView.rowHeight)
        .accessibilityElement(children: .contain)
    }
}

private struct AppVolumeRow: View {
    let app: AppAudioEntry
    var compact = false
    let nameWidth: CGFloat
    let equalizerOpen: Bool
    let toggleEqualizer: () -> Void
    private let controller = AppAudioController.shared
    @Environment(\.notchControls) private var controls

    var body: some View {
        let muted = controller.isMuted(app.bundleID)
        let volume = controller.volume(for: app.bundleID)
        let issue = controller.tapIssues[app.bundleID]
        let eqActive = controller.isEqualizerActive(app.bundleID)
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                icon
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    AppLevelMeter(bundleID: app.bundleID, muted: muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: nameWidth)
            .opacity(app.isPlaying ? 1 : 0.45)
            .accessibilityHidden(true)

            AppVolumeSlider(value: volume, muted: muted, active: app.isPlaying) { value in
                if !controls.previewOnly { controller.setVolume(value, for: app.bundleID) }
            }
            .accessibilityLabel(app.name)
            .accessibilityValue(muted ? percent(volume) + ", " + L("volume.muted") : percent(volume))

            if let issue {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 36, alignment: .trailing)
                    .help(L(issue))
                    .accessibilityLabel(L(issue))
            } else {
                Text(percent(volume))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(volume > 1 && !muted ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .opacity(muted ? 0.5 : 1)
                    .frame(width: 36, alignment: .trailing)
                    .accessibilityHidden(true)
            }

            roundButton(symbol: "slider.vertical.3", on: eqActive || equalizerOpen, tint: eqActive ? .accentColor : .primary,
                        label: L("volume.eq.toggle") + ", " + app.name, action: toggleEqualizer)
                .accessibilityAddTraits(equalizerOpen ? .isSelected : [])

            roundButton(symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill", on: muted, tint: .red,
                        label: L(muted ? "volume.unmute" : "volume.mute") + ", " + app.name) {
                if !controls.previewOnly { controller.toggleMute(for: app.bundleID) }
            }
            .help(L(muted ? "volume.unmute" : "volume.mute"))
        }
        .frame(height: AppVolumeView.rowHeight)
    }

    /// 24 pt circle: tinted while on, a faint fill otherwise.
    private func roundButton(symbol: String, on: Bool, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(on ? AnyShapeStyle(tint) : AnyShapeStyle(.secondary))
                .frame(width: 24, height: 24)
                .background(on ? tint.opacity(0.18) : Color.primary.opacity(0.08), in: Circle())
                .contentTransition(.symbolEffect(.replace))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var icon: some View {
        Group {
            if let icon = app.icon {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: "app.fill").resizable().foregroundStyle(.secondary)
            }
        }
        .frame(width: compact ? 20 : 24, height: compact ? 20 : 24)
        .clipShape(RoundedRectangle(cornerRadius: compact ? 5 : 0, style: .continuous))
    }

    /// Locale-aware, like the brightness labels ("%100" in Turkish).
    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)).locale(Localization.shared.locale))
    }
}

/// Thin live level under the app name: green, then amber near full scale, red at the top.
/// Reads `levels` on its own so the 15 Hz updates redraw only this bar. No measurement, no bar.
private struct AppLevelMeter: View {
    let bundleID: String
    let muted: Bool
    private let controller = AppAudioController.shared

    var body: some View {
        if let level = controller.levels[bundleID] {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    LinearGradient(stops: [.init(color: .green, location: 0), .init(color: .green, location: 0.7),
                                           .init(color: .yellow, location: 0.86), .init(color: .red, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: proxy.size.width)
                        .mask(alignment: .leading) {
                            Capsule().frame(width: max(0, proxy.size.width * CGFloat(level)))
                        }
                        .opacity(muted ? 0.3 : 0.9)
                }
            }
            .frame(height: 3)
            .animation(.linear(duration: 0.066), value: level)
        } else {
            Color.clear.frame(height: 3)
        }
    }
}

/// Bass, mid and treble for one app, ±12 dB, with an on/off switch and reset.
/// `plain` drops the strip's own fill, for the notch where it sits in the row list.
struct AppEqualizerStrip: View {
    let bundleID: String
    let appName: String
    var plain = false
    private let controller = AppAudioController.shared
    @Environment(\.notchControls) private var controls

    var body: some View {
        let eq = controller.equalizer(for: bundleID)
        let enabled = controller.isEqualizerEnabled(bundleID)
        HStack(spacing: 10) {
            Button { if !controls.previewOnly { controller.setEqualizerEnabled(!enabled, for: bundleID) } } label: {
                Text(L("volume.eq"))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(enabled ? Color.white : Color.secondary)
                    .frame(width: 30, height: 20)
                    .background(enabled ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.1)), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("volume.eq.toggle") + ", " + appName)
            .accessibilityAddTraits(enabled ? [.isToggle, .isSelected] : .isToggle)

            band("volume.eq.low", eq.low) { var next = eq; next.low = $0; set(next) }
            band("volume.eq.mid", eq.mid) { var next = eq; next.mid = $0; set(next) }
            band("volume.eq.high", eq.high) { var next = eq; next.high = $0; set(next) }

            Button { set(.flat) } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Color.primary.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(eq.isFlat)
            .opacity(eq.isFlat ? 0.4 : 1)
            .help(L("volume.eq.reset"))
            .accessibilityLabel(L("volume.eq.reset") + ", " + appName)
        }
        .padding(.horizontal, plain ? 0 : 10)
        .frame(height: plain ? 36 : AppVolumeView.equalizerHeight)
        .background(plain ? Color.clear : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .opacity(enabled || eq.isFlat ? 1 : 0.6)
        .accessibilityElement(children: .contain)
    }

    private func set(_ eq: Equalizer) {
        if !controls.previewOnly { controller.setEqualizer(eq, for: bundleID) }
    }

    private func band(_ key: String, _ value: Double, onChange: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Text(L(key)).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 2)
                Text(Self.signed(value))
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(abs(value) < 0.05 ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                    .lineLimit(1)
            }
            .accessibilityHidden(true)
            EqualizerBandSlider(value: value, onChange: onChange)
                .accessibilityLabel(L(key))
                .accessibilityValue(Self.decibels(value))
        }
        .frame(maxWidth: .infinity)
    }

    /// "+4"; the unit is spoken by VoiceOver, not drawn, so three bands fit a narrow card.
    static func signed(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return (rounded > 0 ? "+" : "") + "\(rounded)"
    }

    static func decibels(_ value: Double) -> String { signed(value) + " dB" }
}

/// Bipolar ±12 dB track: fill grows from the centre detent; drags snap to whole dB and to 0.
private struct EqualizerBandSlider: View {
    let value: Double
    let onChange: (Double) -> Void
    @Environment(\.notchControls) private var controls
    @State private var dragging = false
    private let range = Equalizer.range
    private let knob: CGFloat = 10

    var body: some View {
        GeometryReader { geometry in
            let travel = max(1, geometry.size.width - knob)
            let span = range.upperBound - range.lowerBound
            let fraction = CGFloat((min(range.upperBound, max(range.lowerBound, value)) - range.lowerBound) / span)
            let centre = knob / 2 + travel / 2
            let position = knob / 2 + travel * fraction
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.14)).frame(height: 3)
                Capsule().fill(.tint)
                    .frame(width: abs(position - centre), height: 3)
                    .offset(x: min(position, centre))
                Capsule().fill(Color.primary.opacity(0.45))
                    .frame(width: 1.5, height: 8)
                    .offset(x: centre - 0.75)
                Circle().fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                    .frame(width: knob, height: knob)
                    .scaleEffect(dragging ? 1.2 : 1)
                    .offset(x: travel * fraction)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    dragging = true
                    let position = Double(min(1, max(0, (drag.location.x - knob / 2) / travel)))
                    onChange((range.lowerBound + position * span).rounded())
                }
                .onEnded { _ in dragging = false })
        }
        .frame(height: 16)
        .frame(minWidth: 40)
        .animation(.snappy(duration: 0.15), value: dragging)
        .focusable(controls.keyboardActive)
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .accessibilityElement()
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private func step(_ delta: Double) {
        onChange(Equalizer.clamp((value + delta).rounded()))
    }
}

/// Thin track over 0–200 % with a detent tick at 100 % that the drag snaps to; the part above
/// 100 % turns orange. Keyboard and VoiceOver adjust in 5 % steps.
private struct AppVolumeSlider: View {
    let value: Double
    let muted: Bool
    let active: Bool
    let onChange: (Double) -> Void
    @Environment(\.notchControls) private var controls
    @State private var dragging = false
    private let range = AppVolumeSettings.range
    private let track: CGFloat = 4
    private let knob: CGFloat = 12

    var body: some View {
        GeometryReader { geometry in
            let travel = max(1, geometry.size.width - knob)
            let span = range.upperBound - range.lowerBound
            let fraction = CGFloat(min(1, max(0, (value - range.lowerBound) / span)))
            let unity = CGFloat((1 - range.lowerBound) / span)
            let fill = muted ? Color.primary.opacity(0.25) : Color.primary.opacity(active ? 0.9 : 0.55)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.14)).frame(height: track)
                // One shape with a hard stop at 100 %, so white and orange meet without a seam.
                Capsule()
                    .fill(NotchVolumeTick.fill(white: fill, boost: muted ? fill : Color.orange,
                                               fillWidth: knob / 2 + travel * fraction, split: knob / 2 + travel * unity))
                    .frame(width: knob / 2 + travel * fraction, height: track)
                // Detent at 100 %, outside the track with a 1 pt gap.
                VStack(spacing: track + 2) {
                    Rectangle().frame(width: 1, height: 2.5)
                    Rectangle().frame(width: 1, height: 2.5)
                }
                .foregroundStyle(Color.primary.opacity(0.45))
                .offset(x: NotchVolumeTick.x(knob / 2 + travel * unity))
                Circle().fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .frame(width: knob, height: knob)
                    .scaleEffect(dragging ? 1.15 : 1)
                    .offset(x: travel * fraction)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    dragging = true
                    let position = Double(min(1, max(0, (drag.location.x - knob / 2) / travel)))
                    var next = range.lowerBound + position * span
                    if abs(next - 1) < 0.05 { next = 1 }
                    onChange((next * 100).rounded() / 100)
                }
                .onEnded { _ in dragging = false })
        }
        .frame(height: 20)
        .frame(minWidth: 60)
        .animation(.snappy(duration: 0.15), value: dragging)
        .focusable(controls.keyboardActive)
        .onKeyPress(.leftArrow) { step(-0.05); return .handled }
        .onKeyPress(.rightArrow) { step(0.05); return .handled }
        .accessibilityElement()
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(0.05)
            case .decrement: step(-0.05)
            @unknown default: break
            }
        }
    }

    private func step(_ delta: Double) {
        onChange(min(range.upperBound, max(range.lowerBound, ((value + delta) * 100).rounded() / 100)))
    }
}
