import Foundation
import Testing
import NovaCore

// Shaped like the state objects in https://developers.home-assistant.io/docs/api/rest/ (GET /api/states),
// with attributes as the light, climate, sensor and Tuya-backed switch integrations report them.
private let statesJSON = """
[
  {"entity_id": "light.salon", "state": "on",
   "attributes": {"friendly_name": "Salon", "brightness": 128, "color_mode": "brightness", "supported_color_modes": ["brightness"]},
   "last_changed": "2026-10-19T08:00:00.000000+00:00", "last_reported": "2026-10-19T08:00:00.000000+00:00",
   "last_updated": "2026-10-19T08:00:00.000000+00:00",
   "context": {"id": "01J0000000000000000000000", "parent_id": null, "user_id": null}},
  {"entity_id": "light.mutfak", "state": "off", "attributes": {"friendly_name": "Mutfak", "brightness": null}},
  {"entity_id": "switch.priz", "state": "unavailable", "attributes": {"friendly_name": "Priz", "restored": true}},
  {"entity_id": "sensor.salon_sicaklik", "state": "22.4",
   "attributes": {"friendly_name": "Salon sıcaklık", "device_class": "temperature", "unit_of_measurement": "°C",
                  "state_class": "measurement"}},
  {"entity_id": "sensor.nem", "state": "unknown", "attributes": {"unit_of_measurement": "%"}},
  {"entity_id": "climate.klima", "state": "cool",
   "attributes": {"friendly_name": "Klima", "current_temperature": 26.5, "temperature": 23, "hvac_modes": ["off", "cool"]}},
  {"entity_id": "lock.kapi", "state": "locked", "attributes": {"friendly_name": "Kapı"}},
  {"entity_id": "person.hasan", "state": "home", "attributes": {"friendly_name": "Hasan"}},
  {"entity_id": "sun.sun", "state": "above_horizon", "attributes": {}},
  {"entity_id": "cover.perde", "state": "open", "attributes": {"friendly_name": "Perde", "current_position": 100}},
  {"entity_id": "scene.film", "state": "2026-10-18T20:00:00+00:00", "attributes": {"friendly_name": "Film", "icon": "mdi:movie"}}
]
"""

@Test func homeAssistantBaseURLValidation() {
    #expect(HomeAssistantAPI.normalizedBaseURL("http://homeassistant.local:8123/")?.absoluteString == "http://homeassistant.local:8123")
    #expect(HomeAssistantAPI.normalizedBaseURL("  HTTPS://HA.Example.com// ")?.absoluteString == "https://ha.example.com")
    #expect(HomeAssistantAPI.normalizedBaseURL("http://192.168.1.20:8123")?.absoluteString == "http://192.168.1.20:8123")
    #expect(HomeAssistantAPI.normalizedBaseURL("homeassistant.local:8123")?.absoluteString == "http://homeassistant.local:8123")
    #expect(HomeAssistantAPI.normalizedBaseURL("ftp://ha.local") == nil)
    #expect(HomeAssistantAPI.normalizedBaseURL("http://") == nil)
    #expect(HomeAssistantAPI.normalizedBaseURL("http://user:pass@ha.local") == nil)
    #expect(HomeAssistantAPI.normalizedBaseURL("http://ha.local/api")?.absoluteString == "http://ha.local")
    #expect(HomeAssistantAPI.normalizedBaseURL("http://ha.local?x=1")?.absoluteString == "http://ha.local")
    #expect(HomeAssistantAPI.normalizedBaseURL("http://ha.local:0") == nil)
    #expect(HomeAssistantAPI.normalizedBaseURL("") == nil)
}

@Test func homeAssistantTokenAndEntityValidation() {
    #expect(HomeAssistantAPI.isValidToken("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJ4In0.sig_part-1"))
    #expect(!HomeAssistantAPI.isValidToken("short"))
    #expect(!HomeAssistantAPI.isValidToken("eyJhbGciOiJIUzI1NiIsInR5cCI6 IkpXVCJ9.abc.def"))
    #expect(HomeAssistantAPI.isValidEntityID("light.salon_1"))
    #expect(!HomeAssistantAPI.isValidEntityID("light.salon/../../api"))
    #expect(!HomeAssistantAPI.isValidEntityID("Light.Salon"))
    #expect(!HomeAssistantAPI.isValidEntityID("light"))
    #expect(!HomeAssistantAPI.isValidEntityID("light.a.b"))
}

@Test func homeAssistantParsesStates() throws {
    let entities = try HomeAssistantAPI.parseStates(Data(statesJSON.utf8))
    let byID = Dictionary(uniqueKeysWithValues: entities.map { ($0.entityID, $0) })
    // person and sun are not supported domains.
    #expect(byID["person.hasan"] == nil && byID["sun.sun"] == nil)
    #expect(entities.count == 9)
    let salon = try #require(byID["light.salon"])
    #expect(salon.name == "Salon" && salon.isActive && salon.brightness == 128 && salon.brightnessPercent == 50)
    let kitchen = try #require(byID["light.mutfak"])
    #expect(!kitchen.isActive && kitchen.brightness == nil && kitchen.brightnessPercent == nil)
    let plug = try #require(byID["switch.priz"])
    #expect(!plug.isAvailable && !plug.isActive)
    let temperature = try #require(byID["sensor.salon_sicaklik"])
    #expect(temperature.state == "22.4" && temperature.unit == "°C" && temperature.deviceClass == "temperature")
    let humidity = try #require(byID["sensor.nem"])
    #expect(!humidity.isAvailable && humidity.name == "nem")
    let climate = try #require(byID["climate.klima"])
    #expect(climate.currentTemperature == 26.5 && climate.targetTemperature == 23 && climate.isActive)
    #expect(byID["lock.kapi"]?.isActive == false)
    #expect(byID["cover.perde"]?.isActive == true)
    #expect(byID["scene.film"]?.icon == "mdi:movie")
    #expect(entities.map(\.name) == entities.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
}

@Test func homeAssistantRejectsMalformedResponses() throws {
    #expect(throws: HomeAssistantFailure.invalidResponse) { try HomeAssistantAPI.parseStates(Data("{\"message\":\"x\"}".utf8)) }
    #expect(throws: HomeAssistantFailure.invalidResponse) { try HomeAssistantAPI.parseStates(Data("<html>".utf8)) }
    // A malformed attribute drops only that attribute.
    let odd = try HomeAssistantAPI.parseStates(Data(#"[{"entity_id":"light.a","state":"on","attributes":{"brightness":"high"}}]"#.utf8))
    #expect(odd.first?.brightness == nil && odd.first?.isActive == true)
    let one = try HomeAssistantAPI.parseState(Data(#"{"entity_id":"switch.priz","state":"on","attributes":{"friendly_name":"Priz"}}"#.utf8))
    #expect(one?.name == "Priz" && one?.isActive == true)
    #expect(try HomeAssistantAPI.parseState(Data(#"{"entity_id":"person.a","state":"home","attributes":{}}"#.utf8)) == nil)
    #expect(HomeAssistantAPI.isAPIRunning(Data(#"{"message": "API running."}"#.utf8)))
    #expect(!HomeAssistantAPI.isAPIRunning(Data(#"{"message": "Hello"}"#.utf8)))
    #expect(HomeAssistantFailure.status(401) == .invalidToken && HomeAssistantFailure.status(404) == .notFound)
    #expect(HomeAssistantFailure.status(502) == .server && HomeAssistantFailure.status(200) == nil)
}

@Test func homeAssistantDomainCapabilities() {
    #expect(HomeAssistantDomain.light.capability == .dimmable)
    #expect(HomeAssistantDomain.switch.capability == .toggle && HomeAssistantDomain.fan.capability == .toggle)
    #expect(HomeAssistantDomain.mediaPlayer.capability == .toggle)
    #expect(HomeAssistantDomain.cover.capability == .cover)
    #expect(HomeAssistantDomain.scene.capability == .activate && HomeAssistantDomain.script.capability == .activate)
    for domain in [HomeAssistantDomain.lock, .climate, .sensor, .binarySensor] {
        #expect(domain.capability == .readOnly && !domain.capability.isInteractive)
    }
    #expect(HomeAssistantAPI.domain(of: "binary_sensor.kapi") == .binarySensor)
    #expect(HomeAssistantAPI.domain(of: "media_player.tv") == .mediaPlayer)
}

@Test func homeAssistantServiceRequestShape() throws {
    let base = try #require(HomeAssistantAPI.normalizedBaseURL("http://homeassistant.local:8123"))
    let token = "eyJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJ0ZXN0In0.signature"
    let toggle = try #require(HomeAssistantAPI.serviceRequest(HomeAssistantAction(entityID: "switch.priz", kind: .toggle), base: base, token: token))
    #expect(toggle.url?.absoluteString == "http://homeassistant.local:8123/api/services/switch/toggle")
    #expect(toggle.httpMethod == "POST")
    #expect(toggle.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
    #expect(toggle.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(String(data: toggle.httpBody ?? Data(), encoding: .utf8) == #"{"entity_id":"switch.priz"}"#)

    let dim = try #require(HomeAssistantAPI.serviceRequest(HomeAssistantAction(entityID: "light.salon", kind: .brightness(140)),
                                                           base: base, token: token))
    #expect(dim.url?.path == "/api/services/light/turn_on")
    #expect(String(data: dim.httpBody ?? Data(), encoding: .utf8) == #"{"brightness_pct":100,"entity_id":"light.salon"}"#)
    let off = HomeAssistantAction(entityID: "light.salon", kind: .brightness(0))
    #expect(off.service == "turn_off" && String(data: off.body, encoding: .utf8) == #"{"entity_id":"light.salon"}"#)

    #expect(HomeAssistantAPI.serviceRequest(HomeAssistantAction(entityID: "scene.film", kind: .activate), base: base, token: token)?
        .url?.path == "/api/services/scene/turn_on")
    #expect(HomeAssistantAPI.serviceRequest(HomeAssistantAction(entityID: "cover.perde", kind: .stopCover), base: base, token: token)?
        .url?.path == "/api/services/cover/stop_cover")
    // Nothing unlocks or changes a read-only entity.
    #expect(HomeAssistantAPI.serviceRequest(HomeAssistantAction(entityID: "lock.kapi", kind: .toggle), base: base, token: token) == nil)
    #expect(HomeAssistantAPI.serviceRequest(HomeAssistantAction(entityID: "sensor.nem", kind: .turnOn), base: base, token: token) == nil)
    #expect(HomeAssistantAPI.serviceRequest(HomeAssistantAction(entityID: "switch.priz", kind: .activate), base: base, token: token) == nil)

    let states = try #require(HomeAssistantAPI.statesRequest(base: base, token: token))
    #expect(states.url?.absoluteString == "http://homeassistant.local:8123/api/states" && states.httpMethod == "GET")
    #expect(HomeAssistantAPI.pingRequest(base: base, token: token)?.url?.absoluteString == "http://homeassistant.local:8123/api/")
    #expect(HomeAssistantAPI.stateRequest(entityID: "light.salon", base: base, token: token)?.url?.path == "/api/states/light.salon")
    #expect(HomeAssistantAPI.stateRequest(entityID: "light.x/../y", base: base, token: token) == nil)
    #expect(HomeAssistantAPI.statesRequest(base: base, token: "bad token") == nil)
}

@Test func homeAssistantOptimisticState() {
    let light = HomeAssistantEntity(entityID: "light.salon", state: "on", brightness: 255)
    #expect(light.applying(HomeAssistantAction(entityID: light.entityID, kind: .toggle)).isActive == false)
    let dimmed = light.applying(HomeAssistantAction(entityID: light.entityID, kind: .brightness(40)))
    #expect(dimmed.brightnessPercent == 40)
    let cover = HomeAssistantEntity(entityID: "cover.perde", state: "closed")
    #expect(cover.applying(HomeAssistantAction(entityID: cover.entityID, kind: .toggle)).state == "opening")
}

@Test func homeAssistantSettingsDecodeLeniently() throws {
    let json = #"{"baseURL":"http://ha.local:8123/","favorites":["light.salon","light.salon","bad id","switch.priz"],"future":1}"#
    let settings = try JSONDecoder().decode(HomeAssistantSettings.self, from: Data(json.utf8))
    #expect(settings.baseURL == "http://ha.local:8123")
    #expect(settings.favorites == ["light.salon", "switch.priz"])
    let broken = try JSONDecoder().decode(HomeAssistantSettings.self, from: Data(#"{"baseURL":"nope","favorites":7}"#.utf8))
    #expect(broken.baseURL.isEmpty && broken.favorites.isEmpty)
    var many = HomeAssistantSettings()
    many.favorites = (0..<40).map { "switch.s\($0)" }
    #expect(many.favorites.count == HomeAssistantSettings.maximumFavorites)
    let restored = try JSONDecoder().decode(HomeAssistantSettings.self, from: JSONEncoder().encode(settings))
    #expect(restored == settings)
}

@Test func homeAssistantScheduleBacksOff() {
    #expect(HomeAssistantSchedule.interval(failures: 0) == 10)
    #expect(HomeAssistantSchedule.interval(failures: 1) == 20)
    #expect(HomeAssistantSchedule.interval(failures: 3) == 80)
    #expect(HomeAssistantSchedule.interval(failures: 30) == 300)
}

@Test func homeContentIsOptIn() throws {
    #expect(!NotchPreferences.defaultContents.contains(.home))
    let opted = NotchPreferences(enabledContents: [.music, .home])
    let restored = try JSONDecoder().decode(NotchPreferences.self, from: JSONEncoder().encode(opted))
    #expect(restored.enabledContents == [.music, .home])
    #expect(WidgetStyleCatalog.styles(for: .home) == ["tiles", "list", "rooms"])
}

@Test func homeAssistantNeverFollowsRedirects() throws {
    let base = try #require(HomeAssistantAPI.normalizedBaseURL("http://homeassistant.local:8123"))
    let token = "eyJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJ0ZXN0In0.signature"
    let original = try #require(HomeAssistantAPI.statesRequest(base: base, token: token))
    // Another host, the same host, and an upgrade to https: the token never travels with a redirect.
    for target in ["https://evil.example.com/api/states", "http://homeassistant.local:8123/api/states/",
                   "https://homeassistant.local:8123/api/states"] {
        var proposed = URLRequest(url: try #require(URL(string: target)))
        proposed.setValue(original.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
        #expect(HomeAssistantRedirectPolicy.follow(proposed, from: original) == nil)
    }
    #expect(HomeAssistantFailure.status(301) == .redirect && HomeAssistantFailure.status(302) == .redirect)
    #expect(HomeAssistantFailure.status(307) == .redirect && HomeAssistantFailure.status(308) == .redirect)
    #expect(HomeAssistantFailure.status(304) == .redirect && HomeAssistantFailure.status(400) == .invalidResponse)
}

@Test func homeAssistantTransportFailuresAreDistinct() {
    #expect(HomeAssistantFailure.transport(.appTransportSecurityRequiresSecureConnection) == .insecureConnection)
    for code: URLError.Code in [.serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                                .serverCertificateHasUnknownRoot, .secureConnectionFailed] {
        #expect(HomeAssistantFailure.transport(code) == .untrustedCertificate)
    }
    #expect(HomeAssistantFailure.transport(.httpTooManyRedirects) == .redirect)
    for code: URLError.Code in [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .timedOut] {
        #expect(HomeAssistantFailure.transport(code) == .unreachable)
    }
    #expect(URLError.Code.appTransportSecurityRequiresSecureConnection.rawValue == -1022)
    #expect(URLError.Code.secureConnectionFailed.rawValue == -1200)
}

@Test func homeAssistantPollsFavoritesOnly() {
    #expect(HomeAssistantReadPlan.polling(favorites: []) == .none)
    let few = (0..<12).map { "light.l\($0)" }
    #expect(HomeAssistantReadPlan.polling(favorites: few) == .entities(few))
    #expect(HomeAssistantReadPlan.polling(favorites: few + ["switch.s"]) == .full)
    #expect(HomeAssistantSchedule.base(notchVisible: true) == 10 && HomeAssistantSchedule.base(notchVisible: false) == 30)
    #expect(HomeAssistantSchedule.interval(failures: 0, base: 30) == 30)
    #expect(HomeAssistantSchedule.interval(failures: 1, base: 30) == 60)
    #expect(HomeAssistantSchedule.interval(failures: 20, base: 30) == 300)
}

@Test func homeAssistantSizeCapBeforeBuffering() {
    #expect(!HomeAssistantAPI.exceedsSizeLimit(expectedLength: -1))
    #expect(!HomeAssistantAPI.exceedsSizeLimit(expectedLength: Int64(HomeAssistantAPI.maximumBytes)))
    #expect(HomeAssistantAPI.exceedsSizeLimit(expectedLength: Int64(HomeAssistantAPI.maximumBytes) + 1))
}

@Test func homeAssistantMovingCoverStopsAndPlayersSettle() {
    let closing = HomeAssistantEntity(entityID: "cover.perde", state: "closing")
    #expect(closing.isMoving && closing.primaryActionKind == .stopCover)
    #expect(closing.applying(HomeAssistantAction(entityID: closing.entityID, kind: .toggle)).state == "open")
    #expect(closing.applying(HomeAssistantAction(entityID: closing.entityID, kind: .stopCover)).state == "open")
    let open = HomeAssistantEntity(entityID: "cover.perde", state: "open")
    #expect(!open.isMoving && open.primaryActionKind == .toggle)
    #expect(open.applying(HomeAssistantAction(entityID: open.entityID, kind: .toggle)).state == "closing")
    #expect(HomeAssistantEntity(entityID: "cover.perde", state: "closed")
        .confirms(open.applying(HomeAssistantAction(entityID: "cover.perde", kind: .toggle))))
    #expect(HomeAssistantEntity(entityID: "scene.film", state: "x").primaryActionKind == .activate)

    let tv = HomeAssistantEntity(entityID: "media_player.tv", state: "off")
    let expected = tv.applying(HomeAssistantAction(entityID: tv.entityID, kind: .toggle))
    for state in ["playing", "paused", "idle", "on", "buffering"] {
        #expect(HomeAssistantEntity(entityID: "media_player.tv", state: state).confirms(expected))
    }
    #expect(!HomeAssistantEntity(entityID: "media_player.tv", state: "off").confirms(expected))
    #expect(!HomeAssistantEntity(entityID: "media_player.tv", state: "unavailable").confirms(expected))
    let stopped = HomeAssistantEntity(entityID: "media_player.tv", state: "playing")
        .applying(HomeAssistantAction(entityID: "media_player.tv", kind: .toggle))
    #expect(HomeAssistantEntity(entityID: "media_player.tv", state: "standby").confirms(stopped))

    let light = HomeAssistantEntity(entityID: "light.salon", state: "on", brightness: 255)
    let dim = light.applying(HomeAssistantAction(entityID: light.entityID, kind: .brightness(40)))
    #expect(HomeAssistantEntity(entityID: "light.salon", state: "on", brightness: 103).confirms(dim))
    #expect(!light.confirms(dim))
    #expect(light.isToggleLike && tv.isToggleLike && !open.isToggleLike && !closing.isToggleLike)
}
