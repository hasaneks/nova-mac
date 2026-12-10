import Foundation
import Testing
@testable import NovaCore

// Fixtures follow what the devices answer (shelly-api-docs.shelly.cloud), trimmed of fields Nova does not read
// only where they are long (energy counters, Wi-Fi, cloud).

private enum Fixture {
    // MARK: Plus 1PM (Gen2)

    static let plus1PMInfo = """
    {"name":null,"id":"shellyplus1pm-441793d69718","mac":"441793D69718","slot":0,"model":"SNSW-001P16EU","gen":2,
     "fw_id":"20231107-164738/1.0.8-g8c7bb8d","ver":"1.0.8","app":"Plus1PM","auth_en":false,"auth_domain":null}
    """
    static let plus1PMStatus = """
    {"id":1,"src":"shellyplus1pm-441793d69718","result":{
     "ble":{},"cloud":{"connected":true},"input:0":{"id":0,"state":false},"mqtt":{"connected":false},
     "switch:0":{"id":0,"source":"HTTP_in","output":true,"apower":8.9,"voltage":237.5,"freq":50.0,"current":0.071,
       "aenergy":{"total":6.532,"by_minute":[45.199,47.141,88.397],"minute_ts":1654511972},
       "temperature":{"tC":53.3,"tF":127.9}},
     "sys":{"mac":"441793D69718","restart_required":false,"time":"12:39","unixtime":1654511976,"uptime":2343,
       "ram_size":246680,"ram_free":159860,"fs_size":458752,"fs_free":135168,"cfg_rev":10,"available_updates":{}},
     "wifi":{"sta_ip":"192.168.1.40","status":"got ip","ssid":"Home","rssi":-58},"ws":{"connected":false}}}
    """
    static let plus1PMConfig = """
    {"id":1,"src":"shellyplus1pm-441793d69718","result":{
     "input:0":{"id":0,"name":null,"type":"switch","invert":false,"factory_reset":true},
     "switch:0":{"id":0,"name":"Desk lamp","in_mode":"follow","initial_state":"match_input","auto_on":false,
       "auto_off":false,"power_limit":4480,"voltage_limit":280,"current_limit":16.0},
     "sys":{"device":{"name":"Office","mac":"441793D69718","fw_id":"20231107-164738/1.0.8-g8c7bb8d","discoverable":true},
       "location":{"tz":"Europe/Istanbul","lat":41.0,"lon":29.0},"debug":{"websocket":{"enable":false}}}}}
    """

    // MARK: Plus 2PM in cover mode (Gen2)

    static let plus2PMInfo = """
    {"name":"Bedroom","id":"shellyplus2pm-c049ef8b2a10","mac":"C049EF8B2A10","model":"SNSW-102P16EU","gen":2,
     "fw_id":"20231107-164738/1.0.8-g8c7bb8d","ver":"1.0.8","app":"Plus2PM","auth_en":true,"auth_domain":"shellyplus2pm-c049ef8b2a10","profile":"cover"}
    """
    static let plus2PMStatus = """
    {"cover:0":{"id":0,"source":"limit_switch","state":"stopped","apower":0.0,"voltage":231.4,"current":0.0,"pf":0.0,
       "freq":50.0,"aenergy":{"total":12.25,"by_minute":[0,0,0],"minute_ts":1654511972},"current_pos":40,
       "target_pos":null,"move_timeout":null,"move_started_at":null,"pos_control":true,"last_direction":"close",
       "temperature":{"tC":41.2,"tF":106.2}},
     "input:0":{"id":0,"state":false},"input:1":{"id":1,"state":false},
     "sys":{"mac":"C049EF8B2A10","unixtime":1654511976}}
    """
    static let plus2PMConfig = """
    {"cover:0":{"id":0,"name":"Blinds","motor":{"idle_power_thr":2.0,"idle_confirm_period":0.25},
       "maxtime_open":60.0,"maxtime_close":60.0,"initial_state":"stopped","invert_directions":false,
       "in_mode":"dual","swap_inputs":false,"safety_switch":null,"power_limit":2800},
     "sys":{"device":{"name":"Bedroom","mac":"C049EF8B2A10"}}}
    """

    // MARK: Plus H&T (Gen2)

    static let plusHTInfo = """
    {"name":null,"id":"shellyplusht-08b61fcf2b14","mac":"08B61FCF2B14","model":"SNSN-0013A","gen":2,
     "fw_id":"20231107-162609/1.0.8-g8c7bb8d","ver":"1.0.8","app":"PlusHT","auth_en":false,"auth_domain":null}
    """
    static let plusHTStatus = """
    {"devicepower:0":{"id":0,"battery":{"V":5.93,"percent":95},"external":{"present":false}},
     "humidity:0":{"id":0,"rh":51.2},"temperature:0":{"id":0,"tC":22.4,"tF":72.3},
     "sys":{"mac":"08B61FCF2B14","wakeup_reason":{"boot":"deepsleep_wake","cause":"periodic"}}}
    """
    static let plusHTConfig = """
    {"humidity:0":{"id":0,"name":null,"report_thr":5.0},"temperature:0":{"id":0,"name":"Nursery","report_thr_C":0.5},
     "sys":{"device":{"name":null,"mac":"08B61FCF2B14"}}}
    """

    // MARK: Shelly 1 (Gen1)

    static let shelly1Info = """
    {"type":"SHSW-1","mac":"98F4ABF2A1B0","auth":false,"fw":"20230913-112003/v1.14.0-gcb84623","discoverable":false,"num_outputs":1}
    """
    static let shelly1Status = """
    {"wifi_sta":{"connected":true,"ssid":"Home","ip":"192.168.1.41","rssi":-61},"cloud":{"enabled":false,"connected":false},
     "mqtt":{"connected":false},"time":"12:40","unixtime":1654512000,"serial":3,"has_update":false,"mac":"98F4ABF2A1B0",
     "cfg_changed_cnt":0,"actions_stats":{"skipped":0},
     "relays":[{"ison":false,"has_timer":false,"timer_started":0,"timer_duration":0,"timer_remaining":0,"source":"http"}],
     "meters":[{"power":0.00,"is_valid":true}],"inputs":[{"input":0,"event":"","event_cnt":0}],
     "ext_sensors":{},"ext_temperature":{},"ext_humidity":{},"update":{"status":"idle","has_update":false},
     "ram_total":51688,"ram_free":39388,"fs_size":233681,"fs_free":146333,"uptime":3600}
    """
    static let shelly1Settings = """
    {"device":{"type":"SHSW-1","mac":"98F4ABF2A1B0","hostname":"shelly1-98F4ABF2A1B0","num_outputs":1},
     "wifi_ap":{"enabled":false},"mode":null,"name":"Garage",
     "relays":[{"name":null,"appliance_type":"General","ison":false,"has_timer":false,"default_state":"off",
       "btn_type":"toggle","btn_reverse":0,"auto_on":0.00,"auto_off":0.00,"schedule":false}]}
    """

    // MARK: Dimmer 2 (Gen1)

    static let dimmer2Info = """
    {"type":"SHDM-2","mac":"E8DB84A1B2C3","auth":true,"fw":"20230913-114008/v1.14.0-gcb84623","longid":1,"num_outputs":1,"num_meters":1}
    """
    static let dimmer2Status = """
    {"wifi_sta":{"connected":true,"ssid":"Home","ip":"192.168.1.42","rssi":-55},"mac":"E8DB84A1B2C3",
     "lights":[{"ison":true,"source":"http","has_timer":false,"timer_started":0,"timer_duration":0,"timer_remaining":0,
       "mode":"white","brightness":45,"transition":0}],
     "meters":[{"power":12.34,"overpower":0.00,"is_valid":true,"timestamp":1654512000,"counters":[0,0,0],"total":1043}],
     "inputs":[{"input":0,"event":"","event_cnt":0},{"input":0,"event":"","event_cnt":0}],
     "tmp":{"tC":48.9,"tF":120.0,"is_valid":true},"calibrated":true,"loaderror":false,"overload":false,"overtemperature":false}
    """
    static let dimmer2Settings = """
    {"device":{"type":"SHDM-2","mac":"E8DB84A1B2C3","hostname":"shellydimmer2-E8DB84A1B2C3","num_outputs":1,"num_meters":1},
     "name":null,"mode":"white","transition":1000,"fade_rate":3,
     "lights":[{"name":"Living room","ison":true,"default_state":"last","auto_on":0.00,"auto_off":0.00,"schedule":false,
       "night_mode":{"enabled":false,"start_time":"00:00","end_time":"00:00","brightness":0}}]}
    """

    // MARK: Shelly 2.5 in roller mode (Gen1)

    static let shelly25Status = """
    {"relays":[{"ison":false,"has_timer":false,"overpower":false,"is_valid":true,"source":"input"},
               {"ison":false,"has_timer":false,"overpower":false,"is_valid":true,"source":"input"}],
     "rollers":[{"state":"close","source":"http","power":120.5,"is_valid":true,"safety_switch":false,"overtemperature":false,
       "stop_reason":"normal","last_direction":"close","current_pos":70,"calibrating":false,"positioning":true}],
     "meters":[{"power":120.5,"is_valid":true},{"power":0,"is_valid":true}]}
    """
    static let shelly25Settings = """
    {"device":{"type":"SHSW-25","mac":"A4CF12F45E67","hostname":"shellyswitch25-A4CF12F45E67","num_outputs":2,"num_rollers":1},
     "mode":"roller","name":"Kitchen blind","relays":[{"name":null},{"name":null}],
     "rollers":[{"maxtime":20.00,"maxtime_open":20.00,"maxtime_close":20.00,"default_state":"stop","swap":false,"positioning":true}]}
    """

    // MARK: Shelly H&T (Gen1)

    static let htGen1Status = """
    {"tmp":{"value":21.75,"units":"C","tC":21.75,"tF":71.15,"is_valid":true},"hum":{"value":48.5,"is_valid":true},
     "bat":{"value":90,"voltage":2.94},"act_reasons":["sensor"],"sensor_error":0}
    """
}

private func data(_ text: String) -> Data { Data(text.utf8) }

private func gen2(_ info: String, _ status: String, _ config: String) throws -> [SmartDevice] {
    let info = try ShellyAPI.info(data(info))
    return try ShellyAPI.gen2Devices(status: data(status), config: data(config), info: info, accountID: info.accountID)
}

// MARK: - Discovery

@Test func shellyCandidatesComeFromShellyServicesAndShellyNamedHTTP() throws {
    let gen2 = DiscoveredService(name: "ShellyPlus1PM-441793D69718", type: "_shelly._tcp",
                                 txt: ["gen": "2", "app": "Plus1PM", "ver": "1.0.8"], host: "192.168.1.40", port: 80)
    let candidate = try #require(ShellyAPI.candidate(from: gen2))
    #expect(candidate.provider == .shelly && candidate.accountID == "441793d69718")
    #expect(candidate.host == "192.168.1.40" && candidate.port == 80 && !candidate.usesTLS)
    #expect(candidate.detail == "Plus1PM · 1.0.8")
    #expect(candidate.pairing == .password(optional: true))

    // The same device over `_http._tcp` has the same key, so discovery shows it once.
    let http = DiscoveredService(name: "shellyplus1pm-441793d69718", type: "_http._tcp", host: "192.168.1.40", port: 80)
    #expect(ShellyAPI.candidate(from: http)?.key == candidate.key)

    // Gen1, including old six-digit names, and unresolved services by their mDNS host name.
    let gen1 = DiscoveredService(name: "shelly1-98F4ABF2A1B0", type: "_http._tcp")
    #expect(ShellyAPI.candidate(from: gen1)?.host == "shelly1-98f4abf2a1b0.local")
    #expect(ShellyAPI.candidate(from: gen1)?.detail == "shelly1")
    #expect(ShellyAPI.candidate(from: DiscoveredService(name: "shelly1-B929CC", type: "_http._tcp", host: "10.0.0.8"))?.accountID == "b929cc")

    // Not a Shelly, or not on the local network.
    #expect(ShellyAPI.candidate(from: DiscoveredService(name: "printer-441793d69718", type: "_http._tcp", host: "192.168.1.9")) == nil)
    #expect(ShellyAPI.candidate(from: DiscoveredService(name: "shelly1-98F4ABF2A1B0", type: "_hue._tcp", host: "192.168.1.9")) == nil)
    #expect(ShellyAPI.candidate(from: DiscoveredService(name: "shelly-setup", type: "_http._tcp", host: "192.168.1.9")) == nil)
    #expect(ShellyAPI.candidate(from: DiscoveredService(name: "shelly1-98F4ABF2A1B0", type: "_http._tcp", host: "8.8.8.8")) == nil)
}

@Test func shellyProbeReadsBothGenerations() throws {
    let plus = try ShellyAPI.info(data(Fixture.plus1PMInfo))
    #expect(plus.generation == 2 && plus.usesRPC && plus.id == "shellyplus1pm-441793d69718")
    #expect(plus.mac == "441793d69718" && plus.accountID == "441793d69718")
    #expect(plus.app == "Plus1PM" && plus.firmware == "1.0.8" && !plus.authEnabled && plus.name == nil)
    #expect(plus.displayName == "Shelly Plus1PM")

    let cover = try ShellyAPI.info(data(Fixture.plus2PMInfo))
    #expect(cover.authEnabled && cover.displayName == "Bedroom")

    let gen3 = try ShellyAPI.info(data(#"{"id":"shelly1pmg3-34b7da8c1a2e","mac":"34B7DA8C1A2E","gen":3,"app":"S1PMG3","ver":"1.4.4","auth_en":false}"#))
    #expect(gen3.generation == 3 && gen3.usesRPC)

    let one = try ShellyAPI.info(data(Fixture.shelly1Info))
    #expect(one.generation == 1 && !one.usesRPC && one.model == "SHSW-1" && one.firmware == "1.14.0" && !one.authEnabled)
    #expect(one.displayName == "Shelly SHSW-1")
    #expect(try ShellyAPI.info(data(Fixture.dimmer2Info)).authEnabled)

    #expect(throws: SmartHomeFailure.invalidResponse) { try ShellyAPI.info(data("<html></html>")) }
    #expect(throws: SmartHomeFailure.invalidResponse) { try ShellyAPI.info(data(#"{"type":"SHSW-1","mac":"nothex"}"#)) }

    let manual = try #require(ShellyAPI.candidate(host: "192.168.1.42", port: nil, info: try ShellyAPI.info(data(Fixture.dimmer2Info))))
    #expect(manual.accountID == "e8db84a1b2c3" && manual.pairing == .password(optional: false))
    #expect(ShellyAPI.candidate(host: "example.com", port: nil, info: one) == nil)
}

@Test func shellyJSONKeepsBooleansAndNumbersApart() throws {
    let value = try JSONDecoder().decode(JSONValue.self, from: data(#"{"output":true,"id":1,"apower":8.9,"pos":0}"#))
    #expect(value["output"]?.boolValue == true && value["output"]?.intValue == nil)
    #expect(value["id"]?.intValue == 1 && value["id"]?.boolValue == nil)
    #expect(value["apower"]?.doubleValue == 8.9 && value["pos"]?.intValue == 0)
}

// MARK: - Gen2+ devices

@Test func plus1PMIsANamedSwitchWithPower() throws {
    let devices = try gen2(Fixture.plus1PMInfo, Fixture.plus1PMStatus, Fixture.plus1PMConfig)
    #expect(devices.count == 1)
    let relay = try #require(devices.first)
    #expect(relay.id.stringValue == "shelly:441793d69718:switch%3A0")
    #expect(relay.name == "Desk lamp" && relay.kind == .switch && relay.capabilities == .power)
    #expect(relay.state.isOn == true && relay.isActive)
    #expect(relay.state.reading == SmartReading(value: 8.9, text: "8.9", unit: "W"))
}

@Test func plus2PMInCoverModeIsAPositionableCover() throws {
    let devices = try gen2(Fixture.plus2PMInfo, Fixture.plus2PMStatus, Fixture.plus2PMConfig)
    let cover = try #require(devices.first)
    #expect(devices.count == 1 && cover.kind == .cover && cover.name == "Blinds")
    #expect(cover.capabilities == [.openClose, .position])
    #expect(cover.state.position == 40 && cover.state.cover == .open && cover.state.rawState == "stopped")
    #expect(SmartAction.position(80).isAllowed(on: cover) && SmartAction.stop.isAllowed(on: cover))
    #expect(!SmartAction.turnOn.isAllowed(on: cover))

    // Uncalibrated: open, close and stop only.
    let raw = Fixture.plus2PMStatus.replacingOccurrences(of: #""pos_control":true"#, with: #""pos_control":false"#)
    let uncalibrated = try #require(try gen2(Fixture.plus2PMInfo, raw, Fixture.plus2PMConfig).first)
    #expect(uncalibrated.capabilities == .openClose && uncalibrated.state.position == nil)
    #expect(!SmartAction.position(80).isAllowed(on: uncalibrated))
}

@Test func plusHTReportsTemperatureAndHumidity() throws {
    let devices = try gen2(Fixture.plusHTInfo, Fixture.plusHTStatus, Fixture.plusHTConfig)
    #expect(devices.map(\.id.nativeID) == ["temperature:0", "humidity:0"])
    #expect(devices[0].name == "Nursery" && devices[0].kind == .sensor && devices[0].capabilities == .temperatureReading)
    #expect(devices[0].state.reading == SmartReading(value: 22.4, text: "22.4", unit: "°C"))
    #expect(devices[1].name == "Shelly PlusHT" && devices[1].state.reading?.unit == "%" && devices[1].deviceClass == "humidity")
    #expect(devices.allSatisfy { !$0.isInteractive })
}

@Test func gen2ChannelsWithoutNamesAreNumberedAndPlugsAndLightsRead() throws {
    let info = ShellyDeviceInfo(id: "shellyplusplugs-aa", mac: "aabbccddeeff", generation: 2, app: "PlusPlugS")
    let status = #"{"switch:0":{"id":0,"output":false,"apower":0},"light:1":{"id":1,"output":true,"brightness":63.6},"light:0":{"id":0,"output":false,"brightness":20},"input:0":{"id":0,"state":true}}"#
    let config = #"{"switch:0":{"id":0,"name":""},"sys":{"device":{"name":"Hall"}}}"#
    let devices = try ShellyAPI.gen2Devices(status: data(status), config: data(config), info: info, accountID: "aabbccddeeff")
    #expect(devices.map(\.id.nativeID) == ["switch:0", "light:0", "light:1"])
    #expect(devices[0].kind == .plug && devices[0].name == "Hall")
    #expect(devices[1].name == "Hall 1" && devices[2].name == "Hall 2")
    #expect(devices[1].state.brightness == nil && devices[2].state.brightness == 64)
    #expect(devices[2].capabilities == [.power, .brightness] && devices[2].hasDetail)
}

@Test func rpcErrorsBecomeFailures() {
    let unauthorized = #"{"id":1,"src":"shellyplus2pm-c049ef8b2a10","error":{"code":401,"message":"{\"auth_type\": \"digest\", \"nonce\": 1700000000, \"nc\": 1, \"realm\": \"shellyplus2pm-c049ef8b2a10\", \"algorithm\": \"SHA-256\"}"}}"#
    #expect(throws: SmartHomeFailure.invalidCredentials) { try ShellyAPI.checkRPCResponse(data(unauthorized)) }
    #expect(throws: SmartHomeFailure.unsupported) {
        try ShellyAPI.checkRPCResponse(data(#"{"id":1,"error":{"code":-114,"message":"Method Cover.Open failed: unavailable"}}"#))
    }
    #expect(throws: SmartHomeFailure.invalidResponse) { try ShellyAPI.checkRPCResponse(data("[]")) }
    #expect(throws: Never.self) { try ShellyAPI.checkRPCResponse(data(#"{"id":1,"src":"x","result":{"was_on":false}}"#)) }
}

// MARK: - Gen1 devices

@Test func shelly1IsASwitchNamedAfterTheDevice() throws {
    let info = try ShellyAPI.info(data(Fixture.shelly1Info))
    let devices = try ShellyAPI.gen1Devices(status: data(Fixture.shelly1Status), settings: data(Fixture.shelly1Settings),
                                            info: info, accountID: info.accountID)
    #expect(devices.count == 1)
    #expect(devices[0].id.nativeID == "relay:0" && devices[0].name == "Garage" && devices[0].kind == .switch)
    #expect(devices[0].state.isOn == false && devices[0].state.reachable && devices[0].state.reading?.value == 0)
}

@Test func dimmer2IsADimmableLight() throws {
    let info = try ShellyAPI.info(data(Fixture.dimmer2Info))
    let devices = try ShellyAPI.gen1Devices(status: data(Fixture.dimmer2Status), settings: data(Fixture.dimmer2Settings),
                                            info: info, accountID: info.accountID)
    // `tmp` on a dimmer is its own internal temperature, not a room sensor.
    #expect(devices.map(\.id.nativeID) == ["light:0"])
    let light = try #require(devices.first)
    #expect(light.name == "Living room" && light.kind == .light && light.capabilities == [.power, .brightness])
    #expect(light.state.isOn == true && light.state.brightness == 45 && light.brightnessPercent == 45)
    #expect(light.state.reading?.value == 12.34)
}

@Test func shelly25InRollerModeHidesItsMotorRelays() throws {
    let info = ShellyDeviceInfo(id: "a4cf12f45e67", mac: "a4cf12f45e67", generation: 1, model: "SHSW-25")
    let devices = try ShellyAPI.gen1Devices(status: data(Fixture.shelly25Status), settings: data(Fixture.shelly25Settings),
                                            info: info, accountID: info.mac)
    #expect(devices.map(\.id.nativeID) == ["roller:0"])
    #expect(devices[0].name == "Kitchen blind" && devices[0].capabilities == [.openClose, .position])
    #expect(devices[0].state.cover == .closing && devices[0].state.position == 70 && devices[0].isMoving)
    #expect(devices[0].primaryAction == .stop)
}

@Test func gen1HTReadsValidMeasurementsOnly() throws {
    let info = ShellyDeviceInfo(id: "x", mac: "aabbccddeeff", generation: 1, model: "SHHT-1", name: "Bedroom")
    let devices = try ShellyAPI.gen1Devices(status: data(Fixture.htGen1Status), settings: data("{}"), info: info, accountID: info.mac)
    #expect(devices.map(\.id.nativeID) == ["temperature:0", "humidity:0"])
    #expect(devices[0].state.reading?.value == 21.75 && devices[0].name == "Bedroom")
    #expect(devices[1].state.reading?.text == "48.5")
    let invalid = Fixture.htGen1Status.replacingOccurrences(of: #""tF":71.15,"is_valid":true"#, with: #""tF":71.15,"is_valid":false"#)
    let stale = try ShellyAPI.gen1Devices(status: data(invalid), settings: data("{}"), info: info, accountID: info.mac)
    #expect(!stale[0].isAvailable && stale[1].isAvailable)
}

@Test func rgbw2InWhiteModeUsesTheWhiteEndpoint() throws {
    let info = ShellyDeviceInfo(id: "x", mac: "aabbccddeeff", generation: 1, model: "SHRGBW2")
    let status = #"{"lights":[{"ison":true,"mode":"white","brightness":30},{"ison":false,"mode":"white","brightness":100}]}"#
    let settings = #"{"device":{"type":"SHRGBW2"},"mode":"white","name":"Strip","lights":[{"name":null},{"name":"Shelf"}]}"#
    let devices = try ShellyAPI.gen1Devices(status: data(status), settings: data(settings), info: info, accountID: info.mac)
    #expect(devices.map(\.id.nativeID) == ["white:0", "white:1"])
    #expect(devices.map(\.name) == ["Strip 1", "Shelf"])
    #expect(ShellyAPI.gen1Call(for: .brightness(30), on: ShellyComponent(.white, 1))?.path == "white/1")
}

// MARK: - Actions

@Test func gen2ActionsMapToRPCMethods() throws {
    func frame(_ action: SmartAction, _ component: ShellyComponent) -> String? {
        ShellyAPI.rpcCall(for: action, on: component).map { String(decoding: $0.frame(id: 7), as: UTF8.self) }
    }
    let relay = ShellyComponent(.switch, 0), light = ShellyComponent(.light, 1), cover = ShellyComponent(.cover, 0)
    #expect(frame(.toggle, relay) == #"{"id":7,"method":"Switch.Toggle","params":{"id":0}}"#)
    #expect(frame(.turnOn, relay) == #"{"id":7,"method":"Switch.Set","params":{"id":0,"on":true}}"#)
    #expect(frame(.turnOff, relay) == #"{"id":7,"method":"Switch.Set","params":{"id":0,"on":false}}"#)
    #expect(frame(.brightness(55), light) == #"{"id":7,"method":"Light.Set","params":{"brightness":55,"id":1,"on":true}}"#)
    #expect(frame(.brightness(0), light) == #"{"id":7,"method":"Light.Set","params":{"id":1,"on":false}}"#)
    #expect(frame(.brightness(140), light)?.contains(#""brightness":100"#) == true)
    #expect(frame(.toggle, light) == #"{"id":7,"method":"Light.Toggle","params":{"id":1}}"#)
    #expect(frame(.open, cover) == #"{"id":7,"method":"Cover.Open","params":{"id":0}}"#)
    #expect(frame(.close, cover) == #"{"id":7,"method":"Cover.Close","params":{"id":0}}"#)
    #expect(frame(.stop, cover) == #"{"id":7,"method":"Cover.Stop","params":{"id":0}}"#)
    #expect(frame(.position(30), cover) == #"{"id":7,"method":"Cover.GoToPosition","params":{"id":0,"pos":30}}"#)
    // Covers have no toggle; switches no brightness; sensors nothing.
    #expect(frame(.toggle, cover) == nil && frame(.brightness(10), relay) == nil)
    #expect(frame(.toggle, ShellyComponent(.temperature, 0)) == nil && frame(.activate, relay) == nil)
}

@Test func gen1ActionsMapToEndpoints() throws {
    func url(_ action: SmartAction, _ component: ShellyComponent) -> String? {
        ShellyAPI.gen1Call(for: action, on: component)
            .flatMap { ShellyAPI.gen1Request(base: URL(string: "http://192.168.1.41")!, call: $0)?.url?.absoluteString }
    }
    #expect(url(.toggle, ShellyComponent(.relay, 0)) == "http://192.168.1.41/relay/0?turn=toggle")
    #expect(url(.turnOn, ShellyComponent(.relay, 1)) == "http://192.168.1.41/relay/1?turn=on")
    #expect(url(.turnOff, ShellyComponent(.light, 0)) == "http://192.168.1.41/light/0?turn=off")
    #expect(url(.brightness(45), ShellyComponent(.light, 0)) == "http://192.168.1.41/light/0?turn=on&brightness=45")
    #expect(url(.brightness(0), ShellyComponent(.light, 0)) == "http://192.168.1.41/light/0?turn=off")
    #expect(url(.open, ShellyComponent(.roller, 0)) == "http://192.168.1.41/roller/0?go=open")
    #expect(url(.stop, ShellyComponent(.roller, 0)) == "http://192.168.1.41/roller/0?go=stop")
    #expect(url(.position(25), ShellyComponent(.roller, 0)) == "http://192.168.1.41/roller/0?go=to_pos&roller_pos=25")
    #expect(url(.toggle, ShellyComponent(.roller, 0)) == nil && url(.brightness(5), ShellyComponent(.relay, 0)) == nil)
    #expect(ShellyAPI.gen1Request(base: URL(string: "http://192.168.1.41:8080")!, call: .status)?.url?.absoluteString
            == "http://192.168.1.41:8080/status")
}

@Test func coverTogglesResolveFromTheirState() {
    func cover(_ state: SmartCoverState?, position: Int? = nil) -> SmartDevice {
        SmartDevice(id: SmartDeviceID(provider: .shelly, accountID: "a", nativeID: "cover:0"), name: "c", kind: .cover,
                    capabilities: .openClose, state: SmartDeviceState(position: position, cover: state))
    }
    #expect(ShellyAPI.coverAction(forToggleOn: cover(.opening)) == .stop)
    #expect(ShellyAPI.coverAction(forToggleOn: cover(.closing)) == .stop)
    #expect(ShellyAPI.coverAction(forToggleOn: cover(.open)) == .close)
    #expect(ShellyAPI.coverAction(forToggleOn: cover(.closed)) == .open)
    #expect(ShellyAPI.coverAction(forToggleOn: cover(nil, position: 20)) == .close)
    #expect(ShellyAPI.coverAction(forToggleOn: cover(nil)) == .open)
}

@Test func shellyComponentsRoundTripAndPlaceholdersKeepTheirKind() {
    #expect(ShellyComponent(nativeID: "switch:0") == ShellyComponent(.switch, 0))
    #expect(ShellyComponent(nativeID: "roller:2")?.isCover == true)
    for bad in ["switch", "switch:-1", "switch:01", "switch:x", "input:0", "switch:0:1", "switch:300"] {
        #expect(ShellyComponent(nativeID: bad) == nil)
    }
    let id = SmartDeviceID(provider: .shelly, accountID: "a", nativeID: "cover:0")
    #expect(ShellyAPI.placeholder(for: id).kind == .cover && !ShellyAPI.placeholder(for: id).isAvailable)
    #expect(ShellyAPI.placeholder(for: SmartDeviceID(provider: .shelly, accountID: "a", nativeID: "x")).kind == .sensor)
}

@Test func shellyRequestsAreLocalAndShaped() throws {
    let base = URL(string: "http://192.168.1.40")!
    #expect(ShellyAPI.infoRequest(base: base).url?.absoluteString == "http://192.168.1.40/shelly")
    let rpc = ShellyAPI.rpcRequest(base: base, call: .getStatus, id: 3)
    #expect(rpc.httpMethod == "POST" && rpc.url?.absoluteString == "http://192.168.1.40/rpc")
    #expect(rpc.httpBody == data(#"{"id":3,"method":"Shelly.GetStatus"}"#))
    #expect(rpc.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(ShellyAPI.webSocketURL(base: base)?.absoluteString == "ws://192.168.1.40/rpc")
    #expect(ShellyAPI.webSocketURL(base: URL(string: "http://[fe80::1]:8080")!)?.absoluteString == "ws://[fe80::1]:8080/rpc")
    #expect(ShellyAPI.digestURI(of: rpc.url) == "/rpc")
    #expect(ShellyAPI.digestURI(of: URL(string: "http://h/relay/0?turn=on")) == "/relay/0?turn=on")
}

// MARK: - Authentication

@Test func digestMatchesRFC7616Example() throws {
    let challenge = try #require(ShellyDigestChallenge(header: #"Digest realm="http-auth@example.org", qop="auth, auth-int", algorithm=SHA-256, nonce="7ypf/xlj9XXwfDPEoM4URrv/xwf94BcCAzFZH4GiTo0v", opaque="FQhe/qaU925kfnzjCev0ciny7QMkPqMAFRtzCUYo5tdS""#))
    #expect(challenge.realm == "http-auth@example.org" && challenge.qop == "auth" && challenge.algorithm == "SHA-256")
    #expect(challenge.opaque == "FQhe/qaU925kfnzjCev0ciny7QMkPqMAFRtzCUYo5tdS")
    let cnonce = "f2/wE4q74E6zIJEtWaHKaf5wv/H5QzzpXusqGemxURZJ"
    #expect(ShellyDigest.response(challenge, method: "GET", uri: "/dir/index.html", username: "Mufasa",
                                  password: "Circle of Life", nc: 1, cnonce: cnonce)
            == "753927fa0e85d155564e2e272a28d1802ca10daf4496794697cf8db5856cb6c1")
    var md5 = challenge
    md5.algorithm = "MD5"
    #expect(ShellyDigest.response(md5, method: "GET", uri: "/dir/index.html", username: "Mufasa",
                                  password: "Circle of Life", nc: 1, cnonce: cnonce) == "8ca523f5e9506fed4657c9700eebdbec")

    let header = try #require(ShellyDigest.authorization(challenge, method: "GET", uri: "/dir/index.html", username: "Mufasa",
                                                         password: "Circle of Life", nc: 1, cnonce: cnonce))
    #expect(header.hasPrefix("Digest username=\"Mufasa\", realm=\"http-auth@example.org\""))
    #expect(header.contains("response=\"753927fa0e85d155564e2e272a28d1802ca10daf4496794697cf8db5856cb6c1\""))
    #expect(header.contains("qop=auth, nc=00000001, cnonce=\"\(cnonce)\"") && header.contains("algorithm=SHA-256"))
    #expect(!header.contains("Circle of Life"))
}

@Test func shellyDigestChallengesParse() throws {
    let shelly = try #require(ShellyDigestChallenge(header: #"Digest qop="auth", realm="shellyplus2pm-c049ef8b2a10", nonce="60dc59c6", algorithm=SHA-256"#))
    #expect(shelly.realm == "shellyplus2pm-c049ef8b2a10" && shelly.nonce == "60dc59c6" && shelly.qop == "auth")
    let header = try #require(ShellyDigest.authorization(shelly, method: "POST", uri: "/rpc", username: "admin", password: "pw", nc: 2, cnonce: "abc"))
    #expect(header.contains("uri=\"/rpc\"") && header.contains("nc=00000002"))

    #expect(ShellyDigestChallenge(header: #"Basic realm="x""#) == nil)
    #expect(ShellyDigestChallenge(header: #"Digest realm="x""#) == nil)
    #expect(ShellyDigestChallenge(header: #"Digest realm="x", nonce="n", qop="auth-int""#) == nil)
    let legacy = try #require(ShellyDigestChallenge(header: #"Digest realm="a\"b", nonce="n""#))
    #expect(legacy.realm == "a\"b" && legacy.qop == nil && legacy.algorithm == "MD5")
    #expect(ShellyDigest.authorization(legacy, method: "GET", uri: "/", username: "u", password: "p", nc: 1, cnonce: "c")?.contains("nc=") == false)
    var unsupported = shelly
    unsupported.algorithm = "SHA-512-256"
    #expect(ShellyDigest.response(unsupported, method: "GET", uri: "/", username: "u", password: "p", nc: 1, cnonce: "c") == nil)

    #expect(ShellyDigest.basicAuthorization(username: "admin", password: "pw") == "Basic YWRtaW46cHc=")
    let a = ShellyDigest.makeCnonce(), b = ShellyDigest.makeCnonce()
    #expect(a.count == 32 && a != b)
}

@Test func rpcFrameAuthFollowsShellyFormula() throws {
    let auth = ShellyDigest.rpcAuth(realm: "shellyplus1pm-441793d69718", nonce: 1_700_000_000, password: "s3cret", cnonce: 12345)
    #expect(auth.response == "21461e5f7ccacd702e1a4a3943fdd9046d90871412f2f50d02d24485d7af2992")
    #expect(auth.username == "admin" && auth.algorithm == "SHA-256")
    let frame = String(decoding: ShellyRPCCall.getStatus.frame(id: 2, source: "nova-1", auth: auth), as: UTF8.self)
    #expect(frame.contains(#""auth":{"algorithm":"SHA-256","cnonce":12345,"nonce":1700000000,"realm":"shellyplus1pm-441793d69718","response":"21461e5f"#))
    #expect(frame.contains(#""src":"nova-1""#) && !frame.contains("s3cret"))

    let challenge = try #require(ShellyDigest.rpcChallenge(errorMessage: #"{"auth_type": "digest", "nonce": 1625038762, "nc": 1, "realm": "shellypro4pm-f008d1d8b8b8", "algorithm": "SHA-256"}"#))
    #expect(challenge.realm == "shellypro4pm-f008d1d8b8b8" && challenge.nonce == 1_625_038_762)
    #expect(ShellyDigest.rpcChallenge(errorMessage: "Unauthorized") == nil)
    #expect(ShellyDigest.rpcChallenge(errorMessage: #"{"nonce": 1, "realm": "r", "algorithm": "MD5"}"#) == nil)
}

@Test func shellyCredentialsStoreUserAndPasswordWithoutPrintingThem() {
    let typed = ShellyCredential(username: " ", password: "p\"w,1")
    #expect(typed.username == "admin")
    let restored = ShellyCredential(stored: typed.stored)
    #expect(restored == typed && !typed.stored.contains("\n"))
    #expect(ShellyCredential(stored: "plain-password") == ShellyCredential(password: "plain-password"))
    #expect(ShellyCredential(stored: ShellyCredential(username: "bob", password: "x").stored).username == "bob")
    for text in [typed.description, typed.debugDescription, "\(typed)", String(reflecting: typed)] {
        #expect(!text.contains("p\"w,1"))
    }
}

// MARK: - WebSocket conversation

private func frame(_ text: String) -> Data { data(text) }

@Test func channelSubscribesThenMergesNotifications() throws {
    let info = try ShellyAPI.info(data(Fixture.plus1PMInfo))
    let watched: Set<SmartDeviceID> = [SmartDeviceID(provider: .shelly, accountID: info.mac, nativeID: "switch:0")]
    var channel = ShellyRPCChannel(info: info, accountID: info.mac, credential: nil, watched: watched, source: "nova-test")
    let opening = channel.start().map { String(decoding: $0, as: UTF8.self) }
    #expect(opening == [#"{"id":1,"method":"Shelly.GetConfig","src":"nova-test"}"#, #"{"id":2,"method":"Shelly.GetStatus","src":"nova-test"}"#])

    // Notifications before the first status are dropped; the snapshot waits for both answers.
    #expect(channel.receive(frame(#"{"src":"x","dst":"nova-test","method":"NotifyStatus","params":{"ts":1.0,"switch:0":{"output":false}}}"#)) == .init())
    #expect(channel.receive(frame(Fixture.plus1PMConfig)).updates.isEmpty)
    let status = Fixture.plus1PMStatus.replacingOccurrences(of: #"{"id":1,"#, with: #"{"id":2,"#)
    let snapshot = channel.receive(frame(status))
    guard case .snapshot(let devices)? = snapshot.updates.first else { Issue.record("no snapshot"); return }
    #expect(devices.count == 1 && devices[0].state.isOn == true && devices[0].name == "Desk lamp")

    // A partial status keeps the fields it does not mention.
    let off = channel.receive(frame(#"{"src":"shellyplus1pm-441793d69718","dst":"nova-test","method":"NotifyStatus","params":{"ts":1654512000.5,"switch:0":{"id":0,"output":false,"source":"button"}}}"#))
    guard case .changed(let device)? = off.updates.first else { Issue.record("no change"); return }
    #expect(off.updates.count == 1 && device.state.isOn == false && device.state.reading?.value == 8.9)
    let power = channel.receive(frame(#"{"method":"NotifyStatus","params":{"ts":2,"switch:0":{"id":0,"apower":0.4}}}"#))
    guard case .changed(let updated)? = power.updates.first else { Issue.record("no change"); return }
    #expect(updated.state.isOn == false && updated.state.reading?.value == 0.4)

    // Components Nova does not show, events and stray answers change nothing.
    #expect(channel.receive(frame(#"{"method":"NotifyStatus","params":{"ts":3,"sys":{"uptime":2400}}}"#)).updates.isEmpty)
    #expect(channel.receive(frame(#"{"method":"NotifyEvent","params":{"ts":3,"events":[{"component":"input:0","event":"single_push"}]}}"#)) == .init())
    #expect(channel.receive(frame(#"{"id":99,"result":{}}"#)) == .init())
    #expect(channel.receive(frame("not json")) == .init())

    let full = channel.receive(frame(#"{"method":"NotifyFullStatus","params":{"ts":4,"switch:0":{"id":0,"output":true,"apower":20}}}"#))
    guard case .snapshot(let fresh)? = full.updates.first else { Issue.record("no snapshot"); return }
    #expect(fresh.first?.state.isOn == true && fresh.first?.state.reading?.value == 20)
}

@Test func channelAnswersAuthChallengeOnceWithThePassword() throws {
    let info = try ShellyAPI.info(data(Fixture.plus2PMInfo))
    var channel = ShellyRPCChannel(info: info, accountID: info.mac, credential: ShellyCredential(password: "s3cret"), source: "nova-test")
    _ = channel.start()
    let challenge = #"{"id":1,"src":"shellyplus2pm-c049ef8b2a10","dst":"nova-test","error":{"code":401,"message":"{\"auth_type\": \"digest\", \"nonce\": 1700000000, \"nc\": 1, \"realm\": \"shellyplus2pm-c049ef8b2a10\", \"algorithm\": \"SHA-256\"}"}}"#
    let retry = channel.receive(frame(challenge))
    #expect(retry.failure == nil && retry.send.count == 1)
    let text = String(decoding: try #require(retry.send.first), as: UTF8.self)
    #expect(text.contains(#""method":"Shelly.GetConfig""#) && text.contains(#""id":3"#) && text.contains(#""auth":{"#))
    #expect(text.contains(#""realm":"shellyplus2pm-c049ef8b2a10""#) && text.contains(#""nonce":1700000000"#) && !text.contains("s3cret"))

    // The retried request is refused again: the password is wrong.
    let again = channel.receive(frame(challenge.replacingOccurrences(of: #"{"id":1,"#, with: #"{"id":2,"#)))
    #expect(again.failure == nil)
    let refused = channel.receive(frame(challenge.replacingOccurrences(of: #"{"id":1,"#, with: #"{"id":3,"#)))
    #expect(refused.failure == .invalidCredentials && refused.send.isEmpty)

    // Without a password there is nothing to answer with.
    var anonymous = ShellyRPCChannel(info: info, accountID: info.mac, credential: nil, source: "nova-test")
    _ = anonymous.start()
    #expect(anonymous.receive(frame(challenge)).failure == .invalidCredentials)
}

@Test func channelReportsCoverMovesAndErrorAnswers() throws {
    let info = try ShellyAPI.info(data(Fixture.plus2PMInfo))
    var channel = ShellyRPCChannel(info: info, accountID: info.mac, credential: nil, source: "nova-test")
    _ = channel.start()
    _ = channel.receive(frame(#"{"id":1,"result":"# + Fixture.plus2PMConfig + "}"))
    let snapshot = channel.receive(frame(#"{"id":2,"result":"# + Fixture.plus2PMStatus + "}"))
    #expect(snapshot.updates.count == 1)
    let moving = channel.receive(frame(#"{"method":"NotifyStatus","params":{"ts":5,"cover:0":{"id":0,"state":"closing","target_pos":0}}}"#))
    guard case .changed(let cover)? = moving.updates.first else { Issue.record("no change"); return }
    #expect(cover.state.cover == .closing && cover.state.position == 40 && cover.isMoving)

    var failing = ShellyRPCChannel(info: info, accountID: info.mac, credential: nil, source: "nova-test")
    _ = failing.start()
    #expect(failing.receive(frame(#"{"id":1,"error":{"code":-103,"message":"Invalid argument"}}"#)).failure == .invalidResponse)
}
