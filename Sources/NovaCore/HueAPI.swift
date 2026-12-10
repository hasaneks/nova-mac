import Foundation

// Philips Hue bridges through the local CLIP API v2: request builders, lenient parsers, pairing, color math and
// the resource model that turns lights and scenes into `SmartDevice`s. Pure, so all of it is tested; the network
// side is `HueProvider` in NovaMac. The application key only ever goes into the `hue-application-key` header,
// never into a URL, a description or an error.

public enum HueAPI {
    /// `devicetype` sent when pairing: `<app>#<device>`.
    public static let deviceType = "nova#mac"
    public static let keyHeader = "hue-application-key"
    /// Seconds a pairing keeps asking for the link button, one request each.
    public static let pairingSeconds = 30
    /// The resource types a full read collects, in order.
    public static let catalogTypes = ["light", "device", "room", "zone", "scene", "zigbee_connectivity"]
    static let resourceTypes: Set<String> = ["light", "device", "room", "zone", "scene", "zigbee_connectivity",
                                             "grouped_light", "bridge"]

    // MARK: Validation

    /// A bridge ID: 16 hex digits (`001788fffe23a1b2`). Returned lowercased; nil otherwise.
    public static func bridgeID(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespaces).lowercased(), text.count == 16,
              text.allSatisfy(\.isHexDigit) else { return nil }
        return text
    }

    /// An application key as the bridge hands out: 20–128 letters, digits, `-` or `_`.
    public static func isValidApplicationKey(_ key: String) -> Bool {
        (20...128).contains(key.count) && key.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_")
        }
    }

    /// A CLIP v2 resource ID: a UUID. Keeps paths built from IDs (which come from the network) to one segment.
    public static func isValidResourceID(_ id: String) -> Bool { UUID(uuidString: id) != nil }

    // MARK: Requests

    /// The bridge's address as `https://host[:port]`; nil for anything else (Hue answers only over TLS).
    public static func baseURL(host: String, port: Int? = nil) -> URL? {
        let bare = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        guard !bare.isEmpty, !bare.contains("/"), !bare.contains("@"), !bare.contains("?"), !bare.contains("#") else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.percentEncodedHost = bare.contains(":") ? "[\(bare)]" : bare
        components.port = port.flatMap { $0 == 443 || !(1...65_535).contains($0) ? nil : $0 }
        return components.url
    }

    private static func url(_ base: URL, _ path: String) -> URL? {
        guard base.scheme?.lowercased() == "https", base.host(percentEncoded: false)?.isEmpty == false else { return nil }
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.percentEncodedPath = path
        components?.query = nil
        components?.fragment = nil
        components?.user = nil
        components?.password = nil
        return components?.url
    }

    private static func request(_ url: URL?, method: String = "GET", key: String?, body: Data? = nil) -> URLRequest? {
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key {
            guard isValidApplicationKey(key) else { return nil }
            request.setValue(key, forHTTPHeaderField: keyHeader)
        }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// `GET /api/0/config`: the bridge's public description, no key needed (manual address probe).
    public static func configRequest(base: URL) -> URLRequest? { request(url(base, "/api/0/config"), key: nil) }

    /// `POST /api` asking for an application key; answers 101 until the link button is pressed.
    public static func pairingRequest(base: URL) -> URLRequest? {
        let body = try? JSONSerialization.data(withJSONObject: ["devicetype": deviceType, "generateclientkey": true],
                                               options: [.sortedKeys])
        return request(url(base, "/api"), method: "POST", key: nil, body: body)
    }

    /// `GET /clip/v2/resource/<type>[/<id>]`.
    public static func resourceRequest(base: URL, type: String, id: String? = nil, key: String) -> URLRequest? {
        guard resourceTypes.contains(type) else { return nil }
        var path = "/clip/v2/resource/" + type
        if let id {
            guard isValidResourceID(id) else { return nil }
            path += "/" + id.lowercased()
        }
        return request(url(base, path), key: key)
    }

    /// `PUT /clip/v2/resource/<light|scene>/<id>` with a command body.
    public static func commandRequest(base: URL, _ command: HueCommand, key: String) -> URLRequest? {
        guard isValidResourceID(command.id) else { return nil }
        return request(url(base, "/clip/v2/resource/\(command.type.rawValue)/\(command.id.lowercased())"), method: "PUT",
                       key: key, body: command.body)
    }

    /// `GET /eventstream/clip/v2`, the bridge's SSE channel.
    public static func eventStreamRequest(base: URL, key: String) -> URLRequest? {
        guard var request = request(url(base, "/eventstream/clip/v2"), key: key) else { return nil }
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        return request
    }

    // MARK: Responses

    /// The resources in a CLIP v2 answer (`{"errors":[…],"data":[…]}`). Items that are not resources are skipped;
    /// an answer with errors and no data, or that is not an envelope, is `invalidResponse`.
    public static func resources(from data: Data) throws -> [HueResource] {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else { throw SmartHomeFailure.invalidResponse }
        if envelope.data == nil, !(envelope.errors ?? []).isEmpty { throw SmartHomeFailure.invalidResponse }
        return (envelope.data ?? []).compactMap(\.value)
    }

    /// Whether a command answer reports success: data with the touched resource, or no errors.
    public static func commandSucceeded(_ data: Data) -> Bool {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else { return false }
        return !(envelope.data ?? []).isEmpty || (envelope.errors ?? []).isEmpty
    }

    struct Envelope: Decodable {
        var data: [Lenient<HueResource>]?
        var errors: [ErrorItem]?

        struct ErrorItem: Decodable { var description: String? }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            guard values.contains(.data) || values.contains(.errors) else {
                throw DecodingError.dataCorruptedError(forKey: .data, in: values, debugDescription: "Not an envelope")
            }
            data = try? values.decodeIfPresent([Lenient<HueResource>].self, forKey: .data)
            errors = try? values.decodeIfPresent([ErrorItem].self, forKey: .errors)
        }

        private enum CodingKeys: String, CodingKey { case data, errors }
    }
}

/// A value decoded when it can be; nil otherwise, so one odd item does not drop its list.
struct Lenient<Value: Decodable>: Decodable {
    var value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

// MARK: Bridge description and pairing

/// What `GET /api/0/config` says about a bridge.
public struct HueBridgeConfig: Equatable, Sendable {
    /// Lowercased 16-digit bridge ID.
    public var bridgeID: String
    public var name: String?
    public var modelID: String?
    public var softwareVersion: String?
    public var apiVersion: String?

    public init(bridgeID: String, name: String? = nil, modelID: String? = nil, softwareVersion: String? = nil, apiVersion: String? = nil) {
        self.bridgeID = bridgeID
        self.name = name
        self.modelID = modelID
        self.softwareVersion = softwareVersion
        self.apiVersion = apiVersion
    }

    /// nil unless the answer carries a valid bridge ID.
    public init?(data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = HueAPI.bridgeID(object["bridgeid"] as? String) else { return nil }
        func text(_ key: String) -> String? {
            (object[key] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(128)) }
        }
        self.init(bridgeID: id, name: text("name"), modelID: text("modelid"), softwareVersion: text("swversion"),
                  apiVersion: text("apiversion"))
    }

    /// The candidate a manually entered address becomes once the bridge described itself.
    public func candidate(host: String, port: Int? = nil) -> SmartHomeCandidate {
        SmartHomeCandidate(provider: .hue, accountID: bridgeID, name: name ?? "Hue Bridge", host: host,
                           port: port == 443 ? nil : port, usesTLS: true, detail: modelID,
                           pairing: .linkButton(seconds: HueAPI.pairingSeconds))
    }
}

/// The answer to a pairing request.
public enum HuePairingResult: Equatable, Sendable, CustomStringConvertible {
    /// The application key (the bridge's `username`). The client key is not kept.
    case success(applicationKey: String)
    /// Error 101: the link button has not been pressed yet.
    case linkButtonNotPressed
    /// Another bridge error type.
    case failure(type: Int)
    case invalid

    public init(data: Data) {
        guard let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], let first = items.first else {
            self = .invalid
            return
        }
        if let success = first["success"] as? [String: Any] {
            guard let key = success["username"] as? String, HueAPI.isValidApplicationKey(key) else { self = .invalid; return }
            self = .success(applicationKey: key)
        } else if let error = first["error"] as? [String: Any], let type = (error["type"] as? NSNumber)?.intValue {
            self = type == 101 ? .linkButtonNotPressed : .failure(type: type)
        } else {
            self = .invalid
        }
    }

    /// Never prints the key.
    public var description: String {
        switch self {
        case .success: "success(redacted)"
        case .linkButtonNotPressed: "linkButtonNotPressed"
        case .failure(let type): "failure(\(type))"
        case .invalid: "invalid"
        }
    }
}

extension DiscoveredService {
    /// The Hue bridge announced by this `_hue._tcp` service: its TXT `bridgeid` keys the account.
    public var hueCandidate: SmartHomeCandidate? {
        guard type == "_hue._tcp", let id = HueAPI.bridgeID(txt["bridgeid"]), let host, !host.isEmpty else { return nil }
        let model = txt["modelid"].flatMap { $0.isEmpty ? nil : String($0.prefix(32)) }
        let shown = name.trimmingCharacters(in: .whitespaces)
        return SmartHomeCandidate(provider: .hue, accountID: id, name: shown.isEmpty ? "Hue Bridge" : String(shown.prefix(64)),
                                  host: host, port: port == 443 ? nil : port, usesTLS: true, detail: model,
                                  pairing: .linkButton(seconds: HueAPI.pairingSeconds))
    }
}

// MARK: TLS

/// How Nova trusts a bridge it reaches by IP (no host name to check): the leaf certificate's common name must
/// be the bridge ID, and once paired its SHA-256 must equal the fingerprint recorded while pairing.
public enum HueTrustPolicy {
    /// Lowercase hex of a fingerprint, or nil when it is not 32 bytes of hex.
    public static func normalizedFingerprint(_ text: String?) -> String? {
        guard let text = text?.lowercased().replacingOccurrences(of: ":", with: ""), text.count == 64,
              text.allSatisfy(\.isHexDigit) else { return nil }
        return text
    }

    /// `commonName` names `bridgeID`, and the leaf matches `pin` when one is recorded.
    public static func accepts(commonName: String?, fingerprint: String, bridgeID: String, pin: String?) -> Bool {
        guard let commonName, let expected = HueAPI.bridgeID(bridgeID), HueAPI.bridgeID(commonName) == expected else { return false }
        guard let pin else { return true }
        guard let pinned = normalizedFingerprint(pin), let actual = normalizedFingerprint(fingerprint) else { return false }
        return pinned == actual
    }
}

// MARK: Rate limit

/// A token bucket: `capacity` sends at once, refilled at `rate` per second. `reserve` takes a token and says how
/// long to wait before sending; a penalty (after a 429) holds every send until it ends.
public struct HueRateLimit: Sendable {
    public let capacity: Double
    public let rate: Double
    private var tokens: Double
    private var stamp: Date?
    private var blockedUntil: Date?

    public init(capacity: Double, rate: Double) {
        self.capacity = max(1, capacity)
        self.rate = max(0.01, rate)
        tokens = self.capacity
    }

    /// Bridge guidance: about 10 light commands per second.
    public static func lights() -> HueRateLimit { HueRateLimit(capacity: 10, rate: 10) }
    /// About one group or scene command per second.
    public static func groups() -> HueRateLimit { HueRateLimit(capacity: 1, rate: 1) }

    /// Seconds to wait before this send may go; the token is taken either way.
    public mutating func reserve(now: Date = Date()) -> TimeInterval {
        if let last = stamp { tokens = min(capacity, tokens + max(0, now.timeIntervalSince(last)) * rate) }
        stamp = now
        tokens -= 1
        let refill = tokens >= 0 ? 0 : -tokens / rate
        let penalty = blockedUntil.map { max(0, $0.timeIntervalSince(now)) } ?? 0
        return max(refill, penalty)
    }

    /// Gives a reserved token back (the send was dropped).
    public mutating func release() { tokens = min(capacity, tokens + 1) }

    /// Holds sends for `seconds` after the bridge said too many.
    public mutating func backOff(_ seconds: TimeInterval = 1, now: Date = Date()) {
        blockedUntil = now.addingTimeInterval(seconds)
        tokens = min(tokens, 0)
        stamp = now
    }
}

// MARK: Commands

/// One `PUT` to a light or scene.
public struct HueCommand: Equatable, Sendable {
    public enum ResourceType: String, Sendable { case light, scene }

    public var type: ResourceType
    public var id: String
    public var body: Data

    /// Mirek the bridge accepts; a light's own schema may be narrower, the bridge clamps to it.
    public static let mirekRange = 153...500

    /// The command for `action` on resource `id`; `isOn` is the light's current power (needed for a toggle).
    /// nil when Hue has no such command.
    public init?(_ action: SmartAction, id: String, isOn: Bool? = nil, gamut: HueGamut? = nil) {
        guard HueAPI.isValidResourceID(id) else { return nil }
        var object: [String: Any]
        var type = ResourceType.light
        switch action.clamped {
        case .toggle:
            guard let isOn else { return nil }
            object = ["on": ["on": !isOn]]
        case .turnOn: object = ["on": ["on": true]]
        case .turnOff: object = ["on": ["on": false]]
        case .brightness(let percent):
            object = percent > 0 ? ["on": ["on": true], "dimming": ["brightness": percent]] : ["on": ["on": false]]
        case .kelvin(let kelvin):
            object = ["on": ["on": true], "color_temperature": ["mirek": HueColor.mirek(kelvin: kelvin)]]
        case .color(let hue, let saturation):
            let xy = HueColor.xy(SmartHS(hue: Double(hue), saturation: Double(saturation)), gamut: gamut ?? .c)
            object = ["on": ["on": true], "color": ["xy": ["x": xy.rounded.x, "y": xy.rounded.y]]]
        case .activate:
            type = .scene
            object = ["recall": ["action": "active"]]
        case .position, .speed, .preset, .stop, .open, .close:
            return nil
        }
        guard let body = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
        self.type = type
        self.id = id
        self.body = body
    }
}

// MARK: Color

/// CIE 1931 chromaticity.
public struct HueXY: Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }

    /// Four decimals, as the bridge reports.
    public var rounded: HueXY { HueXY(x: (x * 10_000).rounded() / 10_000, y: (y * 10_000).rounded() / 10_000) }
}

/// The color triangle a light can show.
public struct HueGamut: Hashable, Codable, Sendable {
    public var red: HueXY
    public var green: HueXY
    public var blue: HueXY
    public init(red: HueXY, green: HueXY, blue: HueXY) { self.red = red; self.green = green; self.blue = blue }

    public static let a = HueGamut(red: HueXY(x: 0.704, y: 0.296), green: HueXY(x: 0.2151, y: 0.7106), blue: HueXY(x: 0.138, y: 0.08))
    public static let b = HueGamut(red: HueXY(x: 0.675, y: 0.322), green: HueXY(x: 0.409, y: 0.518), blue: HueXY(x: 0.167, y: 0.04))
    public static let c = HueGamut(red: HueXY(x: 0.6915, y: 0.3083), green: HueXY(x: 0.17, y: 0.7), blue: HueXY(x: 0.1532, y: 0.0475))

    public static func named(_ type: String?) -> HueGamut? {
        switch type?.uppercased() {
        case "A": .a
        case "B": .b
        case "C": .c
        default: nil
        }
    }

    public func contains(_ point: HueXY) -> Bool {
        func cross(_ a: HueXY, _ b: HueXY, _ p: HueXY) -> Double { (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) }
        let d1 = cross(red, green, point), d2 = cross(green, blue, point), d3 = cross(blue, red, point)
        let negative = d1 < -1e-9 || d2 < -1e-9 || d3 < -1e-9
        let positive = d1 > 1e-9 || d2 > 1e-9 || d3 > 1e-9
        return !(negative && positive)
    }

    /// The point itself when inside, otherwise the nearest point on the triangle's edges.
    public func clamp(_ point: HueXY) -> HueXY {
        guard !contains(point) else { return point }
        func nearest(_ a: HueXY, _ b: HueXY) -> HueXY {
            let dx = b.x - a.x, dy = b.y - a.y
            let length = dx * dx + dy * dy
            guard length > 0 else { return a }
            let t = min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length))
            return HueXY(x: a.x + t * dx, y: a.y + t * dy)
        }
        func distance(_ p: HueXY) -> Double { (p.x - point.x) * (p.x - point.x) + (p.y - point.y) * (p.y - point.y) }
        return [nearest(red, green), nearest(green, blue), nearest(blue, red)].min { distance($0) < distance($1) }!
    }
}

/// Conversions between Nova's hue/saturation and Hue's xy and mirek. Colors go through the standard sRGB (D65)
/// primaries, so the chromaticity sent is the one the picker shows and a color read back lands where it was set
/// (Philips' wider matrix pushes saturated picks onto the gamut corners, where several hues collapse into one).
/// The point is then clamped into the light's gamut; points beyond sRGB read back as full saturation.
public enum HueColor {
    /// Kelvin for a mirek value; nil for zero or negative.
    public static func kelvin(mirek: Int) -> Int? { mirek > 0 ? Int((1_000_000 / Double(mirek)).rounded()) : nil }

    /// Mirek for a kelvin value, within what bridges accept.
    public static func mirek(kelvin: Int) -> Int {
        let value = Int((1_000_000 / Double(max(1, kelvin))).rounded())
        return min(HueCommand.mirekRange.upperBound, max(HueCommand.mirekRange.lowerBound, value))
    }

    /// The xy point of a full-brightness hue/saturation, inside `gamut`.
    public static func xy(_ hs: SmartHS, gamut: HueGamut = .c) -> HueXY {
        let rgb = SmartLightColor.rgb(hs)
        func linear(_ v: Double) -> Double { v > 0.04045 ? pow((v + 0.055) / 1.055, 2.4) : v / 12.92 }
        let r = linear(rgb.red), g = linear(rgb.green), b = linear(rgb.blue)
        let x = r * 0.4124564 + g * 0.3575761 + b * 0.1804375
        let y = r * 0.2126729 + g * 0.7151522 + b * 0.0721750
        let z = r * 0.0193339 + g * 0.1191920 + b * 0.9503041
        let sum = x + y + z
        guard sum > 0 else { return gamut.clamp(HueXY(x: 0.3227, y: 0.329)) }
        return gamut.clamp(HueXY(x: x / sum, y: y / sum))
    }

    /// The hue/saturation of an xy point (clamped into `gamut` first); nil for a point that is not a color.
    public static func hs(_ point: HueXY, gamut: HueGamut? = nil) -> SmartHS? {
        guard point.x.isFinite, point.y.isFinite, point.y > 0, point.x >= 0, point.x <= 1, point.y <= 1 else { return nil }
        let xy = gamut?.clamp(point) ?? point
        let Y = 1.0
        let X = Y / xy.y * xy.x
        let Z = Y / xy.y * (1 - xy.x - xy.y)
        var r = X * 3.2404542 - Y * 1.5371385 - Z * 0.4985314
        var g = -X * 0.9692660 + Y * 1.8760108 + Z * 0.0415560
        var b = X * 0.0556434 - Y * 0.2040259 + Z * 1.0572252
        r = max(0, r); g = max(0, g); b = max(0, b)
        let peak = max(r, g, b)
        guard peak > 0 else { return nil }
        func gamma(_ v: Double) -> Double { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        r = gamma(r / peak); g = gamma(g / peak); b = gamma(b / peak)
        let high = max(r, g, b), low = min(r, g, b), delta = high - low
        let saturation = high > 0 ? delta / high * 100 : 0
        var hue = 0.0
        if delta > 0 {
            if high == r { hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
            else if high == g { hue = 60 * ((b - r) / delta + 2) }
            else { hue = 60 * ((r - g) / delta + 4) }
        }
        return SmartHS(hue: hue, saturation: saturation)
    }
}
