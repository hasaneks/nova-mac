import Foundation

// Shelly devices on the local network, from their official local APIs (shelly-api-docs.shelly.cloud):
// Gen1 HTTP (`/shelly`, `/status`, `/settings`, `/relay/N`, `/light/N`, `/white/N`, `/roller/N`) and the Gen2+
// RPC API (Gen2, Gen3, Gen4: `POST /rpc`, WebSocket `/rpc`). Pure: discovery classification, the `/shelly` probe,
// request builders and action mapping live here; parsers in `ShellyAPI+Devices.swift`, authentication in
// `ShellyAPI+Digest.swift`, the WebSocket conversation in `ShellyAPI+Channel.swift`. Networking is NovaMac's.

/// What `GET /shelly` says about a device. Answered without authentication on every generation.
public struct ShellyDeviceInfo: Hashable, Sendable {
    /// Gen2+ device ID (`shellyplus1pm-441793d69718`); Gen1 has none and uses its MAC.
    public var id: String
    /// Twelve lowercase hex digits; the account ID.
    public var mac: String
    /// 1 for Gen1 (no `gen` field), otherwise the announced generation (2, 3, 4…).
    public var generation: Int
    /// Hardware model (`SNSW-001P16EU`, `SHSW-1`).
    public var model: String?
    /// Gen2+ application name (`Plus1PM`, `Plus2PM`, `PlusHT`).
    public var app: String?
    /// The name the user gave the device, when set.
    public var name: String?
    public var firmware: String?
    /// Requests need the device password: digest (Gen2+) or basic (Gen1) authentication.
    public var authEnabled: Bool

    public init(id: String, mac: String, generation: Int, model: String? = nil, app: String? = nil, name: String? = nil,
                firmware: String? = nil, authEnabled: Bool = false) {
        self.id = id
        self.mac = mac
        self.generation = generation
        self.model = model
        self.app = app
        self.name = name
        self.firmware = firmware
        self.authEnabled = authEnabled
    }

    /// Gen2 and later speak JSON-RPC (HTTP and WebSocket); Gen1 its own HTTP API.
    public var usesRPC: Bool { generation >= 2 }

    public var accountID: String { mac }

    /// The user's name for it, otherwise `Shelly <app or model>`.
    public var displayName: String {
        if let name, !name.isEmpty { return name }
        if let product = app ?? model, !product.isEmpty { return "Shelly " + product }
        return "Shelly"
    }

    /// Model and firmware for a row.
    public var detail: String? {
        let parts = [app ?? model, firmware].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// One channel of a device and the ID Nova stores for it: Gen2+ component keys (`switch:0`, `light:0`, `cover:0`,
/// `temperature:0`, `humidity:0`) and the matching Gen1 endpoints (`relay:0`, `light:0`, `white:0`, `roller:0`).
public struct ShellyComponent: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case `switch`, light, cover, temperature, humidity
        /// Gen1 endpoints; Gen1 sensors reuse `temperature` and `humidity`.
        case relay, white, roller

        var deviceKind: SmartDeviceKind {
            switch self {
            case .switch, .relay: .switch
            case .light, .white: .light
            case .cover, .roller: .cover
            case .temperature, .humidity: .sensor
            }
        }

        /// Settings list devices in this order.
        var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    }

    public var kind: Kind
    public var index: Int

    public init(_ kind: Kind, _ index: Int) {
        self.kind = kind
        self.index = index
    }

    /// Reads `<kind>:<index>`; nil for anything Nova does not drive or show.
    public init?(nativeID: String) {
        let parts = nativeID.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let kind = Kind(rawValue: String(parts[0])), let index = Int(parts[1]),
              (0...255).contains(index), String(index) == parts[1] else { return nil }
        self.init(kind, index)
    }

    public var nativeID: String { kind.rawValue + ":" + String(index) }

    public var isCover: Bool { kind == .cover || kind == .roller }
}

/// A Gen2+ RPC method call. Parameters are integers and booleans only.
public struct ShellyRPCCall: Equatable, Sendable {
    public enum Value: Equatable, Sendable {
        case int(Int)
        case bool(Bool)

        var json: Any {
            switch self {
            case .int(let value): value
            case .bool(let value): value
            }
        }
    }

    public var method: String
    public var params: [String: Value]

    public init(method: String, params: [String: Value] = [:]) {
        self.method = method
        self.params = params
    }

    /// The JSON-RPC frame `{"id","src","method","params","auth"}` with sorted keys.
    public func frame(id: Int, source: String? = nil, auth: ShellyRPCAuth? = nil) -> Data {
        var object: [String: Any] = ["id": id, "method": method]
        if !params.isEmpty { object["params"] = params.mapValues(\.json) }
        if let source { object["src"] = source }
        if let auth { object["auth"] = auth.jsonObject }
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    public static let getStatus = ShellyRPCCall(method: "Shelly.GetStatus")
    public static let getConfig = ShellyRPCCall(method: "Shelly.GetConfig")
}

/// A Gen1 HTTP call: `GET /<path>?<query>`.
public struct ShellyGen1Call: Equatable, Sendable {
    public var path: String
    public var query: [URLQueryItem]

    public init(path: String, query: [URLQueryItem] = []) {
        self.path = path
        self.query = query
    }

    public static let status = ShellyGen1Call(path: "status")
    public static let settings = ShellyGen1Call(path: "settings")
}

public enum ShellyAPI {
    /// The Gen1 username when the user typed none; Gen2+ always uses it.
    public static let username = "admin"
    public static let serviceTypes = Set(SmartHomeProviderID.shelly.bonjourTypes)

    // MARK: Discovery

    /// Gen2+ announce `_shelly._tcp` (TXT `gen`, `app`, `ver`) and `_http._tcp`; Gen1 only `_http._tcp`. Either way
    /// the instance name is `shelly<model>-<mac>`; anything else on `_http._tcp` is not a Shelly. Older Gen1
    /// firmware names carry only the last six MAC digits; pairing replaces them with the full MAC from `/shelly`.
    public static func candidate(from service: DiscoveredService) -> SmartHomeCandidate? {
        guard serviceTypes.contains(service.type) else { return nil }
        let instance = service.name.trimmingCharacters(in: .whitespaces).lowercased()
        guard instance.hasPrefix("shelly"), let dash = instance.lastIndex(of: "-") else { return nil }
        let suffix = String(instance[instance.index(after: dash)...])
        let model = String(instance[..<dash])
        guard [6, 12].contains(suffix.count), suffix.allSatisfy(\.isHexDigit), model.count > "shelly".count else { return nil }
        let host = service.host ?? instance + ".local"
        guard SmartHomeNetwork.isLocalNetworkHost(host) else { return nil }
        let app = service.txt["app"].flatMap { $0.isEmpty ? nil : $0 }
        let detail = [app ?? model, service.txt["ver"]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return SmartHomeCandidate(provider: .shelly, accountID: suffix, name: service.name, host: SmartHomeNetwork.bareHost(host),
                                  port: service.port, detail: detail.isEmpty ? nil : detail, pairing: .password(optional: true))
    }

    /// A candidate for an address the user typed, from its `/shelly` answer.
    public static func candidate(host: String, port: Int?, info: ShellyDeviceInfo) -> SmartHomeCandidate? {
        let host = SmartHomeNetwork.bareHost(host)
        guard SmartHomeNetwork.isLocalNetworkHost(host) else { return nil }
        return SmartHomeCandidate(provider: .shelly, accountID: info.accountID, name: info.displayName, host: host, port: port,
                                  detail: info.detail, pairing: .password(optional: !info.authEnabled))
    }

    // MARK: Probe

    /// Parses `GET /shelly`. Gen2+ say `gen`, `id`, `mac`, `app`, `ver`, `auth_en`; Gen1 `type`, `mac`, `auth`, `fw`.
    public static func info(_ data: Data) throws -> ShellyDeviceInfo {
        guard case .object(let object)? = try? JSONDecoder().decode(JSONValue.self, from: data),
              let mac = normalizedMAC(object["mac"]?.stringValue) else { throw SmartHomeFailure.invalidResponse }
        if let generation = object["gen"]?.intValue, generation >= 2 {
            return ShellyDeviceInfo(id: object["id"]?.stringValue?.lowercased() ?? mac, mac: mac, generation: generation,
                                    model: object["model"]?.stringValue, app: object["app"]?.stringValue,
                                    name: object["name"]?.stringValue.flatMap(nonEmpty),
                                    firmware: object["ver"]?.stringValue ?? object["fw_id"]?.stringValue,
                                    authEnabled: object["auth_en"]?.boolValue ?? false)
        }
        guard object["type"]?.stringValue != nil else { throw SmartHomeFailure.invalidResponse }
        return ShellyDeviceInfo(id: mac, mac: mac, generation: 1, model: object["type"]?.stringValue,
                                name: object["name"]?.stringValue.flatMap(nonEmpty),
                                firmware: object["fw"]?.stringValue.map(gen1Version), authEnabled: object["auth"]?.boolValue ?? false)
    }

    /// `20230913-112003/v1.14.0-gcb84623` → `1.14.0`.
    static func gen1Version(_ firmware: String) -> String {
        guard let slash = firmware.lastIndex(of: "/") else { return firmware }
        var version = firmware[firmware.index(after: slash)...]
        if version.hasPrefix("v") { version = version.dropFirst() }
        if let dash = version.firstIndex(of: "-") { version = version[..<dash] }
        return version.isEmpty ? firmware : String(version)
    }

    static func normalizedMAC(_ text: String?) -> String? {
        guard let text else { return nil }
        let hex = text.lowercased().filter { $0 != ":" && $0 != "-" }
        return hex.count == 12 && hex.allSatisfy(\.isHexDigit) ? hex : nil
    }

    static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: Requests

    public static func infoRequest(base: URL) -> URLRequest { request(base.appending(path: "shelly")) }

    /// `POST /rpc` with the JSON-RPC frame; the digest header (if any) is added by the caller.
    public static func rpcRequest(base: URL, call: ShellyRPCCall, id: Int = 1) -> URLRequest {
        var request = request(base.appending(path: "rpc"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = call.frame(id: id)
        return request
    }

    public static func gen1Request(base: URL, call: ShellyGen1Call) -> URLRequest? {
        guard var components = URLComponents(url: base.appending(path: call.path), resolvingAgainstBaseURL: false) else { return nil }
        if !call.query.isEmpty { components.queryItems = call.query }
        return components.url.map(request)
    }

    /// `ws://host[:port]/rpc` (or `wss`), for notifications.
    public static func webSocketURL(base: URL) -> URL? {
        guard var components = URLComponents(url: base.appending(path: "rpc"), resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        return components.url
    }

    /// Path and query, as digest authentication signs them.
    public static func digestURI(of url: URL?) -> String {
        guard let url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "/" }
        let path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        return components.percentEncodedQuery.map { path + "?" + $0 } ?? path
    }

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    // MARK: Actions

    /// The Gen2+ RPC call for `action`; nil when the component cannot take it. A cover toggle has no RPC
    /// method: resolve it with `coverAction(forToggleOn:)` first.
    public static func rpcCall(for action: SmartAction, on component: ShellyComponent) -> ShellyRPCCall? {
        let id = ShellyRPCCall.Value.int(component.index)
        switch (component.kind, action.clamped) {
        case (.switch, .toggle): return ShellyRPCCall(method: "Switch.Toggle", params: ["id": id])
        case (.switch, .turnOn), (.switch, .turnOff):
            return ShellyRPCCall(method: "Switch.Set", params: ["id": id, "on": .bool(action == .turnOn)])
        case (.light, .toggle): return ShellyRPCCall(method: "Light.Toggle", params: ["id": id])
        case (.light, .turnOn), (.light, .turnOff):
            return ShellyRPCCall(method: "Light.Set", params: ["id": id, "on": .bool(action == .turnOn)])
        case (.light, .brightness(let percent)):
            return percent == 0
                ? ShellyRPCCall(method: "Light.Set", params: ["id": id, "on": .bool(false)])
                : ShellyRPCCall(method: "Light.Set", params: ["id": id, "on": .bool(true), "brightness": .int(percent)])
        case (.cover, .open): return ShellyRPCCall(method: "Cover.Open", params: ["id": id])
        case (.cover, .close): return ShellyRPCCall(method: "Cover.Close", params: ["id": id])
        case (.cover, .stop): return ShellyRPCCall(method: "Cover.Stop", params: ["id": id])
        case (.cover, .position(let percent)): return ShellyRPCCall(method: "Cover.GoToPosition", params: ["id": id, "pos": .int(percent)])
        default: return nil
        }
    }

    /// The Gen1 HTTP call for `action`; nil when the endpoint cannot take it. Cover toggles as for `rpcCall`.
    public static func gen1Call(for action: SmartAction, on component: ShellyComponent) -> ShellyGen1Call? {
        let path = component.kind.rawValue + "/" + String(component.index)
        func turn(_ value: String, _ extra: [URLQueryItem] = []) -> ShellyGen1Call {
            ShellyGen1Call(path: path, query: [URLQueryItem(name: "turn", value: value)] + extra)
        }
        switch (component.kind, action.clamped) {
        case (.relay, .toggle), (.light, .toggle), (.white, .toggle): return turn("toggle")
        case (.relay, .turnOn), (.light, .turnOn), (.white, .turnOn): return turn("on")
        case (.relay, .turnOff), (.light, .turnOff), (.white, .turnOff): return turn("off")
        case (.light, .brightness(let percent)), (.white, .brightness(let percent)):
            return percent == 0 ? turn("off") : turn("on", [URLQueryItem(name: "brightness", value: String(percent))])
        case (.roller, .open): return ShellyGen1Call(path: path, query: [URLQueryItem(name: "go", value: "open")])
        case (.roller, .close): return ShellyGen1Call(path: path, query: [URLQueryItem(name: "go", value: "close")])
        case (.roller, .stop): return ShellyGen1Call(path: path, query: [URLQueryItem(name: "go", value: "stop")])
        case (.roller, .position(let percent)):
            return ShellyGen1Call(path: path, query: [URLQueryItem(name: "go", value: "to_pos"),
                                                      URLQueryItem(name: "roller_pos", value: String(percent))])
        default: return nil
        }
    }

    /// Shelly covers have no toggle: a moving cover stops, an open (or part-open) one closes, a closed one opens.
    public static func coverAction(forToggleOn device: SmartDevice) -> SmartAction {
        switch device.state.cover {
        case .opening?, .closing?: .stop
        case .closed?: .open
        case .open?: .close
        case nil: (device.state.position ?? 0) > 0 ? .close : .open
        }
    }

    /// A favorite the device did not report, shown as unavailable with its channel's kind.
    public static func placeholder(for id: SmartDeviceID) -> SmartDevice {
        let kind = ShellyComponent(nativeID: id.nativeID)?.kind.deviceKind ?? .sensor
        return SmartDevice(id: id, name: id.nativeID, kind: kind, state: SmartDeviceState(reachable: false))
    }
}

/// The device password as kept in the Keychain: Gen1 lets the user pick a username, so both are stored together
/// as one JSON value. A bare password (typed in settings) reads as the `admin` user's.
public struct ShellyCredential: Equatable, Sendable, Codable, CustomStringConvertible, CustomDebugStringConvertible {
    public var username: String
    public var password: String

    public init(username: String? = nil, password: String) {
        let user = username?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.username = user.isEmpty ? ShellyAPI.username : user
        self.password = password
    }

    private enum CodingKeys: String, CodingKey { case username = "u", password = "p" }

    /// Reads what `stored` wrote, or takes the text as a password.
    public init(stored: String) {
        if stored.hasPrefix("{"), let data = stored.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(ShellyCredential.self, from: data), !decoded.password.isEmpty {
            self.init(username: decoded.username, password: decoded.password)
        } else {
            self.init(password: stored)
        }
    }

    /// One line of JSON (control characters escaped), as the Keychain item stores it.
    public var stored: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    public var description: String { "ShellyCredential(redacted)" }
    public var debugDescription: String { description }
}

// MARK: - JSON access

extension JSONValue {
    var objectValue: [String: JSONValue]? {
        if case .object(let object) = self { return object }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let items) = self { return items }
        return nil
    }

    var stringValue: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var doubleValue: Double? {
        switch self {
        case .integer(let value): Double(value)
        case .number(let value): value.isFinite ? value : nil
        default: nil
        }
    }

    var intValue: Int? {
        switch self {
        case .integer(let value): Int(exactly: value)
        case .number(let value): value.isFinite && value.rounded() == value ? Int(exactly: value) : nil
        default: nil
        }
    }

    subscript(key: String) -> JSONValue? { objectValue?[key] }

    /// `other` laid over this value: objects merge key by key (recursively), anything else is replaced.
    func merging(_ other: JSONValue) -> JSONValue {
        guard case .object(var base) = self, case .object(let patch) = other else { return other }
        for (key, value) in patch { base[key] = base[key].map { $0.merging(value) } ?? value }
        return .object(base)
    }
}
