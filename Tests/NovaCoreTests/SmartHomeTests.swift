import Foundation
import Testing
import NovaCore

private func id(_ native: String, account: String = "ha.local", provider: SmartHomeProviderID = .homeAssistant) -> SmartDeviceID {
    SmartDeviceID(provider: provider, accountID: account, nativeID: native)
}

// MARK: Providers and IDs

@Test func smartHomeProvidersListTheirBonjourTypes() {
    #expect(SmartHomeProviderID.allCases.count == 7)
    #expect(SmartHomeProviderID.homeAssistant.bonjourTypes == ["_home-assistant._tcp"])
    #expect(SmartHomeProviderID.shelly.bonjourTypes == ["_shelly._tcp", "_http._tcp"])
    let all = SmartHomeProviderID.allBonjourTypes
    #expect(Set(all).count == all.count)
    for provider in SmartHomeProviderID.allCases {
        #expect(!provider.bonjourTypes.isEmpty && provider.bonjourTypes.allSatisfy { all.contains($0) })
        #expect(provider.bonjourTypes.allSatisfy { $0.hasPrefix("_") && $0.hasSuffix("._tcp") })
        #expect(provider.displayNameKey == "home.provider." + provider.rawValue && !provider.symbol.isEmpty)
    }
}

@Test func smartDeviceIDRoundTripsThroughItsString() throws {
    let plain = id("light.salon")
    #expect(plain.stringValue == "homeAssistant:ha.local:light.salon")
    #expect(SmartDeviceID(string: plain.stringValue) == plain)
    // IPv6 hosts and native IDs with colons or percent signs stay intact.
    let tricky = SmartDeviceID(provider: .shelly, accountID: "fd00::1%en0", nativeID: "switch:0%")
    #expect(SmartDeviceID(string: tricky.stringValue) == tricky)
    #expect(tricky.stringValue.split(separator: ":").count == 3)
    let encoded = try JSONEncoder().encode([plain, tricky])
    #expect(String(decoding: encoded, as: UTF8.self).contains("\"homeAssistant:ha.local:light.salon\""))
    #expect(try JSONDecoder().decode([SmartDeviceID].self, from: encoded) == [plain, tricky])
    #expect(plain.account == SmartHomeAccountKey(provider: .homeAssistant, accountID: "ha.local"))
    #expect(tricky.account.description == "shelly:fd00%3A%3A1%25en0")
}

@Test func smartDeviceIDRejectsMalformedStrings() {
    for text in ["", "homeAssistant", "homeAssistant:ha", "homeAssistant::light.x", "homeAssistant:ha:", "sonos:x:y",
                 "homeAssistant:a:b:c", "hue:bridge:\u{7}bell", String(repeating: "a", count: 700)] {
        #expect(SmartDeviceID(string: text) == nil, "\(text)")
    }
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(SmartDeviceID.self, from: Data(#""nope""#.utf8)) }
}

// MARK: Favorites

@Test func smartHomeFavoritesKeepOrderAndLimit() {
    var favorites = SmartHomeFavorites([id("a.a"), id("b.b"), id("a.a")])
    #expect(favorites.ids == [id("a.a"), id("b.b")])
    #expect(!favorites.toggle(id("a.a")) && favorites.ids == [id("b.b")])
    #expect(favorites.toggle(id("c.c")) && favorites.ids == [id("b.b"), id("c.c")])
    let many = SmartHomeFavorites((0..<60).map { id("switch.s\($0)") })
    #expect(many.count == SmartHomeFavorites.maximumCount && many.count == 48 && many.isFull)
    var full = many
    #expect(!full.toggle(id("switch.extra")) && full.count == 48)
}

@Test func smartHomeFavoritesMoveLikeAList() {
    var favorites = SmartHomeFavorites(["a", "b", "c", "d"].map { id("x.\($0)") })
    favorites.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
    #expect(favorites.ids.map(\.nativeID) == ["x.b", "x.c", "x.a", "x.d"])
    favorites.move(fromOffsets: IndexSet(integer: 3), toOffset: 0)
    #expect(favorites.ids.map(\.nativeID) == ["x.d", "x.b", "x.c", "x.a"])
    favorites.move(fromOffsets: IndexSet([0, 2]), toOffset: 4)
    #expect(favorites.ids.map(\.nativeID) == ["x.b", "x.a", "x.d", "x.c"])
    favorites.move(fromOffsets: IndexSet(integer: 9), toOffset: 0)
    #expect(favorites.ids.map(\.nativeID) == ["x.b", "x.a", "x.d", "x.c"])
}

@Test func smartHomeFavoritesFilterByAccount() {
    let hue = id("light-1", account: "bridge", provider: .hue)
    var favorites = SmartHomeFavorites([id("light.a"), hue, id("light.b")])
    #expect(favorites.ids(for: hue.account) == [hue])
    favorites.removeAll(for: id("x.x").account)
    #expect(favorites.ids == [hue])
}

// MARK: Settings and migration

@Test func smartHomeSettingsDecodeLeniently() throws {
    let json = #"""
    {"version": 1, "future": true,
     "accounts": [
       {"provider": "homeAssistant", "accountID": "ha.local", "displayName": "Ev", "host": "ha.local", "port": 8123,
        "usesTLS": false, "hasSecret": true, "addedAt": 0, "awaitingVerification": false},
       {"provider": "sonos", "accountID": "x"},
       {"provider": "hue", "accountID": ""},
       {"provider": "elgato", "accountID": "key-light", "host": "192.168.1.30", "port": "9123"},
       {"provider": "homeAssistant", "accountID": "ha.local", "displayName": "duplicate"}
     ],
     "favorites": ["homeAssistant:ha.local:light.salon", 7, "bad", "elgato:key-light:0", "homeAssistant:ha.local:light.salon"]}
    """#
    let settings = try JSONDecoder().decode(SmartHomeSettings.self, from: Data(json.utf8))
    #expect(settings.version == 1)
    #expect(settings.accounts.map(\.accountID) == ["ha.local", "key-light"])
    #expect(settings.accounts[0].displayName == "Ev" && settings.accounts[0].hasSecret)
    // A port of the wrong type drops only the port.
    #expect(settings.accounts[1].port == nil && settings.accounts[1].host == "192.168.1.30")
    #expect(settings.favorites.ids == [id("light.salon"), id("0", account: "key-light", provider: .elgato)])
    let restored = try JSONDecoder().decode(SmartHomeSettings.self, from: JSONEncoder().encode(settings))
    #expect(restored == settings)
    let empty = try JSONDecoder().decode(SmartHomeSettings.self, from: Data(#"{"accounts": 3, "favorites": {}}"#.utf8))
    #expect(empty.accounts.isEmpty && empty.favorites.isEmpty && empty.version == SmartHomeSettings.currentVersion)
}

@Test func smartHomeSettingsMigrateHomeAssistantOnce() throws {
    let legacy = HomeAssistantSettings(baseURL: "http://192.168.1.20:8123", favorites: ["light.salon", "fan.tavan", "switch.priz"])
    let data = try JSONEncoder().encode(legacy)
    let now = Date(timeIntervalSince1970: 1_000)
    let migrated = SmartHomeSettings.load(current: nil, legacyHomeAssistant: data, legacyPendingHost: nil, now: now)
    let account = try #require(migrated.accounts.first)
    #expect(migrated.accounts.count == 1)
    #expect(account.provider == .homeAssistant && account.accountID == "192.168.1.20" && account.host == "192.168.1.20")
    #expect(account.port == 8123 && !account.usesTLS && account.addedAt == now && !account.awaitingVerification)
    #expect(account.baseURL?.absoluteString == legacy.baseURL)
    #expect(migrated.favorites.ids.map(\.stringValue) == ["homeAssistant:192.168.1.20:light.salon",
                                                          "homeAssistant:192.168.1.20:fan.tavan",
                                                          "homeAssistant:192.168.1.20:switch.priz"])
    // Once the new key is saved it wins; the legacy value is not read again.
    let saved = try JSONEncoder().encode(SmartHomeSettings())
    #expect(SmartHomeSettings.load(current: saved, legacyHomeAssistant: data, legacyPendingHost: nil) == SmartHomeSettings())
    // Nothing saved at all.
    #expect(SmartHomeSettings.load(current: nil, legacyHomeAssistant: nil, legacyPendingHost: nil) == SmartHomeSettings())
    // A corrupt current value falls back to the legacy one rather than losing it.
    let fallback = SmartHomeSettings.load(current: Data("x".utf8), legacyHomeAssistant: data, legacyPendingHost: nil, now: now)
    #expect(fallback == migrated)
}

@Test func smartHomeMigrationKeepsPendingHostAndRemoteAddress() throws {
    let remote = HomeAssistantSettings(baseURL: "https://abc.ui.nabu.casa", favorites: ["light.a"])
    let pending = SmartHomeSettings.migrated(from: remote, pendingHost: "https://abc.ui.nabu.casa")
    let account = try #require(pending.accounts.first)
    #expect(account.usesTLS && account.port == nil && account.awaitingVerification)
    #expect(account.baseURL?.absoluteString == "https://abc.ui.nabu.casa")
    // A pending host for another address does not apply.
    #expect(SmartHomeSettings.migrated(from: remote, pendingHost: "http://old.local:8123").accounts.first?.awaitingVerification == false)
    // Favorites saved without an address keep a placeholder account ID and wait for one.
    let noAddress = SmartHomeSettings.migrated(from: HomeAssistantSettings(favorites: ["light.a"]), pendingHost: nil)
    #expect(noAddress.accounts.isEmpty && noAddress.favorites.ids == [id("light.a", account: "default")])
    #expect(noAddress.activeFavorites.isEmpty)
    #expect(noAddress.orphanedAccountID(for: .homeAssistant) == "default" && noAddress.orphanedAccountID(for: .hue) == nil)
    // IPv6: brackets in the URL, none in the account.
    let v6 = SmartHomeSettings.migrated(from: HomeAssistantSettings(baseURL: "http://[fd00::20]:8123"), pendingHost: nil)
    #expect(v6.accounts.first?.host == "fd00::20" && v6.accounts.first?.accountID == "fd00::20")
    #expect(v6.accounts.first?.baseURL?.absoluteString == "http://[fd00::20]:8123")
}

@Test func smartHomeSettingsUpsertAndRemoveAccounts() throws {
    var settings = SmartHomeSettings()
    let account = try #require(SmartHomeAccount(homeAssistantBaseURL: "http://ha.local:8123", accountID: "ha.local", addedAt: Date()))
    settings.upsert(account)
    settings.favorites = SmartHomeFavorites([id("light.a")])
    var renamed = account
    renamed.displayName = "Ev"
    settings.upsert(renamed)
    #expect(settings.accounts.count == 1 && settings.accounts[0].displayName == "Ev")
    #expect(settings.activeFavorites == [id("light.a")])
    settings.remove(account.key)
    #expect(settings.accounts.isEmpty && settings.favorites.ids == [id("light.a")] && settings.activeFavorites.isEmpty)
    #expect(settings.orphanedAccountID(for: .homeAssistant) == "ha.local")
    settings.upsert(account)
    settings.remove(account.key, favorites: true)
    #expect(settings.favorites.isEmpty)
}

@Test func homeAssistantServerKeyIsTheHost() {
    #expect(HomeAssistantAPI.serverKey(baseURL: "http://HomeAssistant.local:8123") == "homeassistant.local")
    #expect(HomeAssistantAPI.serverKey(baseURL: "https://abc.ui.nabu.casa") == "abc.ui.nabu.casa")
    #expect(HomeAssistantAPI.serverKey(baseURL: "") == "default")
    #expect(HomeAssistantAPI.serverKey(baseURL: "not a url") == "default")
}

// MARK: Home Assistant mapping

private let statesJSON = """
[
  {"entity_id": "light.lamba", "state": "on",
   "attributes": {"friendly_name": "Lamba", "brightness": 184, "color_mode": "color_temp", "color_temp_kelvin": 2702,
                  "min_color_temp_kelvin": 2000, "max_color_temp_kelvin": 6535, "hs_color": [28.391, 65.659],
                  "supported_color_modes": ["color_temp", "hs"]}},
  {"entity_id": "light.yatak_odasi", "state": "on",
   "attributes": {"friendly_name": "Yatak odası", "brightness": 77, "color_mode": "hs", "hs_color": [270.0, 80.0],
                  "supported_color_modes": ["color_temp", "xy"]}},
  {"entity_id": "light.koridor", "state": "off", "attributes": {"supported_color_modes": ["onoff"]}},
  {"entity_id": "fan.yatak_odasi_f90_max_beyaz_hava_temizleyici", "state": "on",
   "attributes": {"friendly_name": "Hava temizleyici", "percentage": 67, "percentage_step": 33.333333333333336,
                  "preset_mode": "sleep", "preset_modes": ["auto", "sleep", "manual"], "supported_features": 57}},
  {"entity_id": "cover.perde", "state": "opening", "attributes": {"friendly_name": "Perde"}},
  {"entity_id": "lock.kapi", "state": "locked", "attributes": {"friendly_name": "Kapı"}},
  {"entity_id": "climate.klima", "state": "cool", "attributes": {"current_temperature": 26.5, "temperature": 23}},
  {"entity_id": "sensor.sicaklik", "state": "22.43", "attributes": {"unit_of_measurement": "°C", "device_class": "temperature"}},
  {"entity_id": "sensor.mod", "state": "eco", "attributes": {}},
  {"entity_id": "binary_sensor.pencere", "state": "on", "attributes": {"device_class": "window"}},
  {"entity_id": "media_player.tv", "state": "paused", "attributes": {}},
  {"entity_id": "scene.film", "state": "2026-10-18T20:00:00+00:00", "attributes": {}},
  {"entity_id": "script.gece", "state": "off", "attributes": {}},
  {"entity_id": "switch.priz", "state": "unavailable", "attributes": {}}
]
"""

private func devices() throws -> [String: SmartDevice] {
    let list = try HomeAssistantAPI.parseStates(Data(statesJSON.utf8))
    return Dictionary(uniqueKeysWithValues: list.map { ($0.entityID, SmartDevice(homeAssistant: $0, accountID: "ha.local")) })
}

@Test func homeAssistantLightsMapToSmartDevices() throws {
    let byID = try devices()
    let lamp = try #require(byID["light.lamba"])
    #expect(lamp.id == id("light.lamba") && lamp.name == "Lamba" && lamp.kind == .light)
    #expect(lamp.capabilities == [.power, .brightness, .colorTemperature, .color])
    #expect(lamp.isActive && lamp.brightnessPercent == 72 && lamp.state.colorMode == .temperature && !lamp.showsColor)
    #expect(lamp.state.kelvin == 2702 && lamp.kelvinRange == 2000...6535 && lamp.hasDetail && lamp.isToggleLike)
    #expect(SmartLightColor.rgb(of: lamp) == SmartLightColor.rgb(kelvin: 2702))
    #expect(lamp.tileSymbol(on: true) == "lightbulb.fill" && lamp.tileSymbol(on: false) == "lightbulb")

    let bedroom = try #require(byID["light.yatak_odasi"])
    #expect(bedroom.showsColor && bedroom.state.colorMode == .color && bedroom.kelvinRange == 2000...6535)
    #expect(SmartLightColor.rgb(of: bedroom) == SmartLightColor.rgb(SmartHS(hue: 270, saturation: 80)))

    let hall = try #require(byID["light.koridor"])
    #expect(hall.capabilities == .power && !hall.isActive && !hall.hasDetail && hall.brightnessPercent == nil)
    // Every entity maps as the entity itself reads.
    for entity in try HomeAssistantAPI.parseStates(Data(statesJSON.utf8)) {
        let device = SmartDevice(homeAssistant: entity, accountID: "ha.local")
        #expect(device.isActive == entity.isActive, "\(entity.entityID)")
        #expect(device.isAvailable == entity.isAvailable, "\(entity.entityID)")
        #expect(device.isMoving == entity.isMoving, "\(entity.entityID)")
        #expect(device.isInteractive == entity.capability.isInteractive, "\(entity.entityID)")
        #expect(device.isToggleLike == entity.isToggleLike, "\(entity.entityID)")
        #expect(device.brightnessPercent == entity.brightnessPercent, "\(entity.entityID)")
        #expect(device.speedPercent == entity.speedPercent, "\(entity.entityID)")
        #expect(device.showsColor == (entity.domain == .light && entity.showsColor), "\(entity.entityID)")
        #expect(SmartLightColor.rgb(of: device) == SmartLightColor.rgb(of: entity), "\(entity.entityID)")
    }
}

@Test func homeAssistantOtherDomainsMapToSmartDevices() throws {
    let byID = try devices()
    let fan = try #require(byID["fan.yatak_odasi_f90_max_beyaz_hava_temizleyici"])
    #expect(fan.kind == .fan && fan.capabilities == [.power, .speed, .presets] && fan.speedPercent == 67)
    #expect(fan.speedCount == 3 && fan.snappedPercentage(50) == 67 && fan.state.preset == "sleep")
    #expect(fan.symbol == "air.purifier.fill" && fan.tileSymbol(on: true) == "air.purifier.fill")

    let cover = try #require(byID["cover.perde"])
    #expect(cover.kind == .cover && cover.capabilities == .openClose && cover.isMoving && cover.primaryAction == .stop)

    let lock = try #require(byID["lock.kapi"])
    #expect(lock.kind == .lock && lock.capabilities == .lockStateReadOnly && !lock.isInteractive && lock.state.lock == .locked)

    let climate = try #require(byID["climate.klima"])
    #expect(climate.isActive && climate.state.reading?.value == 26.5 && climate.state.targetTemperature == 23 && !climate.isInteractive)

    let sensor = try #require(byID["sensor.sicaklik"])
    #expect(sensor.state.reading == SmartReading(value: 22.43, text: "22.43", unit: "°C"))
    #expect(sensor.capabilities == .temperatureReading)
    #expect(byID["sensor.mod"]?.state.reading == SmartReading(value: nil, text: "eco"))

    #expect(byID["binary_sensor.pencere"]?.deviceClass == "window" && byID["binary_sensor.pencere"]?.isActive == true)
    let tv = try #require(byID["media_player.tv"])
    #expect(tv.kind == .media && tv.state.playback == .paused && tv.isActive && tv.capabilities == [.power, .mediaPlayback])
    #expect(byID["scene.film"]?.primaryAction == .activate && byID["script.gece"]?.kind == .script)
    let plug = try #require(byID["switch.priz"])
    #expect(!plug.isAvailable && !plug.isActive)

    let placeholder = SmartDevice.homeAssistantPlaceholder(id("switch.balkon_prizi"))
    #expect(placeholder.name == "balkon prizi" && placeholder.kind == .switch && !placeholder.isAvailable)
}

@Test func smartActionsBecomeHomeAssistantServiceCalls() {
    func call(_ action: SmartAction, _ entity: String) -> HomeAssistantAction? { HomeAssistantAction(action, entityID: entity) }
    #expect(call(.toggle, "light.a")?.kind == .toggle)
    #expect(call(.brightness(140), "light.a")?.kind == .brightness(100))
    #expect(call(.kelvin(3000), "light.a")?.kind == .colorTemperature(3000))
    #expect(call(.color(hue: 400, saturation: 50), "light.a")?.kind == .color(hue: 40, saturation: 50))
    #expect(call(.speed(33), "fan.a")?.kind == .fanPercentage(33))
    #expect(call(.preset("sleep"), "fan.a")?.kind == .fanPreset("sleep"))
    #expect(call(.open, "cover.a")?.service == "open_cover" && call(.stop, "cover.a")?.service == "stop_cover")
    #expect(call(.activate, "scene.a")?.service == "turn_on")
    #expect(call(.position(140), "cover.a")?.kind == .coverPosition(100))
    #expect(call(.position(40), "cover.a")?.service == "set_cover_position")
    #expect(call(.toggle, "input_boolean.misafir")?.service == "toggle")
    #expect(call(.activate, "button.zil")?.service == "press")
    // Not Home Assistant calls Nova makes: locks, climate, a position on a light, brightness on a switch, a malformed ID.
    #expect(call(.position(50), "light.a") == nil)
    #expect(call(.toggle, "climate.salon") == nil && call(.turnOn, "climate.salon") == nil)
    #expect(call(.activate, "input_boolean.misafir") == nil && call(.toggle, "button.zil") == nil)
    #expect(call(.toggle, "lock.kapi") == nil && call(.turnOff, "lock.kapi") == nil)
    #expect(call(.brightness(50), "switch.a") == nil)
    #expect(call(.toggle, "light.A b") == nil)
}

@Test func homeAssistantFailuresMapBothWays() {
    let all: [HomeAssistantFailure] = [.notConfigured, .invalidToken, .unreachable, .notFound, .server, .invalidResponse,
                                       .redirect, .insecureConnection, .untrustedCertificate]
    for failure in all { #expect(HomeAssistantFailure(SmartHomeFailure(failure)) == failure) }
    #expect(SmartHomeFailure(HomeAssistantFailure.invalidToken) == .invalidCredentials)
    #expect(HomeAssistantFailure(SmartHomeFailure.rateLimited) == .invalidResponse)
}

@Test func homeAssistantServerBecomesCandidate() throws {
    var server = try #require(HomeAssistantServer(serviceName: "Ev", txt: ["internal_url": "http://192.168.1.20:8123", "version": "2026.10.1"]))
    let candidate = try #require(server.candidate)
    #expect(candidate.provider == .homeAssistant && candidate.accountID == "192.168.1.20" && candidate.port == 8123)
    #expect(candidate.pairing == .token && candidate.detail == "2026.10.1" && candidate.name == "Ev")
    #expect(candidate.account(hasSecret: true).baseURL?.absoluteString == "http://192.168.1.20:8123")
    server.internalURL = nil
    #expect(server.candidate == nil)
}
