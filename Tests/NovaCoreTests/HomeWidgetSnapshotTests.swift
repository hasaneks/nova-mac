import Foundation
import Testing
import NovaCore

private let base = Date(timeIntervalSince1970: 1_792_400_000)
private let salt = Data(repeating: 7, count: 32)

private func device(_ native: String, name: String? = nil, room: String? = nil, kind: SmartDeviceKind,
                    capabilities: SmartCapabilities, state: SmartDeviceState = SmartDeviceState()) -> SmartDevice {
    SmartDevice(id: SmartDeviceID(provider: .homeAssistant, accountID: "192.168.1.20", nativeID: native), name: name ?? native,
                room: room, kind: kind, capabilities: capabilities, state: state)
}

private let lamp = device("light.salon", name: "Tavan", room: "Salon", kind: .light, capabilities: [.power, .brightness],
                          state: SmartDeviceState(isOn: true, brightness: 60))
private let plug = device("switch.kahve", name: "Kahve", room: "Mutfak", kind: .plug, capabilities: [.power],
                          state: SmartDeviceState(isOn: false))
private let lock = device("lock.kapi", name: "Kapı", room: "Salon", kind: .lock, capabilities: .lockStateReadOnly,
                          state: SmartDeviceState(lock: .locked))
private let sensor = device("sensor.sicaklik", name: "Sıcaklık", room: "Salon", kind: .sensor, capabilities: [.temperatureReading],
                            state: SmartDeviceState(reading: SmartReading(value: 21.5, text: "21.5", unit: "°C")))
private let scene = device("scene.aksam", name: "Akşam", kind: .scene, capabilities: [.activate])
private let offline = device("light.masa", name: "Masa", room: "Salon", kind: .light, capabilities: [.power],
                             state: SmartDeviceState(reachable: false, isOn: true))

private func section(_ favorites: [SmartDevice], status: WidgetSnapshot.HomeStatus = .ok, privateMode: Bool = false,
                     at date: Date = base) -> WidgetSnapshot.HomeSection {
    HomeWidgetSnapshot.section(status: status, updatedAt: date, privateMode: privateMode, favorites: favorites, salt: salt,
                               stateText: { $0.isActive ? "On" : "Off" }, hosts: ["192.168.1.20"])
}

// MARK: Tile IDs

@Test func homeTileIDsAreOpaqueStableAndResolveOnlyFavorites() {
    let id = HomeWidgetSnapshot.tileID(lamp.id, salt: salt)
    #expect(id.count == 32 && id.allSatisfy(\.isHexDigit))
    #expect(id == HomeWidgetSnapshot.tileID(lamp.id, salt: salt))
    #expect(id != HomeWidgetSnapshot.tileID(lamp.id, salt: Data(repeating: 8, count: 32)))
    #expect(id != HomeWidgetSnapshot.tileID(plug.id, salt: salt))
    // Neither the provider's ID nor the connection's address reaches the tile.
    #expect(!id.contains("light") && !id.contains("192"))

    #expect(HomeWidgetSnapshot.resolve(id, among: [plug.id, lamp.id], salt: salt) == lamp.id)
    #expect(HomeWidgetSnapshot.resolve(id, among: [plug.id], salt: salt) == nil)
    #expect(HomeWidgetSnapshot.resolve(id, among: [lamp.id], salt: Data(repeating: 8, count: 32)) == nil)
    #expect(HomeWidgetSnapshot.resolve("light.salon", among: [lamp.id], salt: salt) == nil)
}

// MARK: Tap actions

@Test func homeTapActionsNeverReachLocksSensorsOrScenesByToggle() {
    #expect(HomeWidgetSnapshot.tapAction(for: lamp, scene: false) != nil)
    #expect(HomeWidgetSnapshot.tapAction(for: plug, scene: false) != nil)
    #expect(HomeWidgetSnapshot.tapAction(for: lock, scene: false) == nil)
    #expect(HomeWidgetSnapshot.tapAction(for: sensor, scene: false) == nil)
    #expect(HomeWidgetSnapshot.tapAction(for: offline, scene: false) == nil)
    // A scene runs only through its own action, and a toggle never runs one.
    #expect(HomeWidgetSnapshot.tapAction(for: scene, scene: true) == .activate)
    #expect(HomeWidgetSnapshot.tapAction(for: scene, scene: false) == nil)
    #expect(HomeWidgetSnapshot.tapAction(for: lamp, scene: true) == nil)
}

// MARK: Tiles

@Test func homeTilesCarryStateLevelAndTint() {
    let section = section([lamp, plug, lock, sensor, scene, offline])
    let tiles = section.tiles
    #expect(tiles.map(\.name) == ["Tavan", "Kahve", "Kapı", "Sıcaklık", "Akşam", "Masa"])
    #expect(tiles[0].isOn && tiles[0].level == 0.6 && tiles[0].tintRGB != nil && tiles[0].interactive)
    // Off: no tint, no level.
    #expect(!tiles[1].isOn && tiles[1].tintRGB == nil && tiles[1].level == nil && tiles[1].interactive)
    #expect(!tiles[2].interactive && !tiles[3].interactive)
    #expect(tiles[4].isScene && tiles[4].interactive && tiles[4].tintRGB != nil)
    #expect(!tiles[5].available && !tiles[5].interactive && tiles[5].level == nil)
    #expect(section.rooms == ["Salon", "Mutfak"])
    #expect(section.scenes.map(\.name) == ["Akşam"])
    #expect(section.devices(inRoom: "Salon").map(\.name) == ["Tavan", "Kapı", "Sıcaklık", "Masa"])
    #expect(section.device(id: tiles[1].id)?.name == "Kahve")
}

@Test func homeTileLeavesOutNamesThatSpellTheAddress() {
    let named = device("light.ip", name: "Lamba 192.168.1.20", room: "192.168.1.20", kind: .light, capabilities: [.power])
    let tile = HomeWidgetSnapshot.tile(named, salt: salt, stateText: "192.168.1.20 off", hosts: ["192.168.1.20"])
    #expect(tile.name.isEmpty && tile.room == nil && tile.stateText.isEmpty)
    // Too short a host is not matched against names.
    #expect(HomeWidgetSnapshot.tile(named, salt: salt, stateText: "Off", hosts: ["19"]).name == "Lamba 192.168.1.20")
}

@Test func homeTileClampsWhatItReads() {
    let tile = WidgetSnapshot.HomeTileSnapshot(id: String(repeating: "a", count: 100), name: String(repeating: "n", count: 200),
                                               room: "", symbol: "lightbulb", kind: "light", level: 3,
                                               stateText: String(repeating: "s", count: 99), tintRGB: [2, -1, .nan])
    #expect(tile.id.count == 64 && tile.name.count == 80 && tile.stateText.count == 40)
    #expect(tile.room == nil && tile.level == 1 && tile.tintRGB == nil)
    #expect(WidgetSnapshot.HomeTileSnapshot(id: "x", name: "", symbol: "s", kind: "light", level: .infinity).level == nil)
    #expect(WidgetSnapshot.HomeTileSnapshot(id: "x", name: "", symbol: "s", kind: "light", tintRGB: [2, 0.5, -1]).tintRGB == [1, 0.5, 0])
}

// MARK: Section

@Test func homeSectionLimitsTilesAndCountsFavorites() {
    let many = (0..<30).map { device("light.\($0)", room: "Salon", kind: .light, capabilities: [.power]) }
    let section = section(many)
    #expect(section.tiles.count == WidgetSnapshot.HomeSection.maxTiles)
    #expect(section.catalog.count == 30 && section.favoriteCount == 30)
}

@Test func homeSectionWithoutDevicesForOtherStates() {
    for status: WidgetSnapshot.HomeStatus in [.setup, .locked, .empty, .unreachable, .loading] {
        let section = section([lamp, scene], status: status)
        #expect(section.tiles.isEmpty && section.catalog.isEmpty && section.rooms.isEmpty && section.favoriteCount == 0)
    }
    #expect(section([lamp], status: .stale).tiles.count == 1)
}

@Test func homePrivateModeKeepsOnlySymbols() {
    let section = section([lamp, plug, scene], privateMode: true)
    for tile in section.tiles + section.catalog {
        #expect(tile.name.isEmpty && tile.stateText.isEmpty && !tile.isOn && tile.level == nil && tile.tintRGB == nil)
        #expect(!tile.interactive && !tile.symbol.isEmpty)
    }
    let data = try! JSONEncoder().encode(section)
    let json = String(decoding: data, as: UTF8.self)
    #expect(!json.contains("Tavan") && !json.contains("Kahve") && !json.contains("\"On\""))
}

@Test func homeSectionDropsOnlyTheBrokenTile() throws {
    let good = section([lamp, plug])
    var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(good)) as! [String: Any]
    var tiles = object["tiles"] as! [Any]
    tiles.insert(["id": 3], at: 1)
    object["tiles"] = tiles
    object["future"] = true
    let decoded = try JSONDecoder().decode(WidgetSnapshot.HomeSection.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(decoded.tiles.map(\.name) == ["Tavan", "Kahve"])
    #expect(decoded.catalog == good.catalog)
}

@Test func homeSectionTurnsStale() {
    let fresh = section([lamp], at: base)
    #expect(!fresh.isStale(at: base.addingTimeInterval(WidgetSnapshot.HomeSection.staleAfter)))
    #expect(fresh.isStale(at: base.addingTimeInterval(WidgetSnapshot.HomeSection.staleAfter + 1)))
    #expect(fresh.staleDate > base.addingTimeInterval(WidgetSnapshot.HomeSection.staleAfter))
    #expect(section([lamp], status: .stale).isStale(at: base))
}

// MARK: Snapshot

private func snapshot(_ home: WidgetSnapshot.HomeSection?) -> WidgetSnapshot {
    WidgetSnapshot(generatedAt: base, language: "tr", accent: "mint", home: home)
}

@Test func homeChangesReloadOnlyHomeWidgets() {
    let old = snapshot(section([lamp, plug]))
    #expect(snapshot(section([lamp, plug])).changedKinds(from: old).isEmpty)
    // A heartbeat alone waits for the heartbeat interval.
    let beat = snapshot(section([lamp, plug], at: base.addingTimeInterval(60)))
    #expect(beat.changedKinds(from: old).isEmpty)
    let due = snapshot(section([lamp, plug], at: base.addingTimeInterval(WidgetSnapshot.HomeSection.heartbeat)))
    #expect(due.changedKinds(from: old) == NativeWidgetKind.homeKinds)
    var switched = plug; switched.state.isOn = true
    #expect(snapshot(section([lamp, switched])).changedKinds(from: old) == NativeWidgetKind.homeKinds)
    #expect(snapshot(nil).changedKinds(from: old) == NativeWidgetKind.homeKinds)
    #expect(old.changedKinds(from: snapshot(nil)) == NativeWidgetKind.homeKinds)
    #expect(NativeWidgetKind.homeKinds.allSatisfy(\.isHome) && !NativeWidgetKind.clock.isHome)
}

@Test func homeTapsShowAsWaitingNeverAsTheHopedState() throws {
    let current = snapshot(section([lamp, plug, scene]))
    let plugID = current.home!.tiles[1].id
    let sceneID = current.home!.tiles[2].id
    let shown = current.applying([
        WidgetCommand(action: .toggleHome(plugID), issuedAt: base.addingTimeInterval(1)),
        WidgetCommand(action: .activateHomeScene(sceneID), issuedAt: base.addingTimeInterval(2)),
        WidgetCommand(action: .toggleHome("unknown"), issuedAt: base.addingTimeInterval(3)),
    ])
    let tiles = try #require(shown.home?.tiles)
    #expect(tiles.map(\.pending) == [false, true, true])
    #expect(!tiles[1].isOn)
    #expect(shown.home?.catalog.map(\.pending) == [false, true, true])
    // Taps older than the snapshot are already in it.
    #expect(current.applying([WidgetCommand(action: .toggleHome(plugID), issuedAt: base.addingTimeInterval(-1))]) == current)
}

@Test func homeCommandsExpireQuicklyAndRoundTrip() throws {
    let command = WidgetCommand(action: .toggleHome("abc"), issuedAt: base)
    #expect(command.isFresh(at: base.addingTimeInterval(29)))
    #expect(!command.isFresh(at: base.addingTimeInterval(31)))
    #expect(WidgetCommand.decode(try command.encoded()) == command)
    let scene = WidgetCommand(action: .activateHomeScene("def"), issuedAt: base)
    #expect(WidgetCommand.decode(try scene.encoded()) == scene)
}
