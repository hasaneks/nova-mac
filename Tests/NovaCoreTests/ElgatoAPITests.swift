import Foundation
import Testing
import NovaCore

private enum ElgatoFixture {
    static let keyLightInfo = Data("""
    {"productName":"Elgato Key Light","hardwareBoardType":53,"hardwareRevision":"1.0","macAddress":"3C:6A:9D:14:0A:BC",
     "firmwareBuildNumber":218,"firmwareVersion":"1.0.3","serialNumber":"BW33J1A02345","displayName":"Desk Left",
     "features":["lights"],"wifi-info":{"ssid":"Home","frequencyMHz":2400,"rssi":-48}}
    """.utf8)
    static let stripInfo = Data("""
    {"productName":"Elgato Light Strip","hardwareBoardType":70,"firmwareBuildNumber":211,"firmwareVersion":"1.0.4",
     "serialNumber":"EW52K1A00123","displayName":"","features":["lights"]}
    """.utf8)
    static let keyLightOn = Data(#"{"numberOfLights":1,"lights":[{"on":1,"brightness":42,"temperature":213}]}"#.utf8)
    static let keyLightOff = Data(#"{"numberOfLights":1,"lights":[{"on":0,"brightness":20,"temperature":344}]}"#.utf8)
    static let stripColor = Data(#"{"numberOfLights":1,"lights":[{"on":1,"hue":40.0,"saturation":77.0,"brightness":50}]}"#.utf8)
    static let stripWhite = Data(#"{"numberOfLights":1,"lights":[{"on":1,"brightness":80,"temperature":162}]}"#.utf8)
}

@Test func elgatoMiredsMapToKelvinBothWays() {
    #expect(ElgatoAPI.kelvin(mired: 143) == 7_000)
    #expect(ElgatoAPI.kelvin(mired: 344) == 2_900)
    #expect(ElgatoAPI.kelvin(mired: 200) == 5_000)
    #expect(ElgatoAPI.kelvin(mired: 250) == 4_000)
    // Out-of-range values clamp to the light's range.
    #expect(ElgatoAPI.kelvin(mired: 50) == 7_000 && ElgatoAPI.kelvin(mired: 1_000) == 2_900)
    #expect(ElgatoAPI.mired(kelvin: 7_000) == 143 && ElgatoAPI.mired(kelvin: 2_900) == 344)
    #expect(ElgatoAPI.mired(kelvin: 20_000) == 143 && ElgatoAPI.mired(kelvin: 1_000) == 344)
    #expect(ElgatoAPI.mired(kelvin: 4_000) == 250)
    // Every mired the light accepts survives a round trip within the confirmation tolerance.
    for mired in ElgatoAPI.miredRange {
        let kelvin = ElgatoAPI.kelvin(mired: mired)
        #expect(ElgatoAPI.kelvinRange.contains(kelvin) && kelvin % 50 == 0)
        #expect(ElgatoAPI.kelvin(mired: ElgatoAPI.mired(kelvin: kelvin)) == kelvin, "\(mired)")
        #expect(abs(ElgatoAPI.mired(kelvin: kelvin) - mired) <= 3, "\(mired)")
    }
}

@Test func elgatoAccessoryInfoParses() throws {
    let info = try ElgatoAccessoryInfo.parse(ElgatoFixture.keyLightInfo)
    #expect(info.productName == "Elgato Key Light" && info.firmwareVersion == "1.0.3" && info.hardwareBoardType == 53)
    #expect(info.name == "Desk Left" && info.accountID == "bw33j1a02345" && !info.isLightStrip)
    let strip = try ElgatoAccessoryInfo.parse(ElgatoFixture.stripInfo)
    #expect(strip.name == "Elgato Light Strip" && strip.isLightStrip)
    // Odd types drop only themselves; no serial means no account.
    let odd = try ElgatoAccessoryInfo.parse(Data(#"{"productName":"Elgato Ring Light","serialNumber":12,"hardwareBoardType":"x"}"#.utf8))
    #expect(odd.productName == "Elgato Ring Light" && odd.accountID == nil && odd.hardwareBoardType == nil)
    #expect(throws: SmartHomeFailure.invalidResponse) { try ElgatoAccessoryInfo.parse(Data("<html>".utf8)) }
    #expect(throws: SmartHomeFailure.invalidResponse) { try ElgatoAccessoryInfo.parse(Data("[]".utf8)) }
}

@Test func elgatoLightsParse() throws {
    let lights = try ElgatoLight.parse(ElgatoFixture.keyLightOn)
    #expect(lights == [ElgatoLight(isOn: true, brightness: 42, temperature: 213)])
    #expect(try ElgatoLight.parse(ElgatoFixture.keyLightOff).first?.isOn == false)
    #expect(try ElgatoLight.parse(ElgatoFixture.stripColor) == [ElgatoLight(isOn: true, brightness: 50, hue: 40, saturation: 77)])
    // `on` as a JSON boolean is accepted too.
    #expect(try ElgatoLight.parse(Data(#"{"lights":[{"on":true,"brightness":10}]}"#.utf8)).first?.isOn == true)
    for broken in [#"{"numberOfLights":1}"#, #"{"lights":[{"brightness":10}]}"#, #"{"lights":[{"on":"yes"}]}"#, "nope"] {
        #expect(throws: SmartHomeFailure.invalidResponse) { try ElgatoLight.parse(Data(broken.utf8)) }
    }
}

@Test func elgatoKeyLightBecomesATemperatureLight() throws {
    let light = try #require(try ElgatoLight.parse(ElgatoFixture.keyLightOn).first)
    let device = SmartDevice(elgato: light, accountID: "bw33j1a02345", name: "Desk Left", isLightStrip: false)
    #expect(device.id.stringValue == "elgato:bw33j1a02345:light")
    #expect(device.kind == .light && device.name == "Desk Left")
    #expect(device.capabilities == [.power, .brightness, .colorTemperature])
    #expect(device.isActive && device.brightnessPercent == 42)
    #expect(device.state.kelvin == 4_700 && device.state.colorMode == .temperature)
    #expect(device.kelvinRange == 2_900...7_000 && device.hasDetail)
    let off = SmartDevice(elgato: try #require(try ElgatoLight.parse(ElgatoFixture.keyLightOff).first), accountID: "s", name: "x",
                          isLightStrip: false)
    #expect(!off.isActive && off.state.brightness == nil && off.state.kelvin == 2_900)
}

@Test func elgatoLightStripShowsColor() throws {
    let color = SmartDevice(elgato: try #require(try ElgatoLight.parse(ElgatoFixture.stripColor).first), accountID: "s", name: "Strip",
                            isLightStrip: true)
    #expect(color.supportsColor && color.supportsColorTemperature && color.showsColor)
    #expect(color.state.hs == SmartHS(hue: 40, saturation: 77) && color.state.kelvin == nil)
    let white = SmartDevice(elgato: try #require(try ElgatoLight.parse(ElgatoFixture.stripWhite).first), accountID: "s", name: "Strip",
                            isLightStrip: true)
    #expect(white.supportsColor && white.state.colorMode == .temperature && white.state.kelvin == 6_150)
    // A light reporting hue is a color light even when its product name is unknown.
    let unknown = SmartDevice(elgato: ElgatoLight(isOn: true, brightness: 5, hue: 200, saturation: 50), accountID: "s", name: "x",
                              isLightStrip: false)
    #expect(unknown.supportsColor)
}

@Test func elgatoActionsBecomeLightUpdates() throws {
    #expect(ElgatoLightUpdate(.toggle, currentlyOn: true) == ElgatoLightUpdate(on: false))
    #expect(ElgatoLightUpdate(.toggle, currentlyOn: false) == ElgatoLightUpdate(on: true))
    #expect(ElgatoLightUpdate(.turnOn, currentlyOn: false) == ElgatoLightUpdate(on: true))
    #expect(ElgatoLightUpdate(.turnOff, currentlyOn: true) == ElgatoLightUpdate(on: false))
    #expect(ElgatoLightUpdate(.brightness(60), currentlyOn: false) == ElgatoLightUpdate(on: true, brightness: 60))
    // Key Lights do not go below 3 %; a strip may go to 1 %.
    #expect(ElgatoLightUpdate(.brightness(1), currentlyOn: true) == ElgatoLightUpdate(on: true, brightness: 3))
    #expect(ElgatoLightUpdate(.brightness(1), currentlyOn: true, minimumBrightness: 1) == ElgatoLightUpdate(on: true, brightness: 1))
    #expect(ElgatoLightUpdate(.brightness(0), currentlyOn: true) == ElgatoLightUpdate(on: false))
    #expect(ElgatoLightUpdate(.brightness(250), currentlyOn: true) == ElgatoLightUpdate(on: true, brightness: 100))
    #expect(ElgatoLightUpdate(.kelvin(4_000), currentlyOn: true) == ElgatoLightUpdate(on: true, temperature: 250))
    #expect(ElgatoLightUpdate(.kelvin(10_000), currentlyOn: true) == ElgatoLightUpdate(on: true, temperature: 143))
    #expect(ElgatoLightUpdate(.color(hue: 400, saturation: 80), currentlyOn: true) == ElgatoLightUpdate(on: true, hue: 40, saturation: 80))
    for unsupported: SmartAction in [.activate, .position(10), .speed(20), .preset("x"), .open, .close, .stop] {
        #expect(ElgatoLightUpdate(unsupported, currentlyOn: true) == nil)
    }
}

@Test func elgatoRequestsAreBuiltForTheLocalAPI() throws {
    let base = try #require(URL(string: "http://192.168.1.31:9123"))
    let info = ElgatoAPI.accessoryInfoRequest(base: base)
    #expect(info.httpMethod == "GET" && info.url?.absoluteString == "http://192.168.1.31:9123/elgato/accessory-info")
    let lights = ElgatoAPI.lightsRequest(base: base)
    #expect(lights.httpMethod == "GET" && lights.url?.absoluteString == "http://192.168.1.31:9123/elgato/lights")
    let put = try #require(ElgatoAPI.updateRequest(base: base, update: ElgatoLightUpdate(on: true, brightness: 40, temperature: 200)))
    #expect(put.httpMethod == "PUT" && put.url?.path() == "/elgato/lights")
    #expect(put.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(String(decoding: put.httpBody ?? Data(), as: UTF8.self)
            == #"{"lights":[{"brightness":40,"on":1,"temperature":200}],"numberOfLights":1}"#)
    let color = try ElgatoLightUpdate(on: true, hue: 40, saturation: 77).body()
    let object = try #require(try JSONSerialization.jsonObject(with: color) as? [String: Any])
    let light = try #require((object["lights"] as? [[String: Any]])?.first)
    #expect(light["hue"] as? Double == 40 && light["saturation"] as? Double == 77 && light["on"] as? Int == 1 && light["temperature"] == nil)
    let v6 = try #require(URL(string: "http://[fe80::1]:9123"))
    #expect(ElgatoAPI.lightsRequest(base: v6).url?.absoluteString == "http://[fe80::1]:9123/elgato/lights")
}

@Test func elgatoDiscoveryAndPairingKeyTheConnection() throws {
    let service = DiscoveredService(name: "Elgato Key Light 0ABC", type: "_elg._tcp",
                                    txt: ["mf": "Elgato", "dt": "53", "id": "3C:6A:9D:14:0A:BC", "md": "Elgato Key Light 20LAB9901"],
                                    host: "192.168.1.31", port: 9123)
    let candidate = try #require(ElgatoAPI.candidate(from: service))
    #expect(candidate.provider == .elgato && candidate.accountID == "3c6a9d140abc" && candidate.pairing == .none)
    #expect(candidate.host == "192.168.1.31" && candidate.port == 9123 && !candidate.usesTLS)
    #expect(candidate.detail == "Elgato Key Light 20LAB9901" && candidate.name == "Elgato Key Light 0ABC")
    // No port announced: the API's own; no id: the host keys it until pairing.
    let bare = try #require(ElgatoAPI.candidate(from: DiscoveredService(name: "Ring", type: "_elg._tcp", host: "fe80::1")))
    #expect(bare.port == 9123 && bare.accountID == "fe80::1" && bare.host == "fe80::1")
    // Not Elgato, not resolved, or not local: no candidate.
    #expect(ElgatoAPI.candidate(from: DiscoveredService(name: "x", type: "_wled._tcp", host: "192.168.1.5")) == nil)
    #expect(ElgatoAPI.candidate(from: DiscoveredService(name: "x", type: "_elg._tcp")) == nil)
    #expect(ElgatoAPI.candidate(from: DiscoveredService(name: "x", type: "_elg._tcp", host: "8.8.8.8", port: 9123)) == nil)

    let info = try ElgatoAccessoryInfo.parse(ElgatoFixture.keyLightInfo)
    let account = try #require(ElgatoAPI.account(for: candidate, info: info, addedAt: Date(timeIntervalSince1970: 1)))
    #expect(account.accountID == "bw33j1a02345" && account.displayName == "Desk Left" && !account.hasSecret)
    #expect(account.baseURL?.absoluteString == "http://192.168.1.31:9123")
    #expect(ElgatoAPI.account(for: candidate, info: ElgatoAccessoryInfo(productName: "Elgato Key Light")) == nil)
}

@Test func elgatoExpectedStatesConfirmAgainstReadBacks() throws {
    let device = SmartDevice(elgato: ElgatoLight(isOn: true, brightness: 42, temperature: 213), accountID: "s", name: "x", isLightStrip: false)
    let expected = device.applying(.kelvin(4_000))
    let update = try #require(ElgatoLightUpdate(.kelvin(4_000), currentlyOn: true))
    let readBack = SmartDevice(elgato: ElgatoLight(isOn: true, brightness: 42, temperature: update.temperature), accountID: "s", name: "x",
                               isLightStrip: false)
    #expect(readBack.confirms(expected))
    #expect(SmartAction.kelvin(4_000).isAllowed(on: device) && !SmartAction.color(hue: 10, saturation: 10).isAllowed(on: device))
}
