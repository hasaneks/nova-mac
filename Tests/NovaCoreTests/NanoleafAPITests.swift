import Foundation
import Testing
import NovaCore

private let token = "dTgW9yZ4kq2LmN8pR3sV6xB1cE5fH7jK"
private let base = URL(string: "http://192.168.1.52:16021")

/// `GET /api/v1/<token>/` from a Shapes controller (trimmed: panel layout, discovery and rhythm left out).
private let shapesInfo = Data("""
{"name":"Shapes 4D2A","serialNo":"S19124C8036","manufacturer":"Nanoleaf","firmwareVersion":"9.2.4","hardwareVersion":"1.4-4",
 "model":"NL42","cloudHash":{},"discovery":{},
 "effects":{"effectsList":["*Solid*","Northern Lights","Falling Whites","Fireplace","Northern Lights","Sunset","Starlight",
   "Forest","Ocean","Lightscape","Blaze","Nemo","Cocoa","Inner Peace","Jungle"],"select":"Northern Lights"},
 "firmwareUpgrade":{},
 "state":{"brightness":{"value":65,"max":100,"min":0},"colorMode":"effect","ct":{"value":4000,"max":6500,"min":1200},
   "hue":{"value":120,"max":360,"min":0},"on":{"value":true},"sat":{"value":80,"max":100,"min":0}}}
""".utf8)

private func json(_ request: URLRequest?) -> [String: Any]? {
    request?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
}

// MARK: Requests

@Test func nanoleafRequestsPutTheTokenInThePathOnly() throws {
    let info = try #require(NanoleafAPI.infoRequest(base: base, token: token))
    #expect(info.url?.absoluteString == "http://192.168.1.52:16021/api/v1/\(token)/")
    #expect(info.httpMethod == "GET")
    #expect(info.value(forHTTPHeaderField: "Authorization") == nil)

    let pairing = try #require(NanoleafAPI.pairingRequest(base: base))
    #expect(pairing.url?.path() == "/api/v1/new")
    #expect(pairing.httpMethod == "POST")

    let delete = try #require(NanoleafAPI.deleteTokenRequest(base: base, token: token))
    #expect(delete.httpMethod == "DELETE")
    #expect(delete.url?.path() == "/api/v1/\(token)")

    let events = try #require(NanoleafAPI.eventsRequest(base: base, token: token))
    #expect(events.url?.query() == "id=1,3")
    #expect(events.value(forHTTPHeaderField: "Accept") == "text/event-stream")
}

@Test func nanoleafLogsNeverShowTheToken() throws {
    for request in [NanoleafAPI.infoRequest(base: base, token: token), NanoleafAPI.eventsRequest(base: base, token: token),
                    NanoleafAPI.actionRequest(.turnOn, nativeID: "light", base: base, token: token)] {
        let shown = SmartHomeNetwork.logDescription(of: try #require(request).url)
        #expect(shown == "http://192.168.1.52:16021")
        #expect(!shown.contains(token))
    }
}

@Test func nanoleafRefusesTokensThatWouldChangeThePath() {
    #expect(NanoleafAPI.isValidToken(token))
    for bad in ["", "short", "abc/def/ghi", "../../api/v1", "token with spaces", "tökenTökenTöken", String(repeating: "a", count: 200)] {
        #expect(!NanoleafAPI.isValidToken(bad))
        #expect(NanoleafAPI.infoRequest(base: base, token: bad) == nil)
        #expect(NanoleafAPI.actionRequest(.turnOn, nativeID: "light", base: base, token: bad) == nil)
    }
}

@Test func nanoleafAccountsDefaultToItsPort() {
    let account = SmartHomeAccount(provider: .nanoleaf, accountID: "a", displayName: "Shapes", host: "192.168.1.52", addedAt: Date())
    #expect(NanoleafAPI.baseURL(account)?.absoluteString == "http://192.168.1.52:16021")
    var custom = account
    custom.port = 8080
    custom.usesTLS = true
    #expect(NanoleafAPI.baseURL(custom)?.absoluteString == "http://192.168.1.52:8080")
}

@Test func nanoleafActionsBecomeStateBodies() throws {
    func body(_ action: SmartAction, isOn: Bool? = nil, range: ClosedRange<Int>? = nil) -> [String: Any]? {
        json(NanoleafAPI.actionRequest(action, nativeID: "light", base: base, token: token, isOn: isOn, kelvinRange: range))
    }
    let on = try #require(NanoleafAPI.actionRequest(.turnOn, nativeID: "light", base: base, token: token))
    #expect(on.httpMethod == "PUT")
    #expect(on.url?.path() == "/api/v1/\(token)/state")
    #expect((body(.turnOn)?["on"] as? [String: Any])?["value"] as? Bool == true)
    #expect((body(.turnOff)?["on"] as? [String: Any])?["value"] as? Bool == false)

    let dim = try #require(body(.brightness(50)))
    #expect((dim["brightness"] as? [String: Any])?["value"] as? Int == 50)
    #expect((dim["brightness"] as? [String: Any])?["duration"] as? Int == 0)
    #expect((dim["on"] as? [String: Any])?["value"] as? Bool == true)
    #expect((body(.brightness(0))?["on"] as? [String: Any])?["value"] as? Bool == false)
    #expect((body(.brightness(140))?["brightness"] as? [String: Any])?["value"] as? Int == 100)

    #expect((body(.kelvin(4000))?["ct"] as? [String: Any])?["value"] as? Int == 4000)
    #expect((body(.kelvin(9000), range: 1_200...6_500)?["ct"] as? [String: Any])?["value"] as? Int == 6500)
    #expect((body(.kelvin(1000))?["ct"] as? [String: Any])?["value"] as? Int == 1200)

    let color = try #require(body(.color(hue: 480, saturation: 80)))
    #expect((color["hue"] as? [String: Any])?["value"] as? Int == 120)
    #expect((color["sat"] as? [String: Any])?["value"] as? Int == 80)
}

@Test func nanoleafTogglesFromTheLastReadPower() {
    #expect(NanoleafAPI.stateBody(.toggle) == nil)
    #expect((NanoleafAPI.stateBody(.toggle, isOn: true)?["on"] as? [String: Any])?["value"] as? Bool == false)
    #expect((NanoleafAPI.stateBody(.toggle, isOn: false)?["on"] as? [String: Any])?["value"] as? Bool == true)
}

@Test func nanoleafEffectsActivateBySelect() throws {
    let request = try #require(NanoleafAPI.actionRequest(.activate, nativeID: "effect:Northern Lights", base: base, token: token))
    #expect(request.httpMethod == "PUT")
    #expect(request.url?.path() == "/api/v1/\(token)/effects")
    #expect(json(request)?["select"] as? String == "Northern Lights")
    #expect(NanoleafAPI.actionRequest(.turnOn, nativeID: "effect:Forest", base: base, token: token) == nil)
    #expect(NanoleafAPI.actionRequest(.activate, nativeID: "effect:", base: base, token: token) == nil)
    #expect(NanoleafAPI.actionRequest(.activate, nativeID: "light", base: base, token: token) == nil)
    #expect(NanoleafAPI.actionRequest(.position(40), nativeID: "light", base: base, token: token) == nil)
}

// MARK: Pairing

@Test func nanoleafPairingWaitsForTheButtonThenTakesTheToken() {
    #expect(NanoleafAPI.pairingOutcome(failure: .invalidCredentials) == .waitForButton)
    #expect(NanoleafAPI.pairingOutcome(failure: .unreachable) == .waitForButton)
    #expect(NanoleafAPI.pairingOutcome(failure: .notFound) == .failed(.notFound))
    #expect(NanoleafAPI.pairingOutcome(failure: .notLocal) == .failed(.notLocal))
    #expect(NanoleafAPI.pairingOutcome(body: Data(#"{"auth_token":"\#(token)"}"#.utf8)) == .token(token))
    #expect(NanoleafAPI.pairingOutcome(body: Data(#"{"auth_token":"a/b"}"#.utf8)) == .failed(.invalidResponse))
    #expect(NanoleafAPI.pairingOutcome(body: Data("<html>".utf8)) == .failed(.invalidResponse))
}

@Test func buttonPairingWindowCountsDown() {
    let window = ButtonPairingWindow.nanoleaf
    #expect(window.remaining(after: 0) == 30)
    #expect(window.remaining(after: 0.4) == 30)
    #expect(window.remaining(after: 1) == 29)
    #expect(window.remaining(after: 29.5) == 1)
    #expect(window.remaining(after: 30) == nil)
    #expect(window.remaining(after: -5) == 30)
}

// MARK: Info and devices

@Test func nanoleafInfoParsesTheController() throws {
    let info = try #require(NanoleafAPI.info(from: shapesInfo))
    #expect(info.name == "Shapes 4D2A")
    #expect(info.serialNo == "S19124C8036")
    #expect(info.isOn)
    #expect(info.brightness.value == 65)
    #expect(info.ct.value == 4000)
    #expect(info.kelvinRange == 1_200...6_500)
    #expect(info.colorMode == "effect")
    #expect(info.selectedEffect == "Northern Lights")
    #expect(NanoleafAPI.info(from: Data(#"{"name":"x"}"#.utf8)) == nil)
    #expect(NanoleafAPI.info(from: Data("[]".utf8)) == nil)
}

@Test func nanoleafBecomesALightAndUpToTwelveEffectScenes() throws {
    let info = try #require(NanoleafAPI.info(from: shapesInfo))
    let devices = NanoleafAPI.devices(info, accountID: "52:a3:8f:11:22:f1")
    let light = try #require(devices.first)
    #expect(light.id.stringValue == "nanoleaf:52%3Aa3%3A8f%3A11%3A22%3Af1:light")
    #expect(light.kind == .light)
    #expect(light.capabilities == [.power, .brightness, .colorTemperature, .color])
    #expect(light.isActive)
    #expect(light.brightnessPercent == 65)
    #expect(light.state.colorMode == nil)
    #expect(light.state.rawState == "Northern Lights")
    #expect(light.kelvinRange == 1_200...6_500)

    let scenes = devices.dropFirst()
    #expect(scenes.count == 12)
    #expect(scenes.allSatisfy { $0.kind == .scene && $0.capabilities == .activate && $0.room == "Shapes 4D2A" })
    #expect(scenes.first?.id.nativeID == "effect:Northern Lights")
    #expect(!scenes.contains { $0.name == "*Solid*" })
    #expect(Set(scenes.map(\.name)).count == 12)
    #expect(SmartAction.activate.isAllowed(on: scenes.first!))
}

@Test func nanoleafOffPanelHasNoBrightnessAndColorModesMap() throws {
    var info = try #require(NanoleafAPI.info(from: shapesInfo))
    info.isOn = false
    #expect(NanoleafAPI.light(info, accountID: "a").brightnessPercent == nil)
    #expect(!NanoleafAPI.light(info, accountID: "a").isActive)
    info.isOn = true
    info.colorMode = "hs"
    #expect(NanoleafAPI.light(info, accountID: "a").state.colorMode == .color)
    #expect(NanoleafAPI.light(info, accountID: "a").state.hs == SmartHS(hue: 120, saturation: 80))
    info.colorMode = "ct"
    #expect(NanoleafAPI.light(info, accountID: "a").state.colorMode == .temperature)
    #expect(NanoleafAPI.light(info, accountID: "a").state.kelvin == 4000)
}

// MARK: Events

@Test func nanoleafStateEventsUpdateTheLight() throws {
    let info = try #require(NanoleafAPI.info(from: shapesInfo))
    var parser = SSEParser(maximumBytes: NanoleafAPI.maximumEventBytes)
    let stream = "id: 1\ndata: {\"events\":[{\"attr\":2,\"value\":30},{\"attr\":1,\"value\":false}]}\n\n"
        + "id: 3\ndata: {\"events\":[{\"attr\":1,\"value\":\"Fireplace\"}]}\n\n"
        + "id: 1\ndata: {\"events\":[{\"attr\":6,\"value\":\"hs\"},{\"attr\":3,\"value\":200},{\"attr\":4,\"value\":50},{\"attr\":5,\"value\":2700}]}\n\n"
    let events = parser.feed(Array(stream.utf8))
    #expect(events.map(\.lastEventID) == ["1", "3", "1"])

    var current = info
    current = NanoleafAPI.applying(NanoleafAPI.events(from: events[0].data), type: 1, to: current)
    #expect(current.brightness.value == 30)
    #expect(!current.isOn)
    current = NanoleafAPI.applying(NanoleafAPI.events(from: events[1].data), type: 3, to: current)
    #expect(current.selectedEffect == "Fireplace")
    #expect(current.colorMode == "effect")
    current = NanoleafAPI.applying(NanoleafAPI.events(from: events[2].data), type: 1, to: current)
    #expect(current.colorMode == "hs")
    #expect(current.hue.value == 200)
    #expect(current.saturation.value == 50)
    #expect(current.ct.value == 2700)
}

@Test func nanoleafEventParsingIgnoresJunkAndOtherTypes() throws {
    let info = try #require(NanoleafAPI.info(from: shapesInfo))
    #expect(NanoleafAPI.events(from: "not json").isEmpty)
    #expect(NanoleafAPI.events(from: #"{"events":[{"value":3}]}"#).isEmpty)
    #expect(NanoleafAPI.events(from: #"{"events":[{"attr":1,"value":true}]}"#) == [.init(attribute: 1, value: .bool(true))])
    let layout = NanoleafAPI.events(from: #"{"events":[{"attr":2,"value":10}]}"#)
    #expect(NanoleafAPI.applying(layout, type: 2, to: info) == info)
    #expect(NanoleafAPI.applying([.init(attribute: 2, value: .text("x"))], type: 1, to: info) == info)
}

// MARK: Discovery

@Test func nanoleafCandidatesComeFromItsServiceOnLocalHostsOnly() throws {
    let service = DiscoveredService(name: "Shapes 4D2A", type: "_nanoleafapi._tcp",
                                    txt: ["id": "52:A3:8F:11:22:F1", "md": "NL42", "srcvers": "9.2.4"], host: "192.168.1.52", port: 16021)
    let candidate = try #require(NanoleafAPI.candidate(from: service))
    #expect(candidate.accountID == "52:a3:8f:11:22:f1")
    #expect(candidate.port == 16021)
    #expect(candidate.detail == "NL42 · 9.2.4")
    #expect(candidate.pairing == .holdPowerButton(seconds: 30))

    var remote = service
    remote.host = "8.8.8.8"
    #expect(NanoleafAPI.candidate(from: remote) == nil)
    var other = service
    other.type = "_hue._tcp"
    #expect(NanoleafAPI.candidate(from: other) == nil)

    let bare = DiscoveredService(name: "Canvas", type: "_nanoleafapi._tcp", host: "nanoleaf.local", port: 16021)
    #expect(NanoleafAPI.candidate(from: bare)?.accountID == "host-nanoleaf.local")
    #expect(NanoleafAPI.candidate(host: "10.0.0.9")?.port == 16021)
    #expect(NanoleafAPI.candidate(host: "example.com") == nil)
}

@Test func nanoleafProvisionalAccountsTakeTheSerial() throws {
    let info = try #require(NanoleafAPI.info(from: shapesInfo))
    #expect(NanoleafAPI.pairedAccountID(candidate: "host-10.0.0.9", info: info) == "s19124c8036")
    #expect(NanoleafAPI.pairedAccountID(candidate: "52:a3:8f:11:22:f1", info: info) == "52:a3:8f:11:22:f1")
    #expect(NanoleafAPI.pairedAccountID(candidate: "host-10.0.0.9", info: nil) == "host-10.0.0.9")
}
