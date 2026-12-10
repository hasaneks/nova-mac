import Foundation

// ESPHome through its documented `web_server` component only (REST + server-sent events, port 80): request
// builders, the state-event parser, color conversion and the mapping onto the provider-neutral model. The
// native API (protobuf over Noise, port 6053) is deliberately not used; a device without `web_server` is shown
// as unsupported. The optional web_server password travels only in an Authorization header, never in a URL.

public enum ESPHomeAPI {
    public static let defaultPort = 80
    /// Domains Nova shows; others (number, select, climate, text…) are skipped.
    public static let supportedDomains: Set<String> = ["light", "switch", "fan", "cover", "sensor", "binary_sensor", "button"]
    /// How long `devices` reads the event stream's first burst (one state event per entity).
    public static let initialBurstSeconds: Double = 3

    /// `<domain>-<object_id>` as the event stream and REST paths name an entity.
    public struct EntityID: Hashable, Sendable {
        public var domain: String
        public var objectID: String

        public init(domain: String, objectID: String) {
            self.domain = domain
            self.objectID = objectID
        }

        /// Reads `light-kitchen` (and the newer `light/Kitchen` form); nil for anything else.
        public init?(_ raw: String) {
            guard raw.count <= 256, !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
            let separator = raw.firstIndex(where: { $0 == "-" || $0 == "/" })
            guard let separator else { return nil }
            let domain = String(raw[..<separator]), object = String(raw[raw.index(after: separator)...])
            guard !domain.isEmpty, !object.isEmpty, domain.allSatisfy({ $0.isASCII && ($0.isLowercase || $0 == "_") }) else { return nil }
            self.init(domain: domain, objectID: object)
        }

        public var nativeID: String { domain + "-" + objectID }
        public var isSupported: Bool { ESPHomeAPI.supportedDomains.contains(domain) }

        /// `/<domain>/<object_id>` with the object ID as one percent-encoded segment.
        var path: String? {
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "/?#%;")
            guard let object = objectID.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            return "/" + domain + "/" + object
        }
    }

    // MARK: State

    /// One entity's state as a `state` event (or `GET /<domain>/<id>`) reports it. Every field but `id` is optional:
    /// firmware versions differ in what they send, and a later event only carries what changed.
    public struct EntityState: Equatable, Sendable {
        public struct RGB: Equatable, Sendable {
            public var red: Int, green: Int, blue: Int
            public init(red: Int, green: Int, blue: Int) { self.red = red; self.green = green; self.blue = blue }
        }

        public var id: String
        public var name: String?
        /// `ON`/`OFF`, `OPEN`/`CLOSED`, or a sensor's formatted value.
        public var state: String?
        public var number: Double?
        public var flag: Bool?
        /// 0–255.
        public var brightness: Int?
        public var colorMode: String?
        public var color: RGB?
        /// Mireds.
        public var colorTemp: Double?
        public var minMireds: Double?
        public var maxMireds: Double?
        public var speedLevel: Int?
        public var speedCount: Int?
        /// 0 (closed) … 1 (open).
        public var position: Double?
        /// `IDLE`, `OPENING`, `CLOSING`.
        public var currentOperation: String?
        public var unit: String?
        /// 0 none, 1 config, 2 diagnostic.
        public var entityCategory: Int?

        public init(id: String) { self.id = id }

        /// The fields of `newer` over these: later events often leave out the name and ranges.
        public func merged(with newer: EntityState) -> EntityState {
            guard newer.id == id else { return newer }
            var result = newer
            result.name = newer.name ?? name
            result.state = newer.state ?? state
            result.number = newer.number ?? number
            result.flag = newer.flag ?? flag
            result.brightness = newer.brightness ?? brightness
            result.colorMode = newer.colorMode ?? colorMode
            result.color = newer.color ?? color
            result.colorTemp = newer.colorTemp ?? colorTemp
            result.minMireds = newer.minMireds ?? minMireds
            result.maxMireds = newer.maxMireds ?? maxMireds
            result.speedLevel = newer.speedLevel ?? speedLevel
            result.speedCount = newer.speedCount ?? speedCount
            result.position = newer.position ?? position
            result.currentOperation = newer.currentOperation ?? currentOperation
            result.unit = newer.unit ?? unit
            result.entityCategory = newer.entityCategory ?? entityCategory
            return result
        }
    }

    /// The JSON of a `state` event or a REST read; nil without an `id`.
    public static func entityState(from data: Data) -> EntityState? {
        guard data.count <= 262_144, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = object["id"] as? String, EntityID(id) != nil else { return nil }
        var result = EntityState(id: id)
        result.name = (object["name"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(128)) }
        result.state = (object["state"] as? String).map { String($0.prefix(128)) }
        switch object["value"] {
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID(): result.flag = number.boolValue
        case let number as NSNumber: result.number = number.doubleValue.isFinite ? number.doubleValue : nil
        default: break
        }
        result.brightness = int(object["brightness"]).map { min(255, max(0, $0)) }
        result.colorMode = object["color_mode"] as? String
        if let color = object["color"] as? [String: Any], let r = int(color["r"]), let g = int(color["g"]), let b = int(color["b"]) {
            result.color = EntityState.RGB(red: min(255, max(0, r)), green: min(255, max(0, g)), blue: min(255, max(0, b)))
        }
        result.colorTemp = double(object["color_temp"]).flatMap { $0 > 0 ? $0 : nil }
        result.minMireds = double(object["min_mireds"]).flatMap { $0 > 0 ? $0 : nil }
        result.maxMireds = double(object["max_mireds"]).flatMap { $0 > 0 ? $0 : nil }
        result.speedLevel = int(object["speed_level"])
        result.speedCount = int(object["speed_count"]).flatMap { $0 > 0 && $0 <= 100 ? $0 : nil }
        result.position = double(object["position"]).map { min(1, max(0, $0)) }
        result.currentOperation = object["current_operation"] as? String
        result.unit = (object["uom"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(16)) }
        result.entityCategory = int(object["entity_category"])
        return result
    }

    static func double(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }

    static func int(_ value: Any?) -> Int? { double(value).map { Int($0.rounded()) } }

    /// `kitchen_light` → `Kitchen light`, for firmware that does not send names.
    public static func displayName(objectID: String) -> String {
        let words = objectID.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    // MARK: Devices

    private static let colorModes: Set<String> = ["rgb", "rgbw", "rgbct", "rgbww", "rgb_white", "rgb_color_temperature"]
    private static let temperatureModes: Set<String> = ["color_temp", "color_temperature", "cwww", "cold_warm_white"]

    /// The entity as a device of the connection `accountID`; nil for unsupported domains and config or
    /// diagnostic entities (restart buttons, Wi-Fi signal), which do not belong on a home tile.
    public static func device(_ entity: EntityState, accountID: String, now: Date = Date()) -> SmartDevice? {
        guard let id = EntityID(entity.id), id.isSupported, (entity.entityCategory ?? 0) == 0 else { return nil }
        let deviceID = SmartDeviceID(provider: .esphome, accountID: accountID, nativeID: id.nativeID)
        let name = entity.name ?? displayName(objectID: id.objectID)
        let isOn: Bool? = entity.state.map { $0.uppercased() == "ON" } ?? entity.flag
        switch id.domain {
        case "light":
            var capabilities: SmartCapabilities = .power
            let mode = entity.colorMode?.lowercased()
            if entity.brightness != nil, mode != "onoff" { capabilities.insert(.brightness) }
            if entity.colorTemp != nil || mode.map(temperatureModes.contains) == true { capabilities.insert(.colorTemperature) }
            if entity.color != nil, mode.map(colorModes.contains) ?? true { capabilities.insert(.color) }
            let on = isOn == true
            let kelvinMin = entity.maxMireds.map(kelvin(mireds:)), kelvinMax = entity.minMireds.map(kelvin(mireds:))
            let colorMode: SmartColorMode? = mode.flatMap { temperatureModes.contains($0) ? .temperature : colorModes.contains($0) ? .color : nil }
            let state = SmartDeviceState(isOn: on, brightness: on ? entity.brightness.map { max(1, Int((Double($0) / 255 * 100).rounded())) } : nil,
                                         kelvin: entity.colorTemp.map(kelvin(mireds:)), kelvinMin: kelvinMin, kelvinMax: kelvinMax,
                                         hs: entity.color.map(hs(rgb:)), colorMode: colorMode, updatedAt: now)
            return SmartDevice(id: deviceID, name: name, kind: .light, capabilities: capabilities, state: state)
        case "switch":
            return SmartDevice(id: deviceID, name: name, kind: .switch, capabilities: .power,
                               state: SmartDeviceState(isOn: isOn ?? false, updatedAt: now))
        case "fan":
            var capabilities: SmartCapabilities = .power
            var speed: Int?, step: Double?
            if let count = entity.speedCount {
                capabilities.insert(.speed)
                step = 100 / Double(count)
                speed = entity.speedLevel.map { Int((Double(min(count, max(0, $0))) / Double(count) * 100).rounded()) }
            }
            return SmartDevice(id: deviceID, name: name, kind: .fan, capabilities: capabilities,
                               state: SmartDeviceState(isOn: isOn ?? false, speed: isOn == true ? speed : nil, speedStep: step, updatedAt: now))
        case "cover":
            var capabilities: SmartCapabilities = .openClose
            if entity.position != nil { capabilities.insert(.position) }
            let cover: SmartCoverState? = switch entity.currentOperation?.uppercased() {
            case "OPENING": .opening
            case "CLOSING": .closing
            default:
                switch entity.state?.uppercased() {
                case "OPEN": .open
                case "CLOSED": .closed
                default: entity.position.map { $0 > 0 ? .open : .closed }
                }
            }
            return SmartDevice(id: deviceID, name: name, kind: .cover, capabilities: capabilities,
                               state: SmartDeviceState(position: entity.position.map { Int(($0 * 100).rounded()) }, cover: cover,
                                                       rawState: entity.state, updatedAt: now))
        case "sensor":
            let unit = entity.unit
            let isTemperature = unit == "°C" || unit == "°F"
            let text = entity.state ?? entity.number.map { String($0) } ?? ""
            return SmartDevice(id: deviceID, name: name, kind: .sensor, capabilities: isTemperature ? .temperatureReading : [],
                               state: SmartDeviceState(reachable: entity.number != nil || entity.state != nil,
                                                       reading: SmartReading(value: entity.number, text: text, unit: unit),
                                                       rawState: entity.state, updatedAt: now),
                               deviceClass: isTemperature ? "temperature" : nil)
        case "binary_sensor":
            return SmartDevice(id: deviceID, name: name, kind: .binarySensor,
                               state: SmartDeviceState(isOn: entity.flag ?? isOn ?? false, updatedAt: now))
        case "button":
            return SmartDevice(id: deviceID, name: name, kind: .scene, capabilities: .activate, state: SmartDeviceState(updatedAt: now))
        default:
            return nil
        }
    }

    /// Every supported entity's state, merged across events, in the order first seen.
    public struct EntityTable: Equatable, Sendable {
        public private(set) var order: [String] = []
        public private(set) var states: [String: EntityState] = [:]

        public init() {}

        /// Merges a state report; returns the merged state, or nil when it is not a state event.
        @discardableResult public mutating func apply(_ event: SSEEvent) -> EntityState? {
            guard event.type == "state", let entity = ESPHomeAPI.entityState(from: Data(event.data.utf8)) else { return nil }
            return apply(entity)
        }

        @discardableResult public mutating func apply(_ entity: EntityState) -> EntityState {
            let merged = states[entity.id].map { $0.merged(with: entity) } ?? entity
            if states[entity.id] == nil { order.append(entity.id) }
            states[entity.id] = merged
            return merged
        }

        public func devices(accountID: String, now: Date = Date()) -> [SmartDevice] {
            order.compactMap { states[$0] }.compactMap { ESPHomeAPI.device($0, accountID: accountID, now: now) }
        }
    }

    // MARK: Color

    public static func kelvin(mireds: Double) -> Int { Int((1_000_000 / max(1, mireds)).rounded()) }

    public static func mireds(kelvin: Int) -> Int { Int((1_000_000 / Double(max(1, kelvin))).rounded()) }

    /// Hue 0–360 and saturation 0–100 of an RGB color (its value is the light's brightness, not kept here).
    public static func hs(rgb: EntityState.RGB) -> SmartHS {
        let r = Double(rgb.red) / 255, g = Double(rgb.green) / 255, b = Double(rgb.blue) / 255
        let high = max(r, g, b), low = min(r, g, b), delta = high - low
        guard high > 0, delta > 0 else { return SmartHS(hue: 0, saturation: 0) }
        var hue: Double
        if high == r { hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
        else if high == g { hue = 60 * ((b - r) / delta + 2) }
        else { hue = 60 * ((r - g) / delta + 4) }
        if hue < 0 { hue += 360 }
        return SmartHS(hue: hue, saturation: delta / high * 100)
    }

    /// Full-value RGB 0–255 of a hue and saturation.
    public static func rgb(hue: Int, saturation: Int) -> EntityState.RGB {
        let color = SmartLightColor.rgb(SmartHS(hue: Double(hue), saturation: Double(saturation)))
        func byte(_ value: Double) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        return EntityState.RGB(red: byte(color.red), green: byte(color.green), blue: byte(color.blue))
    }

    // MARK: Requests

    /// `user:password` as stored; nil when it cannot be one (no user, control characters).
    public static func isValidCredentials(_ credentials: String) -> Bool {
        guard let colon = credentials.firstIndex(of: ":"), colon != credentials.startIndex, credentials.utf8.count <= 512 else { return false }
        return !credentials.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// `user:password` from what was typed; web_server has no default user, so a missing one is refused.
    public static func credentials(username: String?, password: String?) -> String? {
        guard let user = username?.trimmingCharacters(in: .whitespaces), !user.isEmpty, !user.contains(":"),
              let password, !password.isEmpty else { return nil }
        let joined = user + ":" + password
        return isValidCredentials(joined) ? joined : nil
    }

    static func authorization(_ credentials: String?) -> String? {
        guard let credentials, isValidCredentials(credentials) else { return nil }
        return "Basic " + Data(credentials.utf8).base64EncodedString()
    }

    /// `http://host[:port]`; web_server listens on 80 unless configured otherwise.
    public static func baseURL(_ account: SmartHomeAccount) -> URL? {
        var copy = account
        copy.usesTLS = false
        if copy.port == defaultPort { copy.port = nil }
        return copy.baseURL
    }

    private static func request(_ base: URL?, path: String, query: [URLQueryItem] = [], method: String, credentials: String?) -> URLRequest? {
        guard let base, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        components.percentEncodedPath = path
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let header = authorization(credentials) { request.setValue(header, forHTTPHeaderField: "Authorization") }
        return request
    }

    /// `GET /events`: the server-sent event stream; its first burst holds every entity's state.
    public static func eventsRequest(base: URL?, credentials: String?) -> URLRequest? {
        guard var request = request(base, path: "/events", method: "GET", credentials: credentials) else { return nil }
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        return request
    }

    /// `GET /<domain>/<id>?detail=all`: one entity's state with its name.
    public static func stateRequest(nativeID: String, base: URL?, credentials: String?) -> URLRequest? {
        guard let entity = EntityID(nativeID), entity.isSupported, let path = entity.path else { return nil }
        var request = request(base, path: path, query: [URLQueryItem(name: "detail", value: "all")], method: "GET", credentials: credentials)
        request?.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// The `POST` for `action` on `nativeID`; nil when the domain has no such call. `speedCount` is the fan's
    /// number of speeds as last read.
    public static func actionRequest(_ action: SmartAction, nativeID: String, base: URL?, credentials: String?,
                                     speedCount: Int? = nil) -> URLRequest? {
        guard let entity = EntityID(nativeID), entity.isSupported, let path = entity.path else { return nil }
        guard let (verb, query) = call(action.clamped, domain: entity.domain, speedCount: speedCount) else { return nil }
        return request(base, path: path + "/" + verb, query: query, method: "POST", credentials: credentials)
    }

    static func call(_ action: SmartAction, domain: String, speedCount: Int?) -> (String, [URLQueryItem])? {
        func item(_ name: String, _ value: Int) -> URLQueryItem { URLQueryItem(name: name, value: String(value)) }
        switch (domain, action) {
        case ("light", .toggle), ("switch", .toggle), ("fan", .toggle), ("cover", .toggle): return ("toggle", [])
        case ("light", .turnOn), ("switch", .turnOn), ("fan", .turnOn): return ("turn_on", [])
        case ("light", .turnOff), ("switch", .turnOff), ("fan", .turnOff): return ("turn_off", [])
        case ("light", .brightness(let percent)):
            return percent == 0 ? ("turn_off", []) : ("turn_on", [item("brightness", max(1, Int((Double(percent) / 100 * 255).rounded())))])
        case ("light", .kelvin(let kelvin)): return ("turn_on", [item("color_temp", mireds(kelvin: kelvin))])
        case ("light", .color(let hue, let saturation)):
            let color = rgb(hue: hue, saturation: saturation)
            return ("turn_on", [item("r", color.red), item("g", color.green), item("b", color.blue)])
        case ("fan", .speed(let percent)):
            guard let count = speedCount, count > 0 else { return nil }
            if percent == 0 { return ("turn_off", []) }
            return ("turn_on", [item("speed_level", min(count, max(1, Int((Double(percent) * Double(count) / 100).rounded(.up)))))])
        case ("cover", .open): return ("open", [])
        case ("cover", .close): return ("close", [])
        case ("cover", .stop): return ("stop", [])
        case ("cover", .position(let percent)):
            return ("set", [URLQueryItem(name: "position", value: String(format: "%.2f", Double(percent) / 100))])
        case ("button", .activate): return ("press", [])
        default: return nil
        }
    }

    // MARK: Discovery

    /// A node announced as `_esphomelib._tcp` (TXT `mac`, `version`, `platform`, `friendly_name`); its web_server
    /// is expected on port 80 (the announced port is the native API's). Nil when it is not one or not local.
    public static func candidate(from service: DiscoveredService) -> SmartHomeCandidate? {
        guard SmartHomeProviderID.esphome.bonjourTypes.contains(service.type), service.isLocal, let host = service.host else { return nil }
        let mac = service.txt["mac"]?.lowercased().filter { $0.isHexDigit } ?? ""
        let accountID = mac.count == 12 ? mac : "host-" + SmartHomeNetwork.bareHost(host)
        let friendly = service.txt["friendly_name"]?.trimmingCharacters(in: .whitespaces)
        let detail = [service.txt["platform"], service.txt["version"]].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
        return SmartHomeCandidate(provider: .esphome, accountID: accountID,
                                  name: friendly?.isEmpty == false ? String(friendly!.prefix(64)) : service.name,
                                  host: host, port: defaultPort, detail: detail.isEmpty ? nil : detail,
                                  pairing: .password(optional: true))
    }

    /// A node added by address (its web_server port when not 80); local hosts only.
    public static func candidate(host: String, port: Int? = nil) -> SmartHomeCandidate? {
        let bare = SmartHomeNetwork.bareHost(host)
        guard SmartHomeNetwork.isLocalNetworkHost(bare) else { return nil }
        return SmartHomeCandidate(provider: .esphome, accountID: "host-" + bare, name: "ESPHome", host: bare,
                                  port: port ?? defaultPort, pairing: .password(optional: true))
    }

    /// What a failed `GET /events` during pairing means: no web_server (nothing answers on its port, or it has
    /// no event stream) is unsupported; refused credentials ask for (or reject) the password.
    public enum ProbeOutcome: Equatable, Sendable {
        case needsSecret
        case failed(SmartHomeFailure)
    }

    public static func probeOutcome(_ failure: SmartHomeFailure, sentCredentials: Bool) -> ProbeOutcome {
        switch failure {
        case .invalidCredentials: sentCredentials ? .failed(.invalidCredentials) : .needsSecret
        case .notFound, .unreachable, .redirect: .failed(.unsupported)
        default: .failed(failure)
        }
    }
}

extension ESPHomeAPI {
    /// The largest event the stream reader keeps; a misbehaving node cannot grow memory without bound.
    public static let maximumEventBytes = 262_144
}
