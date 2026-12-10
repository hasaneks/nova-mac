import SwiftUI

/// Short, localized words for device states; providers' raw values stay out of the UI where a word exists.
@MainActor enum HomeText {
    static let symbol = "house.fill"

    /// Home Assistant keeps its own wording (token, its name); other providers get device wording.
    static func failure(_ failure: SmartHomeFailure, provider: SmartHomeProviderID = .homeAssistant) -> String {
        let homeAssistant = provider == .homeAssistant
        switch failure {
        case .notConfigured: return L("status.notConfigured")
        case .invalidCredentials: return L(homeAssistant ? "home.error.invalidToken" : "home.error.invalidCredentials")
        case .unreachable: return L(homeAssistant ? "home.error.unreachable" : "home.error.unreachableDevice")
        case .notFound: return L("home.error.notFound")
        case .server: return L("revenue.error.server")
        case .invalidResponse: return L("revenue.error.invalidResponse")
        case .redirect: return L("home.error.redirect")
        case .insecureConnection: return L("home.error.insecure")
        case .untrustedCertificate: return L("home.error.certificate")
        case .notLocal: return L("home.error.notLocal")
        case .unsupported: return L("home.error.unsupported")
        case .rateLimited: return L("home.error.rateLimited")
        case .locked: return L("revenue.keychainLocked")
        case .pairingTimedOut: return L("home.error.pairingTimeout")
        }
    }

    static func failureSymbol(_ failure: SmartHomeFailure) -> String {
        switch failure {
        case .invalidCredentials: "key.slash"
        case .insecureConnection: "lock.open.fill"
        case .untrustedCertificate: "lock.trianglebadge.exclamationmark.fill"
        case .redirect: "arrow.uturn.right"
        case .locked: "lock.fill"
        default: "wifi.exclamationmark"
        }
    }

    static func kind(_ kind: SmartDeviceKind) -> String { L(kind.localizationKey) }

    static func provider(_ provider: SmartHomeProviderID) -> String { L(provider.displayNameKey) }

    static func number(_ value: Double, locale: Locale) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
    }

    static func state(_ device: SmartDevice, locale: Locale) -> String {
        guard device.isAvailable else { return L("home.state.unavailable") }
        let state = device.state
        switch device.kind {
        case .light:
            if let percent = device.brightnessPercent { return NotchLive.percent(Double(percent), locale: locale) }
            return onOff(device.isActive)
        case .fan:
            guard device.isActive else { return onOff(false) }
            let speed = device.supportsSpeed ? device.speedPercent.map { NotchLive.percent(Double($0), locale: locale) } : nil
            let mode = device.supportsPresets ? state.preset.map(preset) : nil
            let parts = [speed, mode].compactMap { $0 }
            return parts.isEmpty ? onOff(true) : parts.joined(separator: " · ")
        case .switch, .plug: return onOff(device.isActive)
        case .binarySensor:
            if ["door", "window", "opening", "garage_door"].contains(device.deviceClass ?? "") {
                return L(device.isActive ? "home.state.open" : "home.state.closed")
            }
            return onOff(device.isActive)
        case .cover:
            // Stopped part-way: where it stands says more than "open".
            if device.supportsPosition, !device.isMoving, let position = state.position, (1...99).contains(position) {
                return NotchLive.percent(Double(position), locale: locale)
            }
            if let cover = state.cover { return L("home.state." + cover.rawValue) }
            return state.rawState ?? ""
        case .lock:
            switch state.lock {
            case .locked?, .unlocked?: return L("home.state." + (state.lock?.rawValue ?? ""))
            default: return state.rawState ?? ""
            }
        case .media:
            if let playback = state.playback { return L("home.state." + playback.rawValue) }
            return onOff(device.isActive)
        case .climate:
            let current = state.reading?.value.map { number($0, locale: locale) + "°" }
            let target = state.targetTemperature.map { number($0, locale: locale) + "°" }
            if state.isOn == false { return [current, L("home.state.off")].compactMap { $0 }.joined(separator: " · ") }
            return [current, target].compactMap { $0 }.joined(separator: " → ")
        case .sensor:
            guard let reading = state.reading else { return state.rawState ?? "" }
            let value = reading.value.map { number($0, locale: locale) } ?? reading.text
            guard let unit = reading.unit, !unit.isEmpty else { return value }
            return unit == "%" || unit.hasPrefix("°") ? value + unit : value + " " + unit
        case .scene, .script:
            return kind(device.kind)
        }
    }

    private static func onOff(_ on: Bool) -> String { L(on ? "home.state.on" : "home.state.off") }

    /// Common fan preset names in the user's language; any other stays as the device reports it.
    private static let knownPresets: Set<String> = ["auto", "sleep", "manual", "eco", "smart", "turbo", "boost", "normal",
                                                    "quiet", "silent", "natural", "nature", "baby", "breeze"]

    static func preset(_ mode: String) -> String {
        let key = mode.lowercased().trimmingCharacters(in: .whitespaces)
        if knownPresets.contains(key) {
            let shared = ["silent": "quiet", "nature": "natural", "breeze": "natural", "boost": "turbo"][key] ?? key
            return L("home.preset." + shared)
        }
        return mode.prefix(1).uppercased() + mode.dropFirst()
    }

    static func kelvin(_ value: Int, locale: Locale) -> String {
        value.formatted(.number.grouping(.never).locale(locale)) + " K"
    }

    /// Accent per kind for a lit icon.
    static func tint(_ kind: SmartDeviceKind) -> Color {
        switch kind {
        case .light: Color(red: 1, green: 0.8, blue: 0.35)
        case .switch, .plug, .fan: Color(red: 0.45, green: 0.8, blue: 1)
        case .cover: Color(red: 0.6, green: 0.75, blue: 1)
        case .climate: Color(red: 1, green: 0.6, blue: 0.4)
        case .media: Color(red: 0.85, green: 0.6, blue: 1)
        case .lock: Color(red: 1, green: 0.62, blue: 0.3)
        case .binarySensor: Color(red: 0.5, green: 0.9, blue: 0.6)
        case .scene, .script: Color(red: 0.8, green: 0.7, blue: 1)
        case .sensor: Color.white
        }
    }

    /// The reason a home surface shows no tiles, with its glyph; nil when tiles are ready.
    static func availability(_ home: SmartHomeStore) -> (status: String, symbol: String)? {
        switch home.availability {
        case .notConfigured: (L("status.notConfigured"), symbol)
        case .awaitingVerification: (L("home.testNewAddress"), "network")
        case .noFavorites: (L("home.noFavorites"), "star")
        case .failed(let failure, let provider): (self.failure(failure, provider: provider), failureSymbol(failure))
        case .loading(let locked): (locked ? L("revenue.keychainLocked") : L("status.loading"), symbol)
        case .ready: nil
        }
    }

    /// A failed read over data already on screen: tiles stay, a short line says why they may be old. Only when
    /// every connection with shown tiles failed; one failing among live ones badges its own tiles instead.
    static func staleNotice(_ home: SmartHomeStore, shown: [SmartDevice]) -> String? {
        guard home.staleAccounts(shown: shown).isEmpty else { return nil }
        if home.keychainLocked { return L("revenue.keychainLocked") }
        let accounts = Set(shown.map(\.id.account))
        for key in home.settings.accounts.map(\.key) where accounts.contains(key) {
            if let failure = home.status(key).failure { return self.failure(failure, provider: key.provider) }
        }
        return nil
    }

    /// The small badge on a stale tile, for VoiceOver: the state, then why it may be old.
    static func staleValue(_ state: String, failure: SmartHomeFailure?, provider: SmartHomeProviderID) -> String {
        [state, L("home.stale"), failure.map { self.failure($0, provider: provider) }].compactMap { $0 }.joined(separator: ", ")
    }

    /// The detail strip's title line: the room before the device's name when the provider reports one.
    static func room(_ device: SmartDevice) -> String? {
        guard let room = device.room?.trimmingCharacters(in: .whitespacesAndNewlines), !room.isEmpty,
              room.caseInsensitiveCompare(device.name) != .orderedSame else { return nil }
        return room
    }

    /// Lines for VoiceOver and the widget summary: name and state of the first favorites.
    static func summary(_ home: SmartHomeStore, locale: Locale) -> String {
        if let reason = availability(home) { return reason.status }
        return home.favoriteDevices.prefix(4).map { $0.name + " · " + state($0, locale: locale) }.joined(separator: "\n")
    }
}
