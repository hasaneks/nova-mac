import Foundation

// Shared by the app and the NovaWidgets extension (Foundation-only, like WidgetSnapshot.swift).
//
// The home section never carries a secret, an address or a provider's own device ID: tiles are named by an opaque
// ID the app derives from the device ID with a per-install salt, and only names, rooms, symbols and state words go in.

extension NativeWidgetKind {
    /// The four native home widgets: favorites, one device, one room, scenes.
    public static let homeKinds: Set<NativeWidgetKind> = [.home, .homeDevice, .homeRoom, .homeScenes]
    public var isHome: Bool { Self.homeKinds.contains(self) }
}

extension WidgetSnapshot {
    /// What a home widget shows instead of (or over) its tiles.
    public enum HomeStatus: String, Codable, Sendable {
        /// Tiles are current.
        case ok
        /// No connection set up, or a new address waits for Test.
        case setup
        /// The Keychain is locked; nothing could be read.
        case locked
        /// Tiles from an earlier read; the last read failed.
        case stale
        /// Connected, no favorites.
        case empty
        /// Nothing read yet and the read failed.
        case unreachable
        /// Nothing read yet.
        case loading
    }

    /// One device as a widget tile. `kind` is a `SmartDeviceKind` raw value.
    public struct HomeTileSnapshot: Codable, Equatable, Sendable, Identifiable {
        public static let maxNameLength = 80
        public static let maxStateLength = 40

        /// Opaque and stable per device; never the provider's ID or an address.
        public var id: String
        /// Empty in private mode.
        public var name: String
        public var room: String?
        public var symbol: String
        public var kind: String
        public var isOn: Bool
        /// Brightness, fan speed or cover position, 0…1.
        public var level: Double?
        /// The state in Nova's language ("On", "42 %", "21.5°"); empty in private mode.
        public var stateText: String
        /// The lit color (a light's own color, otherwise the kind's), each 0…1; nil while off.
        public var tintRGB: [Double]?
        /// A tap may change it (never a lock, a sensor or in private mode).
        public var interactive: Bool
        /// A scene or script: a tap runs it.
        public var isScene: Bool
        public var available: Bool
        /// A tap from the widget that Nova has not applied yet; set by `applying`, or while the call runs.
        public var pending: Bool

        public init(id: String, name: String, room: String? = nil, symbol: String, kind: String, isOn: Bool = false,
                    level: Double? = nil, stateText: String = "", tintRGB: [Double]? = nil, interactive: Bool = false,
                    isScene: Bool = false, available: Bool = true, pending: Bool = false) {
            self.id = String(id.prefix(64))
            self.name = String(name.prefix(Self.maxNameLength))
            self.room = room.map { String($0.prefix(Self.maxNameLength)) }.flatMap { $0.isEmpty ? nil : $0 }
            self.symbol = String(symbol.prefix(64))
            self.kind = String(kind.prefix(32))
            self.isOn = isOn
            self.level = level.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
            self.stateText = String(stateText.prefix(Self.maxStateLength))
            self.tintRGB = tintRGB.flatMap { $0.count == 3 && $0.allSatisfy(\.isFinite) ? $0.map { min(1, max(0, $0)) } : nil }
            self.interactive = interactive
            self.isScene = isScene
            self.available = available
            self.pending = pending
        }

        /// The same tile with nothing that names or describes it: symbol and kind only.
        public var privatized: HomeTileSnapshot {
            HomeTileSnapshot(id: id, name: "", room: room, symbol: symbol, kind: kind, isScene: isScene, available: available,
                             pending: pending)
        }

        private enum CodingKeys: String, CodingKey {
            case id, name, room, symbol, kind, isOn, level, stateText, tintRGB, interactive, isScene, available, pending
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(id: try c.decode(String.self, forKey: .id), name: (try? c.decode(String.self, forKey: .name)) ?? "",
                      room: try? c.decodeIfPresent(String.self, forKey: .room),
                      symbol: try c.decode(String.self, forKey: .symbol), kind: try c.decode(String.self, forKey: .kind),
                      isOn: (try? c.decode(Bool.self, forKey: .isOn)) ?? false,
                      level: try? c.decodeIfPresent(Double.self, forKey: .level),
                      stateText: (try? c.decode(String.self, forKey: .stateText)) ?? "",
                      tintRGB: try? c.decodeIfPresent([Double].self, forKey: .tintRGB),
                      interactive: (try? c.decode(Bool.self, forKey: .interactive)) ?? false,
                      isScene: (try? c.decode(Bool.self, forKey: .isScene)) ?? false,
                      available: (try? c.decode(Bool.self, forKey: .available)) ?? true,
                      pending: (try? c.decode(Bool.self, forKey: .pending)) ?? false)
        }
    }

    /// Catalog entries are tiles too: the single-device and room widgets show their state.
    public typealias HomeCatalogItem = HomeTileSnapshot

    public struct HomeSection: Codable, Equatable, Sendable {
        /// The favorites widget's tiles; a large widget shows at most 16.
        public static let maxTiles = 16
        public static let maxCatalog = 200
        public static let maxRooms = 64
        /// Tiles older than this read "not current".
        public static let staleAfter: TimeInterval = 600
        /// A healthy section is rewritten this often so `updatedAt` never looks stale while Nova runs.
        public static let heartbeat: TimeInterval = 300

        public var status: HomeStatus
        /// When Nova last confirmed the tiles current.
        public var updatedAt: Date
        /// Names and state words are left out; tiles show symbols only.
        public var privateMode: Bool
        /// The first favorites in order.
        public var tiles: [HomeTileSnapshot]
        /// All favorites, for the "+N" mark.
        public var favoriteCount: Int
        /// What the single-device and room widgets pick from and show: the favorites, at most 200.
        public var catalog: [HomeCatalogItem]
        /// Rooms of the catalog in first-seen order.
        public var rooms: [String]

        public init(status: HomeStatus, updatedAt: Date, privateMode: Bool = false, tiles: [HomeTileSnapshot] = [],
                    favoriteCount: Int? = nil, catalog: [HomeCatalogItem] = [], rooms: [String]? = nil) {
            self.status = status
            self.updatedAt = updatedAt
            self.privateMode = privateMode
            // Pro, setup and empty states carry no devices at all.
            let showsDevices = [.ok, .stale].contains(status)
            func unique(_ list: [HomeTileSnapshot]) -> [HomeTileSnapshot] {
                var seen = Set<String>()
                return list.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
            }
            var tiles = showsDevices ? Array(unique(tiles).prefix(Self.maxTiles)) : []
            var catalog = showsDevices ? Array(unique(catalog).prefix(Self.maxCatalog)) : []
            if privateMode {
                tiles = tiles.map(\.privatized)
                catalog = catalog.map(\.privatized)
            }
            self.tiles = tiles
            self.catalog = catalog
            self.favoriteCount = showsDevices ? max(tiles.count, favoriteCount ?? tiles.count) : 0
            var seenRooms = Set<String>()
            let rooms = rooms ?? catalog.compactMap(\.room)
            self.rooms = showsDevices ? Array(rooms.filter { !$0.isEmpty && seenRooms.insert($0).inserted }.prefix(Self.maxRooms)) : []
        }

        private enum CodingKeys: String, CodingKey { case status, updatedAt, privateMode, tiles, favoriteCount, catalog, rooms }

        /// One unreadable tile drops only itself; the limits and private mode apply to what was read.
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(status: try c.decode(HomeStatus.self, forKey: .status), updatedAt: try c.decode(Date.self, forKey: .updatedAt),
                      privateMode: (try? c.decode(Bool.self, forKey: .privateMode)) ?? false,
                      tiles: ((try? c.decode([LenientTile].self, forKey: .tiles)) ?? []).compactMap(\.value),
                      favoriteCount: try? c.decode(Int.self, forKey: .favoriteCount),
                      catalog: ((try? c.decode([LenientTile].self, forKey: .catalog)) ?? []).compactMap(\.value),
                      rooms: try? c.decode([String].self, forKey: .rooms))
        }

        /// The tiles may be wrong: the last read failed, or Nova has not confirmed them for ten minutes.
        public func isStale(at now: Date) -> Bool {
            status == .stale || now.timeIntervalSince(updatedAt) > Self.staleAfter
        }

        /// When an untouched widget turns "not current".
        public var staleDate: Date { updatedAt.addingTimeInterval(Self.staleAfter + 1) }

        public func device(id: String) -> HomeTileSnapshot? {
            catalog.first { $0.id == id } ?? tiles.first { $0.id == id }
        }

        public func devices(inRoom room: String) -> [HomeTileSnapshot] { catalog.filter { $0.room == room } }

        /// Scenes and scripts among the favorites, in order.
        public var scenes: [HomeTileSnapshot] {
            (catalog.isEmpty ? tiles : catalog).filter(\.isScene)
        }

        /// The same section with `updatedAt` set aside: a heartbeat alone is not a change to show.
        public func hasSameContent(as other: HomeSection) -> Bool {
            var copy = other
            copy.updatedAt = updatedAt
            return copy == self
        }

        /// Marks the tile (wherever it appears) as waiting for Nova.
        mutating func markPending(_ id: String) {
            for index in tiles.indices where tiles[index].id == id { tiles[index].pending = true }
            for index in catalog.indices where catalog[index].id == id { catalog[index].pending = true }
        }
    }
}

/// Decodes a list element without failing the list.
private struct LenientTile: Decodable {
    var value: WidgetSnapshot.HomeTileSnapshot?
    init(from decoder: any Decoder) throws { value = try? WidgetSnapshot.HomeTileSnapshot(from: decoder) }
}
