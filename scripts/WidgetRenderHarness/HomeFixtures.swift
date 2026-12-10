import Foundation
import WidgetKit

// Home widget fixtures for the render harness: favorites across providers (Hue, Shelly, Elgato, WLED, Home Assistant),
// with state words as Nova writes them in each language. Tile IDs are 32 hex characters, as the app derives them.

typealias HomeTile = WidgetSnapshot.HomeTileSnapshot

@MainActor func homeID(_ n: Int) -> String { String(format: "%032x", n + 1) }

@MainActor func homeTiles(_ lang: String, allOff: Bool = false, longNames: Bool = false) -> [HomeTile] {
    let tr = lang == "tr"
    func pct(_ v: Int) -> String { tr ? "%\(v)" : "\(v)%" }
    let on = tr ? "Açık" : "On", off = tr ? "Kapalı" : "Off"
    let warm: [Double] = [1, 0.79, 0.52], blue: [Double] = [0.35, 0.55, 1], plug: [Double] = [0.45, 0.8, 1]
    let salon = tr ? "Salon" : "Living room", mutfak = tr ? "Mutfak" : "Kitchen", yatak = tr ? "Yatak odası" : "Bedroom"
    let ofis = tr ? "Çalışma odası" : "Office"
    var n = -1
    func t(_ name: String, _ longName: String, room: String, symbol: String, kind: String, isOn: Bool = false, level: Double? = nil,
           state: String, tint: [Double]? = nil, interactive: Bool = true, scene: Bool = false, available: Bool = true) -> HomeTile {
        n += 1
        let lit = isOn && !allOff
        return HomeTile(id: homeID(n), name: longNames ? longName : name, room: room,
                        symbol: kind == "light" ? (lit ? "lightbulb.fill" : "lightbulb") : symbol, kind: kind,
                        isOn: lit, level: lit ? level : (kind == "cover" ? level : nil),
                        stateText: allOff && isOn ? (kind == "light" || kind == "plug" || kind == "fan" ? off : state) : state,
                        tintRGB: lit || scene ? tint : nil, interactive: interactive, isScene: scene, available: available)
    }
    return [
        t(tr ? "Tavan" : "Ceiling", tr ? "Salon tavan avizesi büyük" : "Living room ceiling chandelier", room: salon,
          symbol: "lightbulb", kind: "light", isOn: true, level: 0.6, state: pct(60), tint: warm),
        t(tr ? "Kahve" : "Coffee", tr ? "Kahve makinesi prizi" : "Coffee machine smart plug", room: mutfak,
          symbol: "powerplug.fill", kind: "plug", isOn: true, state: on, tint: plug),
        t(tr ? "Sıcaklık" : "Temperature", tr ? "Çocuk odası sıcaklık sensörü" : "Kids' room temperature sensor", room: yatak,
          symbol: "thermometer.medium", kind: "sensor", state: tr ? "21,5°C" : "21.5°C", interactive: false),
        t(tr ? "Akşam" : "Evening", tr ? "Akşam yemeği loş ışıklar" : "Dinner time dim lights", room: salon,
          symbol: "sparkles.rectangle.stack.fill", kind: "scene", state: tr ? "Sahne" : "Scene", tint: [0.8, 0.7, 1], scene: true),
        t("Key Light", tr ? "Elgato Key Light Air masaüstü" : "Elgato Key Light Air desk", room: ofis,
          symbol: "lamp.desk.fill", kind: "light", state: off, tint: warm),
        t(tr ? "LED şerit" : "LED strip", tr ? "Televizyon arkası LED şerit" : "Behind the TV LED strip", room: salon,
          symbol: "lightbulb", kind: "light", isOn: true, level: 0.35, state: pct(35), tint: blue),
        t(tr ? "Vantilatör" : "Fan", tr ? "Yatak odası tavan vantilatörü" : "Bedroom ceiling fan", room: yatak,
          symbol: "fan.fill", kind: "fan", isOn: true, level: 0.5, state: pct(50), tint: [0.38, 0.82, 0.98]),
        t(tr ? "Perde" : "Blinds", tr ? "Salon güneşlik perdesi" : "Living room sun blinds", room: salon,
          symbol: "blinds.vertical.open", kind: "cover", isOn: true, level: 0.7, state: tr ? "Açık" : "Open", tint: [0.6, 0.75, 1]),
        t(tr ? "Kapı" : "Door", tr ? "Ön kapı kilidi" : "Front door lock", room: salon,
          symbol: "lock.fill", kind: "lock", state: tr ? "Kilitli" : "Locked", interactive: false),
        t(tr ? "Nem" : "Humidity", tr ? "Banyo nem sensörü" : "Bathroom humidity sensor", room: mutfak,
          symbol: "humidity.fill", kind: "sensor", state: pct(48), interactive: false),
        t(tr ? "Masa" : "Desk", tr ? "Çalışma masası lambası" : "Desk lamp", room: ofis,
          symbol: "lightbulb", kind: "light", state: tr ? "Erişilemiyor" : "Unavailable", available: false),
        t(tr ? "Film" : "Movie", tr ? "Film gecesi" : "Movie night", room: salon,
          symbol: "play.rectangle.fill", kind: "script", state: tr ? "Betik" : "Script", tint: [0.8, 0.7, 1], scene: true),
    ]
}

@MainActor func homeSection(_ tiles: [HomeTile], status: WidgetSnapshot.HomeStatus = .ok, updatedAt: Date = afternoon,
                            privateMode: Bool = false, favoriteCount: Int? = nil) -> WidgetSnapshot.HomeSection {
    .init(status: status, updatedAt: updatedAt, privateMode: privateMode, tiles: Array(tiles.prefix(16)),
          favoriteCount: favoriteCount ?? tiles.count, catalog: tiles)
}

/// Many favorites: the mixed set repeated with numbered names.
@MainActor func manyHomeTiles(_ lang: String, count: Int) -> [HomeTile] {
    let base = homeTiles(lang)
    return (0..<count).map { index in
        var tile = base[index % base.count]
        tile.id = homeID(100 + index)
        if index >= base.count { tile.name += " \(index / base.count + 1)" }
        return tile
    }
}

/// A command the extension queued after the snapshot was written; applied as the extension does.
@MainActor func pendingHome(_ section: WidgetSnapshot.HomeSection, lang: String, tiles ids: [String], scene: Bool = false) -> SnapshotState {
    let snap = WidgetSnapshot(generatedAt: afternoon.addingTimeInterval(-20), language: lang, accent: "blue", home: section)
    let commands = ids.map { WidgetCommand(action: scene ? .activateHomeScene($0) : .toggleHome($0), issuedAt: afternoon.addingTimeInterval(-5)) }
    return .ready(snap.applying(commands))
}

@MainActor func homeFixtures(_ kind: NativeWidgetKind, _ lang: String) -> [Fixture] {
    let tr = lang == "tr"
    let tiles = homeTiles(lang)
    let mixed = homeSection(tiles)
    let stale = homeSection(tiles, updatedAt: afternoon.addingTimeInterval(-16 * 60))
    let privateSection = homeSection(tiles, privateMode: true)
    let long = homeSection(homeTiles(lang, longNames: true))
    let off = homeSection(homeTiles(lang, allOff: true))
    func status(_ value: WidgetSnapshot.HomeStatus) -> SnapshotState { snapshot(lang, home: homeSection(tiles, status: value)) }
    let room = tr ? "Salon" : "Living room"
    switch kind {
    case .home:
        return [
            Fixture(name: "favorites", date: afternoon, state: snapshot(lang, home: mixed)),
            Fixture(name: "all-off", date: afternoon, state: snapshot(lang, accent: "mint", home: off)),
            Fixture(name: "long-names", date: afternoon, state: snapshot(lang, accent: "orange", home: long)),
            Fixture(name: "overflow-20", date: afternoon, state: snapshot(lang, home: homeSection(manyHomeTiles(lang, count: 20)))),
            Fixture(name: "pending", date: afternoon, state: pendingHome(mixed, lang: lang, tiles: [homeID(0), homeID(1)])),
            Fixture(name: "private", date: afternoon, state: snapshot(lang, home: privateSection)),
            Fixture(name: "stale", date: afternoon, state: snapshot(lang, home: stale)),
            Fixture(name: "pro", date: afternoon, state: status(.pro)),
            Fixture(name: "setup", date: afternoon, state: status(.setup)),
            Fixture(name: "empty", date: afternoon, state: status(.empty)),
            Fixture(name: "unreachable", date: afternoon, state: status(.unreachable)),
            Fixture(name: "missing", date: afternoon, state: .missing),
        ]
    case .homeDevice:
        return [
            Fixture(name: "light-dim", date: afternoon, state: snapshot(lang, home: mixed), selection: homeID(0)),
            Fixture(name: "plug-on", date: afternoon, state: snapshot(lang, home: mixed), selection: homeID(1)),
            Fixture(name: "sensor", date: afternoon, state: snapshot(lang, home: mixed), selection: homeID(2)),
            Fixture(name: "scene", date: afternoon, state: snapshot(lang, home: mixed), selection: homeID(3)),
            Fixture(name: "off-long", date: afternoon, state: snapshot(lang, home: homeSection(homeTiles(lang, allOff: true, longNames: true))),
                    selection: homeID(0)),
            Fixture(name: "unavailable", date: afternoon, state: snapshot(lang, home: mixed), selection: homeID(10)),
            Fixture(name: "pending", date: afternoon, state: pendingHome(mixed, lang: lang, tiles: [homeID(0)]), selection: homeID(0)),
            Fixture(name: "private", date: afternoon, state: snapshot(lang, home: privateSection), selection: homeID(0)),
            Fixture(name: "stale", date: afternoon, state: snapshot(lang, home: stale), selection: homeID(5)),
            Fixture(name: "no-device", date: afternoon, state: snapshot(lang, home: mixed), selection: homeID(999)),
            Fixture(name: "choose", date: afternoon, state: snapshot(lang, home: mixed)),
            Fixture(name: "pro", date: afternoon, state: status(.pro), selection: homeID(0)),
        ]
    case .homeRoom:
        var crowded = manyHomeTiles(lang, count: 20)
        for index in crowded.indices { crowded[index].room = room }
        let longRoom = tr ? "Çocuk odası üst kat banyo" : "Upstairs kids' bathroom corner"
        var longTiles = homeTiles(lang, longNames: true)
        for index in longTiles.indices where longTiles[index].room == room { longTiles[index].room = longRoom }
        return [
            Fixture(name: "room", date: afternoon, state: snapshot(lang, home: mixed), selection: room),
            Fixture(name: "long-room", date: afternoon, state: snapshot(lang, accent: "purple", home: homeSection(longTiles)),
                    selection: longRoom),
            Fixture(name: "overflow-20", date: afternoon, state: snapshot(lang, home: homeSection(crowded)), selection: room),
            Fixture(name: "pending", date: afternoon, state: pendingHome(mixed, lang: lang, tiles: [homeID(0)]), selection: room),
            Fixture(name: "private", date: afternoon, state: snapshot(lang, home: privateSection), selection: room),
            Fixture(name: "stale", date: afternoon, state: snapshot(lang, home: stale), selection: room),
            Fixture(name: "no-device", date: afternoon, state: snapshot(lang, home: mixed), selection: tr ? "Garaj" : "Garage"),
            Fixture(name: "choose", date: afternoon, state: snapshot(lang, home: mixed)),
            Fixture(name: "pro", date: afternoon, state: status(.pro), selection: room),
        ]
    case .homeScenes:
        let names = tr ? ["Sabah", "Akşam yemeği", "Film gecesi", "Uyku", "Çalışma", "Misafir", "Parti", "Dışarıdayım", "Okuma"]
                       : ["Morning", "Dinner", "Movie night", "Sleep", "Focus", "Guests", "Party", "Away", "Reading"]
        let scenes = names.enumerated().map { index, name in
            HomeTile(id: homeID(200 + index), name: name, room: room,
                     symbol: index % 3 == 2 ? "play.rectangle.fill" : "sparkles.rectangle.stack.fill",
                     kind: index % 3 == 2 ? "script" : "scene", stateText: tr ? "Sahne" : "Scene", tintRGB: [0.8, 0.7, 1],
                     interactive: true, isScene: true)
        }
        let many = homeSection(scenes)
        return [
            Fixture(name: "scenes-9", date: afternoon, state: snapshot(lang, home: many)),
            Fixture(name: "mixed", date: afternoon, state: snapshot(lang, home: mixed)),
            Fixture(name: "pending", date: afternoon, state: pendingHome(many, lang: lang, tiles: [homeID(201)], scene: true)),
            Fixture(name: "private", date: afternoon, state: snapshot(lang, home: homeSection(scenes, privateMode: true))),
            Fixture(name: "stale", date: afternoon, state: snapshot(lang, home: homeSection(scenes, updatedAt: afternoon.addingTimeInterval(-3600)))),
            Fixture(name: "none", date: afternoon, state: snapshot(lang, home: homeSection(Array(tiles.prefix(3))))),
            Fixture(name: "pro", date: afternoon, state: status(.pro)),
        ]
    default:
        return []
    }
}
