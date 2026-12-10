import Foundation

// Home Assistant on the provider-neutral model: entities become `SmartDevice`s, `SmartAction`s become service
// calls, and the saved address becomes a `SmartHomeAccount`.

extension HomeAssistantDomain {
    public var smartKind: SmartDeviceKind {
        switch self {
        case .light: .light
        case .switch: .switch
        case .fan: .fan
        case .cover: .cover
        case .climate: .climate
        case .sensor: .sensor
        case .binarySensor: .binarySensor
        case .scene: .scene
        case .script: .script
        case .mediaPlayer: .media
        case .lock: .lock
        case .inputBoolean: .switch
        case .button: .script
        }
    }
}

extension HomeAssistantAPI {
    /// The account ID of a Home Assistant connection: its host when first saved (lowercased, without brackets or
    /// port), `default` without an address. It stays when the address later changes, so favorites keep working.
    public static func serverKey(baseURL: String) -> String {
        guard let url = normalizedBaseURL(baseURL, acceptsShorthand: false), let host = url.host(percentEncoded: false) else {
            return "default"
        }
        let bare = SmartHomeNetwork.bareHost(host)
        return bare.isEmpty ? "default" : bare
    }
}

extension SmartHomeAccount {
    /// A Home Assistant connection for a normalized base URL; nil without a valid one.
    public init?(homeAssistantBaseURL baseURL: String, accountID: String, displayName: String = "Home Assistant",
                 hasSecret: Bool = false, addedAt: Date, awaitingVerification: Bool = false) {
        guard let url = HomeAssistantAPI.normalizedBaseURL(baseURL, acceptsShorthand: false),
              let host = url.host(percentEncoded: true), !host.isEmpty else { return nil }
        // The percent-encoded host keeps an IPv6 zone (`%25en0`) that `baseURL` puts back as written.
        let bare = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        self.init(provider: .homeAssistant, accountID: accountID, displayName: displayName, host: bare, port: url.port,
                  usesTLS: url.scheme == "https", hasSecret: hasSecret, addedAt: addedAt, awaitingVerification: awaitingVerification)
    }
}

extension SmartDevice {
    /// `entity` as a device of the Home Assistant connection `accountID`, in `room` (its area) when known. Domains
    /// map to kinds, features to capabilities; locks and climate stay read-only, a cover opens, closes and stops
    /// (and moves to a position when it reports `SET_POSITION`), a button is pressed.
    public init(homeAssistant entity: HomeAssistantEntity, accountID: String, room: String? = nil) {
        let domain = entity.domain
        let kind = domain?.smartKind ?? .sensor
        var capabilities: SmartCapabilities = []
        switch domain {
        case .light:
            capabilities = .power
            if entity.supportsBrightness { capabilities.insert(.brightness) }
            if entity.supportsColorTemperature { capabilities.insert(.colorTemperature) }
            if entity.supportsColor { capabilities.insert(.color) }
        case .switch, .inputBoolean: capabilities = .power
        case .fan:
            capabilities = .power
            if entity.supportsSpeed { capabilities.insert(.speed) }
            if entity.supportsPresets { capabilities.insert(.presets) }
        case .mediaPlayer: capabilities = [.power, .mediaPlayback]
        case .cover:
            capabilities = .openClose
            if entity.supportsPosition { capabilities.insert(.position) }
        case .scene, .script, .button: capabilities = .activate
        case .climate: capabilities = [.temperatureReading, .targetTemperature]
        case .sensor: capabilities = entity.deviceClass == "temperature" ? .temperatureReading : []
        case .lock: capabilities = .lockStateReadOnly
        case .binarySensor, nil: capabilities = []
        }

        let state = entity.state
        // A scene or button never used yet reads `unknown` (its state is the last activation time); it can
        // still be pressed. Only `unavailable` takes it away.
        let reachable = domain == .scene || domain == .button ? !state.isEmpty && state != "unavailable" : entity.isAvailable
        let isOn: Bool? = switch domain {
        case .light, .switch, .fan, .binarySensor, .inputBoolean: state == "on"
        case .mediaPlayer: !["off", "standby"].contains(state)
        case .climate: state != "off"
        default: nil
        }
        var colorMode: SmartColorMode?
        if domain == .light {
            if let mode = entity.colorMode {
                colorMode = mode == "color_temp" ? .temperature : entity.showsColor ? .color : nil
            } else if entity.showsColor {
                colorMode = .color
            }
        }
        var reading: SmartReading?
        switch domain {
        case .sensor: reading = SmartReading(value: Double(state), text: state, unit: entity.unit)
        case .climate: reading = entity.currentTemperature.map { SmartReading(value: $0) }
        default: break
        }
        let symbol: String? = domain == .fan && Self.isPurifier(entity) ? "air.purifier.fill"
            : domain == .button ? HomeAssistantDomain.button.symbol : nil

        self.init(id: SmartDeviceID(provider: .homeAssistant, accountID: accountID, nativeID: entity.entityID),
                  name: entity.name, room: room, kind: kind, capabilities: capabilities,
                  state: SmartDeviceState(reachable: reachable, isOn: isOn, brightness: entity.brightnessPercent,
                                          kelvin: entity.colorTempKelvin, kelvinMin: entity.minColorTempKelvin,
                                          kelvinMax: entity.maxColorTempKelvin, hs: entity.hsColor, colorMode: colorMode,
                                          speed: entity.percentage, speedStep: entity.percentageStep,
                                          presets: entity.presetModes, preset: entity.presetMode,
                                          position: domain == .cover ? entity.currentPosition : nil,
                                          cover: domain == .cover ? SmartCoverState(rawValue: state) : nil,
                                          lock: domain == .lock ? SmartLockState(rawValue: state) : nil,
                                          playback: domain == .mediaPlayer ? SmartPlayback(rawValue: state) : nil,
                                          reading: reading, targetTemperature: entity.targetTemperature, rawState: state),
                  deviceClass: entity.deviceClass, symbol: symbol)
    }

    /// A favorite Home Assistant did not report: its name from the entity ID, shown as unavailable.
    public static func homeAssistantPlaceholder(_ id: SmartDeviceID) -> SmartDevice {
        SmartDevice(homeAssistant: HomeAssistantEntity(entityID: id.nativeID, state: "unavailable"), accountID: id.accountID)
    }

    /// Fans that say they are air purifiers (by icon, ID or name) get the purifier glyph.
    private static func isPurifier(_ entity: HomeAssistantEntity) -> Bool {
        let hints = [entity.icon ?? "", entity.entityID, entity.name.lowercased()]
        return hints.contains { text in
            ["air-purifier", "air_purifier", "purifier", "temizleyici", "air_cleaner"].contains { text.contains($0) }
        }
    }
}

extension HomeAssistantAction {
    /// The service call for `action` on `entityID`; nil when the call is not allowed for the entity's domain
    /// (climate and locks stay read-only).
    public init?(_ action: SmartAction, entityID: String) {
        let kind: Kind
        switch action.clamped {
        case .toggle: kind = .toggle
        case .turnOn: kind = .turnOn
        case .turnOff: kind = .turnOff
        case .brightness(let percent): kind = .brightness(percent)
        case .kelvin(let kelvin): kind = .colorTemperature(kelvin)
        case .color(let hue, let saturation): kind = .color(hue: hue, saturation: saturation)
        case .speed(let percent): kind = .fanPercentage(percent)
        case .preset(let mode): kind = .fanPreset(mode)
        case .activate: kind = .activate
        case .open: kind = .openCover
        case .close: kind = .closeCover
        case .stop: kind = .stopCover
        case .position(let percent): kind = .coverPosition(percent)
        }
        self.init(entityID: entityID, kind: kind)
        guard HomeAssistantAPI.isValidEntityID(entityID), isAllowed else { return nil }
    }
}

extension HomeAssistantServer {
    /// The provider-neutral candidate for this server: its address, keyed by its host like a saved connection.
    public var candidate: SmartHomeCandidate? {
        guard let url, let account = SmartHomeAccount(homeAssistantBaseURL: url.absoluteString,
                                                      accountID: HomeAssistantAPI.serverKey(baseURL: url.absoluteString),
                                                      displayName: name, addedAt: Date()) else { return nil }
        return SmartHomeCandidate(provider: .homeAssistant, accountID: account.accountID, name: name, host: account.host,
                                  port: account.port, usesTLS: account.usesTLS, detail: version, pairing: .token)
    }
}
