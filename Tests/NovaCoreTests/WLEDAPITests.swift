import Foundation
import Testing
import NovaCore

private enum WLEDFixture {
    static let info = """
    {"ver":"0.14.4","vid":2405180,"leds":{"count":60,"pwr":412,"fps":42,"maxpwr":850,"maxseg":32,"seglc":[1],"lc":1,"rgbw":false,
     "wv":0,"cct":0},"str":false,"name":"Desk Strip","udpport":21324,"live":false,"liveseg":-1,"lm":"","lip":"","ws":1,"fxcount":187,
     "palcount":71,"cpalcount":0,"maps":[{"id":0}],"wifi":{"bssid":"AA:BB:CC:DD:EE:FF","rssi":-52,"signal":96,"channel":6},
     "fs":{"u":12,"t":983,"pmt":0},"ndc":0,"arch":"esp32","core":"v3.3.6-16-gcc5440f6a2","lwip":0,"freeheap":198432,"uptime":73211,
     "time":"2026-10-20, 19:20:11","opt":79,"brand":"WLED","product":"FOSS","mac":"a4cf12fdaebc","ip":"192.168.1.60"}
    """
    static let rgbwInfo = """
    {"ver":"0.15.0","leds":{"count":144,"lc":3,"seglc":[3]},"name":"Shelf","mac":"08:3A:F2:11:22:33"}
    """
    static let state = """
    {"on":true,"bri":128,"transition":7,"ps":-1,"pl":-1,"nl":{"on":false,"dur":60,"mode":1,"tbri":0,"rem":-1},
     "udpn":{"send":false,"recv":true,"sgrp":1,"rgrp":1},"lor":0,"mainseg":0,
     "seg":[{"id":0,"start":0,"stop":60,"len":60,"grp":1,"spc":0,"of":0,"on":true,"frz":false,"bri":255,"cct":127,"set":0,
     "col":[[255,160,0],[0,0,0],[0,0,0]],"fx":0,"sx":128,"ix":128,"pal":0,"c1":128,"c2":128,"c3":16,"sel":true,"rev":false,"mi":false,
     "o1":false,"o2":false,"o3":false,"si":0,"m12":0}]}
    """
    static let offState = #"{"on":false,"bri":64,"mainseg":0,"seg":[{"id":0,"col":[[0,0,255]]}]}"#
    static let mainSecond = #"{"on":true,"bri":255,"mainseg":1,"seg":[{"id":0,"col":[[255,0,0]]},{"id":1,"col":[[0,255,0,0]]}]}"#
}

@Test func wledInfoParses() throws {
    let info = try WLEDInfo.parse(Data(WLEDFixture.info.utf8))
    #expect(info.name == "Desk Strip" && info.version == "0.14.4" && info.ledCount == 60 && !info.rgbw)
    #expect(info.accountID == "a4cf12fdaebc" && info.displayName == "Desk Strip")
    // `lc` bit 2 means a white channel; MACs with separators normalize.
    let rgbw = try WLEDInfo.parse(Data(WLEDFixture.rgbwInfo.utf8))
    #expect(rgbw.rgbw && rgbw.accountID == "083af2112233" && rgbw.ledCount == 144)
    #expect(try WLEDInfo.parse(Data(#"{"ver":"0.13.3","leds":{"count":30,"rgbw":true},"mac":"a4cf12fdaebc"}"#.utf8)).rgbw)
    #expect(try WLEDInfo.parse(Data(#"{"ver":"0.14.0","mac":"short"}"#.utf8)).accountID == nil)
    for broken in [#"{"name":"x"}"#, "[]", "<html>"] {
        #expect(throws: SmartHomeFailure.invalidResponse) { try WLEDInfo.parse(Data(broken.utf8)) }
    }
}

@Test func wledStateParses() throws {
    let state = try WLEDState.parse(Data(WLEDFixture.state.utf8))
    #expect(state == WLEDState(isOn: true, bri: 128, color: WLEDColor(red: 255, green: 160, blue: 0), mainSegment: 0))
    #expect(try WLEDState.parse(Data(WLEDFixture.offState.utf8)).isOn == false)
    // The main segment's color wins over the first segment's.
    #expect(try WLEDState.parse(Data(WLEDFixture.mainSecond.utf8)).color == WLEDColor(red: 0, green: 255, blue: 0))
    // No segments: no color, still a state.
    #expect(try WLEDState.parse(Data(#"{"on":true,"bri":10}"#.utf8)).color == nil)
    for broken in [#"{"bri":10}"#, #"{"on":"t","bri":10}"#, #"{"on":true}"#, "nope"] {
        #expect(throws: SmartHomeFailure.invalidResponse) { try WLEDState.parse(Data(broken.utf8)) }
    }
}

@Test func wledColorsReadEveryWLEDSpelling() {
    #expect(WLEDColor(json: [255, 160, 0]) == WLEDColor(red: 255, green: 160, blue: 0))
    #expect(WLEDColor(json: [10, 20, 30, 40]) == WLEDColor(red: 10, green: 20, blue: 30, white: 40))
    #expect(WLEDColor(json: [300, -5, 0]) == WLEDColor(red: 255, green: 0, blue: 0))
    #expect(WLEDColor(json: "FF8000") == WLEDColor(red: 255, green: 128, blue: 0))
    #expect(WLEDColor(json: "FF800010") == WLEDColor(red: 255, green: 128, blue: 0, white: 16))
    #expect(WLEDColor(json: [1, 2]) == nil && WLEDColor(json: ["a", "b", "c"]) == nil && WLEDColor(json: "xyz") == nil)
    #expect(WLEDColor(red: 1, green: 2, blue: 3, white: 4).json(rgbw: false) == [1, 2, 3])
    #expect(WLEDColor(red: 1, green: 2, blue: 3, white: 4).json(rgbw: true) == [1, 2, 3, 4])
}

@Test func wledRGBAndHueSaturationConvertBothWays() {
    #expect(WLEDColor(red: 255, green: 0, blue: 0).hs == SmartHS(hue: 0, saturation: 100))
    #expect(WLEDColor(red: 0, green: 255, blue: 0).hs == SmartHS(hue: 120, saturation: 100))
    #expect(WLEDColor(red: 0, green: 0, blue: 255).hs == SmartHS(hue: 240, saturation: 100))
    #expect(WLEDColor(red: 255, green: 0, blue: 255).hs == SmartHS(hue: 300, saturation: 100))
    #expect(WLEDColor(red: 255, green: 128, blue: 128).hs.isClose(to: SmartHS(hue: 0, saturation: 50)))
    #expect(WLEDColor(red: 0, green: 0, blue: 0).hs == SmartHS(hue: 0, saturation: 0))
    #expect(WLEDColor(red: 200, green: 200, blue: 200).hs.saturation == 0)
    // A white channel washes the color out.
    #expect(WLEDColor(red: 0, green: 0, blue: 0, white: 255).hs.saturation == 0)
    #expect(WLEDColor(red: 255, green: 0, blue: 0, white: 128).hs.isClose(to: SmartHS(hue: 0, saturation: 50)))

    #expect(WLEDColor(hs: SmartHS(hue: 0, saturation: 100)) == WLEDColor(red: 255, green: 0, blue: 0))
    #expect(WLEDColor(hs: SmartHS(hue: 120, saturation: 100)) == WLEDColor(red: 0, green: 255, blue: 0))
    #expect(WLEDColor(hs: SmartHS(hue: 30, saturation: 100)) == WLEDColor(red: 255, green: 128, blue: 0))
    #expect(WLEDColor(hs: SmartHS(hue: 200, saturation: 0)) == WLEDColor(red: 255, green: 255, blue: 255))
    // Hues and saturations read back within the confirmation tolerance (below ~15 % 8-bit channels blur the hue).
    for hue in stride(from: 0, to: 360, by: 7) {
        for saturation in stride(from: 20, through: 100, by: 10) {
            let sent = SmartHS(hue: Double(hue), saturation: Double(saturation))
            #expect(WLEDColor(hs: sent).hs.isClose(to: sent), "\(hue) \(saturation)")
        }
    }
}

@Test func wledBrightnessMapsToPercent() {
    #expect(WLEDAPI.bri(percent: 100) == 255 && WLEDAPI.bri(percent: 50) == 128 && WLEDAPI.bri(percent: 1) == 3)
    #expect(WLEDAPI.bri(percent: 0) == 3 && WLEDAPI.bri(percent: 400) == 255)
    #expect(WLEDAPI.percent(bri: 255) == 100 && WLEDAPI.percent(bri: 128) == 50 && WLEDAPI.percent(bri: 1) == 1)
    #expect(WLEDAPI.percent(bri: 0) == 1 && WLEDAPI.percent(bri: 999) == 100)
    for percent in 1...100 { #expect(WLEDAPI.percent(bri: WLEDAPI.bri(percent: percent)) == percent, "\(percent)") }
}

@Test func wledStateBecomesOneColorLight() throws {
    let device = SmartDevice(wled: try WLEDState.parse(Data(WLEDFixture.state.utf8)), accountID: "a4cf12fdaebc", name: "Desk Strip")
    #expect(device.id.stringValue == "wled:a4cf12fdaebc:main" && device.kind == .light && device.name == "Desk Strip")
    #expect(device.capabilities == [.power, .brightness, .color])
    #expect(device.isActive && device.brightnessPercent == 50 && device.showsColor && device.hasDetail)
    #expect(device.state.hs?.isClose(to: SmartHS(hue: 38, saturation: 100)) == true)
    #expect(!SmartAction.kelvin(3_000).isAllowed(on: device) && SmartAction.color(hue: 10, saturation: 90).isAllowed(on: device))
    let off = SmartDevice(wled: try WLEDState.parse(Data(WLEDFixture.offState.utf8)), accountID: "a", name: "x")
    #expect(!off.isActive && off.state.brightness == nil && off.state.hs == SmartHS(hue: 240, saturation: 100))
}

@Test func wledActionsBecomeCommands() throws {
    func body(_ action: SmartAction, rgbw: Bool = false) throws -> String {
        String(decoding: try #require(WLEDCommand(action, rgbw: rgbw)).body(), as: UTF8.self)
    }
    #expect(try body(.toggle) == #"{"on":"t"}"#)
    #expect(try body(.turnOn) == #"{"on":true}"#)
    #expect(try body(.turnOff) == #"{"on":false}"#)
    #expect(try body(.brightness(50)) == #"{"bri":128,"on":true}"#)
    #expect(try body(.brightness(0)) == #"{"on":false}"#)
    #expect(try body(.brightness(140)) == #"{"bri":255,"on":true}"#)
    #expect(try body(.color(hue: 120, saturation: 100)) == #"{"on":true,"seg":[{"col":[[0,255,0]]}]}"#)
    #expect(try body(.color(hue: 0, saturation: 100), rgbw: true) == #"{"on":true,"seg":[{"col":[[255,0,0,0]]}]}"#)
    for unsupported: SmartAction in [.kelvin(3_000), .activate, .position(3), .speed(4), .preset("Rainbow"), .open, .close, .stop] {
        #expect(WLEDCommand(unsupported) == nil)
    }
}

@Test func wledRequestsAndSocketURL() throws {
    let base = try #require(URL(string: "http://192.168.1.60"))
    #expect(WLEDAPI.infoRequest(base: base).url?.absoluteString == "http://192.168.1.60/json/info")
    #expect(WLEDAPI.stateRequest(base: base).httpMethod == "GET")
    #expect(WLEDAPI.stateRequest(base: base).url?.absoluteString == "http://192.168.1.60/json/state")
    let post = try #require(WLEDAPI.updateRequest(base: base, command: WLEDCommand(power: .toggle)))
    #expect(post.httpMethod == "POST" && post.url?.path() == "/json/state" && post.httpBody == Data(#"{"on":"t"}"#.utf8))
    #expect(post.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(WLEDAPI.webSocketURL(base: base)?.absoluteString == "ws://192.168.1.60/ws")
    #expect(WLEDAPI.webSocketURL(base: try #require(URL(string: "http://[fd00::5]:8080")))?.absoluteString == "ws://[fd00::5]:8080/ws")
    #expect(WLEDAPI.webSocketURL(base: try #require(URL(string: "https://wled.local")))?.absoluteString == "wss://wled.local/ws")
    #expect(WLEDAPI.webSocketURL(base: try #require(URL(string: "ftp://wled.local"))) == nil)
}

@Test func wledSocketMessagesCarryState() throws {
    let message = try #require(WLEDMessage.parse(#"{"state":\#(WLEDFixture.state),"info":\#(WLEDFixture.info)}"#))
    #expect(message.state.bri == 128 && message.info?.accountID == "a4cf12fdaebc" && message.info?.name == "Desk Strip")
    #expect(WLEDMessage.parse(#"{"state":\#(WLEDFixture.offState)}"#)?.info == nil)
    // Acknowledgements, broken JSON and oversized messages carry no state.
    #expect(WLEDMessage.parse(#"{"success":true}"#) == nil)
    #expect(WLEDMessage.parse("{") == nil)
    #expect(WLEDMessage.parse(#"{"state":{"bri":3}}"#) == nil)
    let huge = Data((#"{"state":{"on":true,"bri":1},"pad":""# + String(repeating: "x", count: WLEDAPI.maximumMessageBytes) + #""}"#).utf8)
    #expect(WLEDMessage.parse(huge) == nil)
}

@Test func wledDiscoveryAndPairingKeyTheConnectionByMAC() throws {
    let service = DiscoveredService(name: "Desk Strip", type: "_wled._tcp", txt: ["mac": "A4CF12FDAEBC"], host: "192.168.1.60", port: 80)
    let candidate = try #require(WLEDAPI.candidate(from: service))
    #expect(candidate.provider == .wled && candidate.accountID == "a4cf12fdaebc" && candidate.pairing == .none)
    #expect(candidate.host == "192.168.1.60" && candidate.port == 80 && !candidate.usesTLS)
    let unannounced = try #require(WLEDAPI.candidate(from: DiscoveredService(name: "wled-1", type: "_wled._tcp", host: "wled-1.local")))
    #expect(unannounced.accountID == "wled-1.local" && unannounced.port == 80)
    #expect(WLEDAPI.candidate(from: DiscoveredService(name: "x", type: "_elg._tcp", host: "192.168.1.60")) == nil)
    #expect(WLEDAPI.candidate(from: DiscoveredService(name: "x", type: "_wled._tcp", host: "1.1.1.1")) == nil)

    let info = try WLEDInfo.parse(Data(WLEDFixture.info.utf8))
    let account = try #require(WLEDAPI.account(for: unannounced, info: info, addedAt: Date(timeIntervalSince1970: 2)))
    #expect(account.accountID == "a4cf12fdaebc" && account.displayName == "Desk Strip" && !account.hasSecret)
    #expect(account.baseURL?.absoluteString == "http://wled-1.local:80")
    #expect(WLEDAPI.account(for: candidate, info: WLEDInfo(version: "0.14.4")) == nil)
}

@Test func wledExpectedStatesConfirmAgainstReadBacks() throws {
    let device = SmartDevice(wled: WLEDState(isOn: true, bri: 128, color: WLEDColor(red: 255, green: 0, blue: 0)), accountID: "a", name: "x")
    let expected = device.applying(.color(hue: 200, saturation: 70))
    let command = try #require(WLEDCommand(.color(hue: 200, saturation: 70)))
    let readBack = SmartDevice(wled: WLEDState(isOn: true, bri: 128, color: command.color), accountID: "a", name: "x")
    #expect(readBack.confirms(expected))
    let dimmed = SmartDevice(wled: WLEDState(isOn: true, bri: WLEDAPI.bri(percent: 30)), accountID: "a", name: "x")
    #expect(dimmed.confirms(device.applying(.brightness(30))))
}
