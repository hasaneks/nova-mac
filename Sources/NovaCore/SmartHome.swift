import Foundation

// Provider-neutral smart home model. Every provider (Home Assistant, Hue, Shelly, Elgato, WLED, Nanoleaf, ESPHome)
// maps its own devices onto `SmartDevice`; surfaces, favorites, the action queue and the poll schedule only see
// this model. Secrets never live here: `SmartHomeAccount` only says whether one is stored in the Keychain.

/// The ecosystems Nova can control over the local network.
public enum SmartHomeProviderID: String, CaseIterable, Codable, Sendable {
    case homeAssistant, hue, shelly, elgato, wled, nanoleaf, esphome

    public var symbol: String {
        switch self {
        case .homeAssistant: "house.fill"
        case .hue: "lightbulb.2.fill"
        case .shelly: "powerplug.fill"
        case .elgato: "lamp.desk.fill"
        case .wled: "rainbow"
        case .nanoleaf: "hexagon.fill"
        case .esphome: "cpu"
        }
    }

    /// String-catalog key of the product name.
    public var displayNameKey: String { "home.provider." + rawValue }

    /// Bonjour service types announcing this provider. Shelly Gen1 devices only announce `_http._tcp` (named `shelly…`).
    /// `Info-Additions.plist` `NSBonjourServices` must list every one of these.
    public var bonjourTypes: [String] {
        switch self {
        case .homeAssistant: ["_home-assistant._tcp"]
        case .hue: ["_hue._tcp"]
        case .shelly: ["_shelly._tcp", "_http._tcp"]
        case .elgato: ["_elg._tcp"]
        case .wled: ["_wled._tcp"]
        case .nanoleaf: ["_nanoleafapi._tcp"]
        case .esphome: ["_esphomelib._tcp"]
        }
    }

    /// Every provider's service types, once each, in a stable order.
    public static var allBonjourTypes: [String] {
        var seen = Set<String>()
        return allCases.flatMap(\.bonjourTypes).filter { seen.insert($0).inserted }
    }
}

/// `%` and `:` escaped so the three parts of an ID string never run into each other (IPv6 hosts have colons).
enum SmartIDEscaping {
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: ":", with: "%3A")
    }

    static func unescape(_ text: Substring) -> String? {
        // Every `%` in an escaped part was written by `escape`, so percent decoding restores it exactly.
        String(text).removingPercentEncoding
    }

    static func isValidPart(_ text: String, limit: Int = 256) -> Bool {
        !text.isEmpty && text.count <= limit && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}

/// One connection: a Home Assistant server, a Hue bridge, a single Shelly or Elgato device.
public struct SmartHomeAccountKey: Hashable, Codable, Sendable, CustomStringConvertible {
    public var provider: SmartHomeProviderID
    /// Stable per provider: bridge ID, device MAC or serial, Home Assistant's first host. Never a secret.
    public var accountID: String

    public init(provider: SmartHomeProviderID, accountID: String) {
        self.provider = provider
        self.accountID = accountID
    }

    /// `<provider>:<account>`, the Keychain account name of this connection's secret.
    public var description: String { provider.rawValue + ":" + SmartIDEscaping.escape(accountID) }
}

/// A device across providers. Its string form `<provider>:<account>:<native>` round-trips and is how it is stored.
public struct SmartDeviceID: Hashable, Codable, Sendable, CustomStringConvertible {
    public var provider: SmartHomeProviderID
    public var accountID: String
    /// The provider's own ID: a Home Assistant entity ID, a Hue resource ID, a Shelly component.
    public var nativeID: String

    public init(provider: SmartHomeProviderID, accountID: String, nativeID: String) {
        self.provider = provider
        self.accountID = accountID
        self.nativeID = nativeID
    }

    public var account: SmartHomeAccountKey { SmartHomeAccountKey(provider: provider, accountID: accountID) }

    public var stringValue: String {
        [provider.rawValue, SmartIDEscaping.escape(accountID), SmartIDEscaping.escape(nativeID)].joined(separator: ":")
    }

    public var description: String { stringValue }

    /// Reads `stringValue`; nil for an unknown provider, a missing or empty part, or control characters.
    public init?(string: String) {
        let parts = string.split(separator: ":", omittingEmptySubsequences: false)
        guard string.count <= 600, parts.count == 3, let provider = SmartHomeProviderID(rawValue: String(parts[0])),
              let account = SmartIDEscaping.unescape(parts[1]), let native = SmartIDEscaping.unescape(parts[2]),
              SmartIDEscaping.isValidPart(account), SmartIDEscaping.isValidPart(native) else { return nil }
        self.init(provider: provider, accountID: account, nativeID: native)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let id = SmartDeviceID(string: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a smart device ID")
        }
        self = id
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(stringValue)
    }
}

/// What a device is; decides its glyph, its words and which controls a surface offers.
public enum SmartDeviceKind: String, CaseIterable, Codable, Sendable {
    // Settings group devices in this order.
    case light, `switch`, plug, fan, cover, climate, sensor, binarySensor, scene, script, media, lock

    public var symbol: String {
        switch self {
        case .light: "lightbulb.fill"
        case .switch: "switch.2"
        case .plug: "powerplug.fill"
        case .fan: "fan.fill"
        case .cover: "blinds.vertical.closed"
        case .climate: "thermometer.medium"
        case .sensor: "gauge.with.dots.needle.33percent"
        case .binarySensor: "sensor.fill"
        case .scene: "sparkles.rectangle.stack.fill"
        case .script: "play.rectangle.fill"
        case .media: "hifispeaker.fill"
        case .lock: "lock.fill"
        }
    }

    /// String-catalog key of the plural group name (`home.domain.*`, shared with Home Assistant's domain names).
    public var localizationKey: String {
        switch self {
        case .binarySensor: "home.domain.binary_sensor"
        case .media: "home.domain.media_player"
        default: "home.domain." + rawValue
        }
    }
}

/// What Nova may do with a device. Locks and climate are read-only in this version; nothing unlocks.
public struct SmartCapabilities: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let power = SmartCapabilities(rawValue: 1 << 0)
    public static let brightness = SmartCapabilities(rawValue: 1 << 1)
    public static let colorTemperature = SmartCapabilities(rawValue: 1 << 2)
    public static let color = SmartCapabilities(rawValue: 1 << 3)
    /// A cover's position can be set (0 closed … 100 open).
    public static let position = SmartCapabilities(rawValue: 1 << 4)
    public static let speed = SmartCapabilities(rawValue: 1 << 5)
    public static let presets = SmartCapabilities(rawValue: 1 << 6)
    /// Scenes and scripts: run once.
    public static let activate = SmartCapabilities(rawValue: 1 << 7)
    public static let temperatureReading = SmartCapabilities(rawValue: 1 << 8)
    /// Shown only; Nova does not set a target temperature yet.
    public static let targetTemperature = SmartCapabilities(rawValue: 1 << 9)
    /// A lock's state is shown; no action ever unlocks.
    public static let lockStateReadOnly = SmartCapabilities(rawValue: 1 << 10)
    public static let mediaPlayback = SmartCapabilities(rawValue: 1 << 11)
    /// A cover opens, closes and stops.
    public static let openClose = SmartCapabilities(rawValue: 1 << 12)

    /// Capabilities that let a tap or control change the device.
    public static let controls: SmartCapabilities = [.power, .brightness, .colorTemperature, .color, .position, .speed,
                                                      .presets, .activate, .openClose]
}

/// Hue 0–360 and saturation 0–100, as Home Assistant's `hs_color`; other providers convert to it.
public struct SmartHS: Hashable, Codable, Sendable {
    public var hue: Double
    public var saturation: Double

    public init(hue: Double, saturation: Double) {
        let wrapped = hue.truncatingRemainder(dividingBy: 360)
        self.hue = wrapped < 0 ? wrapped + 360 : wrapped
        self.saturation = min(100, max(0, saturation))
    }

    private enum CodingKeys: String, CodingKey { case hue, saturation }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let hue = try values.decode(Double.self, forKey: .hue), saturation = try values.decode(Double.self, forKey: .saturation)
        guard hue.isFinite, saturation.isFinite else {
            throw DecodingError.dataCorruptedError(forKey: .hue, in: values, debugDescription: "Not finite")
        }
        self.init(hue: hue, saturation: saturation)
    }

    /// Within 3° of hue (around the circle) and 3 points of saturation; near-white reads equal at any hue.
    public func isClose(to other: SmartHS) -> Bool {
        guard abs(saturation - other.saturation) <= 3 else { return false }
        if saturation < 3 && other.saturation < 3 { return true }
        let delta = abs(hue - other.hue)
        return min(delta, 360 - delta) <= 3
    }
}

/// Whether a light shines a white temperature or a color right now.
public enum SmartColorMode: String, Codable, Sendable { case temperature, color }

public enum SmartCoverState: String, Codable, Sendable { case open, opening, closed, closing }

/// Lock states are only shown.
public enum SmartLockState: String, Codable, Sendable { case locked, unlocked, locking, unlocking, jammed, open, opening }

public enum SmartPlayback: String, Codable, Sendable { case playing, paused }

/// A sensor's value: numeric when it is a number, otherwise the provider's text.
public struct SmartReading: Hashable, Codable, Sendable {
    public var value: Double?
    public var text: String
    public var unit: String?

    public init(value: Double?, text: String = "", unit: String? = nil) {
        self.value = value.flatMap { $0.isFinite ? $0 : nil }
        self.text = text
        self.unit = unit
    }
}

/// A device's last known state. Percentages are 0–100 integers, like the actions that set them.
public struct SmartDeviceState: Hashable, Codable, Sendable {
    /// False when the provider says the device is unavailable or has no reading; never shown as off.
    public var reachable: Bool
    /// On, running, heating or cooling; nil when the device has no power state.
    public var isOn: Bool?
    /// Light brightness 1–100 while on; nil while off or not dimmable.
    public var brightness: Int?
    public var kelvin: Int?
    /// The light's own color temperature range, when reported.
    public var kelvinMin: Int?
    public var kelvinMax: Int?
    public var hs: SmartHS?
    public var colorMode: SmartColorMode?
    /// Fan speed 0–100 and the step between its speeds.
    public var speed: Int?
    public var speedStep: Double?
    public var presets: [String]
    public var preset: String?
    /// Cover position 0 (closed) … 100 (open), when reported.
    public var position: Int?
    public var cover: SmartCoverState?
    public var lock: SmartLockState?
    public var playback: SmartPlayback?
    public var reading: SmartReading?
    public var targetTemperature: Double?
    /// The provider's own state word, shown when Nova has no word for it.
    public var rawState: String?
    public var updatedAt: Date?

    public init(reachable: Bool = true, isOn: Bool? = nil, brightness: Int? = nil, kelvin: Int? = nil, kelvinMin: Int? = nil,
                kelvinMax: Int? = nil, hs: SmartHS? = nil, colorMode: SmartColorMode? = nil, speed: Int? = nil,
                speedStep: Double? = nil, presets: [String] = [], preset: String? = nil, position: Int? = nil,
                cover: SmartCoverState? = nil, lock: SmartLockState? = nil, playback: SmartPlayback? = nil,
                reading: SmartReading? = nil, targetTemperature: Double? = nil, rawState: String? = nil, updatedAt: Date? = nil) {
        let kelvinRange = SmartAction.kelvinRange
        func clampKelvin(_ value: Int?) -> Int? { value.map { min(kelvinRange.upperBound, max(kelvinRange.lowerBound, $0)) } }
        self.reachable = reachable
        self.isOn = isOn
        self.brightness = brightness.map { min(100, max(1, $0)) }
        self.kelvin = clampKelvin(kelvin)
        self.kelvinMin = clampKelvin(kelvinMin)
        self.kelvinMax = clampKelvin(kelvinMax)
        self.hs = hs
        self.colorMode = colorMode
        self.speed = speed.map { min(100, max(0, $0)) }
        self.speedStep = speedStep.flatMap { $0 > 0 && $0 <= 100 ? $0 : nil }
        self.presets = presets
        self.preset = preset
        self.position = position.map { min(100, max(0, $0)) }
        self.cover = cover
        self.lock = lock
        self.playback = playback
        self.reading = reading
        self.targetTemperature = targetTemperature.flatMap { $0.isFinite ? $0 : nil }
        self.rawState = rawState
        self.updatedAt = updatedAt
    }
}

/// A device as every surface sees it, whatever provider it comes from.
public struct SmartDevice: Identifiable, Hashable, Codable, Sendable {
    public var id: SmartDeviceID
    public var name: String
    /// Room or area, when the provider reports one.
    public var room: String?
    public var kind: SmartDeviceKind
    public var capabilities: SmartCapabilities
    public var state: SmartDeviceState
    /// The provider's device class (`window`, `door`, `temperature`), used for wording.
    public var deviceClass: String?
    /// A more specific SF Symbol than the kind's (an air purifier among fans).
    public var symbol: String?

    public init(id: SmartDeviceID, name: String, room: String? = nil, kind: SmartDeviceKind, capabilities: SmartCapabilities = [],
                state: SmartDeviceState = SmartDeviceState(), deviceClass: String? = nil, symbol: String? = nil) {
        self.id = id
        self.name = name.isEmpty ? id.nativeID : name
        self.room = room
        self.kind = kind
        self.capabilities = capabilities
        self.state = state
        self.deviceClass = deviceClass
        self.symbol = symbol
    }

    // MARK: Reading the state

    public var isAvailable: Bool { state.reachable }

    /// Lit, running, open, unlocked or playing: the tile tints its icon.
    public var isActive: Bool {
        guard isAvailable else { return false }
        switch kind {
        case .light, .switch, .plug, .fan, .binarySensor, .media, .climate: return state.isOn == true
        case .cover: return state.cover == .open || state.cover == .opening
        case .lock: return state.lock == .unlocked || state.lock == .open
        case .sensor, .scene, .script: return false
        }
    }

    /// A cover reported between its end positions.
    public var isMoving: Bool { kind == .cover && (state.cover == .opening || state.cover == .closing) }

    /// A tap or control can change it; sensors, climate and locks only show their state.
    public var isInteractive: Bool { !capabilities.isDisjoint(with: [.power, .openClose, .activate, .position]) }

    /// Flips between two states; VoiceOver hears it as a toggle.
    public var isToggleLike: Bool { capabilities.contains(.power) }

    /// What a tap does: scenes and scripts run, a moving cover stops, everything else toggles.
    public var primaryAction: SmartAction {
        if capabilities.contains(.activate) { return .activate }
        if isMoving { return .stop }
        return .toggle
    }

    public var supportsBrightness: Bool { capabilities.contains(.brightness) }
    public var supportsColorTemperature: Bool { capabilities.contains(.colorTemperature) }
    public var supportsColor: Bool { capabilities.contains(.color) }
    public var supportsSpeed: Bool { capabilities.contains(.speed) }
    public var supportsPresets: Bool { capabilities.contains(.presets) && !state.presets.isEmpty }

    /// A light or fan with more than on/off, or a cover that opens, closes or moves to a position: the notch tile
    /// opens a detail strip.
    public var hasDetail: Bool {
        switch kind {
        case .light: supportsBrightness || supportsColorTemperature || supportsColor || supportsPresets
        case .fan: supportsSpeed || supportsPresets
        case .cover: supportsPosition || capabilities.contains(.openClose)
        default: false
        }
    }

    public var supportsPosition: Bool { capabilities.contains(.position) }

    /// The cover's position as shown: the reported one, otherwise fully open or closed from its state.
    public var coverPosition: Int? {
        guard kind == .cover, isAvailable else { return nil }
        if let position = state.position { return position }
        switch state.cover {
        case .open?: return 100
        case .closed?: return 0
        default: return nil
        }
    }

    /// The light's brightness while lit.
    public var brightnessPercent: Int? {
        guard kind == .light, isActive else { return nil }
        return state.brightness
    }

    /// The fan's speed while running.
    public var speedPercent: Int? {
        guard kind == .fan, isActive, let speed = state.speed, speed > 0 else { return nil }
        return speed
    }

    /// The color temperature range: the light's own, otherwise 2000–6535 K.
    public var kelvinRange: ClosedRange<Int> {
        let low = state.kelvinMin ?? 2_000, high = state.kelvinMax ?? 6_535
        return low < high ? low...high : 2_000...6_535
    }

    /// The light shines in a color (not a white temperature) right now.
    public var showsColor: Bool { state.colorMode == .color }

    /// Fan speeds the device offers: 100 / step, at most 100.
    public var speedCount: Int {
        guard let step = state.speedStep else { return 100 }
        return max(1, min(100, Int((100 / step).rounded())))
    }

    /// `percent` on the fan's own speed steps; 0 stays off.
    public func snappedPercentage(_ percent: Double) -> Int {
        let clamped = min(100, max(0, percent))
        guard clamped > 0 else { return 0 }
        let count = Double(speedCount)
        let step = max(1, (clamped / 100 * count).rounded())
        return min(100, Int((step / count * 100).rounded()))
    }

    /// The tile glyph: a bulb outlined while off, otherwise the device's own symbol or its kind's.
    public func tileSymbol(on: Bool) -> String {
        if kind == .light { return on ? "lightbulb.fill" : "lightbulb" }
        return symbol ?? kind.symbol
    }

    // MARK: Expected state

    /// The same device as it should look right after `action`, shown until the real state is read back.
    public func applying(_ action: SmartAction) -> SmartDevice {
        var copy = self
        switch action.clamped {
        case .toggle:
            if kind == .cover {
                // A toggle stops a moving cover; one stopped short of closed reads as open.
                copy.state.cover = isMoving ? .open : isActive ? .closing : .opening
            } else {
                copy.state.isOn = !isActive
                if kind == .media { copy.state.playback = nil }
                if kind == .light, copy.state.isOn == false { copy.state.brightness = nil }
            }
        case .turnOn:
            copy.state.isOn = true
            if kind == .media { copy.state.playback = nil }
        case .turnOff:
            copy.state.isOn = false; copy.state.brightness = nil
            if kind == .media { copy.state.playback = nil }
        case .brightness(let percent):
            copy.state.isOn = percent > 0
            copy.state.brightness = percent > 0 ? percent : nil
        case .kelvin(let kelvin):
            copy.state.isOn = true; copy.state.colorMode = .temperature; copy.state.kelvin = kelvin
        case .color(let hue, let saturation):
            copy.state.isOn = true; copy.state.colorMode = .color
            copy.state.hs = SmartHS(hue: Double(hue), saturation: Double(saturation))
        case .speed(let percent):
            copy.state.isOn = percent > 0
            copy.state.speed = percent
            // A set speed clears the preset; don't wait for the old one to come back.
            copy.state.preset = nil
        case .preset(let mode):
            // A preset picks its own speed; the expected speed is unknown until read back.
            copy.state.isOn = true; copy.state.preset = mode; copy.state.speed = nil
        case .position(let percent):
            let current = state.position ?? (isActive ? 100 : 0)
            copy.state.position = percent
            if percent != current { copy.state.cover = percent > current ? .opening : .closing }
        case .open: copy.state.cover = .opening
        case .close: copy.state.cover = .closing
        case .stop: if isMoving { copy.state.cover = .open }
        case .activate: break
        }
        return copy
    }

    /// Whether this read confirms `expected`, the state shown right after a tap. Moving covers count as their
    /// destination; a media player turned on may come back playing, paused, idle or on.
    public func confirms(_ expected: SmartDevice) -> Bool {
        guard isAvailable == expected.isAvailable else { return false }
        if kind == .media, expected.kind == .media { return isActive == expected.isActive }
        switch kind {
        case .cover:
            let settled: SmartCoverState? = switch expected.state.cover {
            case .opening: .open
            case .closing: .closed
            default: expected.state.cover
            }
            guard state.cover == settled || state.cover == expected.state.cover else { return false }
            if let target = expected.state.position, let actual = state.position, abs(target - actual) > 2 { return false }
        case .lock:
            guard state.lock == expected.state.lock else { return false }
        case .scene, .script, .sensor:
            break
        default:
            guard (state.isOn ?? false) == (expected.state.isOn ?? false) else { return false }
        }
        // Each value counts only when both reports have it: an off light has no brightness or color.
        if let percent = expected.brightnessPercent, let actual = brightnessPercent, abs(percent - actual) > 2 { return false }
        if expected.state.colorMode == .temperature, let kelvin = expected.state.kelvin, let actual = state.kelvin,
           abs(kelvin - actual) > max(60, kelvin * 3 / 100) { return false }
        if expected.state.colorMode == .color, let hs = expected.state.hs, let actual = state.hs, !hs.isClose(to: actual) { return false }
        if let percent = expected.speedPercent, let actual = speedPercent,
           Double(abs(percent - actual)) > max(2, (state.speedStep ?? 1) / 2 + 1) { return false }
        if let mode = expected.state.preset, expected.isActive, let actual = state.preset, actual != mode { return false }
        return true
    }
}

/// The color a light gives off, as RGB 0–1, for tinting its tile.
public enum SmartLightColor {
    public struct RGB: Equatable, Sendable {
        public var red: Double, green: Double, blue: Double
        public init(red: Double, green: Double, blue: Double) { self.red = red; self.green = green; self.blue = blue }
    }

    /// Black-body approximation (Tanner Helland) from 1000 K to 40000 K.
    public static func rgb(kelvin: Int) -> RGB {
        let t = Double(min(40_000, max(1_000, kelvin))) / 100
        let red = t <= 66 ? 255 : 329.698727446 * pow(t - 60, -0.1332047592)
        let green = t <= 66 ? 99.4708025861 * log(t) - 161.1195681661 : 288.1221695283 * pow(t - 60, -0.0755148492)
        let blue = t >= 66 ? 255 : t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307
        func unit(_ value: Double) -> Double { min(255, max(0, value)) / 255 }
        return RGB(red: unit(red), green: unit(green), blue: unit(blue))
    }

    /// Hue and saturation at full value.
    public static func rgb(_ hs: SmartHS) -> RGB {
        let s = hs.saturation / 100, h = hs.hue / 60
        let sector = Int(h) % 6, f = h - Double(Int(h))
        let p = 1 - s, q = 1 - s * f, t = 1 - s * (1 - f)
        switch sector {
        case 0: return RGB(red: 1, green: t, blue: p)
        case 1: return RGB(red: q, green: 1, blue: p)
        case 2: return RGB(red: p, green: 1, blue: t)
        case 3: return RGB(red: p, green: q, blue: 1)
        case 4: return RGB(red: t, green: p, blue: 1)
        default: return RGB(red: 1, green: p, blue: q)
        }
    }

    /// What a lit light shows: its color, its white temperature, or nil when unknown or off.
    public static func rgb(of device: SmartDevice) -> RGB? {
        guard device.kind == .light, device.isActive else { return nil }
        if device.showsColor, let hs = device.state.hs { return rgb(hs) }
        if let kelvin = device.state.kelvin { return rgb(kelvin: kelvin) }
        return device.state.hs.map(rgb)
    }
}

/// One connection's saved details. The secret (token, key, password) stays in the Keychain; `hasSecret` only
/// says one was stored.
public struct SmartHomeAccount: Identifiable, Hashable, Codable, Sendable {
    public var provider: SmartHomeProviderID
    public var accountID: String
    public var displayName: String
    /// Host name or IP literal, without brackets.
    public var host: String
    public var port: Int?
    /// `https` instead of `http`.
    public var usesTLS: Bool
    public var hasSecret: Bool
    public var addedAt: Date
    /// The address changed while a secret was stored: nothing (the secret included) is sent there until a
    /// test against it succeeds.
    public var awaitingVerification: Bool

    public init(provider: SmartHomeProviderID, accountID: String, displayName: String, host: String, port: Int? = nil,
                usesTLS: Bool = false, hasSecret: Bool = false, addedAt: Date, awaitingVerification: Bool = false) {
        self.provider = provider
        self.accountID = accountID
        self.displayName = displayName
        self.host = host
        self.port = port.flatMap { (1...65_535).contains($0) ? $0 : nil }
        self.usesTLS = usesTLS
        self.hasSecret = hasSecret
        self.addedAt = addedAt
        self.awaitingVerification = awaitingVerification
    }

    public var key: SmartHomeAccountKey { SmartHomeAccountKey(provider: provider, accountID: accountID) }
    public var id: SmartHomeAccountKey { key }

    /// `scheme://host[:port]`; IPv6 literals in brackets.
    public var baseURL: URL? {
        guard !host.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = usesTLS ? "https" : "http"
        components.percentEncodedHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        components.port = port
        return components.url
    }

    private enum CodingKeys: String, CodingKey {
        case provider, accountID, displayName, host, port, usesTLS, hasSecret, addedAt, awaitingVerification
    }

    /// An unknown provider or a missing account ID fails this account only; other fields fall back to defaults.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let provider = try values.decode(SmartHomeProviderID.self, forKey: .provider)
        let accountID = try values.decode(String.self, forKey: .accountID)
        guard SmartIDEscaping.isValidPart(accountID) else {
            throw DecodingError.dataCorruptedError(forKey: .accountID, in: values, debugDescription: "Invalid account ID")
        }
        self.init(provider: provider, accountID: accountID,
                  displayName: (try? values.decodeIfPresent(String.self, forKey: .displayName)).flatMap { $0 } ?? "",
                  host: (try? values.decodeIfPresent(String.self, forKey: .host)).flatMap { $0 } ?? "",
                  port: (try? values.decodeIfPresent(Int.self, forKey: .port)).flatMap { $0 },
                  usesTLS: (try? values.decodeIfPresent(Bool.self, forKey: .usesTLS)).flatMap { $0 } ?? false,
                  hasSecret: (try? values.decodeIfPresent(Bool.self, forKey: .hasSecret)).flatMap { $0 } ?? false,
                  addedAt: (try? values.decodeIfPresent(Date.self, forKey: .addedAt)).flatMap { $0 } ?? Date(timeIntervalSince1970: 0),
                  awaitingVerification: (try? values.decodeIfPresent(Bool.self, forKey: .awaitingVerification)).flatMap { $0 } ?? false)
    }
}

/// Favorite devices in the user's order, across providers; at most 48, each once.
public struct SmartHomeFavorites: Hashable, Codable, Sendable {
    public static let maximumCount = 48

    public private(set) var ids: [SmartDeviceID]

    public init(_ ids: [SmartDeviceID] = []) { self.ids = Self.normalized(ids) }

    public var count: Int { ids.count }
    public var isEmpty: Bool { ids.isEmpty }
    public var isFull: Bool { ids.count >= Self.maximumCount }

    public func contains(_ id: SmartDeviceID) -> Bool { ids.contains(id) }

    public func ids(for account: SmartHomeAccountKey) -> [SmartDeviceID] { ids.filter { $0.account == account } }

    /// Adds at the end (when there is room) or removes; true when it is a favorite afterwards.
    @discardableResult public mutating func toggle(_ id: SmartDeviceID) -> Bool {
        if let index = ids.firstIndex(of: id) { ids.remove(at: index); return false }
        guard !isFull else { return false }
        ids.append(id)
        return true
    }

    public mutating func remove(_ id: SmartDeviceID) { ids.removeAll { $0 == id } }

    public mutating func removeAll(for account: SmartHomeAccountKey) { ids.removeAll { $0.account == account } }

    /// Moves the favorites at `source` to before `destination`, as a list's drag and drop does.
    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let valid = source.filter { ids.indices.contains($0) }
        guard !valid.isEmpty else { return }
        let moving = valid.map { ids[$0] }
        let before = valid.filter { $0 < destination }.count
        var rest = ids
        for index in valid.sorted(by: >) { rest.remove(at: index) }
        let target = min(rest.count, max(0, destination - before))
        rest.insert(contentsOf: moving, at: target)
        ids = rest
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode([LenientID].self)) ?? []
        self.init(raw.compactMap(\.id))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(ids)
    }

    private static func normalized(_ ids: [SmartDeviceID]) -> [SmartDeviceID] {
        var seen = Set<SmartDeviceID>()
        return Array(ids.filter { seen.insert($0).inserted }.prefix(maximumCount))
    }

    /// One stored ID; anything else (unknown provider, a number) is skipped.
    private struct LenientID: Decodable {
        var id: SmartDeviceID?
        init(from decoder: Decoder) throws { id = try? decoder.singleValueContainer().decode(SmartDeviceID.self) }
    }
}

/// Everything the smart home feature saves: connections and favorites. Versioned, read leniently: a broken
/// account or favorite drops only itself.
public struct SmartHomeSettings: Hashable, Codable, Sendable {
    public static let currentVersion = 1
    public static let maximumAccounts = 32

    public var version: Int
    public private(set) var accounts: [SmartHomeAccount]
    public var favorites: SmartHomeFavorites

    public init(accounts: [SmartHomeAccount] = [], favorites: SmartHomeFavorites = SmartHomeFavorites()) {
        version = Self.currentVersion
        self.accounts = Self.normalized(accounts)
        self.favorites = favorites
    }

    public func account(_ key: SmartHomeAccountKey) -> SmartHomeAccount? { accounts.first { $0.key == key } }

    public func accounts(of provider: SmartHomeProviderID) -> [SmartHomeAccount] { accounts.filter { $0.provider == provider } }

    /// Adds the account, or replaces the one with the same key in place.
    public mutating func upsert(_ account: SmartHomeAccount) {
        if let index = accounts.firstIndex(where: { $0.key == account.key }) { accounts[index] = account }
        else if accounts.count < Self.maximumAccounts { accounts.append(account) }
    }

    /// Removes the account; its favorites stay unless `favorites` is true, so the same server added back finds them.
    public mutating func remove(_ key: SmartHomeAccountKey, favorites removeFavorites: Bool = false) {
        accounts.removeAll { $0.key == key }
        if removeFavorites { favorites.removeAll(for: key) }
    }

    /// Favorites whose connection is still saved, in order.
    public var activeFavorites: [SmartDeviceID] {
        let keys = Set(accounts.map(\.key))
        return favorites.ids.filter { keys.contains($0.account) }
    }

    /// The account ID of `provider` favorites left behind by a removed connection, so a connection added again
    /// adopts them instead of starting empty.
    public func orphanedAccountID(for provider: SmartHomeProviderID) -> String? {
        let keys = Set(accounts.map(\.key))
        return favorites.ids.first { $0.provider == provider && !keys.contains($0.account) }?.accountID
    }

    private enum CodingKeys: String, CodingKey { case version, accounts, favorites }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? values.decodeIfPresent(Int.self, forKey: .version)).flatMap { $0 } ?? Self.currentVersion
        let raw = (try? values.decodeIfPresent([LenientAccount].self, forKey: .accounts)).flatMap { $0 } ?? []
        accounts = Self.normalized(raw.compactMap(\.account))
        favorites = (try? values.decodeIfPresent(SmartHomeFavorites.self, forKey: .favorites)).flatMap { $0 } ?? SmartHomeFavorites()
    }

    private static func normalized(_ accounts: [SmartHomeAccount]) -> [SmartHomeAccount] {
        var seen = Set<SmartHomeAccountKey>()
        return Array(accounts.filter { seen.insert($0.key).inserted }.prefix(maximumAccounts))
    }

    private struct LenientAccount: Decodable {
        var account: SmartHomeAccount?
        init(from decoder: Decoder) throws { account = try? SmartHomeAccount(from: decoder) }
    }

    // MARK: Loading

    /// The saved settings: the current key when present, otherwise a one-time migration of the Home Assistant
    /// settings saved before multiple providers (`NovaHomeAssistantSettings` and its pending host). The legacy
    /// value is only read, never changed, so an older Nova still finds it.
    public static func load(current: Data?, legacyHomeAssistant: Data?, legacyPendingHost: String?, now: Date = Date()) -> SmartHomeSettings {
        if let current, let settings = try? JSONDecoder().decode(SmartHomeSettings.self, from: current) { return settings }
        guard let legacyHomeAssistant,
              let legacy = try? JSONDecoder().decode(HomeAssistantSettings.self, from: legacyHomeAssistant) else { return SmartHomeSettings() }
        return migrated(from: legacy, pendingHost: legacyPendingHost, now: now)
    }

    /// The Home Assistant address becomes one account keyed by its host; favorites become
    /// `homeAssistant:<host>:<entity_id>` in the same order. Favorites saved without an address keep the key
    /// `default` and are adopted by the first address saved.
    public static func migrated(from legacy: HomeAssistantSettings, pendingHost: String?, now: Date = Date()) -> SmartHomeSettings {
        let accountID = HomeAssistantAPI.serverKey(baseURL: legacy.baseURL)
        var settings = SmartHomeSettings()
        if let account = SmartHomeAccount(homeAssistantBaseURL: legacy.baseURL, accountID: accountID, addedAt: now) {
            var account = account
            account.awaitingVerification = pendingHost == legacy.baseURL
            settings.upsert(account)
        }
        settings.favorites = SmartHomeFavorites(legacy.favorites.map {
            SmartDeviceID(provider: .homeAssistant, accountID: accountID, nativeID: $0)
        })
        return settings
    }
}
