import Foundation
import Testing
import NovaCore

private let base = URL(string: "http://192.168.1.77")

/// The first burst of `GET /events` from a web_server v3 node: a ping, then one state per entity (with names).
private let initialBurst = """
retry: 30000
id: 1018
event: ping
data: {"title":"living-room","comment":"","ota":true,"log":true,"lang":"en"}

event: state
data: {"id":"light-ceiling","name":"Ceiling","state":"ON","color_mode":"rgb","brightness":128,"color":{"r":255,"g":0,"b":0},"effects":["None","Rainbow"]}

event: state
data: {"id":"light-desk_lamp","name":"Desk lamp","state":"OFF","color_mode":"color_temp","brightness":255,"color_temp":370,"min_mireds":153,"max_mireds":500}

event: state
data: {"id":"switch-relay","name":"Relay","value":true,"state":"ON"}

event: state
data: {"id":"fan-ceiling_fan","name":"Ceiling fan","state":"ON","speed_level":2,"speed_count":3}

event: state
data: {"id":"cover-blinds","name":"Blinds","value":0.4,"state":"OPEN","current_operation":"IDLE","position":0.4}

event: state
data: {"id":"sensor-temperature","name":"Temperature","value":21.5,"state":"21.5 °C","uom":"°C"}

event: state
data: {"id":"binary_sensor-door","name":"Door","value":false,"state":"OFF"}

event: state
data: {"id":"button-doorbell","name":"Doorbell"}

event: state
data: {"id":"button-restart","name":"Restart","entity_category":1}

event: state
data: {"id":"sensor-wifi_signal","name":"WiFi Signal","value":-61,"state":"-61 dBm","uom":"dBm","entity_category":2}

event: state
data: {"id":"number-offset","name":"Offset","value":3,"state":"3"}

event: log
data: [D][sensor:094]: 'Temperature': Sending state 21.50000 °C


""".replacingOccurrences(of: "\n", with: "\r\n")

private func table() -> ESPHomeAPI.EntityTable {
    var parser = SSEParser(maximumBytes: ESPHomeAPI.maximumEventBytes)
    var table = ESPHomeAPI.EntityTable()
    for event in parser.feed(Array(initialBurst.utf8)) { table.apply(event) }
    return table
}

private func devices() -> [String: SmartDevice] {
    Dictionary(uniqueKeysWithValues: table().devices(accountID: "a4cf12abcdef").map { ($0.id.nativeID, $0) })
}

private func query(_ request: URLRequest?) -> [String: String] {
    guard let url = request?.url, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return [:] }
    return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
}

// MARK: Server-sent events

@Test func espHomeStreamReadsThroughTheSharedSSEParser() {
    var parser = SSEParser(maximumBytes: ESPHomeAPI.maximumEventBytes)
    let events = parser.feed(Array(initialBurst.utf8))
    #expect(events.contains { $0.type == "ping" })
    #expect(events.filter { $0.type == "state" }.count >= 2)
    // Byte by byte, as the provider reads `AsyncBytes`, gives the same events.
    var single = SSEParser(maximumBytes: ESPHomeAPI.maximumEventBytes)
    #expect(Array(initialBurst.utf8).compactMap { single.feed($0) } == events)
}

// MARK: Entities

@Test func espHomeEntityIDsReadBothForms() throws {
    let dashed = try #require(ESPHomeAPI.EntityID("binary_sensor-front_door"))
    #expect(dashed.domain == "binary_sensor")
    #expect(dashed.objectID == "front_door")
    #expect(dashed.nativeID == "binary_sensor-front_door")
    let slashed = try #require(ESPHomeAPI.EntityID("light/Kitchen Light"))
    #expect(slashed.domain == "light")
    #expect(slashed.objectID == "Kitchen Light")
    #expect(ESPHomeAPI.EntityID("nodash") == nil)
    #expect(ESPHomeAPI.EntityID("-x") == nil)
    #expect(ESPHomeAPI.EntityID("Light-x") == nil)
    #expect(ESPHomeAPI.EntityID("light-") == nil)
}

@Test func espHomeInitialBurstBecomesSupportedDevices() throws {
    let all = devices()
    #expect(Set(all.keys) == ["light-ceiling", "light-desk_lamp", "switch-relay", "fan-ceiling_fan", "cover-blinds",
                              "sensor-temperature", "binary_sensor-door", "button-doorbell"])
    #expect(table().devices(accountID: "a").map(\.id.nativeID).first == "light-ceiling")

    let ceiling = try #require(all["light-ceiling"])
    #expect(ceiling.name == "Ceiling")
    #expect(ceiling.kind == .light)
    #expect(ceiling.capabilities == [.power, .brightness, .color])
    #expect(ceiling.brightnessPercent == 50)
    #expect(ceiling.showsColor)
    #expect(ceiling.state.hs == SmartHS(hue: 0, saturation: 100))

    let desk = try #require(all["light-desk_lamp"])
    #expect(desk.capabilities == [.power, .brightness, .colorTemperature])
    #expect(!desk.isActive)
    #expect(desk.brightnessPercent == nil)
    #expect(desk.state.kelvin == 2703)
    #expect(desk.kelvinRange == 2_000...6_536)

    let relay = try #require(all["switch-relay"])
    #expect(relay.kind == .switch && relay.isActive)

    let fan = try #require(all["fan-ceiling_fan"])
    #expect(fan.capabilities == [.power, .speed])
    #expect(fan.speedPercent == 67)
    #expect(fan.speedCount == 3)

    let blinds = try #require(all["cover-blinds"])
    #expect(blinds.capabilities == [.openClose, .position])
    #expect(blinds.state.position == 40)
    #expect(blinds.state.cover == .open)

    let temperature = try #require(all["sensor-temperature"])
    #expect(temperature.state.reading == SmartReading(value: 21.5, text: "21.5 °C", unit: "°C"))
    #expect(temperature.capabilities == .temperatureReading)
    #expect(!temperature.isInteractive)

    #expect(all["binary_sensor-door"]?.isActive == false)
    let bell = try #require(all["button-doorbell"])
    #expect(bell.kind == .scene && bell.primaryAction == .activate)
}

@Test func espHomeLaterEventsKeepNamesAndRanges() throws {
    var entities = table()
    entities.apply(SSEEvent(type: "state", data: #"{"id":"light-desk_lamp","state":"ON","color_mode":"color_temp","brightness":64,"color_temp":250}"#))
    entities.apply(SSEEvent(type: "state", data: #"{"id":"cover-blinds","value":0.4,"state":"OPEN","current_operation":"CLOSING","position":0.4}"#))
    #expect(entities.apply(SSEEvent(type: "log", data: #"{"id":"light-desk_lamp"}"#)) == nil)
    let all = Dictionary(uniqueKeysWithValues: entities.devices(accountID: "a").map { ($0.id.nativeID, $0) })
    let desk = try #require(all["light-desk_lamp"])
    #expect(desk.name == "Desk lamp")
    #expect(desk.brightnessPercent == 25)
    #expect(desk.state.kelvin == 4000)
    #expect(desk.state.kelvinMin == 2000)
    #expect(all["cover-blinds"]?.isMoving == true)
    #expect(entities.order.count == 11)
}

@Test func espHomeNamesFallBackToTheObjectID() throws {
    let entity = try #require(ESPHomeAPI.entityState(from: Data(#"{"id":"switch-garden_pump","state":"OFF"}"#.utf8)))
    #expect(ESPHomeAPI.device(entity, accountID: "a")?.name == "Garden pump")
    #expect(ESPHomeAPI.entityState(from: Data(#"{"state":"ON"}"#.utf8)) == nil)
    #expect(ESPHomeAPI.entityState(from: Data("ping".utf8)) == nil)
    let na = try #require(ESPHomeAPI.entityState(from: Data(#"{"id":"sensor-co2","value":null,"state":"NA"}"#.utf8)))
    #expect(ESPHomeAPI.device(na, accountID: "a")?.state.reading?.value == nil)
}

// MARK: Color

@Test func espHomeColorConversionsRoundTrip() {
    #expect(ESPHomeAPI.hs(rgb: .init(red: 0, green: 255, blue: 0)) == SmartHS(hue: 120, saturation: 100))
    #expect(ESPHomeAPI.hs(rgb: .init(red: 0, green: 0, blue: 255)) == SmartHS(hue: 240, saturation: 100))
    #expect(ESPHomeAPI.hs(rgb: .init(red: 255, green: 0, blue: 255)) == SmartHS(hue: 300, saturation: 100))
    #expect(ESPHomeAPI.hs(rgb: .init(red: 255, green: 255, blue: 255)).saturation == 0)
    #expect(ESPHomeAPI.hs(rgb: .init(red: 0, green: 0, blue: 0)).saturation == 0)
    for hue in stride(from: 0, to: 360, by: 15) {
        let rgb = ESPHomeAPI.rgb(hue: hue, saturation: 70)
        #expect(ESPHomeAPI.hs(rgb: rgb).isClose(to: SmartHS(hue: Double(hue), saturation: 70)))
    }
    #expect(ESPHomeAPI.mireds(kelvin: 2700) == 370)
    #expect(ESPHomeAPI.kelvin(mireds: 153) == 6536)
    #expect(ESPHomeAPI.kelvin(mireds: 0) == 1_000_000)
}

// MARK: Requests

@Test func espHomeActionsUseTheWebServerPaths() throws {
    func request(_ action: SmartAction, _ id: String, speedCount: Int? = nil) -> URLRequest? {
        ESPHomeAPI.actionRequest(action, nativeID: id, base: base, credentials: nil, speedCount: speedCount)
    }
    #expect(request(.toggle, "light-ceiling")?.url?.path() == "/light/ceiling/toggle")
    #expect(request(.toggle, "light-ceiling")?.httpMethod == "POST")
    #expect(request(.turnOn, "switch-relay")?.url?.path() == "/switch/relay/turn_on")
    #expect(request(.turnOff, "switch-relay")?.url?.path() == "/switch/relay/turn_off")
    #expect(query(request(.brightness(50), "light-ceiling")) == ["brightness": "128"])
    #expect(request(.brightness(0), "light-ceiling")?.url?.path() == "/light/ceiling/turn_off")
    #expect(query(request(.brightness(1), "light-ceiling")) == ["brightness": "3"])
    #expect(query(request(.kelvin(2700), "light-desk_lamp")) == ["color_temp": "370"])
    #expect(query(request(.color(hue: 120, saturation: 100), "light-ceiling")) == ["r": "0", "g": "255", "b": "0"])
    #expect(query(request(.speed(50), "fan-ceiling_fan", speedCount: 3)) == ["speed_level": "2"])
    #expect(query(request(.speed(1), "fan-ceiling_fan", speedCount: 3)) == ["speed_level": "1"])
    #expect(request(.speed(0), "fan-ceiling_fan", speedCount: 3)?.url?.path() == "/fan/ceiling_fan/turn_off")
    #expect(request(.speed(50), "fan-ceiling_fan") == nil)
    #expect(request(.open, "cover-blinds")?.url?.path() == "/cover/blinds/open")
    #expect(request(.stop, "cover-blinds")?.url?.path() == "/cover/blinds/stop")
    #expect(query(request(.position(40), "cover-blinds")) == ["position": "0.40"])
    #expect(request(.activate, "button-doorbell")?.url?.path() == "/button/doorbell/press")
    #expect(request(.activate, "light-ceiling") == nil)
    #expect(request(.turnOn, "sensor-temperature") == nil)
    #expect(request(.turnOn, "number-offset") == nil)
    #expect(request(.turnOn, "light/Kitchen Light")?.url?.path(percentEncoded: true) == "/light/Kitchen%20Light/turn_on")
    #expect(request(.turnOn, "light/a?b#c")?.url?.path(percentEncoded: true) == "/light/a%3Fb%23c/turn_on")
}

@Test func espHomeReadsAndStreamsCarryBasicAuthInAHeaderOnly() throws {
    let events = try #require(ESPHomeAPI.eventsRequest(base: base, credentials: "admin:s3cret"))
    #expect(events.url?.absoluteString == "http://192.168.1.77/events")
    #expect(events.value(forHTTPHeaderField: "Authorization") == "Basic " + Data("admin:s3cret".utf8).base64EncodedString())
    #expect(!(events.url?.absoluteString.contains("s3cret") ?? true))
    #expect(ESPHomeAPI.eventsRequest(base: base, credentials: nil)?.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(ESPHomeAPI.eventsRequest(base: base, credentials: "nouser")?.value(forHTTPHeaderField: "Authorization") == nil)

    let state = try #require(ESPHomeAPI.stateRequest(nativeID: "sensor-temperature", base: base, credentials: nil))
    #expect(state.url?.absoluteString == "http://192.168.1.77/sensor/temperature?detail=all")
    #expect(state.httpMethod == "GET")
    #expect(ESPHomeAPI.stateRequest(nativeID: "number-offset", base: base, credentials: nil) == nil)
}

@Test func espHomeCredentialsNeedAUserAndAPassword() {
    #expect(ESPHomeAPI.credentials(username: "admin", password: "pw") == "admin:pw")
    #expect(ESPHomeAPI.credentials(username: " admin ", password: "p:w") == "admin:p:w")
    #expect(ESPHomeAPI.credentials(username: "", password: "pw") == nil)
    #expect(ESPHomeAPI.credentials(username: "a:b", password: "pw") == nil)
    #expect(ESPHomeAPI.credentials(username: "admin", password: "") == nil)
    #expect(ESPHomeAPI.credentials(username: "admin", password: "pw\n") == nil)
    #expect(ESPHomeAPI.isValidCredentials("admin:"))
    #expect(!ESPHomeAPI.isValidCredentials(":pw"))
}

@Test func espHomeAccountsUsePort80UnlessConfigured() {
    let account = SmartHomeAccount(provider: .esphome, accountID: "a", displayName: "Node", host: "192.168.1.77", port: 80, addedAt: Date())
    #expect(ESPHomeAPI.baseURL(account)?.absoluteString == "http://192.168.1.77")
    var custom = account
    custom.port = 8080
    #expect(ESPHomeAPI.baseURL(custom)?.absoluteString == "http://192.168.1.77:8080")
}

// MARK: Discovery and pairing

@Test func espHomeCandidatesUseTheMacAndWebServerPort() throws {
    let service = DiscoveredService(name: "living-room", type: "_esphomelib._tcp",
                                    txt: ["mac": "A4CF12ABCDEF", "version": "2025.9.1", "platform": "ESP32", "friendly_name": "Living Room"],
                                    host: "192.168.1.77", port: 6053)
    let candidate = try #require(ESPHomeAPI.candidate(from: service))
    #expect(candidate.accountID == "a4cf12abcdef")
    #expect(candidate.name == "Living Room")
    #expect(candidate.port == 80)
    #expect(candidate.detail == "ESP32 · 2025.9.1")
    #expect(candidate.pairing == .password(optional: true))

    var noMac = service
    noMac.txt = [:]
    #expect(ESPHomeAPI.candidate(from: noMac)?.accountID == "host-192.168.1.77")
    #expect(ESPHomeAPI.candidate(from: noMac)?.name == "living-room")
    var remote = service
    remote.host = "203.0.113.5"
    #expect(ESPHomeAPI.candidate(from: remote) == nil)
    #expect(ESPHomeAPI.candidate(host: "fd00::5")?.host == "fd00::5")
    #expect(ESPHomeAPI.candidate(host: "esphome.io") == nil)
}

@Test func espHomeProbeTellsMissingWebServerFromAPassword() {
    #expect(ESPHomeAPI.probeOutcome(.invalidCredentials, sentCredentials: false) == .needsSecret)
    #expect(ESPHomeAPI.probeOutcome(.invalidCredentials, sentCredentials: true) == .failed(.invalidCredentials))
    #expect(ESPHomeAPI.probeOutcome(.notFound, sentCredentials: false) == .failed(.unsupported))
    #expect(ESPHomeAPI.probeOutcome(.unreachable, sentCredentials: false) == .failed(.unsupported))
    #expect(ESPHomeAPI.probeOutcome(.notLocal, sentCredentials: false) == .failed(.notLocal))
}
