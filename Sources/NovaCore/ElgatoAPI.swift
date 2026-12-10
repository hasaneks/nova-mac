import Foundation

// Elgato Key Light, Key Light Air, Ring Light and Light Strip over their local HTTP API (port 9123, no auth).
// Pure: request builders, parsers and the light ↔ `SmartDevice` mapping. The network lives in NovaMac's
// `ElgatoProvider`; there is no push channel, so the store polls while a home surface is visible.

public enum ElgatoAPI {
    public static let serviceType = "_elg._tcp"
    public static let defaultPort = 9123
    /// The one device a connection shows; multi-light accessories are not split up in v1.
    public static let nativeID = "light"

    /// Color temperature as the API carries it: mireds, 143 (≈7000 K) … 344 (≈2900 K).
    public static let miredRange = 143...344
    public static let kelvinRange = 2_900...7_000
    /// Key Lights do not go below 3 %; Light Strips go down to 0 but 0 reads as off.
    public static let minimumBrightness = 3

    // MARK: Conversions

    /// Mireds to kelvin: `1_000_000 / mired`, rounded to 50 K so 143 → 7000 K and 344 → 2900 K.
    public static func kelvin(mired: Int) -> Int {
        let clamped = min(miredRange.upperBound, max(miredRange.lowerBound, mired))
        let exact = 1_000_000 / Double(clamped)
        return min(kelvinRange.upperBound, max(kelvinRange.lowerBound, Int((exact / 50).rounded()) * 50))
    }

    /// Kelvin to the light's mireds, clamped to 143…344.
    public static func mired(kelvin: Int) -> Int {
        let clamped = min(kelvinRange.upperBound, max(kelvinRange.lowerBound, kelvin))
        return min(miredRange.upperBound, max(miredRange.lowerBound, Int((1_000_000 / Double(clamped)).rounded())))
    }

    // MARK: Requests

    public static func accessoryInfoRequest(base: URL) -> URLRequest {
        request(base.appending(path: "elgato/accessory-info"), method: "GET")
    }

    public static func lightsRequest(base: URL) -> URLRequest {
        request(base.appending(path: "elgato/lights"), method: "GET")
    }

    /// `PUT /elgato/lights` carrying `update` for the first light.
    public static func updateRequest(base: URL, update: ElgatoLightUpdate) -> URLRequest? {
        guard let body = try? update.body() else { return nil }
        var request = request(base.appending(path: "elgato/lights"), method: "PUT")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    private static func request(_ url: URL, method: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    // MARK: Discovery

    /// A resolved `_elg._tcp` service on the local network, before the accessory is asked who it is. The
    /// account ID is the announced MAC (TXT `id`) for now; pairing replaces it with the serial number.
    public static func candidate(from service: DiscoveredService) -> SmartHomeCandidate? {
        guard service.type == serviceType, let host = service.host, service.isLocal else { return nil }
        let announced = service.txt["id"].map(normalizedIdentifier) ?? ""
        let accountID = ElgatoID.isValid(announced) ? announced : SmartHomeNetwork.bareHost(host)
        let model = service.txt["md"]?.trimmingCharacters(in: .whitespaces)
        return SmartHomeCandidate(provider: .elgato, accountID: accountID, name: service.name, host: host,
                                  port: service.port ?? defaultPort, detail: model?.isEmpty == false ? model : nil, pairing: .none)
    }

    /// The paired connection: keyed by the serial number, named after the accessory.
    public static func account(for candidate: SmartHomeCandidate, info: ElgatoAccessoryInfo, addedAt: Date = Date()) -> SmartHomeAccount? {
        guard let serial = info.accountID else { return nil }
        return SmartHomeAccount(provider: .elgato, accountID: serial, displayName: info.name ?? candidate.name,
                                host: candidate.host, port: candidate.port ?? defaultPort, addedAt: addedAt)
    }

    /// Lowercased, separators and spaces dropped: `3C:6A:9D:14:0A:BC` → `3c6a9d140abc`.
    static func normalizedIdentifier(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(64))
    }
}

/// `GET /elgato/accessory-info`.
public struct ElgatoAccessoryInfo: Decodable, Equatable, Sendable {
    public var productName: String?
    public var displayName: String?
    public var serialNumber: String?
    public var firmwareVersion: String?
    public var hardwareBoardType: Int?

    public init(productName: String? = nil, displayName: String? = nil, serialNumber: String? = nil,
                firmwareVersion: String? = nil, hardwareBoardType: Int? = nil) {
        self.productName = productName
        self.displayName = displayName
        self.serialNumber = serialNumber
        self.firmwareVersion = firmwareVersion
        self.hardwareBoardType = hardwareBoardType
    }

    private enum CodingKeys: String, CodingKey { case productName, displayName, serialNumber, firmwareVersion, hardwareBoardType }

    /// Every field optional and type-tolerant: one odd value never fails the whole read.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            (try? values.decodeIfPresent(String.self, forKey: key)).flatMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        productName = text(.productName)
        displayName = text(.displayName)
        serialNumber = text(.serialNumber)
        firmwareVersion = text(.firmwareVersion)
        hardwareBoardType = (try? values.decodeIfPresent(Int.self, forKey: .hardwareBoardType)).flatMap { $0 }
    }

    public static func parse(_ data: Data) throws -> ElgatoAccessoryInfo {
        guard let info = try? JSONDecoder().decode(ElgatoAccessoryInfo.self, from: data) else { throw SmartHomeFailure.invalidResponse }
        return info
    }

    /// The name the user gave it, otherwise the product name.
    public var name: String? {
        if let displayName, !displayName.isEmpty { return String(displayName.prefix(64)) }
        if let productName, !productName.isEmpty { return String(productName.prefix(64)) }
        return nil
    }

    /// The serial number as an account ID; nil when missing or unusable.
    public var accountID: String? {
        guard let serialNumber else { return nil }
        let value = ElgatoAPI.normalizedIdentifier(serialNumber)
        return ElgatoID.isValid(value) ? value : nil
    }

    /// Light Strips shine colors; the white lights only temperatures.
    public var isLightStrip: Bool { productName?.localizedCaseInsensitiveContains("strip") == true }
}

/// One light of `GET /elgato/lights`. Key Lights report a temperature, Light Strips a hue and saturation in color
/// mode (and a temperature in white mode).
public struct ElgatoLight: Equatable, Sendable {
    public var isOn: Bool
    public var brightness: Int?
    public var temperature: Int?
    public var hue: Double?
    public var saturation: Double?

    public init(isOn: Bool, brightness: Int? = nil, temperature: Int? = nil, hue: Double? = nil, saturation: Double? = nil) {
        self.isOn = isOn
        self.brightness = brightness
        self.temperature = temperature
        self.hue = hue
        self.saturation = saturation
    }

    /// The lights in a `GET /elgato/lights` answer; a missing `lights` array or a light without `on` is invalid.
    public static func parse(_ data: Data) throws -> [ElgatoLight] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lights = object["lights"] as? [[String: Any]] else { throw SmartHomeFailure.invalidResponse }
        return try lights.map { entry in
            guard let on = ElgatoNumber.int(entry["on"]) else { throw SmartHomeFailure.invalidResponse }
            return ElgatoLight(isOn: on != 0, brightness: ElgatoNumber.int(entry["brightness"]),
                               temperature: ElgatoNumber.int(entry["temperature"]),
                               hue: ElgatoNumber.double(entry["hue"]), saturation: ElgatoNumber.double(entry["saturation"]))
        }
    }
}

/// The fields one `PUT /elgato/lights` sets; nil fields are left as they are.
public struct ElgatoLightUpdate: Equatable, Sendable {
    public var on: Bool?
    public var brightness: Int?
    public var temperature: Int?
    public var hue: Double?
    public var saturation: Double?

    public init(on: Bool? = nil, brightness: Int? = nil, temperature: Int? = nil, hue: Double? = nil, saturation: Double? = nil) {
        self.on = on
        self.brightness = brightness
        self.temperature = temperature
        self.hue = hue
        self.saturation = saturation
    }

    /// The update for `action` on a light that is `current`ly on or off (Elgato has no toggle of its own);
    /// nil when the action means nothing to a light.
    public init?(_ action: SmartAction, currentlyOn: Bool, minimumBrightness: Int = ElgatoAPI.minimumBrightness) {
        switch action.clamped {
        case .toggle: self.init(on: !currentlyOn)
        case .turnOn: self.init(on: true)
        case .turnOff: self.init(on: false)
        case .brightness(let percent):
            self.init(on: percent > 0, brightness: percent > 0 ? min(100, max(minimumBrightness, percent)) : nil)
        case .kelvin(let kelvin): self.init(on: true, temperature: ElgatoAPI.mired(kelvin: kelvin))
        case .color(let hue, let saturation): self.init(on: true, hue: Double(hue), saturation: Double(saturation))
        default: return nil
        }
    }

    /// `{"numberOfLights":1,"lights":[{…}]}` with keys sorted, so the body is stable.
    public func body() throws -> Data {
        var light: [String: Any] = [:]
        if let on { light["on"] = on ? 1 : 0 }
        if let brightness { light["brightness"] = brightness }
        if let temperature { light["temperature"] = temperature }
        if let hue { light["hue"] = hue }
        if let saturation { light["saturation"] = saturation }
        return try JSONSerialization.data(withJSONObject: ["numberOfLights": 1, "lights": [light]], options: [.sortedKeys])
    }
}

extension SmartDevice {
    /// An Elgato accessory's first light as a device of the connection `accountID`.
    public init(elgato light: ElgatoLight, accountID: String, name: String, isLightStrip: Bool, updatedAt: Date? = nil) {
        var capabilities: SmartCapabilities = [.power, .brightness, .colorTemperature]
        let showsColor = light.hue != nil
        if isLightStrip || showsColor { capabilities.insert(.color) }
        let state = SmartDeviceState(
            isOn: light.isOn,
            brightness: light.isOn ? light.brightness.map { max(1, $0) } : nil,
            kelvin: light.temperature.map(ElgatoAPI.kelvin(mired:)),
            kelvinMin: ElgatoAPI.kelvinRange.lowerBound, kelvinMax: ElgatoAPI.kelvinRange.upperBound,
            hs: showsColor ? SmartHS(hue: light.hue ?? 0, saturation: light.saturation ?? 0) : nil,
            colorMode: showsColor ? .color : light.temperature != nil ? .temperature : nil,
            updatedAt: updatedAt)
        self.init(id: SmartDeviceID(provider: .elgato, accountID: accountID, nativeID: ElgatoAPI.nativeID), name: name,
                  kind: .light, capabilities: capabilities, state: state,
                  symbol: isLightStrip ? "light.strip.2.fill" : "lamp.desk.fill")
    }
}

/// Account ID validity, as `SmartDeviceID` checks its parts.
private enum ElgatoID {
    static func isValid(_ text: String) -> Bool { SmartIDEscaping.isValidPart(text, limit: 64) }
}

/// Numbers from `JSONSerialization`, whatever their JSON spelling (`1`, `1.0`, `true`).
private enum ElgatoNumber {
    static func double(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    static func int(_ value: Any?) -> Int? {
        guard let double = double(value), abs(double) < 1e9 else { return nil }
        return Int(double.rounded())
    }
}
