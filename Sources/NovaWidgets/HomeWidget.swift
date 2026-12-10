import AppIntents
import SwiftUI
import WidgetKit

// The four home widgets: favorites, one device, one room, scenes. Tiles mirror the notch's home tiles on the widget
// surface: the symbol on a disc lit in the device's color, a fill as wide as the brightness, the name and state.
// A tap queues a command for Nova; until Nova applies it the tile shows "waiting", never the state it hopes for.

// MARK: - Layout

/// How many tiles a family shows: small 2×2, medium 2×4, large 4×4.
enum HomeGrid {
    static let spacing: CGFloat = 6

    static func columns(_ family: WidgetFamily) -> Int { family == .systemSmall ? 2 : 4 }
    static func rows(_ family: WidgetFamily) -> Int { family == .systemLarge ? 4 : 2 }
    static func capacity(_ family: WidgetFamily) -> Int { columns(family) * rows(family) }

    /// The grid for `cells` tiles (with "+N"): the fewest cells that hold them, so a short list fills the widget
    /// with larger tiles instead of leaving rows empty. Wide tiles before tall ones.
    static func shape(cells: Int, family: WidgetFamily) -> (columns: Int, rows: Int) {
        switch family {
        case .systemLarge:
            switch cells {
            case ...2: return (1, 2)
            case ...4: return (2, 2)
            case ...6: return (2, 3)
            case ...8: return (2, 4)
            case ...12: return (3, 4)
            default: return (4, 4)
            }
        case .systemSmall: return cells <= 2 ? (1, 2) : (2, 2)
        default:
            switch cells {
            case ...2: return (2, 1)
            case ...4: return (2, 2)
            case ...6: return (3, 2)
            default: return (4, 2)
            }
        }
    }

    /// The tiles that fit, the last one giving way to "+N" when more are waiting.
    static func fit(_ tiles: [WidgetSnapshot.HomeTileSnapshot], total: Int, family: WidgetFamily)
        -> (shown: [WidgetSnapshot.HomeTileSnapshot], more: Int) {
        let capacity = capacity(family)
        let total = max(total, tiles.count)
        guard total > capacity else { return (Array(tiles.prefix(capacity)), 0) }
        return (Array(tiles.prefix(capacity - 1)), total - (capacity - 1))
    }
}

/// The reason a home widget shows no tiles, when there is one.
enum HomeUnavailable: Equatable {
    case snapshot
    case status(WidgetSnapshot.HomeStatus)
    case chooseDevice, chooseRoom, noDevice, noScenes

    var symbol: String {
        switch self {
        case .snapshot: "house.fill"
        case .status(.locked): "lock.fill"
        case .status(.empty): "star"
        case .status(.unreachable): "wifi.exclamationmark"
        case .status: "house.fill"
        case .chooseDevice, .noDevice: "lightbulb.slash"
        case .chooseRoom: "sofa"
        case .noScenes: "sparkles"
        }
    }

    var messageKey: String {
        switch self {
        case .snapshot: "status.noData"
        case .status(.setup): "status.notConfigured"
        case .status(.locked): "revenue.keychainLocked"
        case .status(.empty): "home.noFavorites"
        case .status(.unreachable): "widgetkit.home.unreachable"
        case .status(.loading): "status.loading"
        case .status: "status.noData"
        case .chooseDevice: "widgetkit.home.chooseDevice"
        case .chooseRoom: "widgetkit.home.chooseRoom"
        case .noDevice: "widgetkit.home.noDevice"
        case .noScenes: "widgetkit.home.noScenes"
        }
    }

    /// The section's own state first: Pro, setup and empty say more than a missing choice.
    static func check(_ entry: NovaEntry) -> (home: WidgetSnapshot.HomeSection?, reason: HomeUnavailable?) {
        guard let home = entry.snapshot?.home else { return (nil, .snapshot) }
        guard [.ok, .stale].contains(home.status) else { return (home, .status(home.status)) }
        return (home, nil)
    }
}

/// An empty home widget: what is missing, with the widget's title.
struct HomeEmptyView: View {
    var entry: NovaEntry
    var reason: HomeUnavailable
    var titleKey: String

    var body: some View {
        if case .snapshot = reason {
            WidgetUnavailableView(entry: entry, symbol: reason.symbol, titleKey: titleKey, missingKey: reason.messageKey)
        } else {
            WidgetEmptyView(symbol: reason.symbol, title: entry.text(titleKey), message: entry.text(reason.messageKey), tint: entry.accent)
        }
    }
}

// MARK: - Tile

extension WidgetSnapshot.HomeTileSnapshot {
    var tint: Color? { tintRGB.map { Color(red: $0[0], green: $0[1], blue: $0[2]) } }

    /// Light colors take dark ink on their disc; deep ones keep white.
    var tintIsBright: Bool {
        guard let rgb = tintRGB else { return false }
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(rgb[0]) + 0.7152 * linear(rgb[1]) + 0.0722 * linear(rgb[2]) > 0.4
    }

    var isReading: Bool { kind == "sensor" || kind == "climate" }
}

/// One device. `compact` (rows under 60 pt) puts the state beside the symbol.
struct HomeTileView: View {
    var tile: WidgetSnapshot.HomeTileSnapshot
    var text: WidgetText
    var compact: Bool
    var privateMode: Bool
    @NovaWidgetContext private var context
    @Environment(\.colorScheme) private var colorScheme

    private var lit: Bool { tile.isOn && !privateMode }
    private var tint: Color { tile.tint ?? .accentColor }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: compact ? 11 : 13, style: .continuous) }

    var body: some View {
        Group {
            if tile.interactive && !tile.pending && !privateMode {
                if tile.isScene {
                    Button(intent: ActivateHomeSceneIntent(tileID: tile.id)) { surface }.buttonStyle(.plain)
                } else {
                    Button(intent: ToggleHomeDeviceIntent(tileID: tile.id)) { surface }.buttonStyle(.plain)
                }
            } else {
                surface
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(accessibilityState)
        .accessibilityAddTraits(tile.interactive && !privateMode ? .isButton : [])
    }

    private var accessibilityName: String {
        tile.name.isEmpty ? text(HomeKindText.key(tile.kind)) : tile.name
    }

    private var accessibilityState: String {
        if privateMode { return text("privacy.hidden") }
        if tile.pending { return text("widgetkit.home.pending") }
        return tile.stateText
    }

    private var surface: some View {
        ZStack {
            background
            if privateMode {
                Image(systemName: tile.symbol)
                    .font(.system(size: compact ? 16 : 19, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if compact {
                compactContent
            } else {
                regularContent
            }
        }
        .clipShape(shape)
        .opacity(tile.available || privateMode ? 1 : 0.55)
        .contentShape(shape)
    }

    // MARK: Pieces

    private var background: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                shape.fill(baseFill)
                if lit {
                    // The lit part: as wide as the brightness, speed or position; the whole tile without a level.
                    Rectangle().fill(levelFill)
                        .frame(width: proxy.size.width * (tile.level ?? 1))
                        .widgetAccentable()
                }
            }
        }
    }

    private var baseFill: Color {
        guard context.fullColor else { return Color.primary.opacity(lit ? 0.1 : 0.08) }
        if lit { return tint.opacity(colorScheme == .dark ? 0.12 : 0.14) }
        return Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
    }

    private var levelFill: Color {
        guard context.fullColor else { return Color.primary.opacity(0.16) }
        return tint.opacity(colorScheme == .dark ? 0.32 : 0.38)
    }

    private func disc(_ size: CGFloat) -> some View {
        let on = lit || tile.isScene
        return Image(systemName: tile.symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(discInk(on))
            .frame(width: size, height: size)
            .background(Circle().fill(discFill(on)))
            .widgetAccentable()
    }

    private func discInk(_ on: Bool) -> Color {
        guard on else { return .secondary }
        guard context.fullColor else { return .primary }
        return tile.tintIsBright ? Color.black.opacity(0.75) : .white
    }

    private func discFill(_ on: Bool) -> Color {
        guard on else { return Color.primary.opacity(0.08) }
        return context.fullColor ? tint : Color.primary.opacity(0.22)
    }

    /// Waiting for Nova, or out of reach; nothing otherwise.
    @ViewBuilder private var indicator: some View {
        if tile.pending {
            Image(systemName: "hourglass").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
        } else if !tile.available {
            Image(systemName: "wifi.slash").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
        }
    }

    private var stateLine: String {
        tile.pending ? text("widgetkit.home.pending") : tile.stateText
    }

    private var name: some View {
        Text(tile.name.isEmpty ? text(HomeKindText.key(tile.kind)) : tile.name)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.primary)
            .lineLimit(tile.isScene && !compact ? 2 : 1)
            .minimumScaleFactor(0.8)
            .truncationMode(.tail)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var regularContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 4) {
                disc(20)
                Spacer(minLength: 0)
                indicator
            }
            Spacer(minLength: 2)
            name
            if !tile.isScene || tile.pending {
                Text(stateLine)
                    .font(tile.isReading && !tile.pending ? WidgetStyle.number(12, weight: .semibold) : .system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(tile.isReading && !tile.pending ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var compactContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 4) {
                disc(20)
                Spacer(minLength: 2)
                if tile.pending || !tile.available {
                    indicator
                } else if !tile.isScene {
                    Text(tile.stateText)
                        .font(tile.isReading ? WidgetStyle.number(11, weight: .semibold) : .system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(tile.isReading ? .primary : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            Spacer(minLength: 2)
            name
        }
        .padding(7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// "+N": favorites that did not fit.
struct HomeMoreTile: View {
    var count: Int
    var text: WidgetText
    var compact: Bool

    var body: some View {
        Text("+\(count.formatted(.number.locale(text.locale)))")
            .font(WidgetStyle.number(compact ? 15 : 18, weight: .semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: compact ? 11 : 13, style: .continuous).fill(Color.primary.opacity(0.05)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(format: text("widgetkit.home.more"), count.formatted(.number.locale(text.locale))))
    }
}

/// Tiles in the grid `HomeGrid.shape` picks for their count; empty cells keep the grid's rhythm.
struct HomeTileGrid: View {
    var tiles: [WidgetSnapshot.HomeTileSnapshot]
    var more: Int
    var family: WidgetFamily
    var compact: Bool
    var privateMode: Bool
    var text: WidgetText

    private enum Cell: Hashable { case tile(Int), more, empty(Int) }

    var body: some View {
        let cells: [Cell] = tiles.indices.map { .tile($0) } + (more > 0 ? [.more] : [])
        let (columns, rows) = HomeGrid.shape(cells: cells.count, family: family)
        let padded = cells + (cells.count..<(columns * rows)).map { Cell.empty($0) }
        VStack(spacing: HomeGrid.spacing) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: HomeGrid.spacing) {
                    ForEach(padded[(row * columns)..<((row + 1) * columns)], id: \.self) { cell in
                        switch cell {
                        case .tile(let index):
                            HomeTileView(tile: tiles[index], text: text, compact: compact, privateMode: privateMode)
                        case .more:
                            HomeMoreTile(count: more, text: text, compact: compact)
                        case .empty:
                            Color.clear.accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }
}

/// "Not current" over tiles that may be wrong, for widgets without a header.
struct HomeStaleBadge: View {
    var text: WidgetText
    @NovaWidgetContext private var context
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "clock.badge.exclamationmark")
            Text(text("widgetkit.home.stale")).lineLimit(1)
        }
        .font(WidgetStyle.captionStrong)
        .foregroundStyle(.primary)
        .padding(.horizontal, 10).frame(height: 24)
        .background {
            Capsule().fill(context.fullColor ? Color(white: colorScheme == .dark ? 0.2 : 0.98) : Color.primary.opacity(0.18))
                .shadow(color: .black.opacity(context.fullColor ? 0.15 : 0), radius: 4, y: 1)
        }
    }
}

/// Header or badge for a section that may be out of date, and the tiles dimmed under it.
private struct HomeStaleness: ViewModifier {
    var stale: Bool
    var badge: Bool
    var text: WidgetText

    func body(content: Content) -> some View {
        content
            .opacity(stale && badge ? 0.3 : 1)
            .overlay(alignment: .center) { if stale && badge { HomeStaleBadge(text: text) } }
    }
}

// MARK: - Favorites

/// Favorites in Nova's order: small 4, medium 8, large 16 under a header.
struct HomeFavoritesWidgetView: View {
    let entry: NovaEntry
    @NovaWidgetContext private var context

    var body: some View {
        let check = HomeUnavailable.check(entry)
        Group {
            if let home = check.home, check.reason == nil {
                if home.tiles.isEmpty {
                    HomeEmptyView(entry: entry, reason: .status(.empty), titleKey: "widget.home")
                } else {
                    content(home)
                }
            } else {
                HomeEmptyView(entry: entry, reason: check.reason ?? .snapshot, titleKey: "widget.home")
            }
        }
        .environment(\.locale, entry.text.locale)
        .novaWidgetBackground(entry.accent)
    }

    private func content(_ home: WidgetSnapshot.HomeSection) -> some View {
        let family = context.family
        let fit = HomeGrid.fit(home.tiles, total: home.favoriteCount, family: family)
        let stale = home.isStale(at: entry.date)
        let grid = HomeTileGrid(tiles: fit.shown, more: fit.more, family: family, compact: false,
                                privateMode: home.privateMode, text: entry.text)
        return VStack(alignment: .leading, spacing: WidgetStyle.blockSpacing) {
            if family == .systemLarge {
                HomeHeader(entry: entry, title: entry.text("widget.home"), symbol: "house.fill", tiles: home.catalog, stale: stale,
                           privateMode: home.privateMode)
                grid.opacity(stale ? 0.6 : 1)
            } else {
                grid.modifier(HomeStaleness(stale: stale, badge: true, text: entry.text))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Title, and how many are on (or "not current").
struct HomeHeader: View {
    var entry: NovaEntry
    var title: String
    var symbol: String
    var tiles: [WidgetSnapshot.HomeTileSnapshot]
    var stale: Bool
    var privateMode: Bool

    var body: some View {
        let text = entry.text
        let on = tiles.filter { $0.isOn && !$0.isScene }.count
        if stale {
            WidgetHeader(symbol: symbol, title: title, tint: entry.accent, trailing: text("widgetkit.home.stale"),
                         trailingSymbol: "clock.badge.exclamationmark")
        } else if privateMode || on == 0 {
            WidgetHeader(symbol: symbol, title: title, tint: entry.accent)
        } else {
            WidgetHeader(symbol: symbol, title: title, tint: entry.accent,
                         trailing: String(format: text("widgetkit.home.onCount"), on.formatted(.number.locale(text.locale))),
                         trailingSymbol: "power")
        }
    }
}

// MARK: - Room

/// A chosen room's devices (among the favorites): medium 8 compact tiles, large 16, both under the room's name.
struct HomeRoomWidgetView: View {
    let entry: NovaEntry
    let room: String?
    @NovaWidgetContext private var context

    var body: some View {
        let check = HomeUnavailable.check(entry)
        Group {
            if let home = check.home, check.reason == nil {
                if let room {
                    let devices = home.devices(inRoom: room)
                    if devices.isEmpty {
                        HomeEmptyView(entry: entry, reason: .noDevice, titleKey: "widgetkit.home.room")
                    } else {
                        content(home, room: room, devices: devices)
                    }
                } else {
                    HomeEmptyView(entry: entry, reason: .chooseRoom, titleKey: "widgetkit.home.room")
                }
            } else {
                HomeEmptyView(entry: entry, reason: check.reason ?? .snapshot, titleKey: "widgetkit.home.room")
            }
        }
        .environment(\.locale, entry.text.locale)
        .novaWidgetBackground(entry.accent)
    }

    private func content(_ home: WidgetSnapshot.HomeSection, room: String, devices: [WidgetSnapshot.HomeTileSnapshot]) -> some View {
        let family = context.family == .systemSmall ? WidgetFamily.systemMedium : context.family
        let fit = HomeGrid.fit(devices, total: devices.count, family: family)
        let stale = home.isStale(at: entry.date)
        return VStack(alignment: .leading, spacing: HomeGrid.spacing + 2) {
            HomeHeader(entry: entry, title: room, symbol: "sofa.fill", tiles: devices, stale: stale, privateMode: home.privateMode)
            HomeTileGrid(tiles: fit.shown, more: fit.more, family: family, compact: family == .systemMedium,
                         privateMode: home.privateMode, text: entry.text)
                .opacity(stale ? 0.6 : 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Scenes

/// Scenes and scripts among the favorites as buttons: small 4, medium 8.
struct HomeScenesWidgetView: View {
    let entry: NovaEntry
    @NovaWidgetContext private var context

    var body: some View {
        let check = HomeUnavailable.check(entry)
        Group {
            if let home = check.home, check.reason == nil {
                let scenes = home.scenes
                if scenes.isEmpty {
                    HomeEmptyView(entry: entry, reason: .noScenes, titleKey: "widgetkit.home.scenes")
                } else {
                    let family = context.family == .systemLarge ? WidgetFamily.systemMedium : context.family
                    let fit = HomeGrid.fit(scenes, total: scenes.count, family: family)
                    HomeTileGrid(tiles: fit.shown, more: fit.more, family: family, compact: false,
                                 privateMode: home.privateMode, text: entry.text)
                        .modifier(HomeStaleness(stale: home.isStale(at: entry.date), badge: true, text: entry.text))
                }
            } else {
                HomeEmptyView(entry: entry, reason: check.reason ?? .snapshot, titleKey: "widgetkit.home.scenes")
            }
        }
        .environment(\.locale, entry.text.locale)
        .novaWidgetBackground(entry.accent)
    }
}

// MARK: - Single device

/// One chosen device filling a small widget: a large toggle surface, its level and its state.
struct HomeDeviceWidgetView: View {
    let entry: NovaEntry
    let deviceID: String?
    @NovaWidgetContext private var context
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let check = HomeUnavailable.check(entry)
        let tile = check.home.flatMap { home in deviceID.flatMap(home.device(id:)) }
        Group {
            if let home = check.home, check.reason == nil {
                if deviceID == nil {
                    HomeEmptyView(entry: entry, reason: .chooseDevice, titleKey: "widgetkit.home.device")
                } else if let tile {
                    content(tile, home: home)
                } else {
                    HomeEmptyView(entry: entry, reason: .noDevice, titleKey: "widgetkit.home.device")
                }
            } else {
                HomeEmptyView(entry: entry, reason: check.reason ?? .snapshot, titleKey: "widgetkit.home.device")
            }
        }
        .environment(\.locale, entry.text.locale)
        .novaWidgetBackground(tile.flatMap { $0.isOn ? $0.tint : nil } ?? entry.accent)
    }

    @ViewBuilder private func content(_ tile: WidgetSnapshot.HomeTileSnapshot, home: WidgetSnapshot.HomeSection) -> some View {
        let interactive = tile.interactive && !tile.pending && !home.privateMode
        if interactive && tile.isScene {
            Button(intent: ActivateHomeSceneIntent(tileID: tile.id)) { surface(tile, home: home) }.buttonStyle(.plain)
        } else if interactive {
            Button(intent: ToggleHomeDeviceIntent(tileID: tile.id)) { surface(tile, home: home) }.buttonStyle(.plain)
        } else {
            surface(tile, home: home)
        }
    }

    private func surface(_ tile: WidgetSnapshot.HomeTileSnapshot, home: WidgetSnapshot.HomeSection) -> some View {
        let text = entry.text
        let privateMode = home.privateMode
        let lit = tile.isOn && !privateMode
        let stale = home.isStale(at: entry.date)
        let name = tile.name.isEmpty ? text(HomeKindText.key(tile.kind)) : tile.name
        let state = privateMode ? "" : tile.pending ? text("widgetkit.home.pending") : stale ? text("widgetkit.home.stale") : tile.stateText
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: tile.symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(lit || tile.isScene ? (context.fullColor ? (tile.tintIsBright ? Color.black.opacity(0.75) : .white) : .primary) : .secondary)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(lit || tile.isScene ? (context.fullColor ? (tile.tint ?? entry.accent) : Color.primary.opacity(0.22))
                                                                 : Color.primary.opacity(0.08)))
                    .widgetAccentable()
                Spacer(minLength: 4)
                badge(tile, stale: stale)
            }
            Spacer(minLength: 4)
            if let room = tile.room, !privateMode {
                Text(room).font(WidgetStyle.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(name)
                .font(.system(size: 15, weight: .bold))
                .lineLimit(2).minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
            if !state.isEmpty {
                Text(state)
                    .font(tile.isReading && !tile.pending && !stale ? WidgetStyle.number(20, weight: .semibold) : WidgetStyle.captionStrong)
                    .monospacedDigit()
                    .foregroundStyle(tile.isReading && !tile.pending && !stale ? .primary : .secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.top, 1)
            }
            if let level = tile.level, !privateMode {
                WidgetBar(value: lit || tile.kind == "cover" ? level : 0, tint: tile.tint ?? entry.accent).padding(.top, 6)
            }
        }
        .opacity(tile.available || privateMode ? 1 : 0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(privateMode ? text("privacy.hidden") : tile.pending ? text("widgetkit.home.pending") : tile.stateText)
        .accessibilityAddTraits(tile.interactive && !privateMode ? .isButton : [])
    }

    /// Power state for a toggle, waiting or unreachable marks.
    @ViewBuilder private func badge(_ tile: WidgetSnapshot.HomeTileSnapshot, stale: Bool) -> some View {
        let symbol: String? = tile.pending ? "hourglass" : !tile.available ? "wifi.slash" : stale ? "clock.badge.exclamationmark"
            : tile.interactive && !tile.isScene ? "power" : nil
        if let symbol {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(symbol == "power" && tile.isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(symbol == "power" && tile.isOn ? 0.14 : 0.07)))
        }
    }
}
