import Foundation
import Testing
import NovaCore

// Attributes as the light and fan integrations document them (https://www.home-assistant.io/integrations/light/,
// https://www.home-assistant.io/integrations/fan/): a color light, a white-only light, an on/off light and a
// Tuya air purifier with three speeds and presets.
private let controlsJSON = """
[
  {"entity_id": "light.lamba", "state": "on",
   "attributes": {"friendly_name": "Lamba", "brightness": 184, "color_mode": "color_temp", "color_temp_kelvin": 2702,
                  "color_temp": 370, "min_color_temp_kelvin": 2000, "max_color_temp_kelvin": 6535,
                  "hs_color": [28.391, 65.659], "rgb_color": [255, 167, 89], "xy_color": [0.524, 0.388],
                  "supported_color_modes": ["color_temp", "hs"], "supported_features": 40}},
  {"entity_id": "light.yatak_odasi", "state": "on",
   "attributes": {"friendly_name": "Yatak odası", "brightness": 77, "color_mode": "hs", "hs_color": [270.0, 80.0],
                  "color_temp_kelvin": null, "min_color_temp_kelvin": 2700, "max_color_temp_kelvin": 6500,
                  "supported_color_modes": ["color_temp", "xy"]}},
  {"entity_id": "light.koridor", "state": "off",
   "attributes": {"friendly_name": "Koridor", "color_mode": null, "brightness": null, "supported_color_modes": ["onoff"]}},
  {"entity_id": "fan.yatak_odasi_f90_max_beyaz_hava_temizleyici", "state": "on",
   "attributes": {"friendly_name": "Hava temizleyici", "percentage": 67, "percentage_step": 33.333333333333336,
                  "preset_mode": "sleep", "preset_modes": ["auto", "sleep", "manual", 7], "supported_features": 57}},
  {"entity_id": "fan.tavan", "state": "off",
   "attributes": {"friendly_name": "Tavan", "percentage": 0, "percentage_step": 1.0, "preset_mode": null,
                  "preset_modes": null, "oscillating": false, "supported_features": 49}}
]
"""

private func entities() throws -> [String: HomeAssistantEntity] {
    let list = try HomeAssistantAPI.parseStates(Data(controlsJSON.utf8))
    return Dictionary(uniqueKeysWithValues: list.map { ($0.entityID, $0) })
}

@Test func homeAssistantParsesLightColorAttributes() throws {
    let byID = try entities()
    let lamp = try #require(byID["light.lamba"])
    #expect(lamp.supportedColorModes == ["color_temp", "hs"] && lamp.colorMode == "color_temp")
    #expect(lamp.colorTempKelvin == 2702 && lamp.kelvinRange == 2000...6535)
    #expect(lamp.hsColor == HomeAssistantHS(hue: 28.391, saturation: 65.659))
    #expect(lamp.supportsBrightness && lamp.supportsColorTemperature && lamp.supportsColor && !lamp.showsColor)
    #expect(lamp.brightnessPercent == 72)

    let bedroom = try #require(byID["light.yatak_odasi"])
    #expect(bedroom.colorTempKelvin == nil && bedroom.showsColor && bedroom.kelvinRange == 2700...6500)
    #expect(bedroom.supportsColor)

    let hall = try #require(byID["light.koridor"])
    #expect(!hall.supportsBrightness && !hall.supportsColorTemperature && !hall.supportsColor)
    // No color modes reported: the brightness control stays.
    #expect(HomeAssistantEntity(entityID: "light.eski", state: "on").supportsBrightness)
    #expect(!HomeAssistantEntity(entityID: "switch.priz", state: "on").supportsBrightness)
}

@Test func homeAssistantParsesFanAttributes() throws {
    let byID = try entities()
    let purifier = try #require(byID["fan.yatak_odasi_f90_max_beyaz_hava_temizleyici"])
    #expect(purifier.percentage == 67 && purifier.speedPercent == 67 && purifier.speedCount == 3)
    // A non-string preset is skipped, the rest kept in order.
    #expect(purifier.presetModes == ["auto", "sleep", "manual"] && purifier.presetMode == "sleep")
    #expect(purifier.supportsSpeed && purifier.supportsPresets)
    #expect(purifier.snappedPercentage(50) == 67 && purifier.snappedPercentage(10) == 33)
    #expect(purifier.snappedPercentage(100) == 100 && purifier.snappedPercentage(0) == 0)

    let ceiling = try #require(byID["fan.tavan"])
    #expect(ceiling.supportsSpeed && !ceiling.supportsPresets && ceiling.speedPercent == nil && ceiling.speedCount == 100)
    #expect(ceiling.snappedPercentage(42.4) == 42)
    // SET_SPEED missing from supported_features: no speed control even with a percentage.
    let plain = HomeAssistantEntity(entityID: "fan.a", state: "on", percentage: 50, supportedFeatures: 48)
    #expect(!plain.supportsSpeed)
}

@Test func homeAssistantColorAndFanServiceRequests() throws {
    let base = try #require(HomeAssistantAPI.normalizedBaseURL("http://homeassistant.local:8123"))
    let token = "eyJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJ0ZXN0In0.signature"
    func body(_ action: HomeAssistantAction) -> String? {
        HomeAssistantAPI.serviceRequest(action, base: base, token: token)
            .flatMap { $0.httpBody }.flatMap { String(data: $0, encoding: .utf8) }
    }
    func path(_ action: HomeAssistantAction) -> String? { HomeAssistantAPI.serviceRequest(action, base: base, token: token)?.url?.path }

    let warm = HomeAssistantAction(entityID: "light.lamba", kind: .colorTemperature(2700))
    #expect(path(warm) == "/api/services/light/turn_on")
    #expect(body(warm) == #"{"color_temp_kelvin":2700,"entity_id":"light.lamba"}"#)
    let purple = HomeAssistantAction(entityID: "light.lamba", kind: .color(hue: -90, saturation: 140))
    #expect(purple.kind == .color(hue: 270, saturation: 100))
    #expect(body(purple) == #"{"entity_id":"light.lamba","hs_color":[270,100]}"#)

    let fan = "fan.yatak_odasi_f90_max_beyaz_hava_temizleyici"
    let speed = HomeAssistantAction(entityID: fan, kind: .fanPercentage(67))
    #expect(path(speed) == "/api/services/fan/set_percentage")
    #expect(body(speed) == #"{"entity_id":"\#(fan)","percentage":67}"#)
    #expect(path(HomeAssistantAction(entityID: fan, kind: .fanPercentage(0))) == "/api/services/fan/turn_off")
    let preset = HomeAssistantAction(entityID: fan, kind: .fanPreset("sleep"))
    #expect(path(preset) == "/api/services/fan/set_preset_mode")
    #expect(body(preset) == #"{"entity_id":"\#(fan)","preset_mode":"sleep"}"#)

    // Kinds stay with their domain.
    #expect(HomeAssistantAPI.serviceRequest(HomeAssistantAction(entityID: "switch.priz", kind: .colorTemperature(3000)),
                                            base: base, token: token) == nil)
    #expect(HomeAssistantAPI.serviceRequest(HomeAssistantAction(entityID: "light.lamba", kind: .fanPercentage(30)),
                                            base: base, token: token) == nil)
    #expect(HomeAssistantAPI.serviceRequest(HomeAssistantAction(entityID: fan, kind: .fanPreset("")), base: base, token: token) == nil)
    #expect(HomeAssistantAction(entityID: "light.a", kind: .colorTemperature(90_000)).kind == .colorTemperature(20_000))
}

@Test func homeAssistantEntitySupportsOnlyItsFeatures() throws {
    let byID = try entities()
    let hall = try #require(byID["light.koridor"])
    #expect(!hall.supports(HomeAssistantAction(entityID: hall.entityID, kind: .brightness(40))))
    #expect(hall.supports(HomeAssistantAction(entityID: hall.entityID, kind: .toggle)))
    let purifier = try #require(byID["fan.yatak_odasi_f90_max_beyaz_hava_temizleyici"])
    #expect(purifier.supports(HomeAssistantAction(entityID: purifier.entityID, kind: .fanPreset("auto"))))
    #expect(!purifier.supports(HomeAssistantAction(entityID: purifier.entityID, kind: .fanPreset("turbo"))))
    let ceiling = try #require(byID["fan.tavan"])
    #expect(!ceiling.supports(HomeAssistantAction(entityID: ceiling.entityID, kind: .fanPreset("auto"))))
    #expect(ceiling.supports(HomeAssistantAction(entityID: ceiling.entityID, kind: .fanPercentage(30))))
}

@Test func homeAssistantColorAndFanExpectedStates() throws {
    let byID = try entities()
    let lamp = try #require(byID["light.lamba"])
    let cooler = lamp.applying(HomeAssistantAction(entityID: lamp.entityID, kind: .colorTemperature(5000)))
    #expect(cooler.colorMode == "color_temp" && cooler.colorTempKelvin == 5000 && cooler.brightness == lamp.brightness)
    var read = lamp
    read.colorTempKelvin = 4975
    #expect(read.confirms(cooler))
    read.colorTempKelvin = 2702
    #expect(!read.confirms(cooler))

    let red = lamp.applying(HomeAssistantAction(entityID: lamp.entityID, kind: .color(hue: 0, saturation: 100)))
    #expect(red.showsColor && red.hsColor == HomeAssistantHS(hue: 0, saturation: 100))
    var redRead = lamp
    redRead.colorMode = "hs"; redRead.hsColor = HomeAssistantHS(hue: 359.2, saturation: 99)
    #expect(redRead.confirms(red))
    redRead.hsColor = HomeAssistantHS(hue: 30, saturation: 100)
    #expect(!redRead.confirms(red))

    // An off light turned on by color: brightness and color are not reported while off.
    let hall = HomeAssistantEntity(entityID: "light.oda", state: "off", supportedColorModes: ["hs"])
    let lit = hall.applying(HomeAssistantAction(entityID: hall.entityID, kind: .color(hue: 120, saturation: 80)))
    #expect(lit.isActive && lit.brightness == nil)
    #expect(HomeAssistantEntity(entityID: "light.oda", state: "on", brightness: 200, supportedColorModes: ["hs"], colorMode: "hs",
                                hsColor: HomeAssistantHS(hue: 121, saturation: 79)).confirms(lit))

    let purifier = try #require(byID["fan.yatak_odasi_f90_max_beyaz_hava_temizleyici"])
    let full = purifier.applying(HomeAssistantAction(entityID: purifier.entityID, kind: .fanPercentage(100)))
    #expect(full.speedPercent == 100 && full.isActive)
    var fanRead = purifier
    fanRead.percentage = 100
    #expect(fanRead.confirms(full))
    #expect(!purifier.confirms(full))
    let off = purifier.applying(HomeAssistantAction(entityID: purifier.entityID, kind: .fanPercentage(0)))
    #expect(!off.isActive && off.speedPercent == nil)
    let auto = purifier.applying(HomeAssistantAction(entityID: purifier.entityID, kind: .fanPreset("auto")))
    #expect(auto.presetMode == "auto" && !purifier.confirms(auto))
    var autoRead = purifier
    autoRead.presetMode = "auto"
    #expect(autoRead.confirms(auto))
}

@Test func homeAssistantLightColors() {
    let candle = HomeAssistantLightColor.rgb(kelvin: 2000)
    #expect(candle.red == 1 && candle.green > 0.5 && candle.green < 0.6 && candle.blue < 0.2)
    let daylight = HomeAssistantLightColor.rgb(kelvin: 6500)
    #expect(daylight.red > 0.95 && daylight.blue > 0.95)
    let cold = HomeAssistantLightColor.rgb(kelvin: 9000)
    #expect(cold.blue == 1 && cold.red < 0.9)
    #expect(HomeAssistantLightColor.rgb(HomeAssistantHS(hue: 0, saturation: 100)) == .init(red: 1, green: 0, blue: 0))
    #expect(HomeAssistantLightColor.rgb(HomeAssistantHS(hue: 240, saturation: 100)) == .init(red: 0, green: 0, blue: 1))
    #expect(HomeAssistantLightColor.rgb(HomeAssistantHS(hue: 120, saturation: 0)) == .init(red: 1, green: 1, blue: 1))
    #expect(HomeAssistantHS(hue: 365, saturation: 120) == HomeAssistantHS(hue: 5, saturation: 100))

    let warm = HomeAssistantEntity(entityID: "light.a", state: "on", colorMode: "color_temp", colorTempKelvin: 2700,
                                   hsColor: HomeAssistantHS(hue: 28, saturation: 66))
    #expect(HomeAssistantLightColor.rgb(of: warm) == HomeAssistantLightColor.rgb(kelvin: 2700))
    let colored = HomeAssistantEntity(entityID: "light.a", state: "on", colorMode: "xy", hsColor: HomeAssistantHS(hue: 240, saturation: 100))
    #expect(HomeAssistantLightColor.rgb(of: colored) == .init(red: 0, green: 0, blue: 1))
    #expect(HomeAssistantLightColor.rgb(of: HomeAssistantEntity(entityID: "light.a", state: "off", colorTempKelvin: 2700)) == nil)
    #expect(HomeAssistantLightColor.rgb(of: HomeAssistantEntity(entityID: "light.a", state: "on")) == nil)
}

@Test func homeAssistantFanPresetAndSpeedClearEachOther() throws {
    let byID = try entities()
    var purifier = try #require(byID["fan.yatak_odasi_f90_max_beyaz_hava_temizleyici"])
    purifier.state = "on"; purifier.percentage = 33; purifier.presetMode = "sleep"
    // A preset sets its own speed: any speed it reads back with confirms it.
    let auto = purifier.applying(HomeAssistantAction(entityID: purifier.entityID, kind: .fanPreset("auto")))
    #expect(auto.percentage == nil && auto.presetMode == "auto")
    var autoRead = purifier
    autoRead.presetMode = "auto"; autoRead.percentage = 100
    #expect(autoRead.confirms(auto))
    // A speed clears the preset: a read without one (or still with the old one) confirms it.
    let fast = purifier.applying(HomeAssistantAction(entityID: purifier.entityID, kind: .fanPercentage(100)))
    #expect(fast.presetMode == nil && fast.percentage == 100)
    var fastRead = purifier
    fastRead.percentage = 100; fastRead.presetMode = nil
    #expect(fastRead.confirms(fast))
    fastRead.presetMode = "sleep"
    #expect(fastRead.confirms(fast))
    fastRead.percentage = 33
    #expect(!fastRead.confirms(fast))
}

@Test func homeAssistantQueueBehindRunningCall() {
    let fan = "fan.tavan"
    func action(_ kind: HomeAssistantAction.Kind, _ id: String = "light.lamba") -> HomeAssistantAction {
        HomeAssistantAction(entityID: id, kind: kind)
    }
    // Adjustments keep the newest of each slot, in the order last asked for.
    var queue = HomeAssistantAction.queue(action(.brightness(30)), after: []) ?? []
    queue = HomeAssistantAction.queue(action(.colorTemperature(4000)), after: queue) ?? []
    queue = HomeAssistantAction.queue(action(.brightness(60)), after: queue) ?? []
    #expect(queue == [action(.colorTemperature(4000)), action(.brightness(60))])
    // On, off or toggle replaces everything waiting; a later adjustment waits behind it.
    queue = HomeAssistantAction.queue(action(.turnOff), after: queue) ?? []
    #expect(queue == [action(.turnOff)])
    queue = HomeAssistantAction.queue(action(.brightness(20)), after: queue) ?? []
    #expect(queue == [action(.turnOff), action(.brightness(20))])
    #expect(HomeAssistantAction.queue(action(.toggle), after: queue) == [action(.toggle)])
    // A fan preset has its own slot and queues instead of being dropped.
    let presets = HomeAssistantAction.queue(action(.fanPreset("sleep"), fan),
                                            after: [action(.fanPercentage(40), fan), action(.fanPreset("auto"), fan)])
    #expect(presets == [action(.fanPercentage(40), fan), action(.fanPreset("sleep"), fan)])
    // Cover open/close/stop and scenes do not wait.
    #expect(HomeAssistantAction.queue(action(.openCover, "cover.perde"), after: []) == nil)
    #expect(HomeAssistantAction.queue(action(.activate, "scene.aksam"), after: []) == nil)
    // After a failed call the newest waiting value still goes out, unless the connection or token failed.
    #expect(HomeAssistantAction.sendsQueued(after: .server))
    #expect(HomeAssistantAction.sendsQueued(after: .invalidResponse))
    #expect(!HomeAssistantAction.sendsQueued(after: .invalidToken))
    #expect(!HomeAssistantAction.sendsQueued(after: .unreachable))
    #expect(!HomeAssistantAction.sendsQueued(after: .insecureConnection))
    #expect(!HomeAssistantAction.sendsQueued(after: .untrustedCertificate))
}

// MARK: Covers, helpers and buttons

@Test func coverPositionNeedsTheSetPositionFeature() throws {
    let json = """
    [{"entity_id": "cover.salon", "state": "open", "attributes": {"current_position": 70, "supported_features": 15}},
     {"entity_id": "cover.garaj", "state": "closed", "attributes": {"supported_features": 3}}]
    """
    let entities = try HomeAssistantAPI.parseStates(Data(json.utf8))
    let salon = try #require(entities.first { $0.entityID == "cover.salon" })
    let garage = try #require(entities.first { $0.entityID == "cover.garaj" })
    let move = HomeAssistantAction(entityID: salon.entityID, kind: .coverPosition(30))
    #expect(salon.currentPosition == 70 && salon.supportsPosition && salon.supports(move))
    #expect(!garage.supportsPosition && !garage.supports(HomeAssistantAction(entityID: garage.entityID, kind: .coverPosition(30))))
    #expect(move.service == "set_cover_position" && move.kind.slot == "position")
    #expect(String(decoding: move.body, as: UTF8.self) == #"{"entity_id":"cover.salon","position":30}"#)
    let base = URL(string: "http://192.168.1.20:8123")!
    let token = String(repeating: "a", count: 40)
    #expect(HomeAssistantAPI.serviceRequest(move, base: base, token: token)?.url?.path == "/api/services/cover/set_cover_position")

    // Shown closing until the cover reports 30.
    let expected = salon.applying(move)
    #expect(expected.state == "closing" && expected.currentPosition == 30)
    var arrived = salon
    arrived.state = "open"; arrived.currentPosition = 31
    #expect(arrived.confirms(expected))
    arrived.currentPosition = 50
    #expect(!arrived.confirms(expected))

    let device = SmartDevice(homeAssistant: salon, accountID: "ha")
    #expect(device.capabilities.contains(.position) && device.state.position == 70)
    #expect(SmartAction.position(30).isAllowed(on: device))
    #expect(!SmartAction.position(30).isAllowed(on: SmartDevice(homeAssistant: garage, accountID: "ha")))
}

@Test func helpersToggleAndButtonsPress() throws {
    let json = """
    [{"entity_id": "input_boolean.tatil", "state": "on", "attributes": {"friendly_name": "Tatil"}},
     {"entity_id": "button.yeniden_baslat", "state": "2024-10-19T21:14:03+00:00", "attributes": {"friendly_name": "Yeniden Başlat"}},
     {"entity_id": "climate.salon", "state": "heat", "attributes": {"current_temperature": 21.5, "temperature": 23}}]
    """
    let entities = try HomeAssistantAPI.parseStates(Data(json.utf8))
    let helper = try #require(entities.first { $0.domain == .inputBoolean })
    let button = try #require(entities.first { $0.domain == .button })
    let climate = try #require(entities.first { $0.domain == .climate })
    #expect(helper.isActive && helper.capability == .toggle && helper.primaryActionKind == .toggle)
    #expect(button.capability == .activate && button.primaryActionKind == .activate && !button.isActive)
    #expect(HomeAssistantAction(entityID: button.entityID, kind: .activate).service == "press")
    #expect(HomeAssistantAction(entityID: "script.gece", kind: .activate).service == "turn_on")
    #expect(!HomeAssistantAction(entityID: button.entityID, kind: .toggle).isAllowed)

    // A button's state is its last press time; it can be pressed again.
    let pressable = SmartDevice(homeAssistant: button, accountID: "ha")
    #expect(pressable.kind == .script && SmartAction.activate.isAllowed(on: pressable))
    // Never pressed yet it reads `unknown`, and is still there to press; `unavailable` is not.
    var fresh = button
    fresh.state = "unknown"
    #expect(SmartDevice(homeAssistant: fresh, accountID: "ha").isAvailable)
    fresh.state = "unavailable"
    #expect(!SmartDevice(homeAssistant: fresh, accountID: "ha").isAvailable)
    let toggle = SmartDevice(homeAssistant: helper, accountID: "ha")
    #expect(toggle.kind == .switch && toggle.isActive && SmartAction.toggle.isAllowed(on: toggle))
    // Climate stays read-only: it shows its temperatures and takes no action.
    let thermostat = SmartDevice(homeAssistant: climate, accountID: "ha")
    #expect(!thermostat.isInteractive && thermostat.state.targetTemperature == 23)
    for action in [SmartAction.toggle, .turnOn, .turnOff] {
        #expect(!action.isAllowed(on: thermostat) && HomeAssistantAction(action, entityID: climate.entityID) == nil)
    }
}
