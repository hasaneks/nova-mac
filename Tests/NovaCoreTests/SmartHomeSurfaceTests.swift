import Foundation
import Testing
import NovaCore

private func device(_ native: String, _ provider: SmartHomeProviderID = .hue, account: String = "a", room: String? = nil,
                    kind: SmartDeviceKind = .light, capabilities: SmartCapabilities = .power) -> SmartDevice {
    SmartDevice(id: SmartDeviceID(provider: provider, accountID: account, nativeID: native), name: native, room: room,
                kind: kind, capabilities: capabilities)
}

private func key(_ provider: SmartHomeProviderID, _ account: String = "a") -> SmartHomeAccountKey {
    SmartHomeAccountKey(provider: provider, accountID: account)
}

@Test func providerGlyphShowsOnlyForMixedProvidersOutsidePrivateMode() {
    let hue = [device("1"), device("2")]
    #expect(!SmartHomeSurface.showsProviderGlyph(hue, isPrivate: false))
    #expect(!SmartHomeSurface.showsProviderGlyph([], isPrivate: false))
    // Two Hue bridges are still one provider.
    #expect(!SmartHomeSurface.showsProviderGlyph([device("1"), device("2", account: "b")], isPrivate: false))
    let mixed = hue + [device("3", .shelly)]
    #expect(SmartHomeSurface.showsProviderGlyph(mixed, isPrivate: false))
    #expect(!SmartHomeSurface.showsProviderGlyph(mixed, isPrivate: true))
}

@Test func onlyTheFailedConnectionsTilesGoStale() {
    let shown = [device("1"), device("2", .shelly), device("3", .wled)]
    let health = [SmartAccountHealth(key: key(.hue), loaded: true, failed: false),
                  SmartAccountHealth(key: key(.shelly), loaded: true, failed: true),
                  SmartAccountHealth(key: key(.wled), loaded: true, failed: false)]
    #expect(SmartHomeSurface.staleAccounts(shown: shown, health: health) == [key(.shelly)])
    // A failed connection without shown tiles marks nothing.
    let nanoleaf = health + [SmartAccountHealth(key: key(.nanoleaf), loaded: false, failed: true)]
    #expect(SmartHomeSurface.staleAccounts(shown: shown, health: nanoleaf) == [key(.shelly)])
    // Every shown connection failed: no badges, one notice covers them.
    let down = health.map { SmartAccountHealth(key: $0.key, loaded: true, failed: true) }
    #expect(SmartHomeSurface.staleAccounts(shown: shown, health: down).isEmpty)
    #expect(SmartHomeSurface.staleAccounts(shown: [], health: down).isEmpty)
}

@Test func fullErrorOnlyWhenEveryConnectionFailedWithoutData() {
    let failed = SmartAccountHealth(key: key(.hue), loaded: false, failed: true)
    #expect(SmartHomeSurface.allFailed([failed]))
    #expect(SmartHomeSurface.allFailed([failed, SmartAccountHealth(key: key(.shelly), loaded: false, failed: true)]))
    // Another connection still loading or live, or data already on screen: tiles stay.
    #expect(!SmartHomeSurface.allFailed([failed, SmartAccountHealth(key: key(.shelly), loaded: false, failed: false)]))
    #expect(!SmartHomeSurface.allFailed([failed, SmartAccountHealth(key: key(.shelly), loaded: true, failed: false)]))
    #expect(!SmartHomeSurface.allFailed([SmartAccountHealth(key: key(.hue), loaded: true, failed: true)]))
    #expect(!SmartHomeSurface.allFailed([]))
}

@Test func roomsGroupInFavoriteOrderAcrossProviders() {
    let devices = [device("lamp", room: "Salon"), device("strip", .wled, room: "Çalışma"), device("blind", .shelly, room: " salon "),
                   device("plug", .shelly), device("panel", .nanoleaf, room: "Çalışma")]
    let groups = SmartHomeSurface.rooms(devices)
    #expect(groups.map(\.room) == ["Salon", "Çalışma", nil])
    #expect(groups[0].devices.map(\.id.nativeID) == ["lamp", "blind"])
    #expect(groups[1].devices.map(\.id.nativeID) == ["strip", "panel"])
    #expect(groups[2].devices.map(\.id.nativeID) == ["plug"])
    #expect(SmartHomeSurface.showsRoomHeaders(groups))
    #expect(!SmartHomeSurface.showsRoomHeaders(SmartHomeSurface.rooms([device("1"), device("2")])))
    #expect(SmartHomeSurface.showsRoomHeaders(SmartHomeSurface.rooms([device("1", room: "Mutfak")])))
}

@Test func roomLayoutFitsHeadersRowsAndOverflow() {
    let groups = SmartHomeSurface.rooms([device("a", room: "Salon"), device("b", room: "Salon"), device("c", room: "Mutfak"),
                                         device("d", room: "Mutfak"), device("e", room: "Yatak")])
    func ids(_ lines: [SmartRoomLine]) -> [String] {
        lines.map { line in
            switch line {
            case .header(let room): "#" + (room ?? "-")
            case .device(let id): id.nativeID
            case .overflow(let count): "+\(count)"
            }
        }
    }
    // Everything fits in one column: 3 headers × 10 + 5 rows × 20.
    let all = SmartHomeSurface.roomLayout(groups, height: 130, headerHeight: 10, rowHeight: 20, columns: 1)
    #expect(all.map(ids) == [["#Salon", "a", "b", "#Mutfak", "c", "d", "#Yatak", "e"]])
    // Short: the last line counts what is left out, and no header is left without a row.
    let short = SmartHomeSurface.roomLayout(groups, height: 80, headerHeight: 10, rowHeight: 20, columns: 1)
    #expect(short.map(ids) == [["#Salon", "a", "b", "+3"]])
    let shorter = SmartHomeSurface.roomLayout(groups, height: 60, headerHeight: 10, rowHeight: 20, columns: 1)
    #expect(shorter.map(ids) == [["#Salon", "a", "+4"]])
    // Two columns: a room continuing in the next column repeats its header.
    let wide = SmartHomeSurface.roomLayout(groups, height: 70, headerHeight: 10, rowHeight: 20, columns: 2)
    #expect(wide.count == 2)
    #expect(wide.map(ids)[0] == ["#Salon", "a", "b"])
    #expect(wide.map(ids)[1] == ["#Mutfak", "c", "d", "+1"])
    // Without rooms there are no headers.
    let plain = SmartHomeSurface.roomLayout(SmartHomeSurface.rooms([device("x"), device("y")]), height: 40, headerHeight: 10,
                                            rowHeight: 20, columns: 1)
    #expect(plain.map(ids) == [["x", "y"]])
    #expect(SmartHomeSurface.roomLayout([], height: 100, headerHeight: 10, rowHeight: 20, columns: 1).isEmpty)
}

@Test func coversOpenTheDetailStrip() {
    let blind = device("blind", .shelly, kind: .cover, capabilities: [.openClose, .position])
    #expect(blind.hasDetail && blind.supportsPosition)
    var open = device("door", .homeAssistant, kind: .cover, capabilities: .openClose)
    #expect(open.hasDetail && !open.supportsPosition)
    open.state.cover = .open
    #expect(open.coverPosition == 100)
    open.state.cover = .closed
    #expect(open.coverPosition == 0)
    var positioned = blind
    positioned.state.position = 40
    positioned.state.cover = .open
    #expect(positioned.coverPosition == 40)
    #expect(!device("scene", kind: .scene, capabilities: .activate).hasDetail)
}
