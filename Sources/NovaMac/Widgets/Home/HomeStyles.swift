import SwiftUI

/// Smart home entry: favorite devices as tiles, a list or rooms. With favorites from several providers each tile
/// and row carries its provider's glyph; a connection whose read failed badges only its own devices. Reads only
/// while the card is on screen.
struct HomeStyledWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    @Environment(\.surfaceOnScreen) private var onScreen
    @Environment(\.widgetLivePreview) private var live
    private var home: SmartHomeStore { SmartHomeStore.shared }

    var body: some View {
        Group {
            if let status {
                WidgetEmptyState(kind: .home, status: status, size: size)
            } else if WidgetSizeClass(size) == .tiny {
                HomeDots(entities: home.favoriteDevices)
            } else if widget.resolvedStyle == "list" {
                HomeListWidget(store: store, size: size)
            } else if widget.resolvedStyle == "rooms" {
                HomeRoomsWidget(store: store, size: size)
            } else {
                HomeTilesWidget(store: store, size: size)
            }
        }
        // Previews (settings sheet, style gallery, Studio while editing) show what is known without polling.
        .smartHomeVisibility(onScreen && live, surface: .widget)
    }

    /// The truthful reason nothing is shown: Pro, not connected, no favorites, a failed first read or loading.
    private var status: String? { HomeText.availability(home)?.status }
}

/// Tile grid, equal tiles: a light filled to its brightness, a fan ringed by its speed; tap toggles.
private struct HomeTilesWidget: View {
    @Bindable var store: AppStore
    var size: CGSize
    @Environment(\.widgetPalette) private var palette
    private var home: SmartHomeStore { SmartHomeStore.shared }

    var body: some View {
        let entities = home.favoriteDevices
        let compact = WidgetSizeClass(size) == .small
        let spacing: CGFloat = compact ? 6 : 8
        let tileHeight: CGFloat = compact ? 52 : 64
        let columns = max(1, Int((size.width + spacing) / ((compact ? 76 : 104) + spacing)))
        let rows = max(1, Int((size.height - 18 + spacing) / (tileHeight + spacing) + 0.05))
        let capacity = columns * rows
        let overflow = entities.count > capacity ? entities.count - capacity + 1 : 0
        let shown = Array(entities.prefix(overflow > 0 ? capacity - 1 : capacity))
        let marks = HomeWidgetMarks(home, entities: entities)
        VStack(alignment: .leading, spacing: spacing) {
            WidgetCaption(title: L("widget.home"), symbol: HomeText.symbol, tint: WidgetKind.home.catalogColor, trailing: marks.caption)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns), spacing: spacing) {
                ForEach(shown) { entity in
                    HomeWidgetTile(entity: entity, compact: compact, locale: store.locale,
                                   failure: HomeWidgetAction.failure(for: entity), stale: marks.stale(entity),
                                   provider: marks.provider(entity), haptics: store.document.notch.hapticsEnabled)
                        .frame(height: tileHeight)
                }
                if overflow > 0 {
                    WidgetOverflowMark(count: overflow, compact: compact, tile: true).frame(height: tileHeight)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Stale badges and provider glyphs for the shown favorites, the same rule as the notch tab.
@MainActor struct HomeWidgetMarks {
    /// Narrower list and rooms cards leave the name the room the provider glyph would take.
    static let glyphMinWidth: CGFloat = 200

    let staleAccounts: Set<SmartHomeAccountKey>
    let glyphs: Bool
    /// "!" in the caption when every shown connection failed; partial failures badge their own devices.
    let caption: String?
    private let home: SmartHomeStore

    init(_ home: SmartHomeStore, entities: [SmartDevice]) {
        self.home = home
        staleAccounts = home.staleAccounts(shown: entities)
        glyphs = SmartHomeSurface.showsProviderGlyph(entities, isPrivate: false)
        caption = HomeText.staleNotice(home, shown: entities) != nil ? "!" : nil
    }

    /// `.some(reason)` for a device whose connection failed while others are live.
    func stale(_ entity: SmartDevice) -> SmartHomeFailure?? {
        staleAccounts.contains(entity.id.account) ? .some(home.accountFailure(entity.id.account)) : nil
    }

    func provider(_ entity: SmartDevice) -> SmartHomeProviderID? { glyphs ? entity.id.provider : nil }
}

private struct HomeWidgetTile: View {
    let entity: SmartDevice
    let compact: Bool
    let locale: Locale
    /// The last action on this device failed.
    var failure: SmartHomeFailure?
    /// Its connection's last read failed while others are live.
    var stale: SmartHomeFailure?? = nil
    var provider: SmartHomeProviderID?
    var haptics = true
    @State private var dragPercent: Int?
    @State private var startPercent: Int?
    @State private var tileWidth: CGFloat = 1
    @Environment(\.widgetPalette) private var palette
    @Environment(\.colorScheme) private var scheme

    private var interactive: Bool { entity.isAvailable && entity.isInteractive }
    private var dimmable: Bool { interactive && entity.supportsBrightness }
    private var lit: Bool { dragPercent.map { $0 > 0 } ?? entity.isActive }
    private var rgb: SmartLightColor.RGB {
        HomeLook.lightRGB(entity) ?? HomeLook.lightRGB(entity.applying(.turnOn)) ?? HomeLook.warmDefault
    }

    private var fillFraction: Double {
        guard entity.kind == .light else { return 0 }
        if let dragPercent { return Double(dragPercent) / 100 }
        guard entity.isActive else { return 0 }
        return entity.supportsBrightness ? Double(entity.brightnessPercent ?? 100) / 100 : 1
    }

    var body: some View {
        let radius = WidgetMetrics.tileRadius(compact: compact)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let fill = HomeLook.color(rgb)
        let darkInk = HomeLook.isBright(rgb)
        HomeLevelSurface(fraction: fillFraction, fill: fill, base: base, cornerRadius: radius) { onFill in
            content(onFill: onFill, ink: darkInk ? HomeLook.ink : .white, fill: fill)
        }
        .overlay { if failure != nil { shape.strokeBorder(Color.red.opacity(0.7), lineWidth: 1) } }
        .opacity(entity.isAvailable ? 1 : 0.5)
        .contentShape(shape)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tileWidth = max(1, $0) }
        .onTapGesture { HomeWidgetAction.primary(entity) }
        .gesture(brightnessDrag, including: dimmable ? .all : .subviews)
        .animation(dragPercent == nil ? .smooth(duration: 0.3) : nil, value: fillFraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entity.name)
        .accessibilityValue(HomeWidgetAction.accessibilityValue(entity, failure: failure, stale: stale, provider: provider, locale: locale))
        .accessibilityAddTraits(HomeAccessibility.traits(entity, interactive: interactive))
        .accessibilityAction { HomeWidgetAction.primary(entity) }
        .modifier(BrightnessAdjust(enabled: dimmable) { step in
            HomeWidgetAction.brightness(entity, step: step)
        })
    }

    /// Lights sit on a deeper track in light mode so a white fill still shows, like Control Center.
    private var base: Color {
        if entity.kind == .light { return scheme == .light && lit ? Color.black.opacity(0.08) : palette.chip }
        guard entity.isActive else { return palette.chip }
        return HomeWidgetAction.tint(entity, scheme: scheme).opacity(scheme == .light ? 0.14 : 0.2)
    }

    private func content(onFill: Bool, ink: Color, fill: Color) -> some View {
        let tint = HomeWidgetAction.tint(entity, scheme: scheme)
        let glyphSize: CGFloat = compact ? 18 : 22
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                glyph(onFill: onFill, ink: ink, fill: fill, tint: tint, size: glyphSize)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    if stale != nil { HomeStaleBadge(color: HomeWidgetAction.staleColor(scheme), size: compact ? 8.5 : 9.5) }
                    if let provider {
                        HomeProviderGlyph(provider: provider, color: onFill ? ink.opacity(0.6) : Color.secondary, size: compact ? 8 : 9)
                    }
                    if !entity.isAvailable {
                        Image(systemName: "wifi.slash").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            Text(entity.name).font(.system(size: compact ? 11 : 12.5, weight: .semibold)).lineLimit(1)
                .foregroundStyle(onFill ? AnyShapeStyle(ink) : AnyShapeStyle(.primary))
            Text(stateText).font(.system(size: compact ? 10 : 11, weight: .medium)).monospacedDigit().lineLimit(1)
                .foregroundStyle(stateStyle(onFill: onFill, ink: ink, fill: fill, tint: tint))
                .contentTransition(.numericText())
        }
        .padding(.horizontal, compact ? 7 : 9).padding(.vertical, compact ? 6 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func glyph(onFill: Bool, ink: Color, fill: Color, tint: Color, size: CGFloat) -> HomeGlyph {
        let symbol = entity.tileSymbol(on: lit)
        if entity.kind == .light, lit {
            let off = scheme == .light ? HomeWidgetAction.tint(entity, scheme: scheme) : fill
            return HomeGlyph(symbol: symbol, size: size, foreground: onFill ? ink : off,
                             disc: onFill ? Color.white.opacity(ink == .white ? 0.22 : 0.5) : off.opacity(0.16))
        }
        if entity.isActive {
            let ring = entity.supportsSpeed ? entity.speedPercent.map { Double($0) / 100 } : nil
            return HomeGlyph(symbol: symbol, size: size, foreground: tint, disc: tint.opacity(0.16), ring: ring, ringColor: tint)
        }
        return HomeGlyph(symbol: symbol, size: size, foreground: Color.secondary, disc: Color.primary.opacity(0.07))
    }

    private func stateStyle(onFill: Bool, ink: Color, fill: Color, tint: Color) -> AnyShapeStyle {
        if onFill { return AnyShapeStyle(ink.opacity(0.75)) }
        guard lit else { return AnyShapeStyle(.secondary) }
        if entity.kind == .light { return scheme == .light ? AnyShapeStyle(.secondary) : AnyShapeStyle(fill) }
        return AnyShapeStyle(tint)
    }

    private var stateText: String {
        if let dragPercent { return NotchLive.percent(Double(dragPercent), locale: locale) }
        return HomeText.state(entity, locale: locale)
    }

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
                HomeAdjust.send(.brightness(next), to: entity.id, immediate: false)
            }
            .onEnded { _ in
                if let dragPercent { HomeAdjust.send(.brightness(dragPercent), to: entity.id, immediate: true) }
                dragPercent = nil
                startPercent = nil
            }
    }
}

/// Rows: icon, name, state; switchable rows end in a toggle-like state pill.
private struct HomeListWidget: View {
    @Bindable var store: AppStore
    var size: CGSize
    private var home: SmartHomeStore { SmartHomeStore.shared }

    var body: some View {
        let entities = home.favoriteDevices
        let compact = WidgetSizeClass(size) == .small
        let rowHeight: CGFloat = compact ? 24 : 30
        let rows = max(1, Int((size.height - 26) / rowHeight))
        let overflow = entities.count > rows ? entities.count - rows + 1 : 0
        let shown = Array(entities.prefix(overflow > 0 ? rows - 1 : rows))
        let marks = HomeWidgetMarks(home, entities: entities)
        VStack(alignment: .leading, spacing: 0) {
            WidgetCaption(title: L("widget.home"), symbol: HomeText.symbol, tint: WidgetKind.home.catalogColor, trailing: marks.caption)
                .padding(.bottom, 4)
            ForEach(shown) { entity in
                HomeListRow(entity: entity, compact: compact, locale: store.locale,
                            failure: HomeWidgetAction.failure(for: entity), stale: marks.stale(entity),
                            provider: size.width < HomeWidgetMarks.glyphMinWidth ? nil : marks.provider(entity)).frame(height: rowHeight)
            }
            if overflow > 0 {
                WidgetOverflowMark(count: overflow, compact: true).frame(height: rowHeight)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct HomeListRow: View {
    let entity: SmartDevice
    let compact: Bool
    let locale: Locale
    var failure: SmartHomeFailure?
    var stale: SmartHomeFailure?? = nil
    var provider: SmartHomeProviderID?
    /// The rooms style: an active state pill filled with the device's color.
    var pill = false
    @Environment(\.widgetPalette) private var palette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let interactive = entity.isAvailable && entity.isInteractive
        Button {
            HomeWidgetAction.primary(entity)
        } label: {
            HStack(spacing: 8) {
                HomeIcon(entity: entity, size: compact ? 12 : 14).frame(width: compact ? 18 : 22)
                Text(entity.name).font(.system(size: compact ? 12 : 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 6)
                if stale != nil { HomeStaleBadge(color: HomeWidgetAction.staleColor(scheme), size: compact ? 8.5 : 9.5) }
                if let provider { HomeProviderGlyph(provider: provider, color: Color.secondary, size: compact ? 8 : 9) }
                Text(HomeText.state(entity, locale: locale))
                    .font(.system(size: compact ? 11 : 12, weight: .semibold)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(entity.isActive ? AnyShapeStyle(HomeWidgetAction.tint(entity, scheme: scheme)) : AnyShapeStyle(.secondary))
                    .padding(.horizontal, interactive ? 8 : 0).frame(height: compact ? 18 : 22)
                    .background { if interactive { Capsule().fill(pillFill) } }
                    .overlay { if failure != nil { Capsule().strokeBorder(Color.red.opacity(0.7), lineWidth: 1) } }
                    .layoutPriority(1)
            }
            .opacity(entity.isAvailable ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(.widgetRowPress)
        .allowsHitTesting(interactive)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entity.name)
        .accessibilityValue(HomeWidgetAction.accessibilityValue(entity, failure: failure, stale: stale, provider: provider, locale: locale))
        .accessibilityAddTraits(HomeAccessibility.traits(entity, interactive: interactive))
        .modifier(BrightnessAdjust(enabled: entity.kind == .light && entity.supportsBrightness && interactive) { step in
            HomeWidgetAction.brightness(entity, step: step)
        })
    }

    /// The list keeps a neutral pill with tinted text; rooms fill an active pill with the device's color.
    private var pillFill: Color {
        guard pill, entity.isActive else { return palette.chip }
        return HomeWidgetAction.tint(entity, scheme: scheme).opacity(scheme == .light ? 0.18 : 0.26)
    }
}

/// Rooms: a short header per room, then compact rows with state pills; two columns on wide cards. Rooms follow
/// favorite order; devices without a room come last.
private struct HomeRoomsWidget: View {
    @Bindable var store: AppStore
    var size: CGSize
    private var home: SmartHomeStore { SmartHomeStore.shared }

    var body: some View {
        let entities = home.favoriteDevices
        let byID = Dictionary(entities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let compact = WidgetSizeClass(size) == .small
        let rowHeight: CGFloat = compact ? 22 : 26
        let headerHeight: CGFloat = compact ? 16 : 19
        let captionHeight: CGFloat = 22
        let columns = size.width >= 440 ? 2 : 1
        let lines = SmartHomeSurface.roomLayout(SmartHomeSurface.rooms(entities), height: Double(size.height - captionHeight),
                                                headerHeight: Double(headerHeight), rowHeight: Double(rowHeight), columns: columns)
        let marks = HomeWidgetMarks(home, entities: entities)
        VStack(alignment: .leading, spacing: 0) {
            WidgetCaption(title: L("widget.home"), symbol: HomeText.symbol, tint: WidgetKind.home.catalogColor, trailing: marks.caption)
                .padding(.bottom, 4)
            HStack(alignment: .top, spacing: 18) {
                ForEach(lines.indices, id: \.self) { column in
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines[column].enumerated()), id: \.offset) { _, line in
                            switch line {
                            case .header(let room):
                                Text(room ?? L("home.room.other"))
                                    .font(.system(size: compact ? 10 : 11, weight: .semibold)).lineLimit(1)
                                    .foregroundStyle(.secondary)
                                    .frame(height: headerHeight, alignment: .bottomLeading)
                                    .accessibilityAddTraits(.isHeader)
                            case .device(let id):
                                if let entity = byID[id] {
                                    HomeListRow(entity: entity, compact: true, locale: store.locale,
                                                failure: HomeWidgetAction.failure(for: entity), stale: marks.stale(entity),
                                                provider: size.width < HomeWidgetMarks.glyphMinWidth ? nil : marks.provider(entity), pill: true)
                                        .frame(height: rowHeight)
                                }
                            case .overflow(let count):
                                WidgetOverflowMark(count: count, compact: true).frame(height: rowHeight)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Domain glyph, lit in its color while on.
private struct HomeIcon: View {
    let entity: SmartDevice
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(systemName: entity.tileSymbol(on: entity.isActive))
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(entity.isActive ? AnyShapeStyle(HomeWidgetAction.tint(entity, scheme: scheme)) : AnyShapeStyle(.secondary))
            .accessibilityHidden(true)
    }
}

/// Tiny size: a dot per favorite, lit when on.
private struct HomeDots: View {
    let entities: [SmartDevice]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let columns = max(1, Int(sqrt(Double(entities.count)).rounded(.up)))
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(10), spacing: 4), count: columns), spacing: 4) {
            ForEach(entities.prefix(16)) { entity in
                Circle().fill(entity.isActive ? HomeWidgetAction.tint(entity, scheme: scheme) : Color.secondary.opacity(0.4))
                    .frame(width: 8, height: 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}

@MainActor enum HomeWidgetAction {
    static func primary(_ entity: SmartDevice) {
        guard entity.isAvailable, entity.isInteractive else { return }
        SmartHomeStore.shared.perform(entity.primaryAction, on: entity.id)
    }

    /// VoiceOver steps from the brightness shown now, including one still on its way.
    static func brightness(_ entity: SmartDevice, step: Int) {
        let home = SmartHomeStore.shared
        let current = home.device(entity.id)?.brightnessPercent ?? 0
        home.perform(.brightness(current + step), on: entity.id)
    }

    static func failure(for entity: SmartDevice) -> SmartHomeFailure? { SmartHomeStore.shared.failure(for: entity.id) }

    static func accessibilityValue(_ entity: SmartDevice, failure: SmartHomeFailure?, stale: SmartHomeFailure?? = nil,
                                   provider: SmartHomeProviderID? = nil, locale: Locale) -> String {
        var state = HomeText.state(entity, locale: locale)
        if let provider { state += ", " + HomeText.provider(provider) }
        if let stale { state = HomeText.staleValue(state, failure: stale, provider: entity.id.provider) }
        guard let failure else { return state }
        return state + ", " + HomeText.failure(failure, provider: entity.id.provider)
    }

    /// The stale badge: the notch's yellow on dark cards, a deeper amber on light ones.
    static func staleColor(_ scheme: ColorScheme) -> Color {
        scheme == .light ? Color(red: 0.78, green: 0.45, blue: 0) : NotchLive.awaitingYellow
    }

    /// The notch's warm colors read too light on a light card; deepen them there.
    static func tint(_ entity: SmartDevice, scheme: ColorScheme) -> Color {
        guard scheme == .light else { return HomeText.tint(entity.kind) }
        switch entity.kind {
        case .light: return Color(red: 0.85, green: 0.55, blue: 0)
        case .sensor: return .primary
        default: return HomeText.tint(entity.kind).mix(with: .black, by: 0.35)
        }
    }
}
