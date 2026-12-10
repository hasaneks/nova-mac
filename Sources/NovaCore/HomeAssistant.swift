import Foundation

// Home Assistant REST API: https://developers.home-assistant.io/docs/api/rest/
// Services: https://www.home-assistant.io/integrations/light/ (brightness_pct, color_temp_kelvin, hs_color),
// https://www.home-assistant.io/integrations/fan/ (set_percentage, set_preset_mode), https://www.home-assistant.io/integrations/cover/
// (set_cover_position), https://www.home-assistant.io/integrations/input_boolean/, https://www.home-assistant.io/integrations/button/ (press)

/// Entity domains the smart home tab shows. Tuya devices arrive through Home Assistant's own integration.
public enum HomeAssistantDomain: String, CaseIterable, Codable, Sendable {
    case light, `switch`, fan, cover, climate, sensor
    case binarySensor = "binary_sensor"
    case scene, script
    case mediaPlayer = "media_player"
    case lock
    /// A helper toggle; shown and switched like a switch.
    case inputBoolean = "input_boolean"
    /// Stateless: pressing is its only action (`button.press`); its state is the last press time.
    case button

    public var symbol: String {
        switch self {
        case .light: "lightbulb.fill"
        case .switch: "switch.2"
        case .fan: "fan.fill"
        case .cover: "blinds.vertical.closed"
        case .climate: "thermometer.medium"
        case .sensor: "gauge.with.dots.needle.33percent"
        case .binarySensor: "sensor.fill"
        case .scene: "sparkles.rectangle.stack.fill"
        case .script: "play.rectangle.fill"
        case .mediaPlayer: "hifispeaker.fill"
        case .lock: "lock.fill"
        case .inputBoolean: "switch.2"
        case .button: "button.programmable"
        }
    }

    /// Climate stays read-only by decision: Nova shows the temperature and target, never sets them.
    public var capability: HomeAssistantCapability {
        switch self {
        case .light: .dimmable
        case .switch, .fan, .mediaPlayer, .inputBoolean: .toggle
        case .cover: .cover
        case .scene, .script, .button: .activate
        case .climate, .sensor, .binarySensor, .lock: .readOnly
        }
    }
}

/// What a tile can do. Locks and climate only show their state; nothing unlocks from the notch.
public enum HomeAssistantCapability: Equatable, Sendable {
    case toggle, dimmable, cover, activate, readOnly

    public var isInteractive: Bool { self != .readOnly }
}

/// One entity from `GET /api/states`, reduced to what a tile shows.
public struct HomeAssistantEntity: Identifiable, Equatable, Sendable {
    public var entityID: String
    public var state: String
    public var name: String
    public var deviceClass: String?
    public var unit: String?
    /// Light brightness 0–255 as Home Assistant reports it; nil while off or not dimmable.
    public var brightness: Int?
    public var icon: String?
    public var currentTemperature: Double?
    public var targetTemperature: Double?
    /// Light: `supported_color_modes` (`onoff`, `brightness`, `color_temp`, `hs`, `xy`, `rgb`, `rgbw`, `rgbww`, `white`).
    /// Empty when not reported; such a light keeps the brightness control.
    public var supportedColorModes: [String]
    /// Light: `color_mode` while on.
    public var colorMode: String?
    /// Light: `color_temp_kelvin` and the `min_color_temp_kelvin`…`max_color_temp_kelvin` range.
    public var colorTempKelvin: Int?
    public var minColorTempKelvin: Int?
    public var maxColorTempKelvin: Int?
    /// Light: `hs_color`, hue 0–360 and saturation 0–100.
    public var hsColor: HomeAssistantHS?
    /// Fan: `percentage` 0–100, `percentage_step`, `preset_modes` and `preset_mode`.
    public var percentage: Int?
    public var percentageStep: Double?
    public var presetModes: [String]
    public var presetMode: String?
    /// `supported_features` bit field.
    public var supportedFeatures: Int?
    /// Cover: `current_position` 0 (closed) … 100 (open), when the cover reports one.
    public var currentPosition: Int?

    public var id: String { entityID }

    public init(entityID: String, state: String, name: String? = nil, deviceClass: String? = nil, unit: String? = nil,
                brightness: Int? = nil, icon: String? = nil, currentTemperature: Double? = nil, targetTemperature: Double? = nil,
                supportedColorModes: [String] = [], colorMode: String? = nil, colorTempKelvin: Int? = nil,
                minColorTempKelvin: Int? = nil, maxColorTempKelvin: Int? = nil, hsColor: HomeAssistantHS? = nil,
                percentage: Int? = nil, percentageStep: Double? = nil, presetModes: [String] = [], presetMode: String? = nil,
                supportedFeatures: Int? = nil, currentPosition: Int? = nil) {
        self.entityID = entityID; self.state = state
        self.name = name.flatMap { $0.isEmpty ? nil : $0 } ?? HomeAssistantAPI.objectID(entityID)
        self.deviceClass = deviceClass; self.unit = unit
        self.brightness = brightness.map { min(255, max(0, $0)) }
        self.icon = icon
        self.currentTemperature = currentTemperature; self.targetTemperature = targetTemperature
        self.supportedColorModes = supportedColorModes
        self.colorMode = colorMode
        let kelvin = HomeAssistantAction.kelvinRange
        func clamp(_ value: Int?) -> Int? { value.map { min(kelvin.upperBound, max(kelvin.lowerBound, $0)) } }
        self.minColorTempKelvin = clamp(minColorTempKelvin)
        self.maxColorTempKelvin = clamp(maxColorTempKelvin)
        self.colorTempKelvin = clamp(colorTempKelvin)
        self.hsColor = hsColor
        self.percentage = percentage.map { min(100, max(0, $0)) }
        self.percentageStep = percentageStep.flatMap { $0 > 0 && $0 <= 100 ? $0 : nil }
        self.presetModes = presetModes
        self.presetMode = presetMode
        self.supportedFeatures = supportedFeatures
        self.currentPosition = currentPosition.map { min(100, max(0, $0)) }
    }

    // MARK: Light and fan features

    /// Color modes with a brightness: every mode except `onoff` (and `unknown`).
    private static let dimmingModes: Set<String> = ["brightness", "color_temp", "hs", "xy", "rgb", "rgbw", "rgbww", "white"]
    private static let colorModes: Set<String> = ["hs", "xy", "rgb", "rgbw", "rgbww"]

    /// A light's brightness can be set: a dimming color mode, or no modes reported (older integrations).
    public var supportsBrightness: Bool {
        guard domain == .light else { return false }
        return supportedColorModes.isEmpty || supportedColorModes.contains(where: Self.dimmingModes.contains)
    }

    public var supportsColorTemperature: Bool { domain == .light && supportedColorModes.contains("color_temp") }
    public var supportsColor: Bool { domain == .light && supportedColorModes.contains(where: Self.colorModes.contains) }

    /// The color temperature range: the light's own, otherwise Home Assistant's defaults (2000–6535 K).
    public var kelvinRange: ClosedRange<Int> {
        let low = minColorTempKelvin ?? 2_000, high = maxColorTempKelvin ?? 6_535
        return low < high ? low...high : 2_000...6_535
    }

    /// The light shines in a color (not a white temperature) right now.
    public var showsColor: Bool {
        if let colorMode { return Self.colorModes.contains(colorMode) }
        return colorTempKelvin == nil && hsColor != nil
    }

    /// `FanEntityFeature`: SET_SPEED = 1, PRESET_MODE = 8.
    public var supportsSpeed: Bool {
        guard domain == .fan else { return false }
        if let supportedFeatures { return supportedFeatures & 1 != 0 }
        return percentage != nil
    }

    public var supportsPresets: Bool {
        guard domain == .fan, !presetModes.isEmpty else { return false }
        return supportedFeatures.map { $0 & 8 != 0 } ?? true
    }

    /// `CoverEntityFeature.SET_POSITION` (4): the cover moves to a position from 0 (closed) to 100 (open).
    public var supportsPosition: Bool {
        guard domain == .cover, let supportedFeatures else { return false }
        return supportedFeatures & 4 != 0
    }

    /// Fan speeds Home Assistant offers: 100 / `percentage_step`, at most 100.
    public var speedCount: Int {
        guard let percentageStep else { return 100 }
        return max(1, min(100, Int((100 / percentageStep).rounded())))
    }

    /// `percent` on the fan's own speed steps; 0 stays off.
    public func snappedPercentage(_ percent: Double) -> Int {
        let clamped = min(100, max(0, percent))
        guard clamped > 0 else { return 0 }
        let count = Double(speedCount)
        let step = max(1, (clamped / 100 * count).rounded())
        return min(100, Int((step / count * 100).rounded()))
    }

    /// The fan's speed while running.
    public var speedPercent: Int? {
        guard domain == .fan, isActive, let percentage, percentage > 0 else { return nil }
        return percentage
    }

    /// Whether this entity has the feature `action` needs; checked before a call goes out.
    public func supports(_ action: HomeAssistantAction) -> Bool {
        switch action.kind {
        case .brightness: return supportsBrightness
        case .colorTemperature: return supportsColorTemperature
        case .color: return supportsColor
        case .fanPercentage: return supportsSpeed
        case .fanPreset(let mode): return supportsPresets && presetModes.contains(mode)
        case .coverPosition: return supportsPosition
        default: return true
        }
    }

    public var domain: HomeAssistantDomain? { HomeAssistantAPI.domain(of: entityID) }
    public var capability: HomeAssistantCapability { domain?.capability ?? .readOnly }

    /// `unavailable` and `unknown` are Home Assistant's own words for "no reading"; never shown as off.
    public var isAvailable: Bool { state != "unavailable" && state != "unknown" && !state.isEmpty }

    /// Lit, running, open or playing: the tile tints its icon.
    public var isActive: Bool {
        guard isAvailable else { return false }
        switch domain {
        case .light, .switch, .fan, .binarySensor, .inputBoolean: return state == "on"
        case .cover: return state == "open" || state == "opening"
        case .mediaPlayer: return !["off", "standby"].contains(state)
        case .lock: return state == "unlocked" || state == "open"
        case .climate: return state != "off"
        case .sensor, .scene, .script, .button, nil: return false
        }
    }

    /// A cover reported between its end positions.
    public var isMoving: Bool { domain == .cover && (state == "opening" || state == "closing") }

    /// Lights, switches, fans and players flip between two states; VoiceOver hears them as toggles.
    public var isToggleLike: Bool { capability == .toggle || capability == .dimmable }

    /// What a tap does: scenes and scripts run, a moving cover stops, everything else toggles.
    public var primaryActionKind: HomeAssistantAction.Kind {
        if capability == .activate { return .activate }
        if isMoving { return .stopCover }
        return .toggle
    }

    /// Whether this read confirms `expected`, the state shown right after a tap. Moving covers count as their
    /// destination; a media player turned on may come back playing, paused, idle, buffering or on.
    public func confirms(_ expected: HomeAssistantEntity) -> Bool {
        if domain == .mediaPlayer, expected.domain == .mediaPlayer {
            return isAvailable && isActive == expected.isActive
        }
        if domain == .cover, let position = expected.currentPosition {
            // Moved to a position: it settles `open` anywhere above 0, so the position decides, within 2.
            guard state == expected.state || ["open", "closed"].contains(state) else { return false }
            guard let actual = currentPosition else { return state == (position == 0 ? "closed" : "open") }
            return abs(position - actual) <= 2
        }
        let settled = ["opening": "open", "closing": "closed"]
        let target = settled[expected.state] ?? expected.state
        guard state == target || state == expected.state else { return false }
        // Each value counts only when both reports have it: an off light has no brightness or color.
        if let percent = expected.brightnessPercent, let actual = brightnessPercent, abs(percent - actual) > 2 { return false }
        if expected.colorMode == "color_temp", let kelvin = expected.colorTempKelvin, let actual = colorTempKelvin,
           abs(kelvin - actual) > max(60, kelvin * 3 / 100) { return false }
        if expected.colorMode == "hs", let hs = expected.hsColor, let actual = hsColor, !hs.isClose(to: actual) { return false }
        if let percent = expected.speedPercent, let actual = speedPercent,
           Double(abs(percent - actual)) > max(2, (percentageStep ?? 1) / 2 + 1) { return false }
        if let mode = expected.presetMode, expected.isActive, let actual = presetMode, actual != mode { return false }
        return true
    }

    public var brightnessPercent: Int? {
        guard domain == .light, isActive, let brightness else { return nil }
        return max(1, Int((Double(brightness) / 255 * 100).rounded()))
    }

    /// The same entity as it should look right after `action`, shown until the real state is read back.
    public func applying(_ action: HomeAssistantAction) -> HomeAssistantEntity {
        var copy = self
        switch action.kind {
        case .toggle:
            switch domain {
            // Home Assistant's cover toggle stops a moving cover; one stopped short of closed reads as open.
            case .cover: copy.state = isMoving ? "open" : isActive ? "closing" : "opening"
            default: copy.state = isActive ? "off" : "on"
            }
            if domain == .light, copy.state == "off" { copy.brightness = nil }
        case .turnOn: copy.state = "on"
        case .turnOff: copy.state = "off"; copy.brightness = nil
        case .brightness(let percent):
            copy.state = percent > 0 ? "on" : "off"
            copy.brightness = percent > 0 ? Int((Double(percent) / 100 * 255).rounded()) : nil
        case .colorTemperature(let kelvin):
            copy.state = "on"; copy.colorMode = "color_temp"; copy.colorTempKelvin = kelvin
        case .color(let hue, let saturation):
            copy.state = "on"; copy.colorMode = "hs"; copy.hsColor = HomeAssistantHS(hue: Double(hue), saturation: Double(saturation))
        case .fanPercentage(let percent):
            copy.state = percent > 0 ? "on" : "off"
            copy.percentage = percent
            // A set speed clears the preset in Home Assistant; don't wait for the old one to come back.
            copy.presetMode = nil
        case .fanPreset(let mode):
            // A preset picks its own speed; the expected percentage is unknown until read back.
            copy.state = "on"; copy.presetMode = mode; copy.percentage = nil
        case .openCover: copy.state = "opening"
        case .closeCover: copy.state = "closing"
        case .coverPosition(let position):
            let current = currentPosition ?? (isActive ? 100 : 0)
            copy.currentPosition = position
            if position != current { copy.state = position > current ? "opening" : "closing" }
        case .stopCover: if isMoving { copy.state = "open" }
        case .activate: break
        }
        return copy
    }
}

/// `hs_color` as Home Assistant reports it: hue 0–360, saturation 0–100; the same as the provider-neutral model.
public typealias HomeAssistantHS = SmartHS

/// The color a light gives off; shared with every provider.
public typealias HomeAssistantLightColor = SmartLightColor

extension SmartLightColor {
    /// What a lit Home Assistant light shows: its color, its white temperature, or nil when unknown or off.
    public static func rgb(of entity: HomeAssistantEntity) -> RGB? {
        guard entity.domain == .light, entity.isActive else { return nil }
        if entity.showsColor, let hs = entity.hsColor { return rgb(hs) }
        if let kelvin = entity.colorTempKelvin { return rgb(kelvin: kelvin) }
        return entity.hsColor.map(rgb)
    }
}

/// A service call: `POST /api/services/{domain}/{service}` with the entity and its data.
public struct HomeAssistantAction: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case toggle, turnOn, turnOff, openCover, closeCover, stopCover, activate
        /// `light.turn_on` with `brightness_pct` (1–100); 0 turns the light off.
        case brightness(Int)
        /// `light.turn_on` with `color_temp_kelvin`.
        case colorTemperature(Int)
        /// `light.turn_on` with `hs_color` [hue 0–360, saturation 0–100].
        case color(hue: Int, saturation: Int)
        /// `fan.set_percentage` (1–100); 0 turns the fan off.
        case fanPercentage(Int)
        /// `fan.set_preset_mode` with one of the fan's `preset_modes`.
        case fanPreset(String)
        /// `cover.set_cover_position` with `position` 0 (closed) … 100 (open).
        case coverPosition(Int)

        /// Continuous adjustments: while a call to the entity runs, only the latest of each slot waits.
        public var slot: String? {
            switch self {
            case .brightness: "brightness"
            case .colorTemperature, .color: "color"
            case .fanPercentage: "speed"
            case .fanPreset: "preset"
            case .coverPosition: "position"
            default: nil
            }
        }

        /// On, off or toggle: the newest of these replaces everything waiting for the entity.
        public var isPower: Bool {
            switch self {
            case .toggle, .turnOn, .turnOff: true
            default: false
            }
        }
    }

    /// The calls waiting behind a running call to the entity once `action` is asked for, or nil when it cannot wait.
    /// A power action replaces the whole queue; an adjustment replaces the waiting one of its slot and goes last.
    public static func queue(_ action: HomeAssistantAction, after queue: [HomeAssistantAction]) -> [HomeAssistantAction]? {
        if action.kind.isPower { return [action] }
        guard let slot = action.kind.slot else { return nil }
        return queue.filter { $0.kind.slot != slot } + [action]
    }

    /// Whether a queued call still goes out after the running call to the same entity failed this way.
    /// Connection, token and certificate failures would fail it too.
    public static func sendsQueued(after failure: HomeAssistantFailure) -> Bool {
        SmartActionQueue.sendsQueued(after: SmartHomeFailure(failure))
    }

    /// Color temperatures Nova sends; lights clamp to their own range as well.
    public static let kelvinRange = 1_000...20_000

    public var entityID: String
    public var kind: Kind

    public init(entityID: String, kind: Kind) {
        self.entityID = entityID
        let kelvin = Self.kelvinRange
        switch kind {
        case .brightness(let percent): self.kind = .brightness(min(100, max(0, percent)))
        case .colorTemperature(let value): self.kind = .colorTemperature(min(kelvin.upperBound, max(kelvin.lowerBound, value)))
        case .color(let hue, let saturation): self.kind = .color(hue: ((hue % 360) + 360) % 360, saturation: min(100, max(0, saturation)))
        case .fanPercentage(let percent): self.kind = .fanPercentage(min(100, max(0, percent)))
        case .fanPreset(let mode): self.kind = .fanPreset(String(mode.prefix(64)))
        case .coverPosition(let position): self.kind = .coverPosition(min(100, max(0, position)))
        default: self.kind = kind
        }
    }

    public var domain: String { HomeAssistantAPI.domainString(of: entityID) }

    public var service: String {
        switch kind {
        case .toggle: "toggle"
        case .turnOn: "turn_on"
        // A button is pressed; scenes and scripts are turned on.
        case .activate: domain == HomeAssistantDomain.button.rawValue ? "press" : "turn_on"
        case .turnOff: "turn_off"
        case .brightness(let percent): percent > 0 ? "turn_on" : "turn_off"
        case .colorTemperature, .color: "turn_on"
        case .fanPercentage(let percent): percent > 0 ? "set_percentage" : "turn_off"
        case .fanPreset: "set_preset_mode"
        case .openCover: "open_cover"
        case .closeCover: "close_cover"
        case .stopCover: "stop_cover"
        case .coverPosition: "set_cover_position"
        }
    }

    /// JSON body; keys sorted so requests are stable.
    public var body: Data {
        var object: [String: Any] = ["entity_id": entityID]
        switch kind {
        case .brightness(let percent) where percent > 0: object["brightness_pct"] = percent
        case .colorTemperature(let kelvin): object["color_temp_kelvin"] = kelvin
        case .color(let hue, let saturation): object["hs_color"] = [hue, saturation]
        case .fanPercentage(let percent) where percent > 0: object["percentage"] = percent
        case .fanPreset(let mode): object["preset_mode"] = mode
        case .coverPosition(let position): object["position"] = position
        default: break
        }
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    /// Locks, climate and other read-only entities never get a service call from Nova.
    public var isAllowed: Bool {
        guard let domain = HomeAssistantAPI.domain(of: entityID) else { return false }
        switch (domain, kind) {
        case (.light, .colorTemperature), (.light, .color), (.fan, .fanPercentage), (.cover, .coverPosition): return true
        case (.fan, .fanPreset(let mode)): return !mode.isEmpty
        case (_, .colorTemperature), (_, .color), (_, .fanPercentage), (_, .fanPreset), (_, .coverPosition): return false
        default: break
        }
        switch (domain.capability, kind) {
        case (.toggle, .toggle), (.toggle, .turnOn), (.toggle, .turnOff): return true
        case (.dimmable, .toggle), (.dimmable, .turnOn), (.dimmable, .turnOff), (.dimmable, .brightness): return true
        case (.cover, .toggle), (.cover, .openCover), (.cover, .closeCover), (.cover, .stopCover): return true
        case (.activate, .activate): return true
        default: return false
        }
    }
}

public enum HomeAssistantFailure: String, Error, Codable, Equatable, Sendable {
    case notConfigured, invalidToken, unreachable, notFound, server, invalidResponse
    /// The server answered with a redirect. Nova never follows one, so the token cannot reach another host.
    case redirect
    /// App Transport Security refused plain http to a non-local host.
    case insecureConnection
    /// TLS failed: untrusted, expired, not yet valid or self-signed certificate.
    case untrustedCertificate

    public static func status(_ code: Int) -> HomeAssistantFailure? {
        SmartHomeFailure.status(code).map(HomeAssistantFailure.init)
    }

    /// The Home Assistant word for a provider-neutral failure; failures it has no word for read as an invalid response.
    public init(_ failure: SmartHomeFailure) {
        switch failure {
        case .notConfigured: self = .notConfigured
        case .invalidCredentials: self = .invalidToken
        case .unreachable, .locked: self = .unreachable
        case .notFound: self = .notFound
        case .server: self = .server
        case .redirect: self = .redirect
        case .insecureConnection: self = .insecureConnection
        case .untrustedCertificate: self = .untrustedCertificate
        case .invalidResponse, .notLocal, .unsupported, .rateLimited, .pairingTimedOut: self = .invalidResponse
        }
    }
}

extension SmartHomeFailure {
    public init(_ failure: HomeAssistantFailure) {
        switch failure {
        case .notConfigured: self = .notConfigured
        case .invalidToken: self = .invalidCredentials
        case .unreachable: self = .unreachable
        case .notFound: self = .notFound
        case .server: self = .server
        case .invalidResponse: self = .invalidResponse
        case .redirect: self = .redirect
        case .insecureConnection: self = .insecureConnection
        case .untrustedCertificate: self = .untrustedCertificate
        }
    }
}

extension HomeAssistantFailure {
    /// A transport error, told apart where the fix differs: use https, trust the certificate, or reach the host.
    public static func transport(_ code: URLError.Code) -> HomeAssistantFailure {
        HomeAssistantFailure(SmartHomeFailure.transport(code))
    }
}

/// Requests carry the Bearer token, so no redirect is followed: not to another host, not even to the same one.
public typealias HomeAssistantRedirectPolicy = SmartHomeRedirectPolicy

/// What a visible surface reads: each favorite on its own while there are few, otherwise one full list.
public enum HomeAssistantReadPlan: Equatable, Sendable {
    /// Above this many favorites one `GET /api/states` is cheaper than a request per favorite.
    public static let perEntityLimit = 12
    /// Requests per favorite in flight at once.
    public static let concurrency = 4

    case none
    case entities([String])
    case full

    public static func polling(favorites: [String]) -> HomeAssistantReadPlan {
        if favorites.isEmpty { return .none }
        return favorites.count > perEntityLimit ? .full : .entities(favorites)
    }
}

/// Connection address and favorites; the token lives only in the Keychain.
public struct HomeAssistantSettings: Codable, Equatable, Sendable {
    public static let maximumFavorites = 24
    /// Normalized base URL text (`http://host:8123`), empty when not set.
    public var baseURL: String
    /// Entity IDs in the user's order.
    public var favorites: [String] {
        didSet { favorites = Self.normalized(favorites) }
    }

    public init(baseURL: String = "", favorites: [String] = []) {
        self.baseURL = HomeAssistantAPI.normalizedBaseURL(baseURL)?.absoluteString ?? ""
        self.favorites = Self.normalized(favorites)
    }

    private enum CodingKeys: String, CodingKey { case baseURL, favorites }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let url = (try? values.decodeIfPresent(String.self, forKey: .baseURL)) ?? nil
        baseURL = url.flatMap { HomeAssistantAPI.normalizedBaseURL($0, acceptsShorthand: false)?.absoluteString } ?? ""
        let stored = (try? values.decodeIfPresent([String].self, forKey: .favorites)) ?? nil
        favorites = Self.normalized(stored ?? [])
    }

    public var url: URL? { baseURL.isEmpty ? nil : URL(string: baseURL) }

    public func isFavorite(_ entityID: String) -> Bool { favorites.contains(entityID) }

    private static func normalized(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return Array(ids.filter { HomeAssistantAPI.isValidEntityID($0) && seen.insert($0).inserted }.prefix(maximumFavorites))
    }
}

/// Polling cadence while a home surface is on screen; the provider-neutral `SmartPollSchedule` under its first name.
public enum HomeAssistantSchedule {
    public static let visibleInterval = SmartPollSchedule.visibleInterval
    public static let widgetInterval = SmartPollSchedule.widgetInterval
    public static let maximumBackoff = SmartPollSchedule.maximumBackoff

    public static func interval(failures: Int, base: TimeInterval = visibleInterval) -> TimeInterval {
        SmartPollSchedule.interval(failures: failures, base: base)
    }

    public static func base(notchVisible: Bool) -> TimeInterval { SmartPollSchedule.base(for: notchVisible ? .notch : .widget) }
}

public enum HomeAssistantAPI {
    /// A full `/api/states` of a large home is a few MB; anything beyond this is not one.
    public static let maximumBytes = 8_000_000
    public static let maximumEntities = 5_000

    /// A declared body larger than the cap is refused before a byte is buffered; -1 means unknown.
    public static func exceedsSizeLimit(expectedLength: Int64) -> Bool { expectedLength > Int64(maximumBytes) }

    // MARK: Validation

    /// Home Assistant's own port, added when an address is typed without a scheme or port.
    public static let defaultPort = 8123

    /// `http(s)://host[:port]`. Typed without a scheme it reads as `http://` with port 8123 (`192.168.1.20`,
    /// `homeassistant.local`); a Nabu Casa host without a scheme reads as `https://`. A path, query or fragment
    /// copied from the browser is dropped; credentials are refused.
    /// Stored settings pass `acceptsShorthand: false`: only a full address saved earlier is read back.
    public static func normalizedBaseURL(_ text: String, acceptsShorthand: Bool = true) -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 512 else { return nil }
        let schemeless = value.range(of: "://") == nil
        guard acceptsShorthand || !schemeless else { return nil }
        // A mistyped scheme (`http:/ha.local`, `https:ha`) is refused rather than read as a host named `http`.
        if schemeless, value.range(of: "^[a-z]+:/", options: [.regularExpression, .caseInsensitive]) != nil { return nil }
        if schemeless { value = "http://" + value }
        guard let components = URLComponents(string: value),
              var scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.percentEncodedHost?.lowercased(), !host.isEmpty, !host.contains(where: \.isWhitespace),
              host != "http", host != "https",
              components.user == nil, components.password == nil else { return nil }
        var port = components.port
        if let port, !(1...65_535).contains(port) { return nil }
        if schemeless, port == nil {
            if isNabuCasa(host) { scheme = "https" } else { port = defaultPort }
        }
        var normalized = URLComponents()
        normalized.scheme = scheme
        normalized.percentEncodedHost = host
        normalized.port = port
        return normalized.url
    }

    /// Home Assistant Cloud's remote address (`https://<id>.ui.nabu.casa`).
    public static func isNabuCasa(_ host: String) -> Bool { host.hasSuffix(".ui.nabu.casa") }

    /// The page where a user creates a long-lived access token.
    public static func tokenPage(base: URL) -> URL? { URL(string: base.absoluteString + "/profile/security") }

    /// A long-lived access token as Home Assistant shows it: a signed JWT (see `JWTShape`).
    public static func isAccessToken(_ token: String) -> Bool { JWTShape.matches(token) && isValidToken(token) }

    /// Long-lived access tokens are JWTs (~180 characters): printable ASCII without spaces.
    public static func isValidToken(_ token: String) -> Bool {
        (20...4_096).contains(token.count)
            && token.unicodeScalars.allSatisfy { $0.isASCII && $0.value > 0x20 && $0.value < 0x7F }
    }

    /// `domain.object_id` in Home Assistant's slug form, so it is safe in a request path.
    public static func isValidEntityID(_ entityID: String) -> Bool {
        let parts = entityID.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, entityID.count <= 255 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
        }
    }

    public static func domainString(of entityID: String) -> String {
        String(entityID.prefix { $0 != "." })
    }

    public static func domain(of entityID: String) -> HomeAssistantDomain? {
        HomeAssistantDomain(rawValue: domainString(of: entityID))
    }

    static func objectID(_ entityID: String) -> String {
        guard let dot = entityID.firstIndex(of: ".") else { return entityID }
        return entityID[entityID.index(after: dot)...].replacingOccurrences(of: "_", with: " ")
    }

    // MARK: Requests

    private static func request(_ path: String, base: URL, token: String, method: String = "GET", body: Data? = nil) -> URLRequest? {
        guard isValidToken(token), let url = URL(string: base.absoluteString + path) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 10)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    /// `GET /api/` answers `{"message": "API running."}`; the trailing slash is required.
    public static func pingRequest(base: URL, token: String) -> URLRequest? { request("/api/", base: base, token: token) }

    /// `GET /api/config`: version and location name for the connection row.
    public static func configRequest(base: URL, token: String) -> URLRequest? { request("/api/config", base: base, token: token) }

    public static func statesRequest(base: URL, token: String) -> URLRequest? { request("/api/states", base: base, token: token) }

    public static func stateRequest(entityID: String, base: URL, token: String) -> URLRequest? {
        guard isValidEntityID(entityID) else { return nil }
        return request("/api/states/" + entityID, base: base, token: token)
    }

    public static func serviceRequest(_ action: HomeAssistantAction, base: URL, token: String) -> URLRequest? {
        guard isValidEntityID(action.entityID), action.isAllowed else { return nil }
        return request("/api/services/\(action.domain)/\(action.service)", base: base, token: token, method: "POST", body: action.body)
    }

    // MARK: Responses

    public static func isAPIRunning(_ data: Data) -> Bool {
        struct Message: Decodable { var message: String }
        return (try? JSONDecoder().decode(Message.self, from: data))?.message == "API running."
    }

    /// `GET /api/config`; nil without a version.
    public static func parseConfig(_ data: Data) -> HomeAssistantServerInfo? {
        struct Config: Decodable { var version: String?; var location_name: String? }
        guard data.count <= 1_000_000,
              let config = try? JSONDecoder().decode(Config.self, from: data),
              let version = HomeAssistantServer.clean(config.version, limit: 32) else { return nil }
        return HomeAssistantServerInfo(version: version, locationName: HomeAssistantServer.clean(config.location_name, limit: 80))
    }

    /// Supported entities from `GET /api/states`, sorted by name; other domains are dropped.
    public static func parseStates(_ data: Data) throws -> [HomeAssistantEntity] {
        guard data.count <= maximumBytes else { throw HomeAssistantFailure.invalidResponse }
        let raw: [LenientState]
        do { raw = try JSONDecoder().decode([LenientState].self, from: data) } catch { throw HomeAssistantFailure.invalidResponse }
        return raw.prefix(maximumEntities).compactMap(\.entity)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// One entity from `GET /api/states/{entity_id}`; nil for an unsupported domain.
    public static func parseState(_ data: Data) throws -> HomeAssistantEntity? {
        do { return try JSONDecoder().decode(LenientState.self, from: data).entity } catch { throw HomeAssistantFailure.invalidResponse }
    }

    /// A list element that is not a string is skipped, not fatal.
    private struct LenientString: Decodable {
        var value: String?
        init(from decoder: Decoder) throws { value = try? decoder.singleValueContainer().decode(String.self) }
    }

    /// A state object read field by field: a missing or oddly typed attribute drops only that attribute.
    private struct LenientState: Decodable {
        var entity: HomeAssistantEntity?

        private enum Keys: String, CodingKey { case entity_id, state, attributes }
        private enum AttributeKeys: String, CodingKey {
            case friendly_name, device_class, unit_of_measurement, brightness, icon, current_temperature, temperature
            case supported_color_modes, color_mode, color_temp_kelvin, min_color_temp_kelvin, max_color_temp_kelvin, hs_color
            case percentage, percentage_step, preset_modes, preset_mode, supported_features, current_position
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Keys.self)
            guard let entityID = try? values.decode(String.self, forKey: .entity_id), isValidEntityID(entityID),
                  HomeAssistantAPI.domain(of: entityID) != nil else { entity = nil; return }
            let state = (try? values.decode(String.self, forKey: .state)) ?? "unknown"
            let attributes = try? values.nestedContainer(keyedBy: AttributeKeys.self, forKey: .attributes)
            func string(_ key: AttributeKeys) -> String? {
                (try? attributes?.decodeIfPresent(String.self, forKey: key)).flatMap { $0 }.map { String($0.prefix(200)) }
            }
            func number(_ key: AttributeKeys) -> Double? {
                (try? attributes?.decodeIfPresent(Double.self, forKey: key)).flatMap { $0 }.flatMap { $0.isFinite ? $0 : nil }
            }
            func integer(_ key: AttributeKeys) -> Int? {
                number(key).flatMap { abs($0) < 1_000_000 ? Int($0.rounded()) : nil }
            }
            func strings(_ key: AttributeKeys) -> [String] {
                let list = (try? attributes?.decodeIfPresent([LenientString].self, forKey: key)).flatMap { $0 } ?? []
                var seen = Set<String>()
                return Array(list.compactMap { $0.value.flatMap { HomeAssistantServer.clean($0, limit: 64) } }
                    .filter { seen.insert($0).inserted }.prefix(24))
            }
            var hs: HomeAssistantHS?
            if let pair = (try? attributes?.decodeIfPresent([Double].self, forKey: .hs_color)).flatMap({ $0 }), pair.count == 2,
               pair.allSatisfy(\.isFinite) {
                hs = HomeAssistantHS(hue: pair[0], saturation: pair[1])
            }
            entity = HomeAssistantEntity(entityID: entityID, state: String(state.prefix(255)), name: string(.friendly_name),
                                         deviceClass: string(.device_class), unit: string(.unit_of_measurement),
                                         brightness: integer(.brightness), icon: string(.icon),
                                         currentTemperature: number(.current_temperature), targetTemperature: number(.temperature),
                                         supportedColorModes: strings(.supported_color_modes),
                                         colorMode: string(.color_mode).map { String($0.prefix(16)) },
                                         colorTempKelvin: integer(.color_temp_kelvin),
                                         minColorTempKelvin: integer(.min_color_temp_kelvin),
                                         maxColorTempKelvin: integer(.max_color_temp_kelvin), hsColor: hs,
                                         percentage: integer(.percentage), percentageStep: number(.percentage_step),
                                         presetModes: strings(.preset_modes),
                                         presetMode: string(.preset_mode).map { String($0.prefix(64)) },
                                         supportedFeatures: integer(.supported_features),
                                         currentPosition: integer(.current_position))
        }
    }
}

/// Short setup steps: the address, then a long-lived token from the user's profile.
public enum HomeAssistantSetupGuide {
    /// String-catalog keys; menu names stay as Home Assistant prints them.
    public static let steps = ["setup.home.url", "setup.home.profile", "setup.home.token"]
    // https://www.home-assistant.io/docs/authentication/#your-account-profile
    public static let link = MetricsSetupGuide.Link(titleKey: "setup.home.docs",
                                                    url: URL(string: "https://www.home-assistant.io/docs/authentication/")!)
}

/// What `GET /api/config` says about the connected server.
public struct HomeAssistantServerInfo: Equatable, Sendable {
    public var version: String
    public var locationName: String?

    public init(version: String, locationName: String? = nil) {
        self.version = version
        self.locationName = locationName
    }
}

/// A Home Assistant found on the local network through its `_home-assistant._tcp` Bonjour service.
/// TXT keys follow Home Assistant's zeroconf integration: `location_name`, `uuid`, `version`, `base_url`,
/// `internal_url`, `external_url`. Values come from the network: each is trimmed and capped, URLs normalized.
public struct HomeAssistantServer: Identifiable, Equatable, Sendable {
    public static let serviceType = "_home-assistant._tcp"

    /// The Bonjour service name, the instance UUID and the announced local address: the same server seen on
    /// Wi-Fi and Ethernet is one row, while a second announcement under the same name and UUID with another
    /// address is listed separately, never merged into the first.
    public var id: String
    public var name: String
    public var version: String?
    public var internalURL: URL?
    public var baseURL: URL?
    public var externalURL: URL?
    /// `http://host:port` of the peer the service resolved to.
    public var resolvedURL: URL?

    public init(id: String, name: String, version: String? = nil, internalURL: URL? = nil, baseURL: URL? = nil,
                externalURL: URL? = nil, resolvedURL: URL? = nil) {
        self.id = id
        self.name = name
        self.version = version
        self.internalURL = internalURL
        self.baseURL = baseURL
        self.externalURL = externalURL
        self.resolvedURL = resolvedURL
    }

    /// Reads a browse result; nil for an empty service name.
    public init?(serviceName: String, txt: [String: String]) {
        guard let service = Self.clean(serviceName, limit: 80) else { return nil }
        func url(_ key: String) -> URL? {
            guard let text = Self.clean(txt[key], limit: 512), text.contains("://") else { return nil }
            return HomeAssistantAPI.normalizedBaseURL(text)
        }
        let internalURL = url("internal_url"), baseURL = url("base_url")
        let uuid = Self.clean(txt["uuid"], limit: 64) ?? ""
        let announced = [internalURL, baseURL].compactMap { $0?.absoluteString }.joined(separator: " ")
        self.init(id: [service, uuid, announced].joined(separator: "\u{1F}"),
                  name: Self.clean(txt["location_name"], limit: 80) ?? service,
                  version: Self.clean(txt["version"], limit: 32),
                  internalURL: internalURL, baseURL: baseURL, externalURL: url("external_url"))
    }

    /// The address one tap fills in. TXT values are not tied to the device that sent them, so an announced
    /// address counts only when it is on the local network (`.local`, a private or link-local IP) or is the
    /// resolved peer itself; otherwise the resolved peer address. The external address is never used.
    public var url: URL? {
        let peer = resolvedURL?.host(percentEncoded: false).map(Self.bareHost)
        for candidate in [internalURL, baseURL] {
            guard let candidate, let host = candidate.host(percentEncoded: false) else { continue }
            if Self.isLocalNetworkHost(host) || (peer != nil && Self.bareHost(host) == peer) { return candidate }
        }
        return resolvedURL
    }

    /// No local address yet: the service is resolved to its peer.
    public var needsResolving: Bool { url == nil }

    /// The full `scheme://host:port` for the list row.
    public var displayAddress: String? { url?.absoluteString }

    /// `.local` names, RFC 1918 and link-local IPv4, and unique-local or link-local IPv6.
    public static func isLocalNetworkHost(_ host: String) -> Bool { SmartHomeNetwork.isLocalNetworkHost(host) }

    private static func bareHost(_ host: String) -> String { SmartHomeNetwork.bareHost(host) }

    /// `http://host:port` for a resolved service. An IPv6 zone (`%en0`) stays, percent-encoded (RFC 6874), so a
    /// link-local address still names its interface.
    public static func resolvedURL(host: String, port: Int) -> URL? {
        var value = host.trimmingCharacters(in: .whitespaces)
        var zone = ""
        if let mark = value.firstIndex(of: "%") {
            let name = value[value.index(after: mark)...]
            if value.contains(":"), !name.isEmpty, name.count <= 16,
               name.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.alphanumerics.contains($0) }) {
                zone = "%25" + name
            }
            value = String(value[..<mark])
        }
        while value.hasSuffix(".") { value.removeLast() }
        guard !value.isEmpty, (1...65_535).contains(port) else { return nil }
        let shown = value.contains(":") ? "[\(value)\(zone)]" : value
        return HomeAssistantAPI.normalizedBaseURL("http://\(shown):\(port)")
    }

    /// Printable, trimmed and at most `limit` characters; nil when empty.
    public static func clean(_ text: String?, limit: Int) -> String? {
        guard let text else { return nil }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        let trimmed = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(limit))
    }
}

/// A compact JSON Web Token: three dot-separated base64url segments whose header decodes to a JSON object with
/// `alg`, at least 100 characters, so dotted words, versions and file names never match. Home Assistant's
/// long-lived access tokens have this shape; the clipboard history's secret filter uses it too.
public enum JWTShape {
    public static let minimumLength = 100
    public static let maximumLength = 4_096

    public static func matches(_ text: String) -> Bool {
        guard (minimumLength...maximumLength).contains(text.utf8.count) else { return false }
        let bytes = Array(text.utf8)
        let parts = bytes.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(isBase64URL) }),
              let header = decode(parts[0]),
              let object = try? JSONSerialization.jsonObject(with: header) as? [String: Any] else { return false }
        return object["alg"] is String
    }

    private static func isBase64URL(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "_"): true
        default: false
        }
    }

    private static func decode(_ segment: ArraySlice<UInt8>) -> Data? {
        var text = String(decoding: segment, as: UTF8.self)
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text.append("=") }
        return Data(base64Encoded: text)
    }
}
