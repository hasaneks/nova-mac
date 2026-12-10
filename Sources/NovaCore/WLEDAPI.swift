import Foundation

// WLED over its JSON API (`/json/info`, `/json/state`) and its WebSocket (`/ws`), no auth. One WLED instance is
// one light; segments, effects and palettes are left alone in v1 (only power, brightness and the main color).
// Pure: request builders, parsers, RGB ↔ hue/saturation and the `SmartDevice` mapping. The network lives in
// NovaMac's `WLEDProvider`.

public enum WLEDAPI {
    public static let serviceType = "_wled._tcp"
    public static let defaultPort = 80
    /// The one device a connection shows.
    public static let nativeID = "main"
    /// Largest WebSocket message read; a full `{"state","info"}` is a few kilobytes.
    public static let maximumMessageBytes = 262_144

    // MARK: Requests

    public static func infoRequest(base: URL) -> URLRequest { request(base.appending(path: "json/info"), method: "GET") }

    public static func stateRequest(base: URL) -> URLRequest { request(base.appending(path: "json/state"), method: "GET") }

    /// `POST /json/state` with `command`.
    public static func updateRequest(base: URL, command: WLEDCommand) -> URLRequest? {
        guard let body = try? command.body() else { return nil }
        var request = request(base.appending(path: "json/state"), method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    /// `ws://host[:port]/ws` (or `wss` for an https base); nil for anything but http(s).
    public static func webSocketURL(base: URL) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        switch components.scheme?.lowercased() {
        case "http": components.scheme = "ws"
        case "https": components.scheme = "wss"
        default: return nil
        }
        components.path = "/ws"
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        return components.url
    }

    private static func request(_ url: URL, method: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    // MARK: Discovery

    /// A resolved `_wled._tcp` service on the local network, keyed by its announced MAC (TXT `mac`), which
    /// `/json/info` confirms when pairing.
    public static func candidate(from service: DiscoveredService) -> SmartHomeCandidate? {
        guard service.type == serviceType, let host = service.host, service.isLocal else { return nil }
        let bare = SmartHomeNetwork.bareHost(host)
        let mac = service.txt["mac"].map(normalizedMAC) ?? ""
        return SmartHomeCandidate(provider: .wled, accountID: WLEDID.isValid(mac) ? mac : bare, name: service.name, host: host,
                                  port: service.port ?? defaultPort, pairing: .none)
    }

    /// The paired connection: keyed by the MAC from `/json/info`, named as the device names itself.
    public static func account(for candidate: SmartHomeCandidate, info: WLEDInfo, addedAt: Date = Date()) -> SmartHomeAccount? {
        guard let mac = info.accountID else { return nil }
        return SmartHomeAccount(provider: .wled, accountID: mac, displayName: info.displayName ?? candidate.name,
                                host: candidate.host, port: candidate.port, addedAt: addedAt)
    }

    /// Lowercase hex digits only: `A4:CF:12:FD:AE:BC` → `a4cf12fdaebc`.
    public static func normalizedMAC(_ text: String) -> String {
        String(text.lowercased().filter(\.isHexDigit).prefix(32))
    }

    // MARK: Values

    /// Percent 1–100 to WLED's 1–255.
    public static func bri(percent: Int) -> Int {
        let clamped = min(100, max(1, percent))
        return min(255, max(1, Int((Double(clamped) * 255 / 100).rounded())))
    }

    /// WLED's 0–255 to percent 1–100 (0 reads as 1: the light is lit but at its dimmest).
    public static func percent(bri: Int) -> Int {
        min(100, max(1, Int((Double(min(255, max(0, bri))) * 100 / 255).rounded())))
    }
}

/// A color as WLED carries it: channels 0–255, the white channel only on RGBW strips.
public struct WLEDColor: Hashable, Sendable {
    public var red: Int, green: Int, blue: Int
    public var white: Int

    public init(red: Int, green: Int, blue: Int, white: Int = 0) {
        func byte(_ value: Int) -> Int { min(255, max(0, value)) }
        self.red = byte(red); self.green = byte(green); self.blue = byte(blue); self.white = byte(white)
    }

    /// `[r,g,b]` or `[r,g,b,w]`; nil for anything shorter or not numeric. Hex strings (`"FF0000"`) are read too.
    public init?(json: Any?) {
        if let hex = json as? String {
            let digits = hex.filter(\.isHexDigit)
            guard digits.count == 6 || digits.count == 8, let value = UInt32(digits, radix: 16) else { return nil }
            let rgb = digits.count == 8 ? value >> 8 : value
            self.init(red: Int(rgb >> 16 & 0xFF), green: Int(rgb >> 8 & 0xFF), blue: Int(rgb & 0xFF),
                      white: digits.count == 8 ? Int(value & 0xFF) : 0)
            return
        }
        guard let array = json as? [Any], array.count >= 3 else { return nil }
        let values = array.prefix(4).map(WLEDNumber.int)
        guard let red = values[0], let green = values[1], let blue = values[2] else { return nil }
        self.init(red: red, green: green, blue: blue, white: values.count > 3 ? values[3] ?? 0 : 0)
    }

    /// Hue and saturation of the color the strip gives off (white mixed into every channel); black and white
    /// read as saturation 0.
    public var hs: SmartHS {
        let r = Double(min(255, red + white)) / 255, g = Double(min(255, green + white)) / 255, b = Double(min(255, blue + white)) / 255
        let high = max(r, g, b), low = min(r, g, b), delta = high - low
        guard high > 0, delta > 0 else { return SmartHS(hue: 0, saturation: 0) }
        var hue: Double
        if high == r { hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
        else if high == g { hue = 60 * ((b - r) / delta + 2) }
        else { hue = 60 * ((r - g) / delta + 4) }
        if hue < 0 { hue += 360 }
        return SmartHS(hue: hue, saturation: delta / high * 100)
    }

    /// The color at full value for `hs`; the white channel stays off so the color is exact.
    public init(hs: SmartHS) {
        let rgb = SmartLightColor.rgb(hs)
        func byte(_ unit: Double) -> Int { Int((unit * 255).rounded()) }
        self.init(red: byte(rgb.red), green: byte(rgb.green), blue: byte(rgb.blue))
    }

    /// `[r,g,b]`, or `[r,g,b,w]` for an RGBW strip.
    public func json(rgbw: Bool) -> [Int] { rgbw ? [red, green, blue, white] : [red, green, blue] }
}

/// `GET /json/info`, the `info` half of a WebSocket message.
public struct WLEDInfo: Equatable, Sendable {
    public var name: String?
    public var version: String?
    public var mac: String?
    public var ledCount: Int?
    /// The strip has a white channel.
    public var rgbw: Bool

    public init(name: String? = nil, version: String? = nil, mac: String? = nil, ledCount: Int? = nil, rgbw: Bool = false) {
        self.name = name
        self.version = version
        self.mac = mac
        self.ledCount = ledCount
        self.rgbw = rgbw
    }

    public static func parse(_ data: Data) throws -> WLEDInfo {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let info = WLEDInfo(object: object) else {
            throw SmartHomeFailure.invalidResponse
        }
        return info
    }

    /// nil when the object does not look like WLED's info (no version and no MAC).
    init?(object: [String: Any]) {
        func text(_ key: String) -> String? {
            guard let value = (object[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        let leds = object["leds"] as? [String: Any]
        // `lc` (0.14+) is a bit field: 1 RGB, 2 white, 4 CCT; older versions only send `rgbw`.
        let lightCapabilities = WLEDNumber.int(leds?["lc"]) ?? 0
        let rgbw = (leds?["rgbw"] as? Bool) == true || lightCapabilities & 0x02 != 0
        guard text("ver") != nil || text("mac") != nil else { return nil }
        self.init(name: text("name"), version: text("ver"), mac: text("mac"), ledCount: WLEDNumber.int(leds?["count"]), rgbw: rgbw)
    }

    /// The MAC as an account ID; nil when missing or not 12 hex digits.
    public var accountID: String? {
        guard let mac else { return nil }
        let value = WLEDAPI.normalizedMAC(mac)
        return value.count == 12 ? value : nil
    }

    public var displayName: String? { name.map { String($0.prefix(64)) } }
}

/// `GET /json/state`, the `state` half of a WebSocket message: power, brightness and the main segment's
/// primary color.
public struct WLEDState: Equatable, Sendable {
    public var isOn: Bool
    /// 0–255.
    public var bri: Int
    public var color: WLEDColor?
    /// The main segment's ID.
    public var mainSegment: Int

    public init(isOn: Bool, bri: Int, color: WLEDColor? = nil, mainSegment: Int = 0) {
        self.isOn = isOn
        self.bri = min(255, max(0, bri))
        self.color = color
        self.mainSegment = mainSegment
    }

    public static func parse(_ data: Data) throws -> WLEDState {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let state = WLEDState(object: object) else {
            throw SmartHomeFailure.invalidResponse
        }
        return state
    }

    /// nil without `on` and `bri`.
    init?(object: [String: Any]) {
        guard let on = object["on"] as? Bool, let bri = WLEDNumber.int(object["bri"]) else { return nil }
        let main = WLEDNumber.int(object["mainseg"]) ?? 0
        let segments = (object["seg"] as? [[String: Any]]) ?? []
        let segment = segments.first { WLEDNumber.int($0["id"]) == main } ?? segments.first
        let color = (segment?["col"] as? [Any])?.first.flatMap(WLEDColor.init(json:))
        self.init(isOn: on, bri: bri, color: color, mainSegment: main)
    }
}

/// A WebSocket text message: `{"state":…,"info":…}` on connect and after every change. Other messages
/// (`{"success":true}`, live LED previews) carry no state and parse as nil.
public struct WLEDMessage: Equatable, Sendable {
    public var state: WLEDState
    public var info: WLEDInfo?

    public init(state: WLEDState, info: WLEDInfo? = nil) {
        self.state = state
        self.info = info
    }

    public static func parse(_ data: Data) -> WLEDMessage? {
        guard data.count <= WLEDAPI.maximumMessageBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let stateObject = object["state"] as? [String: Any], let state = WLEDState(object: stateObject) else { return nil }
        return WLEDMessage(state: state, info: (object["info"] as? [String: Any]).flatMap(WLEDInfo.init(object:)))
    }

    public static func parse(_ text: String) -> WLEDMessage? { parse(Data(text.utf8)) }
}

/// One `POST /json/state` body.
public struct WLEDCommand: Equatable, Sendable {
    public enum Power: Equatable, Sendable { case on, off, toggle }

    public var power: Power?
    public var bri: Int?
    /// The new primary color of the first segment.
    public var color: WLEDColor?
    public var rgbw: Bool

    public init(power: Power? = nil, bri: Int? = nil, color: WLEDColor? = nil, rgbw: Bool = false) {
        self.power = power
        self.bri = bri.map { min(255, max(1, $0)) }
        self.color = color
        self.rgbw = rgbw
    }

    /// The command for `action`; nil for what a WLED light does not do (temperature, covers, scenes).
    public init?(_ action: SmartAction, rgbw: Bool = false) {
        switch action.clamped {
        case .toggle: self.init(power: .toggle)
        case .turnOn: self.init(power: .on)
        case .turnOff: self.init(power: .off)
        case .brightness(let percent):
            self.init(power: percent > 0 ? .on : .off, bri: percent > 0 ? WLEDAPI.bri(percent: percent) : nil)
        case .color(let hue, let saturation):
            self.init(power: .on, color: WLEDColor(hs: SmartHS(hue: Double(hue), saturation: Double(saturation))), rgbw: rgbw)
        default: return nil
        }
    }

    /// `{"on":true|false|"t","bri":…,"seg":[{"col":[[r,g,b]]}]}`, keys sorted so the body is stable.
    public func body() throws -> Data {
        var object: [String: Any] = [:]
        switch power {
        case .on: object["on"] = true
        case .off: object["on"] = false
        case .toggle: object["on"] = "t"
        case nil: break
        }
        if let bri { object["bri"] = bri }
        if let color { object["seg"] = [["col": [color.json(rgbw: rgbw)]]] }
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}

extension SmartDevice {
    /// A WLED instance as one light of the connection `accountID`.
    public init(wled state: WLEDState, accountID: String, name: String, updatedAt: Date? = nil) {
        let state = SmartDeviceState(
            isOn: state.isOn,
            brightness: state.isOn ? WLEDAPI.percent(bri: state.bri) : nil,
            hs: state.color?.hs,
            colorMode: state.color == nil ? nil : .color,
            updatedAt: updatedAt)
        self.init(id: SmartDeviceID(provider: .wled, accountID: accountID, nativeID: WLEDAPI.nativeID), name: name,
                  kind: .light, capabilities: [.power, .brightness, .color], state: state, symbol: "light.strip.2.fill")
    }
}

/// Account ID validity, as `SmartDeviceID` checks its parts.
private enum WLEDID {
    static func isValid(_ text: String) -> Bool { SmartIDEscaping.isValidPart(text, limit: 64) }
}

/// Numbers from `JSONSerialization`, whatever their JSON spelling (`1`, `1.0`).
private enum WLEDNumber {
    static func int(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        guard double.isFinite, abs(double) < 1e9 else { return nil }
        return Int(double.rounded())
    }
}
