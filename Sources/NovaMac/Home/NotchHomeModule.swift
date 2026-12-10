import SwiftUI

/// Smart home tab: one tile per favorite device, whatever its provider, in favorite order. Tap toggles, drag across
/// a light sets its brightness, the chevron opens a detail strip (brightness, color temperature, colors, effects,
/// fan speed and modes, cover position and open/stop/close); sensors, climate and locks only show their state.
/// With favorites from several providers each tile carries its provider's glyph; a connection whose read failed
/// marks only its own tiles stale. Reads run only while this view is on screen.
struct NotchHomeModule: View {
    let store: AppStore
    let isPrivate: Bool
    @Environment(\.notchControls) private var controls
    private var home: SmartHomeStore { SmartHomeStore.shared }

    static let columns = 4
    static let tileHeight: CGFloat = 78
    static let spacing: CGFloat = 8

    var body: some View {
        content
            .smartHomeVisibility(!controls.previewOnly, surface: .notch)
    }

    @ViewBuilder private var content: some View {
        switch home.availability {
        case .ready:
            grid
        case .loading:
            if let reason = HomeText.availability(home) {
                NotchUnavailable(symbol: reason.symbol, title: L("notch.content.home"), status: reason.status).notchCard()
            }
        default:
            if let reason = HomeText.availability(home) { setupCard(status: reason.status, symbol: reason.symbol) }
        }
    }

    private var grid: some View {
        let favorites = home.favoriteDevices
        let stale = home.staleAccounts(shown: favorites)
        let glyphs = SmartHomeSurface.showsProviderGlyph(favorites, isPrivate: isPrivate)
        let rows = min(2, (favorites.count + Self.columns - 1) / Self.columns)
        let gridHeight = CGFloat(rows) * Self.tileHeight + CGFloat(max(0, rows - 1)) * Self.spacing
        return VStack(alignment: .leading, spacing: 6) {
            if let notice = HomeText.staleNotice(home, shown: favorites) {
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(NotchLive.awaitingYellow)
                    .lineLimit(1)
            }
            // Plain rows (not a lazy grid): at most 24 tiles, and every one draws in previews too.
            if favorites.count > Self.columns * 2 {
                ScrollView(.vertical, showsIndicators: false) { tileRows(favorites, stale: stale, glyphs: glyphs) }
                    .frame(height: gridHeight)
            } else {
                tileRows(favorites, stale: stale, glyphs: glyphs)
            }
            if let detail = detailEntity(in: favorites) {
                HomeDetailStrip(entity: detail, locale: store.locale, previewOnly: controls.previewOnly,
                                haptics: store.document.notch.hapticsEnabled) {
                    withAnimation(.smooth(duration: 0.25)) { home.detailDeviceID = nil }
                }
                .padding(.top, Self.spacing - 6)
                .id(detail.id)
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .animation(.smooth(duration: 0.25), value: home.detailDeviceID)
    }

    /// The open detail strip's favorite while it can still be adjusted; hidden in private mode.
    private func detailEntity(in favorites: [SmartDevice]) -> SmartDevice? {
        guard !isPrivate, let id = home.detailDeviceID,
              let device = favorites.first(where: { $0.id == id }), device.isAvailable, device.hasDetail else { return nil }
        return device
    }

    private func tileRows(_ favorites: [SmartDevice], stale: Set<SmartHomeAccountKey>, glyphs: Bool) -> some View {
        let rows = stride(from: 0, to: favorites.count, by: Self.columns).map { Array(favorites[$0..<min($0 + Self.columns, favorites.count)]) }
        return VStack(spacing: Self.spacing) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(spacing: Self.spacing) {
                    ForEach(rows[index]) { entity in
                        HomeTile(entity: entity, isPrivate: isPrivate, locale: store.locale, previewOnly: controls.previewOnly,
                                 busy: home.isBusy(entity.id),
                                 failed: home.failure(for: entity.id) != nil,
                                 stale: stale.contains(entity.id.account) ? .some(home.accountFailure(entity.id.account)) : nil,
                                 providerGlyph: glyphs ? entity.id.provider : nil,
                                 detailOpen: !isPrivate && home.detailDeviceID == entity.id,
                                 haptics: store.document.notch.hapticsEnabled) {
                            withAnimation(.smooth(duration: 0.25)) {
                                home.detailDeviceID = home.detailDeviceID == entity.id ? nil : entity.id
                            }
                        }
                    }
                    ForEach(rows[index].count..<Self.columns, id: \.self) { _ in Color.clear }
                }
                .frame(height: Self.tileHeight)
            }
        }
    }

    private func setupCard(status: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            NotchUnavailable(symbol: symbol, title: L("notch.content.home"), status: status)
            Button {
                guard !controls.previewOnly else { return }
                AppRuntime.shared.showHomeSetup()
            } label: {
                Label(L("settings.title"), systemImage: "gearshape.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(Color.white.opacity(0.1), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(NotchControlStyle(shape: .capsule))
        }
        .notchCard()
    }
}

/// One favorite on black. A light's fill is its brightness, in the light's own color; a fan's speed rings its icon.
private struct HomeTile: View {
    let entity: SmartDevice
    let isPrivate: Bool
    let locale: Locale
    let previewOnly: Bool
    let busy: Bool
    let failed: Bool
    /// This tile's connection failed while others are live: `.some(reason)`, the reason nil when unknown.
    let stale: SmartHomeFailure??
    /// Shown when the favorites come from more than one provider.
    let providerGlyph: SmartHomeProviderID?
    let detailOpen: Bool
    let haptics: Bool
    let toggleDetail: () -> Void
    /// Brightness while a drag is in progress, and where it started.
    @State private var dragPercent: Int?
    @State private var startPercent: Int?
    @State private var tileWidth: CGFloat = 1

    private var active: Bool { !isPrivate && entity.isActive }
    /// Lit as shown: the dragged brightness while a drag runs, otherwise the entity's own state.
    private var shownLit: Bool { dragPercent.map { $0 > 0 } ?? active }
    private var interactive: Bool { !isPrivate && entity.isAvailable && entity.isInteractive }
    private var dimmable: Bool { interactive && entity.supportsBrightness }
    private var showsDetail: Bool { !isPrivate && entity.isAvailable && entity.hasDetail }
    private var lightRGB: SmartLightColor.RGB {
        HomeLook.lightRGB(entity) ?? HomeLook.lightRGB(entity.applying(.turnOn)) ?? HomeLook.warmDefault
    }

    /// How far a light's fill reaches: its brightness, or full for an on/off light.
    private var fillFraction: Double {
        guard !isPrivate, entity.kind == .light else { return 0 }
        if let dragPercent { return Double(dragPercent) / 100 }
        guard entity.isActive else { return 0 }
        return entity.supportsBrightness ? Double(entity.brightnessPercent ?? 100) / 100 : 1
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let lit = HomeLook.color(lightRGB)
        let darkInk = HomeLook.isBright(lightRGB)
        HomeLevelSurface(fraction: fillFraction, fill: lit, base: base, cornerRadius: 18) { onFill in
            tileContent(onFill: onFill, ink: onFill && darkInk ? HomeLook.ink : .white, lit: lit)
        }
        .overlay(alignment: .topTrailing) {
            if showsDetail {
                Button(action: toggleDetail) { Color.clear.frame(width: 34, height: 34).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isPrivate, stale != nil { HomeStaleBadge().padding(8).accessibilityHidden(true) }
        }
        .overlay {
            if failed { shape.strokeBorder(NotchLive.alertRed.opacity(0.75), lineWidth: 1) }
            else if detailOpen { shape.strokeBorder(Color.white.opacity(0.35), lineWidth: 1) }
        }
        .shadow(color: fillFraction > 0 ? lit.opacity(0.22) : .clear, radius: 10)
        .opacity(entity.isAvailable || isPrivate ? 1 : 0.5)
        .contentShape(shape)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tileWidth = max(1, $0) }
        .onTapGesture { if interactive { act(primaryAction) } }
        .gesture(brightnessDrag, including: dimmable ? .all : .subviews)
        .contextMenu {
            if showsDetail {
                Button(action: toggleDetail) { Label(L("home.details"), systemImage: "slider.horizontal.3") }
            }
            if interactive && entity.kind == .cover { coverMenu }
        }
        .animation(.smooth(duration: 0.2), value: active)
        .animation(dragPercent == nil ? .smooth(duration: 0.3) : nil, value: fillFraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isPrivate ? HomeText.kind(entity.kind) : entity.name)
        .accessibilityValue(isPrivate ? L("privacy.hidden") : accessibilityValue)
        .accessibilityAddTraits(HomeAccessibility.traits(entity, interactive: interactive))
        .accessibilityAction { if interactive { act(primaryAction) } }
        .modifier(DetailAction(enabled: showsDetail, perform: toggleDetail))
        .modifier(BrightnessAdjust(enabled: dimmable) { step in
            // From the brightness shown now, so quick steps add up while a call is still running.
            let current = SmartHomeStore.shared.device(entity.id)?.brightnessPercent ?? 0
            act(.brightness(max(1, current + step)))
        })
        .modifier(CoverActions(enabled: entity.kind == .cover && interactive) { action in act(action) })
        .modifier(BrightnessAdjust(enabled: interactive && entity.supportsPosition) { step in
            let current = SmartHomeStore.shared.device(entity.id)?.coverPosition ?? 0
            act(.position(min(100, max(0, current + step))))
        })
    }

    /// The state, then the provider when glyphs are shown and why the tile may be old.
    private var accessibilityValue: String {
        var parts = [stateText]
        if let providerGlyph { parts.append(HomeText.provider(providerGlyph)) }
        guard let stale else { return parts.joined(separator: ", ") }
        return HomeText.staleValue(parts.joined(separator: ", "), failure: stale, provider: entity.id.provider)
    }

    private var base: Color {
        guard active, entity.kind != .light else { return Color.white.opacity(0.07) }
        return tint.opacity(0.2)
    }

    private var tint: Color { entity.kind == .fan ? HomeLook.fanTint : HomeText.tint(entity.kind) }

    @ViewBuilder private func tileContent(onFill: Bool, ink: Color, lit: Color) -> some View {
        if isPrivate {
            Image(systemName: entity.tileSymbol(on: false))
                .font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.white.opacity(0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    glyph(onFill: onFill, ink: ink, lit: lit)
                    Spacer(minLength: 0)
                    if stale != nil { HomeStaleBadge().frame(height: 18) }
                    if let providerGlyph {
                        HomeProviderGlyph(provider: providerGlyph, color: onFill ? ink.opacity(0.6) : Color.white.opacity(0.45))
                            .frame(height: 18)
                    }
                    accessory(ink: onFill ? ink : .white)
                }
                Spacer(minLength: 2)
                Text(entity.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(onFill ? ink : Color.white.opacity(entity.isAvailable ? 0.95 : 0.6))
                Text(stateText).font(.system(size: 11.5, weight: .medium)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(stateColor(onFill: onFill, ink: ink, lit: lit))
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func glyph(onFill: Bool, ink: Color, lit: Color) -> HomeGlyph {
        let symbol = entity.tileSymbol(on: shownLit)
        if entity.kind == .light, shownLit {
            return HomeGlyph(symbol: symbol, size: 28, foreground: onFill ? ink : lit,
                             disc: onFill ? Color.white.opacity(ink == .white ? 0.22 : 0.5) : lit.opacity(0.16),
                             glow: onFill ? nil : lit.opacity(0.9))
        }
        if active {
            let ring = entity.supportsSpeed ? entity.speedPercent.map { Double($0) / 100 } : nil
            return HomeGlyph(symbol: symbol, size: 28, foreground: tint, disc: tint.opacity(0.16), ring: ring, ringColor: tint)
        }
        return HomeGlyph(symbol: symbol, size: 28, foreground: Color.white.opacity(0.55), disc: Color.white.opacity(0.09))
    }

    @ViewBuilder private func accessory(ink: Color) -> some View {
        if busy {
            ProgressView().controlSize(.mini).tint(ink).frame(width: 18, height: 18)
        } else if !entity.isAvailable {
            Image(systemName: "wifi.slash").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.white.opacity(0.6))
                .frame(width: 18, height: 18)
        } else if showsDetail {
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .rotationEffect(.degrees(detailOpen ? 180 : 0))
                .foregroundStyle(ink.opacity(0.8))
                .frame(width: 18, height: 18)
                .background(ink.opacity(detailOpen ? 0.22 : 0.1), in: Circle())
        }
    }

    private func stateColor(onFill: Bool, ink: Color, lit: Color) -> Color {
        if onFill { return ink.opacity(0.75) }
        guard shownLit else { return Color.white.opacity(0.5) }
        return entity.kind == .light ? lit : tint.opacity(0.95)
    }

    private var stateText: String {
        if let dragPercent { return NotchLive.percent(Double(dragPercent), locale: locale) }
        return HomeText.state(entity, locale: locale)
    }

    private var primaryAction: SmartAction { entity.primaryAction }

    /// Drags move the brightness from where it was, a tenth per tenth of the tile; calls go out as the drag pauses
    /// and once on release.
    private var brightnessDrag: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                let start = startPercent ?? (entity.isActive ? entity.brightnessPercent ?? 100 : 0)
                startPercent = start
                // 0 is off: an off light dragged left stays off, and dragging back to 0 turns it off.
                let next = min(100, max(0, start + Int((value.translation.width / tileWidth * 100).rounded())))
                guard next != (dragPercent ?? start) else { return }
                HomeHaptics.level(from: dragPercent ?? start, to: next, range: 0...100, enabled: haptics)
                dragPercent = next
                if !previewOnly { HomeAdjust.send(.brightness(next), to: entity.id, immediate: false) }
            }
            .onEnded { _ in
                if let dragPercent, !previewOnly {
                    HomeAdjust.send(.brightness(dragPercent), to: entity.id, immediate: true)
                }
                dragPercent = nil
                startPercent = nil
            }
    }

    @ViewBuilder private var coverMenu: some View {
        Button { act(.open) } label: { Label(L("action.open"), systemImage: "arrow.up") }
        Button { act(.stop) } label: { Label(L("keepAwake.stop"), systemImage: "stop.fill") }
        Button { act(.close) } label: { Label(L("action.close"), systemImage: "arrow.down") }
    }

    private func act(_ action: SmartAction) {
        guard !previewOnly else { return }
        SmartHomeStore.shared.perform(action, on: entity.id)
    }
}

/// Under the grid, for one device, by what it reports: a light's brightness, color temperature, colors and effects;
/// a fan's speeds and modes; a cover's position with open, stop and close. The title names the room when known.
private struct HomeDetailStrip: View {
    let entity: SmartDevice
    let locale: Locale
    let previewOnly: Bool
    let haptics: Bool
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            switch entity.kind {
            case .light: lightControls
            case .cover: coverControls
            default: fanControls
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(entity.name)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: entity.tileSymbol(on: entity.isActive))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(entity.isActive ? accent : Color.white.opacity(0.55))
                .accessibilityHidden(true)
            Text(entity.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color.white.opacity(0.95)).lineLimit(1)
                .layoutPriority(2)
            if let room = HomeText.room(entity) {
                Text(room).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.white.opacity(0.45)).lineLimit(1)
                    .padding(.horizontal, 7).frame(height: 18)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            Text(HomeText.state(entity, locale: locale)).font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.5)).lineLimit(1)
                .contentTransition(.numericText())
            Spacer(minLength: 8)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.white.opacity(0.75))
                    .frame(width: 22, height: 22).background(Color.white.opacity(0.1), in: Circle()).contentShape(Circle())
            }
            .buttonStyle(NotchControlStyle(shape: .circle))
            .accessibilityLabel(L("action.close"))
        }
    }

    private var accent: Color {
        switch entity.kind {
        case .light: HomeLook.color(HomeLook.lightRGB(entity) ?? HomeLook.warmDefault)
        case .cover: HomeText.tint(.cover)
        default: HomeLook.fanTint
        }
    }

    // MARK: Light

    @ViewBuilder private var lightControls: some View {
        let rgb = HomeLook.lightRGB(entity) ?? HomeLook.warmDefault
        if entity.supportsBrightness {
            HomeLevelSlider(title: L("home.brightness"), value: entity.brightnessPercent ?? 0, range: 1...100,
                            fill: HomeLook.color(rgb), darkInk: HomeLook.isBright(rgb),
                            leading: "sun.min.fill", trailing: "sun.max.fill", locale: locale, haptics: haptics) { value, final in
                send(.brightness(value), final: final)
            }
        }
        if entity.supportsColorTemperature || entity.supportsColor {
            HStack(spacing: 12) {
                if entity.supportsColorTemperature {
                    HomeKelvinSlider(range: entity.kelvinRange, value: entity.isActive && !entity.showsColor ? entity.state.kelvin : nil,
                                     locale: locale, haptics: haptics) { kelvin, final in
                        send(.kelvin(kelvin), final: final)
                    }
                }
                if entity.supportsColor { swatches }
            }
        }
        if entity.supportsPresets { presetRow(tint: HomeLook.color(rgb), darkInk: HomeLook.isBright(rgb)) }
    }

    private var swatches: some View {
        HStack(spacing: 4) {
            ForEach(HomeLook.swatches, id: \.key) { swatch in
                swatchButton(color: HomeLook.swatchColor(hue: swatch.hue, saturation: swatch.saturation),
                             label: L("home.color." + swatch.key), selected: isSelected(hue: swatch.hue, saturation: swatch.saturation)) {
                    send(.color(hue: swatch.hue, saturation: swatch.saturation), final: true)
                }
            }
            swatchButton(color: HomeLook.color(SmartLightColor.rgb(kelvin: 4_500)), label: L("home.color.white"),
                         selected: whiteSelected) {
                if entity.supportsColorTemperature {
                    let range = entity.kelvinRange
                    send(.kelvin(min(range.upperBound, max(range.lowerBound, 4_000))), final: true)
                } else {
                    send(.color(hue: 0, saturation: 0), final: true)
                }
            }
        }
    }

    /// White: a color light at (near) zero saturation, or one with neither color temperature nor a color shown.
    private var whiteSelected: Bool {
        guard entity.isActive else { return false }
        if entity.showsColor { return (entity.state.hs?.saturation ?? 100) <= 3 }
        return !entity.supportsColorTemperature
    }

    private func isSelected(hue: Int, saturation: Int) -> Bool {
        guard entity.isActive, entity.showsColor, let hs = entity.state.hs else { return false }
        let delta = abs(hs.hue - Double(hue))
        return min(delta, 360 - delta) <= 8 && abs(hs.saturation - Double(saturation)) <= 12
    }

    private func swatchButton(color: Color, label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle().fill(color)
                .frame(width: 20, height: 20)
                .padding(3)
                .overlay { if selected { Circle().strokeBorder(Color.white, lineWidth: 2) } }
                .contentShape(Circle())
        }
        .buttonStyle(NotchControlStyle(shape: .circle))
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Fan

    @ViewBuilder private var fanControls: some View {
        if entity.supportsSpeed {
            if entity.speedCount <= 10 { speedSegments } else {
                HomeLevelSlider(title: L("home.speed"), value: entity.speedPercent ?? 0, range: 1...100,
                                fill: HomeLook.fanTint, darkInk: true, leading: "fan", trailing: "fan.fill",
                                locale: locale, haptics: haptics, snap: { entity.snappedPercentage($0) }) { value, final in
                    send(.speed(value), final: final)
                }
            }
        }
        if entity.supportsPresets { presetRow(tint: HomeLook.fanTint, darkInk: true) }
    }

    /// Modes or effects; a row that does not fit drops the last ones rather than scroll.
    private func presetRow(tint: Color, darkInk: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(entity.state.presets.prefix(8), id: \.self) { mode in presetChip(mode, tint: tint, darkInk: darkInk) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    // MARK: Cover

    /// Position (when the cover reports one) beside open, stop and close; without a position the three buttons
    /// take the whole row with their names.
    @ViewBuilder private var coverControls: some View {
        let openClose = entity.capabilities.contains(.openClose)
        if entity.supportsPosition {
            HStack(spacing: 6) {
                HomeLevelSlider(title: L("home.position"), value: entity.coverPosition ?? 0, range: 0...100,
                                fill: HomeText.tint(.cover), darkInk: true, leading: "blinds.horizontal.closed",
                                trailing: "blinds.horizontal.open", locale: locale, haptics: haptics) { value, final in
                    send(.position(value), final: final)
                }
                if openClose {
                    ForEach(Self.coverButtons, id: \.symbol) { button in
                        coverButton(button.action, symbol: button.symbol, label: L(button.label), compact: true)
                    }
                }
            }
        } else if openClose {
            HStack(spacing: 6) {
                ForEach(Self.coverButtons, id: \.symbol) { button in
                    coverButton(button.action, symbol: button.symbol, label: L(button.label), compact: false)
                }
            }
        }
    }

    private static let coverButtons: [(action: SmartAction, symbol: String, label: String)] = [
        (.open, "arrow.up", "action.open"), (.stop, "stop.fill", "keepAwake.stop"), (.close, "arrow.down", "action.close")]

    /// The direction the cover is moving lights up.
    private func coverButton(_ action: SmartAction, symbol: String, label: String, compact: Bool) -> some View {
        let lit = (action == .open && entity.state.cover == .opening) || (action == .close && entity.state.cover == .closing)
        return Button {
            HomeHaptics.step(enabled: haptics)
            send(action, final: true)
        } label: {
            Group {
                if compact {
                    Image(systemName: symbol).font(.system(size: 11, weight: .bold)).frame(width: 30, height: 30)
                } else {
                    Label(label, systemImage: symbol).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                        .frame(maxWidth: .infinity).frame(height: 30)
                }
            }
            .foregroundStyle(lit ? HomeLook.ink : Color.white.opacity(0.8))
            .background(lit ? HomeText.tint(.cover) : Color.white.opacity(0.1), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .accessibilityLabel(label)
        .accessibilityAddTraits(lit ? .isSelected : [])
    }

    /// One segment per fan speed; the running ones lit.
    private var speedSegments: some View {
        let count = entity.speedCount
        let current = entity.speedPercent.map { Int((Double($0) / 100 * Double(count)).rounded()) } ?? 0
        return HStack(spacing: 4) {
            ForEach(1...count, id: \.self) { step in
                let percent = entity.snappedPercentage(Double(step) / Double(count) * 100)
                Button {
                    HomeHaptics.step(enabled: haptics)
                    send(.speed(percent), final: true)
                } label: {
                    Text(NotchLive.percent(Double(percent), locale: locale))
                        .font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(step <= current ? HomeLook.ink : Color.white.opacity(0.7))
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .background(step <= current ? HomeLook.fanTint : Color.white.opacity(0.1),
                                    in: UnevenRoundedRectangle(cornerRadii: corners(step, of: count), style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .animation(.smooth(duration: 0.2), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("home.speed"))
        .accessibilityValue(entity.speedPercent.map { NotchLive.percent(Double($0), locale: locale) } ?? L("home.state.off"))
        .accessibilityAdjustableAction { direction in
            let next = direction == .increment ? min(count, current + 1) : direction == .decrement ? max(0, current - 1) : current
            send(.speed(entity.snappedPercentage(Double(next) / Double(count) * 100)), final: true)
        }
    }

    private func corners(_ step: Int, of count: Int) -> RectangleCornerRadii {
        let outer: CGFloat = 11, inner: CGFloat = 4
        return RectangleCornerRadii(topLeading: step == 1 ? outer : inner, bottomLeading: step == 1 ? outer : inner,
                                    bottomTrailing: step == count ? outer : inner, topTrailing: step == count ? outer : inner)
    }

    private func presetChip(_ mode: String, tint: Color, darkInk: Bool) -> some View {
        let selected = entity.isActive && entity.state.preset == mode
        return Button {
            send(.preset(mode), final: true)
        } label: {
            Text(HomeText.preset(mode)).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                .foregroundStyle(selected ? (darkInk ? HomeLook.ink : Color.white) : Color.white.opacity(0.8))
                .padding(.horizontal, 12).frame(height: 26)
                .background(selected ? tint : Color.white.opacity(0.1), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(NotchControlStyle(shape: .capsule))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func send(_ action: SmartAction, final: Bool) {
        guard !previewOnly else { return }
        HomeAdjust.send(action, to: entity.id, immediate: final)
    }
}

/// "Details" as a named VoiceOver action on a tile with a detail strip.
private struct DetailAction: ViewModifier {
    let enabled: Bool
    let perform: () -> Void
    func body(content: Content) -> some View {
        if enabled { content.accessibilityAction(named: Text(L("home.details")), perform) } else { content }
    }
}

enum HomeAccessibility {
    /// Interactive tiles are buttons; lights, switches, fans and players are also toggles.
    static func traits(_ entity: SmartDevice, interactive: Bool) -> AccessibilityTraits {
        guard interactive else { return [] }
        return entity.isToggleLike ? [.isButton, .isToggle] : .isButton
    }
}

/// VoiceOver increments and decrements a light's brightness by 10 %.
struct BrightnessAdjust: ViewModifier {
    let enabled: Bool
    let step: (Int) -> Void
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

/// Open, stop and close as named VoiceOver actions on a cover.
private struct CoverActions: ViewModifier {
    let enabled: Bool
    let perform: (SmartAction) -> Void
    func body(content: Content) -> some View {
        if enabled {
            content
                .accessibilityAction(named: Text(L("action.open"))) { perform(.open) }
                .accessibilityAction(named: Text(L("keepAwake.stop"))) { perform(.stop) }
                .accessibilityAction(named: Text(L("action.close"))) { perform(.close) }
        } else {
            content
        }
    }
}
