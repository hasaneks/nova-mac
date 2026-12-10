import Foundation

// Nanoleaf OpenAPI v1 (port 16021) on the provider-neutral model: request builders, the panel info parser,
// the pairing window and the event-stream mapping. The auth token sits in the URL path, so no URL built here
// may ever reach a log or an error text; failures stay `SmartHomeFailure`, which carries none.

public enum NanoleafAPI {
    public static let defaultPort = 16_021
    /// Effects offered as scenes; the rest are reachable in Nanoleaf's own app.
    public static let maximumEffects = 12
    /// The panel's own light, the one device besides its effects.
    public static let lightID = "light"
    /// Native ID prefix of an effect scene: `effect:<name>`.
    public static let effectPrefix = "effect:"
    /// Account IDs given before the panel said its serial number (a device added by address without a TXT `id`).
    public static let provisionalPrefix = "host-"
    /// Event stream types: 1 state, 3 effects (2 layout and 4 touch are not watched).
    public static let eventTypes = [1, 3]

    /// Tokens are short alphanumeric strings; anything else would change the path the token is put in.
    public static func isValidToken(_ token: String) -> Bool {
        (8...128).contains(token.utf8.count) && token.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
    }

    /// `http://host:16021` for the account (its own port when one is saved).
    public static func baseURL(_ account: SmartHomeAccount) -> URL? {
        var copy = account
        copy.usesTLS = false
        if copy.port == nil { copy.port = defaultPort }
        return copy.baseURL
    }

    private static func url(_ base: URL?, _ path: String, query: [URLQueryItem] = []) -> URL? {
        guard let base, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        components.percentEncodedPath = path
        components.queryItems = query.isEmpty ? nil : query
        return components.url
    }

    private static func request(_ url: URL?, method: String, body: [String: Any]? = nil) -> URLRequest? {
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return nil }
            request.httpBody = data
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    // MARK: Requests

    /// `POST /api/v1/new`: answers 403 until the power button has been held, then the token.
    public static func pairingRequest(base: URL?) -> URLRequest? {
        request(url(base, "/api/v1/new"), method: "POST")
    }

    /// `GET /api/v1/<token>/`: name, serial, state and effects.
    public static func infoRequest(base: URL?, token: String) -> URLRequest? {
        guard isValidToken(token) else { return nil }
        return request(url(base, "/api/v1/\(token)/"), method: "GET")
    }

    /// `DELETE /api/v1/<token>`: the panel forgets the token.
    public static func deleteTokenRequest(base: URL?, token: String) -> URLRequest? {
        guard isValidToken(token) else { return nil }
        return request(url(base, "/api/v1/\(token)"), method: "DELETE")
    }

    /// `GET /api/v1/<token>/events?id=1,3`: server-sent state and effect changes.
    public static func eventsRequest(base: URL?, token: String) -> URLRequest? {
        guard isValidToken(token) else { return nil }
        let ids = eventTypes.map(String.init).joined(separator: ",")
        guard var request = request(url(base, "/api/v1/\(token)/events", query: [URLQueryItem(name: "id", value: ids)]), method: "GET") else {
            return nil
        }
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        return request
    }

    /// The call for `action` on `nativeID`; nil when the panel has no call for it. A toggle needs `isOn`, the
    /// panel's power as last read: the API has no toggle of its own.
    public static func actionRequest(_ action: SmartAction, nativeID: String, base: URL?, token: String,
                                     isOn: Bool? = nil, kelvinRange: ClosedRange<Int>? = nil) -> URLRequest? {
        guard isValidToken(token) else { return nil }
        if nativeID.hasPrefix(effectPrefix) {
            let name = String(nativeID.dropFirst(effectPrefix.count))
            guard action == .activate, !name.isEmpty else { return nil }
            return request(url(base, "/api/v1/\(token)/effects"), method: "PUT", body: ["select": name])
        }
        guard nativeID == lightID, let body = stateBody(action, isOn: isOn, kelvinRange: kelvinRange) else { return nil }
        return request(url(base, "/api/v1/\(token)/state"), method: "PUT", body: body)
    }

    /// The `PUT /state` body for a light action; adjustments turn the panel on as well.
    public static func stateBody(_ action: SmartAction, isOn: Bool? = nil, kelvinRange: ClosedRange<Int>? = nil) -> [String: Any]? {
        let on: [String: Any] = ["value": true]
        switch action.clamped {
        case .toggle: return isOn.map { ["on": ["value": !$0]] }
        case .turnOn: return ["on": on]
        case .turnOff: return ["on": ["value": false]]
        case .brightness(let percent):
            return percent == 0 ? ["on": ["value": false]] : ["on": on, "brightness": ["value": percent, "duration": 0]]
        case .kelvin(let kelvin):
            let range = kelvinRange ?? 1_200...6_500
            return ["on": on, "ct": ["value": min(range.upperBound, max(range.lowerBound, kelvin))]]
        case .color(let hue, let saturation):
            return ["on": on, "hue": ["value": hue], "sat": ["value": saturation]]
        default: return nil
        }
    }

    // MARK: Pairing

    /// What one `POST /api/v1/new` attempt means.
    public enum PairingOutcome: Equatable, Sendable {
        case token(String)
        /// Not in pairing mode yet (403); try again.
        case waitForButton
        case failed(SmartHomeFailure)
    }

    /// The token in a 2xx body, or a failure when it holds none.
    public static func pairingOutcome(body: Data) -> PairingOutcome {
        struct Answer: Decodable { var auth_token: String? }
        guard let token = (try? JSONDecoder().decode(Answer.self, from: body))?.auth_token, isValidToken(token) else {
            return .failed(.invalidResponse)
        }
        return .token(token)
    }

    /// A failed attempt: refused (403/401) means the button was not held yet; others end the pairing.
    public static func pairingOutcome(failure: SmartHomeFailure) -> PairingOutcome {
        switch failure {
        case .invalidCredentials: .waitForButton
        case .unreachable, .server, .rateLimited: .waitForButton
        default: .failed(failure)
        }
    }

    // MARK: Info

    public struct Info: Equatable, Sendable {
        public struct Range: Equatable, Sendable {
            public var value: Int
            public var min: Int?
            public var max: Int?
        }

        public var name: String
        public var serialNo: String?
        public var model: String?
        public var firmwareVersion: String?
        public var isOn: Bool
        public var brightness: Range
        public var hue: Range
        public var saturation: Range
        public var ct: Range
        /// `hs`, `ct` or `effect`.
        public var colorMode: String?
        public var selectedEffect: String?
        public var effects: [String]

        /// The panel's color temperature range, when it reports a sane one.
        public var kelvinRange: ClosedRange<Int>? {
            guard let low = ct.min, let high = ct.max, low > 0, low < high else { return nil }
            return low...high
        }
    }

    /// `GET /api/v1/<token>/`; nil when the body is not a panel.
    public static func info(from data: Data) -> Info? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let state = object["state"] as? [String: Any] else { return nil }
        func range(_ key: String) -> Info.Range {
            let item = state[key] as? [String: Any]
            return Info.Range(value: int(item?["value"]) ?? 0, min: int(item?["min"]), max: int(item?["max"]))
        }
        let on = (state["on"] as? [String: Any])?["value"] as? Bool
        guard let on else { return nil }
        let effects = object["effects"] as? [String: Any]
        return Info(name: (object["name"] as? String) ?? "Nanoleaf",
                    serialNo: object["serialNo"] as? String, model: object["model"] as? String,
                    firmwareVersion: object["firmwareVersion"] as? String,
                    isOn: on, brightness: range("brightness"), hue: range("hue"), saturation: range("sat"), ct: range("ct"),
                    colorMode: state["colorMode"] as? String, selectedEffect: effects?["select"] as? String,
                    effects: (effects?["effectsList"] as? [Any])?.compactMap { $0 as? String } ?? [])
    }

    static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID():
            let double = number.doubleValue
            return double.isFinite ? Int(double.rounded()) : nil
        default: return nil
        }
    }

    // MARK: Devices

    /// Effects shown as scenes: named ones (not `*Solid*` and the like), each once, at most 12.
    public static func effectNames(_ info: Info) -> [String] {
        var seen = Set<String>()
        return Array(info.effects.filter { name in
            !name.isEmpty && !name.hasPrefix("*") && name.count <= 64 && seen.insert(name).inserted
        }.prefix(maximumEffects))
    }

    /// The panel as a light (power, brightness, white temperature, color) and its effects as scenes.
    public static func devices(_ info: Info, accountID: String, now: Date = Date()) -> [SmartDevice] {
        [light(info, accountID: accountID, now: now)] + effectNames(info).map { name in
            SmartDevice(id: SmartDeviceID(provider: .nanoleaf, accountID: accountID, nativeID: effectPrefix + name),
                        name: name, room: info.name, kind: .scene, capabilities: .activate,
                        state: SmartDeviceState(updatedAt: now))
        }
    }

    public static func light(_ info: Info, accountID: String, now: Date = Date()) -> SmartDevice {
        let mode: SmartColorMode? = switch info.colorMode {
        case "hs": .color
        case "ct": .temperature
        default: nil
        }
        let kelvinRange = info.kelvinRange
        let state = SmartDeviceState(isOn: info.isOn, brightness: info.isOn ? max(1, percent(info.brightness)) : nil,
                                     kelvin: info.ct.value > 0 ? info.ct.value : nil,
                                     kelvinMin: kelvinRange?.lowerBound, kelvinMax: kelvinRange?.upperBound,
                                     hs: SmartHS(hue: Double(info.hue.value), saturation: Double(info.saturation.value)),
                                     colorMode: mode, rawState: info.colorMode == "effect" ? info.selectedEffect : nil,
                                     updatedAt: now)
        return SmartDevice(id: SmartDeviceID(provider: .nanoleaf, accountID: accountID, nativeID: lightID), name: info.name,
                           kind: .light, capabilities: [.power, .brightness, .colorTemperature, .color], state: state,
                           symbol: SmartHomeProviderID.nanoleaf.symbol)
    }

    /// Brightness on 0–100 whatever range the panel reports.
    static func percent(_ range: Info.Range) -> Int {
        let low = range.min ?? 0, high = range.max ?? 100
        guard high > low else { return min(100, max(0, range.value)) }
        return Int((Double(range.value - low) / Double(high - low) * 100).rounded())
    }

    // MARK: Events

    /// One change in a `data:` line of the event stream: `{"events":[{"attr":2,"value":65}]}`.
    public struct Event: Equatable, Sendable {
        public enum Value: Equatable, Sendable { case bool(Bool), number(Int), text(String) }
        public var attribute: Int
        public var value: Value

        public init(attribute: Int, value: Value) {
            self.attribute = attribute
            self.value = value
        }
    }

    /// The changes in an event's data; empty when it is not one.
    public static func events(from data: String) -> [Event] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any],
              let list = object["events"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let attribute = int(item["attr"]) else { return nil }
            switch item["value"] {
            case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID(): return Event(attribute: attribute, value: .bool(number.boolValue))
            case let text as String: return Event(attribute: attribute, value: .text(text))
            case let other: return int(other).map { Event(attribute: attribute, value: .number($0)) }
            }
        }
    }

    /// `info` after the events of one SSE message of type `type` (the SSE `id:` field); unknown ones change nothing.
    /// State (1): 1 on, 2 brightness, 3 hue, 4 saturation, 5 color temperature, 6 color mode. Effects (3): 1 selected.
    public static func applying(_ events: [Event], type: Int, to info: Info) -> Info {
        var copy = info
        for event in events {
            switch (type, event.attribute, event.value) {
            case (1, 1, .bool(let on)): copy.isOn = on
            case (1, 1, .number(let on)): copy.isOn = on != 0
            case (1, 2, .number(let value)): copy.brightness.value = value
            case (1, 3, .number(let value)): copy.hue.value = value
            case (1, 4, .number(let value)): copy.saturation.value = value
            case (1, 5, .number(let value)): copy.ct.value = value
            case (1, 6, .text(let mode)): copy.colorMode = mode
            case (3, 1, .text(let name)):
                copy.selectedEffect = name
                copy.colorMode = "effect"
            default: break
            }
        }
        return copy
    }

    // MARK: Discovery

    /// A panel announced as `_nanoleafapi._tcp` (TXT `id`, `md`, `srcvers`), or nil when it is not one or not local.
    public static func candidate(from service: DiscoveredService) -> SmartHomeCandidate? {
        guard SmartHomeProviderID.nanoleaf.bonjourTypes.contains(service.type), service.isLocal, let host = service.host else {
            return nil
        }
        let txtID = service.txt["id"]?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        let accountID = txtID.isEmpty || txtID.count > 64 ? provisionalPrefix + SmartHomeNetwork.bareHost(host) : txtID
        let detail = [service.txt["md"], service.txt["srcvers"]].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
        return SmartHomeCandidate(provider: .nanoleaf, accountID: accountID, name: service.name, host: host,
                                  port: service.port ?? defaultPort, detail: detail.isEmpty ? nil : detail,
                                  pairing: .holdPowerButton(seconds: ButtonPairingWindow.nanoleaf.seconds))
    }

    /// A panel added by address; local hosts only.
    public static func candidate(host: String, port: Int? = nil) -> SmartHomeCandidate? {
        let bare = SmartHomeNetwork.bareHost(host)
        guard SmartHomeNetwork.isLocalNetworkHost(bare) else { return nil }
        return SmartHomeCandidate(provider: .nanoleaf, accountID: provisionalPrefix + bare, name: "Nanoleaf", host: bare,
                                  port: port ?? defaultPort, pairing: .holdPowerButton(seconds: ButtonPairingWindow.nanoleaf.seconds))
    }

    /// The account ID once paired: the TXT `id` when announced, otherwise the serial number the panel reports.
    public static func pairedAccountID(candidate: String, info: Info?) -> String {
        guard candidate.hasPrefix(provisionalPrefix), let serial = info?.serialNo?.trimmingCharacters(in: .whitespaces),
              !serial.isEmpty, serial.count <= 64 else { return candidate }
        return serial.lowercased()
    }
}

/// A button-press pairing: an attempt every `interval` seconds until `seconds` have passed.
public struct ButtonPairingWindow: Equatable, Sendable {
    public var seconds: Int
    public var interval: TimeInterval

    public static let nanoleaf = ButtonPairingWindow(seconds: 30, interval: 1)

    public init(seconds: Int, interval: TimeInterval) {
        self.seconds = seconds
        self.interval = interval
    }

    /// Whole seconds left after `elapsed`, or nil once the window has closed.
    public func remaining(after elapsed: TimeInterval) -> Int? {
        let left = Double(seconds) - max(0, elapsed)
        return left > 0 ? Int(left.rounded(.up)) : nil
    }
}

extension NanoleafAPI {
    /// The largest event the stream reader keeps; events are a few hundred bytes.
    public static let maximumEventBytes = 262_144
}
