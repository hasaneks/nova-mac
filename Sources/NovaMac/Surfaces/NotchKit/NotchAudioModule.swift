import SwiftUI

/// Sound tab: one surface. The output row (device, volume, mute) sits on top; below it the apps
/// playing sound, or, while the device name is tapped, the outputs and Bluetooth audio devices.
/// Every row has a fixed height, so live meters never move the layout.
struct NotchAudioModule: View {
    let store: AppStore
    let isPrivate: Bool
    @State private var devicesOpen: Bool
    @State private var openEqualizer: String?
    @State private var showsAllApps: Bool

    /// The gallery passes an open EQ strip, the open device list or every app.
    init(store: AppStore, isPrivate: Bool, openEqualizer: String? = nil, devicesOpen: Bool = false, showsAllApps: Bool = false) {
        self.store = store
        self.isPrivate = isPrivate
        _openEqualizer = State(initialValue: openEqualizer)
        _devicesOpen = State(initialValue: devicesOpen)
        _showsAllApps = State(initialValue: showsAllApps)
    }

    /// Shared columns, so the output row and the app rows line up.
    enum Layout {
        static let leading: CGFloat = 228
        static let percent: CGFloat = 44
        static let trailingButton: CGFloat = 24
        static let gap: CGFloat = 12
        static let rowHeight: CGFloat = 30
        static let rowSpacing: CGFloat = 4
        static let headerHeight: CGFloat = 40
        static let padding: CGFloat = 12
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NotchOutputRow(store: store, isPrivate: isPrivate, devicesOpen: $devicesOpen)
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                .padding(.vertical, 8)
                .accessibilityHidden(true)
            Group {
                if devicesOpen {
                    NotchOutputPicker(store: store, isPrivate: isPrivate) { devicesOpen = false }
                        .transition(.opacity)
                } else {
                    NotchAppVolumeList(openEqualizer: $openEqualizer, showsAll: $showsAllApps)
                        .transition(.opacity)
                }
            }
        }
        .padding(Layout.padding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(NotchCardBackground(radius: 20))
        .fixedSize(horizontal: false, vertical: true)
        .animation(.snappy(duration: 0.22), value: devicesOpen)
        .onAppear { OutputDeviceController.shared.viewAppeared() }
        .onDisappear { OutputDeviceController.shared.viewDisappeared() }
    }
}

/// Current output as a disclosure, the main volume with its percent, and mute in the trailing column.
private struct NotchOutputRow: View {
    let store: AppStore
    let isPrivate: Bool
    @Binding var devicesOpen: Bool
    @Environment(\.notchControls) private var controls
    private var output: OutputDeviceController { OutputDeviceController.shared }
    private typealias Layout = NotchAudioModule.Layout

    var body: some View {
        let level = output.muted ? 0 : output.volume
        let name = output.current?.displayName(isPrivate: isPrivate) ?? L("status.noData")
        HStack(spacing: Layout.gap) {
            Button { devicesOpen.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: output.current?.symbol ?? "speaker.wave.2")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(devicesOpen ? 0.2 : 0.1), in: Circle())
                        .accessibilityHidden(true)
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .rotationEffect(.degrees(devicesOpen ? 180 : 0))
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .padding(.trailing, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(NotchControlStyle(shape: .capsule))
            .frame(width: Layout.leading, alignment: .leading)
            .help(name)
            .accessibilityLabel(L("audio.output"))
            .accessibilityValue(name)
            .accessibilityAddTraits(devicesOpen ? .isSelected : [])

            NotchVolumeBar(value: Binding(get: { level }, set: { value in
                if !controls.previewOnly { output.setVolume(value) }
            }), muted: output.muted, label: L("audio.output") + ", " + name,
               valueText: NotchLive.percent(level * 100, locale: store.locale), thickness: 8)
            .disabled(!output.canSetVolume)

            Text(NotchLive.percent(level * 100, locale: store.locale))
                .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundStyle(output.muted ? Color.white.opacity(0.4) : .white)
                .lineLimit(1)
                .frame(width: Layout.percent, alignment: .trailing)
                .accessibilityHidden(true)

            NotchIconButton(symbol: output.levelSymbol, label: L(output.muted ? "volume.unmute" : "volume.mute"),
                            size: Layout.trailingButton, iconSize: 10,
                            fill: output.muted ? NotchLive.alertRed.opacity(0.22) : Color.white.opacity(0.1),
                            foreground: output.muted ? NotchLive.alertRed : Color.white.opacity(0.8)) { output.toggleMute() }
                .disabled(!output.canMute)
        }
        .frame(height: Layout.headerHeight)
    }
}

/// Up to four apps, then "+N" for the rest; the permission or empty state takes one row.
private struct NotchAppVolumeList: View {
    @Binding var openEqualizer: String?
    @Binding var showsAll: Bool
    private let controller = AppAudioController.shared
    private typealias Layout = NotchAudioModule.Layout
    static let equalizerHeight: CGFloat = 36
    /// Tallest scrolling list: the module stays inside the notch's body height.
    static let maxListHeight: CGFloat = 200

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.rowSpacing) {
            if controller.permissionDenied {
                NotchAudioStateRow(symbol: "lock.fill", tint: .orange, text: L("volume.permission"),
                                   action: (L("settings.systemSettings"), { controller.openPrivacySettings() }))
            }
            if controller.apps.isEmpty {
                if !controller.permissionDenied {
                    NotchAudioStateRow(symbol: "speaker.slash.fill", tint: Color.white.opacity(0.45), text: L("volume.empty"), action: nil)
                }
            } else {
                let apps = Array(controller.apps.prefix(SoundAppList.visibleCount(total: controller.apps.count, expanded: showsAll)))
                let height = Self.height(rows: apps.count, equalizer: apps.contains { $0.bundleID == openEqualizer })
                if height > Self.maxListHeight {
                    NotchScroll { rows(apps) }.frame(height: Self.maxListHeight)
                } else {
                    rows(apps)
                }
                if SoundAppList.hiddenCount(total: controller.apps.count) > 0 { moreButton }
            }
        }
        .animation(.snappy(duration: 0.2), value: controller.apps.map(\.bundleID))
        .animation(.snappy(duration: 0.22), value: openEqualizer)
        .animation(.snappy(duration: 0.22), value: showsAll)
        .onAppear { controller.setVisible(true) }
        .onDisappear { controller.setVisible(false) }
    }

    static func height(rows: Int, equalizer: Bool) -> CGFloat {
        CGFloat(SoundAppList.height(rows: rows, equalizer: equalizer, rowHeight: Layout.rowHeight,
                                    spacing: Layout.rowSpacing, equalizerHeight: equalizerHeight))
    }

    private func rows(_ apps: [AppAudioEntry]) -> some View {
        VStack(spacing: Layout.rowSpacing) {
            ForEach(apps) { app in
                NotchAppVolumeRow(app: app, equalizerOpen: openEqualizer == app.bundleID) {
                    openEqualizer = openEqualizer == app.bundleID ? nil : app.bundleID
                }
                if openEqualizer == app.bundleID {
                    AppEqualizerStrip(bundleID: app.bundleID, appName: app.name, plain: true)
                        .padding(.leading, 34)
                        .padding(.trailing, Layout.trailingButton + 8)
                        .transition(.opacity)
                }
            }
        }
    }

    private var moreButton: some View {
        let hidden = SoundAppList.hiddenCount(total: controller.apps.count)
        return Button { showsAll.toggle() } label: {
            Group {
                if showsAll {
                    Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold))
                } else {
                    Text(verbatim: "+\(hidden)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                }
            }
            .foregroundStyle(Color.white.opacity(0.7))
            .frame(width: 44, height: 22)
            .background(Color.white.opacity(0.08), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
        .accessibilityLabel(L(showsAll ? "volume.showFewer" : "volume.showAll"))
        .accessibilityValue(showsAll ? "" : "+\(hidden)")
    }
}

/// App icon (tap to mute), name, volume bar with the live level inside its fill, percent, EQ.
private struct NotchAppVolumeRow: View {
    let app: AppAudioEntry
    let equalizerOpen: Bool
    let toggleEqualizer: () -> Void
    private let controller = AppAudioController.shared
    @Environment(\.notchControls) private var controls
    private typealias Layout = NotchAudioModule.Layout

    var body: some View {
        let muted = controller.isMuted(app.bundleID)
        let volume = controller.volume(for: app.bundleID)
        let issue = controller.tapIssues[app.bundleID]
        let eqActive = controller.isEqualizerActive(app.bundleID)
        HStack(spacing: Layout.gap) {
            HStack(spacing: 10) {
                Button { if !controls.previewOnly { controller.toggleMute(for: app.bundleID) } } label: {
                    icon(muted: muted)
                }
                .buttonStyle(NotchControlStyle(shape: .rounded))
                .help(L(muted ? "volume.unmute" : "volume.mute"))
                .accessibilityLabel(L(muted ? "volume.unmute" : "volume.mute") + ", " + app.name)
                Text(app.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(app.isPlaying && !muted ? 1 : 0.55))
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(app.name)
                    .accessibilityHidden(true)
            }
            .frame(width: Layout.leading)

            NotchAppVolumeBar(bundleID: app.bundleID, value: volume, muted: muted, active: app.isPlaying) { value in
                if !controls.previewOnly { controller.setVolume(value, for: app.bundleID) }
            }
            .accessibilityLabel(app.name)
            .accessibilityValue(muted ? percent(volume) + ", " + L("volume.muted") : percent(volume))

            Group {
                if let issue {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.orange)
                        .help(L(issue))
                        .accessibilityLabel(L(issue))
                } else {
                    Text(percent(volume))
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(muted ? Color.white.opacity(0.35) : volume > 1 ? Color.orange : Color.white.opacity(0.7))
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: Layout.percent, alignment: .trailing)

            Button(action: toggleEqualizer) {
                Image(systemName: "slider.vertical.3")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(eqActive ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.white.opacity(equalizerOpen ? 0.9 : 0.5)))
                    .frame(width: Layout.trailingButton, height: Layout.trailingButton)
                    .background(Color.white.opacity(equalizerOpen ? 0.16 : 0.06), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(NotchControlStyle(shape: .circle))
            .help(L("volume.eq.toggle"))
            .accessibilityLabel(L("volume.eq.toggle") + ", " + app.name)
            .accessibilityAddTraits(equalizerOpen ? .isSelected : [])
        }
        .frame(height: Layout.rowHeight)
    }

    private func icon(muted: Bool) -> some View {
        Group {
            if let icon = app.icon {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: "app.fill").resizable().foregroundStyle(Color.white.opacity(0.5))
            }
        }
        .frame(width: 24, height: 24)
        .opacity(muted ? 0.35 : app.isPlaying ? 1 : 0.6)
        .overlay(alignment: .bottomTrailing) {
            if muted {
                Image(systemName: "speaker.slash.fill")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 14, height: 14)
                    .background(NotchLive.alertRed, in: Circle())
                    .offset(x: 3, y: 3)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: 24, height: Layout.rowHeight)
        .contentShape(Rectangle())
    }

    private func percent(_ value: Double) -> String {
        NotchLive.percent(value * 100, locale: Localization.shared.locale)
    }
}

/// 0–200 % track with a detent at 100 % that drags snap to; above it the fill turns orange.
/// A measuring app's live level lights its fill from the left; only that layer redraws at 15 Hz.
private struct NotchAppVolumeBar: View {
    let bundleID: String
    let value: Double
    let muted: Bool
    let active: Bool
    let onChange: (Double) -> Void
    @Environment(\.notchControls) private var controls
    @Environment(\.isEnabled) private var isEnabled
    @State private var dragging = false
    private let range = AppVolumeSettings.range
    private let thickness: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let span = range.upperBound - range.lowerBound
            let fraction = CGFloat(min(1, max(0, (value - range.lowerBound) / span)))
            let unity = CGFloat((1 - range.lowerBound) / span)
            let fillWidth = width * fraction
            let height = dragging ? thickness + 3 : thickness
            let tick = NotchVolumeTick.x(width * unity)
            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    NotchVolumeFill(fillWidth: fillWidth, split: width * unity, muted: muted, bright: false)
                        .opacity(muted || active ? 1 : 0.6)
                    if !muted, active {
                        NotchAppLevelLight(bundleID: bundleID, fillWidth: fillWidth) {
                            NotchVolumeFill(fillWidth: fillWidth, split: width * unity, muted: false, bright: true)
                        }
                    }
                }
                .frame(height: height)
                // 100 % detent outside the bar with a 1 pt gap, so it never sits on the fill.
                VStack(spacing: height + 2) {
                    Rectangle().frame(width: 1, height: 3)
                    Rectangle().frame(width: 1, height: 3)
                }
                .foregroundStyle(Color.white.opacity(0.45))
                .offset(x: tick)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    dragging = true
                    let position = Double(min(1, max(0, drag.location.x / max(1, width))))
                    var next = range.lowerBound + position * span
                    if abs(next - 1) < 0.05 { next = 1 }
                    onChange((next * 100).rounded() / 100)
                }
                .onEnded { _ in dragging = false })
        }
        .frame(height: 30)
        .frame(minWidth: 60)
        .opacity(isEnabled ? 1 : 0.4)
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

/// The filled part of an app bar as one shape: white to 100 %, orange beyond, with a hard stop at
/// `split` so there is no seam. `bright` is the level-lit layer: the same fill at higher alpha.
private struct NotchVolumeFill: View {
    let fillWidth: CGFloat
    let split: CGFloat
    let muted: Bool
    let bright: Bool

    var body: some View {
        let white = muted ? Color.white.opacity(0.22) : Color.white.opacity(bright ? 0.95 : 0.55)
        let boost = muted ? white : Color.orange.opacity(bright ? 1 : 0.6)
        Capsule()
            .fill(NotchVolumeTick.fill(white: white, boost: boost, fillWidth: fillWidth, split: split))
            .frame(width: max(0, fillWidth))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Shared geometry for the volume bars' 100 % detent and two-color fill.
enum NotchVolumeTick {
    /// Leading x of a 1 pt detent centered on `center`, snapped to the 2× pixel grid.
    static func x(_ center: CGFloat) -> CGFloat { ((center - 0.5) * 2).rounded() / 2 }

    /// One gradient with a hard stop: `white` up to `split`, `boost` from there to `fillWidth`.
    static func fill(white: Color, boost: Color, fillWidth: CGFloat, split: CGFloat) -> LinearGradient {
        let stop = fillWidth > 0 ? min(1, max(0, split / fillWidth)) : 1
        return LinearGradient(stops: [.init(color: white, location: 0), .init(color: white, location: stop),
                                      .init(color: boost, location: stop), .init(color: boost, location: 1)],
                              startPoint: .leading, endPoint: .trailing)
    }
}

/// Reads `levels` on its own so the 15 Hz updates redraw only this mask. No measurement, no light:
/// the bar keeps its plain fill rather than showing a level it does not have.
private struct NotchAppLevelLight<Content: View>: View {
    let bundleID: String
    let fillWidth: CGFloat
    @ViewBuilder var content: Content
    private let controller = AppAudioController.shared

    var body: some View {
        if let level = controller.levels[bundleID] {
            content
                .mask(alignment: .leading) {
                    Rectangle().frame(width: max(0, fillWidth * CGFloat(min(1, max(0, level)))))
                }
                .animation(.linear(duration: 0.066), value: level)
                .accessibilityHidden(true)
        }
    }
}

/// One-row empty or permission state: icon, text and an optional action.
struct NotchAudioStateRow: View {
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
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.65))
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            if let action {
                Button { if !controls.previewOnly { action.run() } } label: {
                    Text(action.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.black)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(Color.white, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(NotchControlStyle(shape: .capsule))
            }
        }
        .frame(height: NotchAudioModule.Layout.rowHeight)
        .accessibilityElement(children: .contain)
    }
}

/// Thick volume track: drag anywhere, arrows and VoiceOver step by 1/16 like the keys.
struct NotchVolumeBar: View {
    @Binding var value: Double
    var muted: Bool
    var label: String
    var valueText: String
    var thickness: CGFloat = 10
    @Environment(\.notchControls) private var controls
    @Environment(\.isEnabled) private var isEnabled
    @State private var dragging = false

    var body: some View {
        GeometryReader { proxy in
            let fraction = CGFloat(min(1, max(0, value)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(muted ? Color.primary.opacity(0.3) : Color.primary)
                    .frame(width: max(proxy.size.height, proxy.size.width * fraction))
                    .opacity(fraction > 0 ? 1 : 0)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gesture in
                    dragging = true
                    value = Double(min(1, max(0, gesture.location.x / max(1, proxy.size.width))))
                }
                .onEnded { _ in dragging = false })
        }
        .frame(height: dragging ? thickness + 4 : thickness)
        .frame(height: 30)
        .opacity(isEnabled ? 1 : 0.4)
        .animation(.snappy(duration: 0.18), value: dragging)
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
        value = VolumeStep.next(value, up: direction > 0, fine: false)
    }
}

/// Output row for the menu bar panel's app volume header: the current device as a menu, the main volume
/// and mute, laid out like an app row. Menu bar panel only (a key window, where a menu is reliable);
/// the notch lists outputs inline with `NotchOutputPicker`.
struct OutputDeviceRow: View {
    @Environment(\.notchControls) private var controls
    private var output: OutputDeviceController { OutputDeviceController.shared }

    var body: some View {
        let level = output.muted ? 0 : output.volume
        HStack(spacing: 10) {
            Menu {
                ForEach(output.devices) { device in
                    Button { output.select(device) } label: {
                        Label(device.name, systemImage: device.id == output.defaultDeviceID ? "checkmark" : device.symbol)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: output.current?.symbol ?? "speaker.wave.2")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                    Text(output.current?.name ?? L("audio.output"))
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: 128, alignment: .leading)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(controls.previewOnly)
            .accessibilityLabel(L("audio.output"))
            .accessibilityValue(output.current?.name ?? "")
            NotchVolumeBar(value: Binding(get: { level }, set: { value in
                if !controls.previewOnly { output.setVolume(value) }
            }), muted: output.muted, label: L("audio.output"),
               valueText: NotchLive.percent(level * 100, locale: Localization.shared.locale), thickness: 6)
            .frame(minWidth: 60)
            .disabled(!output.canSetVolume)
            Button { if !controls.previewOnly { output.toggleMute() } } label: {
                Image(systemName: output.levelSymbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(output.muted ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .frame(width: 24, height: 24)
                    .background(output.muted ? Color.red.opacity(0.16) : Color.primary.opacity(0.08), in: Circle())
                    .contentTransition(.symbolEffect(.replace))
                    .contentShape(Circle())
            }
            .buttonStyle(NotchControlStyle(shape: .circle))
            .disabled(!output.canMute)
            .help(L(output.muted ? "volume.unmute" : "volume.mute"))
            .accessibilityLabel(L(output.muted ? "volume.unmute" : "volume.mute") + ", " + L("audio.output"))
        }
        .frame(height: AppVolumeView.rowHeight)
        .onAppear { output.viewAppeared() }
        .onDisappear { output.viewDisappeared() }
    }
}
