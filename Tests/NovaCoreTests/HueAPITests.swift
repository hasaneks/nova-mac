import Foundation
import Testing
import NovaCore

// Fixtures follow what a Hue Bridge v2 (firmware 1.6x, API 1.6x / CLIP v2) answers.

private let bridge = "001788fffe23a1b2"
private let base = URL(string: "https://192.168.1.20")!
private let key = "pL7wJ0vKx2Sg3bTqRmYzN5aEcF8hU1iD4oGkXrWs"

private let lampID = "3f1a9c2e-6b7d-4e1f-9a8b-0c1d2e3f4a5b"
private let stripID = "a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d"
private let plugID = "5e6f7a8b-9c0d-4e1f-a2b3-c4d5e6f7a8b9"
private let lampDevice = "11111111-2222-4333-8444-555555555555"
private let stripDevice = "66666666-7777-4888-9999-aaaaaaaaaaaa"
private let plugDevice = "bbbbbbbb-cccc-4ddd-8eee-ffffffffffff"
private let roomID = "12121212-3434-4565-8787-909090909090"
private let zoneID = "abababab-cdcd-4efe-8a8a-bcbcbcbcbcbc"
private let sceneID = "9d8c7b6a-5f4e-4d3c-8b2a-1f0e9d8c7b6a"
private let linkID = "deadbeef-0000-4000-8000-000000000001"

private let lightsJSON = """
{"errors":[],"data":[
 {"id":"\(lampID)","id_v1":"/lights/1","owner":{"rid":"\(lampDevice)","rtype":"device"},
  "metadata":{"name":"Desk lamp","archetype":"sultan_bulb"},"on":{"on":true},
  "dimming":{"brightness":62.45,"min_dim_level":0.2},
  "color_temperature":{"mirek":370,"mirek_valid":true,"mirek_schema":{"mirek_minimum":153,"mirek_maximum":500}},
  "color":{"xy":{"x":0.4575,"y":0.4099},"gamut":{"red":{"x":0.6915,"y":0.3083},"green":{"x":0.17,"y":0.7},"blue":{"x":0.1532,"y":0.0475}},"gamut_type":"C"},
  "mode":"normal","type":"light"},
 {"id":"\(stripID)","id_v1":"/lights/2","owner":{"rid":"\(stripDevice)","rtype":"device"},
  "metadata":{"name":"TV strip","archetype":"hue_lightstrip"},"on":{"on":true},"dimming":{"brightness":100.0},
  "color_temperature":{"mirek":null,"mirek_valid":false,"mirek_schema":{"mirek_minimum":153,"mirek_maximum":500}},
  "color":{"xy":{"x":0.1532,"y":0.0475},"gamut_type":"C"},"type":"light"},
 {"id":"\(plugID)","id_v1":"/lights/3","owner":{"rid":"\(plugDevice)","rtype":"device"},
  "metadata":{"name":"Fan plug","archetype":"plug"},"on":{"on":false},"type":"light"},
 {"id":"broken","type":"light","on":"yes"},
 {"no_id":true}
]}
"""

private let devicesJSON = """
{"errors":[],"data":[
 {"id":"\(lampDevice)","product_data":{"model_id":"LCA001","product_archetype":"sultan_bulb","product_name":"Hue color lamp"},
  "metadata":{"name":"Desk lamp","archetype":"sultan_bulb"},
  "services":[{"rid":"\(lampID)","rtype":"light"},{"rid":"\(linkID)","rtype":"zigbee_connectivity"}],"type":"device"},
 {"id":"\(stripDevice)","product_data":{"product_archetype":"hue_lightstrip"},"metadata":{"name":"TV strip"},
  "services":[{"rid":"\(stripID)","rtype":"light"}],"type":"device"},
 {"id":"\(plugDevice)","product_data":{"product_archetype":"plug"},"metadata":{"name":"Fan plug"},
  "services":[{"rid":"\(plugID)","rtype":"light"}],"type":"device"}
]}
"""

private let roomsJSON = """
{"errors":[],"data":[{"id":"\(roomID)","metadata":{"name":"Study","archetype":"office"},
 "children":[{"rid":"\(lampDevice)","rtype":"device"},{"rid":"\(plugDevice)","rtype":"device"}],
 "services":[{"rid":"00000000-1111-4222-8333-444444444444","rtype":"grouped_light"}],"type":"room"}]}
"""

private let zonesJSON = """
{"errors":[],"data":[{"id":"\(zoneID)","metadata":{"name":"Living area"},"children":[{"rid":"\(stripID)","rtype":"light"}],"type":"zone"}]}
"""

private let scenesJSON = """
{"errors":[],"data":[{"id":"\(sceneID)","metadata":{"name":"Concentrate","image":{"rid":"x","rtype":"public_image"}},
 "group":{"rid":"\(roomID)","rtype":"room"},"actions":[{"target":{"rid":"\(lampID)","rtype":"light"},"action":{"on":{"on":true}}}],
 "status":{"active":"inactive"},"speed":0.5,"type":"scene"}]}
"""

private let linksJSON = """
{"errors":[],"data":[{"id":"\(linkID)","owner":{"rid":"\(lampDevice)","rtype":"device"},"status":"connected","mac_address":"00:17:88:01:02:03:04:05","type":"zigbee_connectivity"}]}
"""

private func resources(_ json: String) throws -> [HueResource] { try HueAPI.resources(from: Data(json.utf8)) }

private func catalog() throws -> HueResources {
    HueResources(try [lightsJSON, devicesJSON, roomsJSON, zonesJSON, scenesJSON, linksJSON].flatMap(resources))
}

private func json(_ data: Data?) -> NSDictionary? {
    data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary }
}

// MARK: Discovery and pairing

@Test func hueCandidateComesFromTheBonjourRecord() throws {
    let service = DiscoveredService(name: "Hue Bridge - 23A1B2", type: "_hue._tcp", txt: ["BridgeID": "001788FFFE23A1B2", "modelid": "BSB002"],
                                    host: "192.168.1.20", port: 443)
    let candidate = try #require(service.hueCandidate)
    #expect(candidate.accountID == bridge && candidate.provider == .hue)
    #expect(candidate.host == "192.168.1.20" && candidate.port == nil && candidate.usesTLS)
    #expect(candidate.detail == "BSB002" && candidate.name == "Hue Bridge - 23A1B2")
    #expect(candidate.pairing == .linkButton(seconds: 30))

    var other = service
    other.type = "_hap._tcp"
    #expect(other.hueCandidate == nil)
    #expect(DiscoveredService(name: "x", type: "_hue._tcp", txt: ["bridgeid": "not-an-id"], host: "192.168.1.20").hueCandidate == nil)
    #expect(DiscoveredService(name: "x", type: "_hue._tcp", txt: ["bridgeid": bridge]).hueCandidate == nil)
}

@Test func hueConfigDescribesAManualAddress() throws {
    let data = Data("""
    {"name":"Hue Bridge","datastoreversion":"163","swversion":"1967054020","apiversion":"1.67.0","mac":"00:17:88:23:a1:b2",
     "bridgeid":"001788FFFE23A1B2","factorynew":false,"replacesbridgeid":null,"modelid":"BSB002","starterkitid":""}
    """.utf8)
    let config = try #require(HueBridgeConfig(data: data))
    #expect(config == HueBridgeConfig(bridgeID: bridge, name: "Hue Bridge", modelID: "BSB002", softwareVersion: "1967054020", apiVersion: "1.67.0"))
    let candidate = config.candidate(host: "192.168.1.20", port: 443)
    #expect(candidate.accountID == bridge && candidate.port == nil && candidate.detail == "BSB002")
    #expect(HueBridgeConfig(data: Data(#"{"name":"x"}"#.utf8)) == nil)
    #expect(HueBridgeConfig(data: Data("[]".utf8)) == nil)
}

@Test func huePairingResponses() {
    #expect(HuePairingResult(data: Data(#"[{"error":{"type":101,"address":"","description":"link button not pressed"}}]"#.utf8))
            == .linkButtonNotPressed)
    let success = HuePairingResult(data: Data(#"[{"success":{"username":"\#(key)","clientkey":"0123456789ABCDEF0123456789ABCDEF"}}]"#.utf8))
    #expect(success == .success(applicationKey: key))
    #expect(!success.description.contains(key))
    #expect(HuePairingResult(data: Data(#"[{"error":{"type":7,"description":"invalid value"}}]"#.utf8)) == .failure(type: 7))
    #expect(HuePairingResult(data: Data(#"[{"success":{"username":"short"}}]"#.utf8)) == .invalid)
    #expect(HuePairingResult(data: Data("<html>".utf8)) == .invalid)
    #expect(HuePairingResult(data: Data("[]".utf8)) == .invalid)
}

@Test func hueValidation() {
    #expect(HueAPI.bridgeID("001788FFFE23A1B2") == bridge)
    #expect(HueAPI.bridgeID("001788fffe23a1") == nil && HueAPI.bridgeID("001788fffe23a1zz") == nil && HueAPI.bridgeID(nil) == nil)
    #expect(HueAPI.isValidApplicationKey(key))
    #expect(!HueAPI.isValidApplicationKey("abc") && !HueAPI.isValidApplicationKey(key + "/../x") && !HueAPI.isValidApplicationKey(key + " "))
    #expect(HueAPI.isValidResourceID(lampID) && !HueAPI.isValidResourceID("../config") && !HueAPI.isValidResourceID("1"))
}

// MARK: Requests

@Test func hueRequestsKeepTheKeyInTheHeader() throws {
    let lights = try #require(HueAPI.resourceRequest(base: base, type: "light", key: key))
    #expect(lights.url?.absoluteString == "https://192.168.1.20/clip/v2/resource/light")
    #expect(lights.value(forHTTPHeaderField: "hue-application-key") == key && lights.httpMethod == "GET")
    #expect(!(lights.url?.absoluteString.contains(key) ?? true))

    let one = try #require(HueAPI.resourceRequest(base: base, type: "light", id: lampID.uppercased(), key: key))
    #expect(one.url?.path == "/clip/v2/resource/light/\(lampID)")
    #expect(HueAPI.resourceRequest(base: base, type: "light", id: "../../api", key: key) == nil)
    #expect(HueAPI.resourceRequest(base: base, type: "sensor/../x", key: key) == nil)
    #expect(HueAPI.resourceRequest(base: base, type: "light", key: "bad key") == nil)
    #expect(HueAPI.resourceRequest(base: URL(string: "http://192.168.1.20")!, type: "light", key: key) == nil)

    let stream = try #require(HueAPI.eventStreamRequest(base: base, key: key))
    #expect(stream.url?.absoluteString == "https://192.168.1.20/eventstream/clip/v2")
    #expect(stream.value(forHTTPHeaderField: "Accept") == "text/event-stream")

    let config = try #require(HueAPI.configRequest(base: base))
    #expect(config.url?.absoluteString == "https://192.168.1.20/api/0/config" && config.value(forHTTPHeaderField: "hue-application-key") == nil)

    let pairing = try #require(HueAPI.pairingRequest(base: base))
    #expect(pairing.httpMethod == "POST" && pairing.url?.absoluteString == "https://192.168.1.20/api")
    #expect(json(pairing.httpBody) == ["devicetype": "nova#mac", "generateclientkey": true])
}

@Test func hueBaseURLs() {
    #expect(HueAPI.baseURL(host: "192.168.1.20")?.absoluteString == "https://192.168.1.20")
    #expect(HueAPI.baseURL(host: "192.168.1.20", port: 443)?.absoluteString == "https://192.168.1.20")
    #expect(HueAPI.baseURL(host: "fd00::20", port: 8443)?.absoluteString == "https://[fd00::20]:8443")
    #expect(HueAPI.baseURL(host: "[fe80::1]")?.absoluteString == "https://[fe80::1]")
    #expect(HueAPI.baseURL(host: "") == nil && HueAPI.baseURL(host: "evil.com/x") == nil && HueAPI.baseURL(host: "a@b") == nil)
}

@Test func hueCommandsForEachAction() throws {
    func body(_ action: SmartAction, isOn: Bool? = nil) -> NSDictionary? { json(HueCommand(action, id: lampID, isOn: isOn)?.body) }
    #expect(body(.turnOn) == ["on": ["on": true]])
    #expect(body(.turnOff) == ["on": ["on": false]])
    #expect(body(.toggle, isOn: true) == ["on": ["on": false]])
    #expect(body(.toggle, isOn: false) == ["on": ["on": true]])
    #expect(HueCommand(.toggle, id: lampID) == nil)
    #expect(body(.brightness(40)) == ["on": ["on": true], "dimming": ["brightness": 40]])
    #expect(body(.brightness(0)) == ["on": ["on": false]])
    #expect(body(.brightness(140)) == ["on": ["on": true], "dimming": ["brightness": 100]])
    #expect(body(.kelvin(2700)) == ["on": ["on": true], "color_temperature": ["mirek": 370]])
    #expect(body(.kelvin(10_000)) == ["on": ["on": true], "color_temperature": ["mirek": 153]])
    #expect(body(.kelvin(1_000)) == ["on": ["on": true], "color_temperature": ["mirek": 500]])

    let red = try #require(body(.color(hue: 0, saturation: 100))?["color"] as? NSDictionary)
    let xy = try #require(red["xy"] as? [String: Double])
    // sRGB red, inside gamut C.
    #expect(abs(xy["x"]! - 0.64) < 0.001 && abs(xy["y"]! - 0.33) < 0.001)

    let scene = try #require(HueCommand(.activate, id: sceneID))
    #expect(scene.type == .scene && json(scene.body) == ["recall": ["action": "active"]])
    #expect(HueCommand(.speed(20), id: lampID) == nil && HueCommand(.open, id: lampID) == nil)
    #expect(HueCommand(.turnOn, id: "../bridge") == nil)

    let request = try #require(HueAPI.commandRequest(base: base, scene, key: key))
    #expect(request.httpMethod == "PUT" && request.url?.path == "/clip/v2/resource/scene/\(sceneID)")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
}

@Test func hueResponseEnvelopes() throws {
    #expect(HueAPI.commandSucceeded(Data(#"{"data":[{"rid":"\#(lampID)","rtype":"light"}],"errors":[]}"#.utf8)))
    #expect(!HueAPI.commandSucceeded(Data(#"{"data":[],"errors":[{"description":"device (light) has communication issues, command (on) may not have effect"}]}"#.utf8)))
    #expect(!HueAPI.commandSucceeded(Data("nope".utf8)))
    #expect(throws: SmartHomeFailure.invalidResponse) { try resources(#"{"errors":[{"description":"unauthorized user"}]}"#) }
    #expect(throws: SmartHomeFailure.invalidResponse) { try resources("[]") }
    #expect(try resources(#"{"errors":[],"data":[]}"#).isEmpty)
}

// MARK: Mapping

@Test func hueLightsMapToDevices() throws {
    let lights = try resources(lightsJSON)
    #expect(lights.count == 3)
    let model = try catalog()
    let devices = model.devices(accountID: bridge)
    #expect(devices.map(\.id.nativeID) == [stripID, lampID, plugID, sceneID])

    let lamp = try #require(model.device(id: lampID, accountID: bridge))
    #expect(lamp.id.stringValue == "hue:\(bridge):\(lampID)")
    #expect(lamp.name == "Desk lamp" && lamp.room == "Study" && lamp.kind == .light)
    #expect(lamp.capabilities == [.power, .brightness, .colorTemperature, .color])
    #expect(lamp.state.isOn == true && lamp.state.brightness == 62 && lamp.state.reachable)
    #expect(lamp.state.kelvin == 2703 && lamp.state.kelvinMin == 2000 && lamp.state.kelvinMax == 6536)
    #expect(lamp.state.colorMode == .temperature)

    let strip = try #require(model.device(id: stripID, accountID: bridge))
    #expect(strip.room == "Living area" && strip.state.colorMode == .color && strip.state.kelvin == nil)
    let blue = try #require(strip.state.hs)
    // Gamut C's blue corner lies just beyond sRGB blue: full saturation, a violet-leaning blue.
    #expect((235...255).contains(blue.hue) && blue.saturation > 99)

    let plug = try #require(model.device(id: plugID, accountID: bridge))
    #expect(plug.kind == .plug && plug.capabilities == .power && plug.state.isOn == false && plug.room == "Study")

    let scene = try #require(model.device(id: sceneID, accountID: bridge))
    #expect(scene.kind == .scene && scene.capabilities == .activate && scene.room == "Study" && scene.name == "Concentrate")
    #expect(scene.primaryAction == .activate)

    #expect(model.device(id: roomID, accountID: bridge) == nil)
}

@Test func hueOffLightsHaveNoBrightnessAndLostLinksAreUnreachable() throws {
    var model = try catalog()
    _ = model.apply(HueEvent.parse("""
    [{"type":"update","data":[{"id":"\(lampID)","on":{"on":false},"type":"light"},
      {"id":"\(linkID)","owner":{"rid":"\(lampDevice)","rtype":"device"},"status":"connectivity_issue","type":"zigbee_connectivity"}]}]
    """))
    let lamp = try #require(model.device(id: lampID, accountID: bridge))
    #expect(lamp.state.isOn == false && lamp.state.brightness == nil && !lamp.isAvailable)
}

@Test func huePlugArchetypeFromTheDeviceAlone() throws {
    var light = try #require(try resources(lightsJSON).first { $0.id == plugID })
    light.archetype = "table_shade"
    light.brightness = 50
    let model = HueResources([light] + (try resources(devicesJSON)))
    let plug = try #require(model.device(id: plugID, accountID: bridge))
    #expect(plug.kind == .plug && plug.capabilities == .power)
}

// MARK: Events

@Test func hueEventsMergeIntoTheModel() throws {
    var model = try catalog()
    let payload = """
    [{"creationtime":"2024-03-01T18:22:10Z","data":[
       {"id":"\(lampID)","id_v1":"/lights/1","dimming":{"brightness":20.0},"owner":{"rid":"\(lampDevice)","rtype":"device"},"type":"light"},
       {"id":"\(lampID)","color_temperature":{"mirek":250,"mirek_valid":true},"type":"light"},
       {"id":"00000000-1111-4222-8333-444444444444","on":{"on":true},"type":"grouped_light"}],
      "id":"5bb2b0a0-1111-4222-8333-0123456789ab","type":"update"},
     {"creationtime":"2024-03-01T18:22:11Z","data":[{"id":"\(sceneID)","status":{"active":"static"},"type":"scene"}],
      "id":"6cc3c1b1-1111-4222-8333-0123456789ab","type":"update"},
     {"type":"mystery","data":[]}]
    """
    let events = HueEvent.parse(payload)
    #expect(events.count == 2)
    let change = model.apply(events)
    #expect(change.changed == [lampID, sceneID] && change.removed.isEmpty)
    let lamp = try #require(model.device(id: lampID, accountID: bridge))
    #expect(lamp.state.brightness == 20 && lamp.state.kelvin == 4000 && lamp.state.kelvinMin == 2000 && lamp.state.isOn == true)
    #expect(model.device(id: sceneID, accountID: bridge)?.state.rawState == "static")
}

@Test func hueColorEventsSwitchTheMode() throws {
    var model = try catalog()
    _ = model.apply(HueEvent.parse("""
    [{"type":"update","data":[{"id":"\(lampID)","color":{"xy":{"x":0.6915,"y":0.3083}},"type":"light"}]}]
    """))
    var lamp = try #require(model.device(id: lampID, accountID: bridge))
    #expect(lamp.state.colorMode == .color && lamp.state.kelvin == nil)
    #expect(lamp.state.hs.map { $0.isClose(to: SmartHS(hue: 0, saturation: 100)) } == true)
    // The gamut read at first stays after a patch without one.
    #expect(model[lampID]?.color?.gamut == .c)

    _ = model.apply(HueEvent.parse("""
    [{"type":"update","data":[{"id":"\(lampID)","color_temperature":{"mirek":153,"mirek_valid":true},"color":{"xy":{"x":0.3138,"y":0.3239}},"type":"light"}]}]
    """))
    lamp = try #require(model.device(id: lampID, accountID: bridge))
    #expect(lamp.state.colorMode == .temperature && lamp.state.kelvin == 6536)

    _ = model.apply(HueEvent.parse("""
    [{"type":"update","data":[{"id":"\(lampID)","color_temperature":{"mirek":null,"mirek_valid":false},"type":"light"}]}]
    """))
    lamp = try #require(model.device(id: lampID, accountID: bridge))
    #expect(lamp.state.colorMode == .color && lamp.state.kelvin == nil)
}

@Test func hueEventsAddRemoveAndRename() throws {
    var model = try catalog()
    let newLight = "77777777-8888-4999-8aaa-bbbbbbbbbbbb"
    // An update for an unknown light is not a device yet; an add is.
    var change = model.apply(HueEvent.parse(#"[{"type":"update","data":[{"id":"\#(newLight)","on":{"on":true},"type":"light"}]}]"#))
    #expect(change == HueChange() && model[newLight] == nil)
    change = model.apply(HueEvent.parse("""
    [{"type":"add","data":[{"id":"\(newLight)","metadata":{"name":"Hall"},"on":{"on":true},"type":"light"}]}]
    """))
    #expect(change.changed == [newLight] && model.device(id: newLight, accountID: bridge)?.name == "Hall")

    change = model.apply(HueEvent.parse(#"[{"type":"delete","data":[{"id":"\#(plugID)","type":"light"}]}]"#))
    #expect(change.removed == [plugID] && change.changed.isEmpty && model.device(id: plugID, accountID: bridge) == nil)

    // A room rename reaches its lights and scenes.
    change = model.apply(HueEvent.parse(#"[{"type":"update","data":[{"id":"\#(roomID)","metadata":{"name":"Office"},"type":"room"}]}]"#))
    #expect(change.changed.isSuperset(of: [lampID, sceneID]))
    #expect(model.device(id: lampID, accountID: bridge)?.room == "Office" && model.device(id: sceneID, accountID: bridge)?.room == "Office")

    // A device rename reaches only its lights; the light's own name wins when it has one.
    change = model.apply(HueEvent.parse(#"[{"type":"update","data":[{"id":"\#(stripDevice)","metadata":{"name":"Strip device"},"type":"device"}]}]"#))
    #expect(change.changed == [stripID])

    // Broken payloads change nothing.
    #expect(HueEvent.parse("not json").isEmpty && HueEvent.parse(#"{"type":"update"}"#).isEmpty)
}

@Test func hueEventsFromAnSSEStream() throws {
    var model = try catalog()
    var parser = SSEParser()
    let stream = ": hi\n\nid: 1709317330:0\ndata: [{\"creationtime\":\"2024-03-01T18:22:10Z\",\"data\":[{\"id\":\"\(stripID)\",\"on\":{\"on\":false},\"type\":\"light\"}],\"id\":\"e1\",\"type\":\"update\"}]\n\n"
    let events = parser.feed(stream)
    #expect(events.count == 1)
    let change = model.apply(events.flatMap { HueEvent.parse($0.data) })
    #expect(change.changed == [stripID])
    #expect(model.device(id: stripID, accountID: bridge)?.state.isOn == false)
}

// MARK: Color

@Test func hueColorConversionsRoundTrip() throws {
    #expect(HueColor.kelvin(mirek: 153) == 6536 && HueColor.kelvin(mirek: 500) == 2000 && HueColor.kelvin(mirek: 0) == nil)
    #expect(HueColor.mirek(kelvin: 4000) == 250 && HueColor.mirek(kelvin: 0) == 500)
    for hue in stride(from: 0, to: 360, by: 15) {
        for saturation in [40.0, 70.0, 100.0] {
            let hs = SmartHS(hue: Double(hue), saturation: saturation)
            let xy = HueColor.xy(hs)
            #expect(HueGamut.c.contains(xy))
            let back = try #require(HueColor.hs(xy, gamut: .c))
            let delta = abs(back.hue - hs.hue)
            // sRGB's deepest blues lie just outside gamut C and come back from its edge; everything else is exact.
            let clamped = saturation == 100 && (225...255).contains(hue)
            #expect(min(delta, 360 - delta) < (clamped ? 10 : 0.5), "hue \(hue) sat \(saturation) → \(back)")
            #expect(abs(back.saturation - saturation) < (clamped ? 3 : 0.5), "hue \(hue) sat \(saturation) → \(back)")
        }
    }
    // White sits near D65; an impossible point is not a color.
    let white = HueColor.xy(SmartHS(hue: 0, saturation: 0))
    #expect(abs(white.x - 0.3227) < 0.01 && abs(white.y - 0.329) < 0.01)
    #expect((HueColor.hs(white)?.saturation ?? 100) < 3)
    #expect(HueColor.hs(HueXY(x: 0.3, y: 0)) == nil && HueColor.hs(HueXY(x: .nan, y: 0.3)) == nil)
}

@Test func hueGamutClamping() {
    let outside = HueXY(x: 0.8, y: 0.2)
    #expect(!HueGamut.c.contains(outside))
    let clamped = HueGamut.c.clamp(outside)
    #expect(HueGamut.c.contains(clamped))
    #expect(abs(clamped.x - 0.6915) < 0.02)
    let inside = HueXY(x: 0.4, y: 0.4)
    #expect(HueGamut.c.clamp(inside) == inside)
    #expect(HueGamut.named("b") == .b && HueGamut.named("other") == nil)
    // A saturated green lands on gamut A's own edge, not C's.
    let green = HueColor.xy(SmartHS(hue: 120, saturation: 100), gamut: .a)
    #expect(HueGamut.a.contains(green))
}

// MARK: Trust and rate limits

@Test func hueTrustNeedsTheBridgeIDAndThePin() {
    let fingerprint = String(repeating: "ab", count: 32)
    #expect(HueTrustPolicy.accepts(commonName: bridge.uppercased(), fingerprint: fingerprint, bridgeID: bridge, pin: nil))
    #expect(HueTrustPolicy.accepts(commonName: bridge, fingerprint: fingerprint, bridgeID: bridge, pin: fingerprint.uppercased()))
    #expect(!HueTrustPolicy.accepts(commonName: "001788fffe000000", fingerprint: fingerprint, bridgeID: bridge, pin: nil))
    #expect(!HueTrustPolicy.accepts(commonName: nil, fingerprint: fingerprint, bridgeID: bridge, pin: nil))
    #expect(!HueTrustPolicy.accepts(commonName: bridge, fingerprint: String(repeating: "cd", count: 32), bridgeID: bridge, pin: fingerprint))
    #expect(!HueTrustPolicy.accepts(commonName: bridge, fingerprint: fingerprint, bridgeID: bridge, pin: "garbage"))
    #expect(HueTrustPolicy.normalizedFingerprint("AB:" + String(repeating: "ab", count: 31)) == fingerprint)
}

@Test func hueRateLimitBuckets() {
    let start = Date(timeIntervalSince1970: 1_000)
    var lights = HueRateLimit.lights()
    for _ in 0..<10 { #expect(lights.reserve(now: start) == 0) }
    #expect(abs(lights.reserve(now: start) - 0.1) < 1e-9)
    #expect(abs(lights.reserve(now: start) - 0.2) < 1e-9)
    // A second later the bucket has refilled what was over-reserved and more.
    #expect(lights.reserve(now: start.addingTimeInterval(1)) == 0)

    var groups = HueRateLimit.groups()
    #expect(groups.reserve(now: start) == 0)
    #expect(abs(groups.reserve(now: start.addingTimeInterval(0.25)) - 0.75) < 1e-9)
    groups.release()
    #expect(abs(groups.reserve(now: start.addingTimeInterval(0.25)) - 0.75) < 1e-9)

    var penalized = HueRateLimit.lights()
    penalized.backOff(1, now: start)
    #expect(abs(penalized.reserve(now: start.addingTimeInterval(0.5)) - 0.5) < 1e-9)
    #expect(penalized.reserve(now: start.addingTimeInterval(2)) == 0)
}
