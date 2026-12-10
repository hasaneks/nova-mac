import Foundation

// Shelly status and configuration as `SmartDevice`s. Gen2+: `Shelly.GetStatus` / `Shelly.GetConfig` components
// `switch:N` (on/off, active power), `light:N` (brightness), `cover:N` (open/close/stop, position when calibrated),
// `temperature:N` and `humidity:N` (readings); inputs and system components are not devices. Gen1: `/status` and
// `/settings` lists `relays`, `lights` (`/light/N`, or `/white/N` on an RGBW2 in white mode), `rollers`, and the
// H&T's `tmp` / `hum`.

extension ShellyAPI {
    /// The `result` of an RPC answer. Takes a whole frame (`{"id","src","result"}`) or a bare result (`GET /rpc/…`);
    /// an `error` frame throws `.invalidCredentials` for 401 and `.unsupported` / `.invalidResponse` otherwise.
    static func rpcResult(_ data: Data) throws -> [String: JSONValue] {
        guard case .object(let object)? = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw SmartHomeFailure.invalidResponse
        }
        if let error = object["error"] { throw rpcFailure(error) }
        if object["id"] != nil, let result = object["result"] {
            guard let result = result.objectValue else { throw SmartHomeFailure.invalidResponse }
            return result
        }
        return object
    }

    /// Validates an RPC answer that carries nothing Nova reads (an action's `{"was_on": false}`).
    public static func checkRPCResponse(_ data: Data) throws {
        _ = try rpcResult(data)
    }

    static func rpcFailure(_ error: JSONValue) -> SmartHomeFailure {
        switch error["code"]?.intValue {
        case 401: .invalidCredentials
        // -114 method unavailable, -105 not found, 404.
        case -114, -105, 404: .unsupported
        default: .invalidResponse
        }
    }

    // MARK: Gen2+

    /// Every device a Gen2+ device offers, from `Shelly.GetStatus` and `Shelly.GetConfig` answers.
    public static func gen2Devices(status: Data, config: Data, info: ShellyDeviceInfo, accountID: String) throws -> [SmartDevice] {
        gen2Devices(status: try rpcResult(status), config: try rpcResult(config), info: info, accountID: accountID)
    }

    static func gen2Devices(status: [String: JSONValue], config: [String: JSONValue], info: ShellyDeviceInfo,
                            accountID: String) -> [SmartDevice] {
        let components = status.keys.compactMap(ShellyComponent.init(nativeID:))
            .filter { [.switch, .light, .cover, .temperature, .humidity].contains($0.kind) }
            .sorted { ($0.kind.order, $0.index) < ($1.kind.order, $1.index) }
        let deviceName = config["sys"]?["device"]?["name"]?.stringValue.flatMap(nonEmpty) ?? info.displayName
        var counts: [ShellyComponent.Kind: Int] = [:]
        for component in components { counts[component.kind, default: 0] += 1 }
        let plug = [info.app, info.model].compactMap { $0?.lowercased() }.contains { $0.contains("plug") }
        return components.compactMap { component in
            guard let componentStatus = status[component.nativeID]?.objectValue else { return nil }
            let name = config[component.nativeID]?["name"]?.stringValue.flatMap(nonEmpty)
                ?? (counts[component.kind, default: 0] > 1 ? "\(deviceName) \(component.index + 1)" : deviceName)
            let id = SmartDeviceID(provider: .shelly, accountID: accountID, nativeID: component.nativeID)
            return gen2Device(component, status: componentStatus, id: id, name: name, plug: plug)
        }
    }

    static func gen2Device(_ component: ShellyComponent, status: [String: JSONValue], id: SmartDeviceID, name: String,
                           plug: Bool) -> SmartDevice? {
        switch component.kind {
        case .switch:
            guard let on = status["output"]?.boolValue else {
                return SmartDevice(id: id, name: name, kind: plug ? .plug : .switch, capabilities: .power,
                                   state: SmartDeviceState(reachable: false))
            }
            return SmartDevice(id: id, name: name, kind: plug ? .plug : .switch, capabilities: .power,
                               state: SmartDeviceState(isOn: on, reading: watts(status["apower"]?.doubleValue)))
        case .light:
            let on = status["output"]?.boolValue
            let brightness = status["brightness"]?.doubleValue.map { Int($0.rounded()) }
            var capabilities: SmartCapabilities = .power
            if brightness != nil { capabilities.insert(.brightness) }
            return SmartDevice(id: id, name: name, kind: .light, capabilities: capabilities,
                               state: SmartDeviceState(reachable: on != nil, isOn: on, brightness: on == true ? brightness : nil,
                                                       reading: watts(status["apower"]?.doubleValue)))
        case .cover:
            guard let state = status["state"]?.stringValue else {
                return SmartDevice(id: id, name: name, kind: .cover, capabilities: .openClose, state: SmartDeviceState(reachable: false))
            }
            let calibrated = status["pos_control"]?.boolValue ?? false
            let position = calibrated ? status["current_pos"]?.doubleValue.map { Int($0.rounded()) } : nil
            var capabilities: SmartCapabilities = .openClose
            if calibrated { capabilities.insert(.position) }
            let cover: SmartCoverState? = switch state {
            case "open": .open
            case "closed": .closed
            case "opening": .opening
            case "closing": .closing
            // Stopped part-way reads as open; stopped without a known position too (it may be anywhere).
            case "stopped": position == 0 ? .closed : .open
            default: nil
            }
            return SmartDevice(id: id, name: name, kind: .cover, capabilities: capabilities,
                               state: SmartDeviceState(reachable: cover != nil, position: position, cover: cover, rawState: state))
        case .temperature:
            let celsius = status["tC"]?.doubleValue
            return SmartDevice(id: id, name: name, kind: .sensor, capabilities: .temperatureReading,
                               state: SmartDeviceState(reachable: celsius != nil, reading: reading(celsius, unit: "°C")),
                               deviceClass: "temperature", symbol: "thermometer.medium")
        case .humidity:
            let humidity = status["rh"]?.doubleValue
            return SmartDevice(id: id, name: name, kind: .sensor,
                               state: SmartDeviceState(reachable: humidity != nil, reading: reading(humidity, unit: "%")),
                               deviceClass: "humidity", symbol: "humidity.fill")
        case .relay, .white, .roller:
            return nil
        }
    }

    static func watts(_ value: Double?) -> SmartReading? { reading(value, unit: "W") }

    static func reading(_ value: Double?, unit: String) -> SmartReading? {
        guard let value else { return nil }
        let text = value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
        return SmartReading(value: value, text: text, unit: unit)
    }

    // MARK: Gen1

    /// Every device a Gen1 device offers, from its `/status` and `/settings` answers.
    public static func gen1Devices(status: Data, settings: Data, info: ShellyDeviceInfo, accountID: String) throws -> [SmartDevice] {
        guard case .object(let status)? = try? JSONDecoder().decode(JSONValue.self, from: status),
              case .object(let settings)? = try? JSONDecoder().decode(JSONValue.self, from: settings) else {
            throw SmartHomeFailure.invalidResponse
        }
        return gen1Devices(status: status, settings: settings, info: info, accountID: accountID)
    }

    static func gen1Devices(status: [String: JSONValue], settings: [String: JSONValue], info: ShellyDeviceInfo,
                            accountID: String) -> [SmartDevice] {
        let type = (settings["device"]?["type"]?.stringValue ?? info.model ?? "").uppercased()
        let deviceName = settings["name"]?.stringValue.flatMap(nonEmpty) ?? info.displayName
        let mode = settings["mode"]?.stringValue
        let meters = status["meters"]?.arrayValue ?? []
        func id(_ component: ShellyComponent) -> SmartDeviceID {
            SmartDeviceID(provider: .shelly, accountID: accountID, nativeID: component.nativeID)
        }
        func name(_ list: String, _ index: Int, count: Int) -> String {
            settings[list]?.arrayValue.flatMap { index < $0.count ? $0[index]["name"]?.stringValue.flatMap(nonEmpty) : nil }
                ?? (count > 1 ? "\(deviceName) \(index + 1)" : deviceName)
        }
        var devices: [SmartDevice] = []

        // A Shelly 2/2.5 in roller mode still lists its relays; they are the motor's and not separate switches.
        if mode != "roller", let relays = status["relays"]?.arrayValue {
            let kind: SmartDeviceKind = type.hasPrefix("SHPLG") ? .plug : .switch
            for (index, relay) in relays.enumerated() {
                let on = relay["ison"]?.boolValue
                let power = index < meters.count ? meters[index]["power"]?.doubleValue : nil
                devices.append(SmartDevice(id: id(ShellyComponent(.relay, index)), name: name("relays", index, count: relays.count),
                                           kind: kind, capabilities: .power,
                                           state: SmartDeviceState(reachable: on != nil, isOn: on, reading: watts(power))))
            }
        }

        if let lights = status["lights"]?.arrayValue {
            // An RGBW2 in white mode drives four channels through `/white/N`; dimmers and bulbs use `/light/N`.
            let endpoint: ShellyComponent.Kind = type.hasPrefix("SHRGBW2") && mode == "white" ? .white : .light
            for (index, light) in lights.enumerated() {
                let on = light["ison"]?.boolValue
                // Color mode has no brightness, only a gain; it stays on/off here.
                let brightness = light["brightness"]?.doubleValue.map { Int($0.rounded()) }
                var capabilities: SmartCapabilities = .power
                if brightness != nil { capabilities.insert(.brightness) }
                devices.append(SmartDevice(id: id(ShellyComponent(endpoint, index)), name: name("lights", index, count: lights.count),
                                           kind: .light, capabilities: capabilities,
                                           state: SmartDeviceState(reachable: on != nil, isOn: on,
                                                                   brightness: on == true ? brightness : nil,
                                                                   reading: watts(index < meters.count ? meters[index]["power"]?.doubleValue : nil))))
            }
        }

        if mode != "relay", let rollers = status["rollers"]?.arrayValue {
            for (index, roller) in rollers.enumerated() {
                let state = roller["state"]?.stringValue
                let calibrated = roller["positioning"]?.boolValue ?? false
                let position = calibrated ? roller["current_pos"]?.doubleValue.map { Int($0.rounded()) }.flatMap { $0 >= 0 ? $0 : nil } : nil
                var capabilities: SmartCapabilities = .openClose
                if position != nil { capabilities.insert(.position) }
                let cover: SmartCoverState? = switch state {
                case "open": .opening
                case "close": .closing
                case "stop": position == 0 ? .closed : (position == nil && roller["last_direction"]?.stringValue == "close" ? .closed : .open)
                default: nil
                }
                devices.append(SmartDevice(id: id(ShellyComponent(.roller, index)), name: name("rollers", index, count: rollers.count),
                                           kind: .cover, capabilities: capabilities,
                                           state: SmartDeviceState(reachable: cover != nil, position: position, cover: cover, rawState: state)))
            }
        }

        // H&T (and the Flood's ambient temperature); other models report their own internal temperature as `tmp`.
        // Readings are valid only after the first measurement.
        let sensor = type.hasPrefix("SHHT") || type.hasPrefix("SHWT")
        if sensor, let tmp = status["tmp"]?.objectValue {
            let valid = tmp["is_valid"]?.boolValue ?? true
            let celsius = valid ? (tmp["tC"] ?? tmp["value"])?.doubleValue : nil
            devices.append(SmartDevice(id: id(ShellyComponent(.temperature, 0)), name: deviceName, kind: .sensor,
                                       capabilities: .temperatureReading,
                                       state: SmartDeviceState(reachable: celsius != nil, reading: reading(celsius, unit: "°C")),
                                       deviceClass: "temperature", symbol: "thermometer.medium"))
        }
        if sensor, let hum = status["hum"]?.objectValue {
            let valid = hum["is_valid"]?.boolValue ?? true
            let humidity = valid ? hum["value"]?.doubleValue : nil
            devices.append(SmartDevice(id: id(ShellyComponent(.humidity, 0)), name: deviceName, kind: .sensor,
                                       state: SmartDeviceState(reachable: humidity != nil, reading: reading(humidity, unit: "%")),
                                       deviceClass: "humidity", symbol: "humidity.fill"))
        }
        return devices
    }
}
