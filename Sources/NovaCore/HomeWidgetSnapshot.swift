import CryptoKit
import Foundation

/// Builds the native widgets' home section from the app's devices (app side only; the extension never sees a
/// `SmartDevice`). Tiles carry an opaque ID: an HMAC of the device ID under a per-install salt, so the provider's IDs
/// (a Home Assistant host among them) never reach the shared container, and a tap maps back only to a favorite.
public enum HomeWidgetSnapshot {
    /// The opaque, stable tile ID of a device: 32 hex characters.
    public static func tileID(_ id: SmartDeviceID, salt: Data) -> String {
        let code = HMAC<SHA256>.authenticationCode(for: Data(id.stringValue.utf8), using: SymmetricKey(data: salt))
        return code.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// The favorite a tapped tile stands for; nil for anything else.
    public static func resolve(_ tileID: String, among ids: [SmartDeviceID], salt: Data) -> SmartDeviceID? {
        guard tileID.count == 32 else { return nil }
        return ids.first { self.tileID($0, salt: salt) == tileID }
    }

    /// What a tap on the tile sends; nil when the widget may not act on it (locks, sensors, unreachable devices).
    /// Scenes and scripts run only through `activateHomeScene`.
    public static func tapAction(for device: SmartDevice, scene: Bool) -> SmartAction? {
        let action: SmartAction = scene ? .activate : device.primaryAction
        guard device.kind != .lock, (action == .activate) == scene, action.isAllowed(on: device) else { return nil }
        return action
    }

    /// The tile for one device. `stateText` is the app's localized state word; `pending` while a call runs.
    public static func tile(_ device: SmartDevice, salt: Data, stateText: String, pending: Bool = false,
                            hosts: [String] = []) -> WidgetSnapshot.HomeTileSnapshot {
        let scene = device.kind == .scene || device.kind == .script
        let on = device.isActive
        return .init(id: tileID(device.id, salt: salt), name: scrub(device.name, hosts: hosts),
                     room: device.room.map { scrub($0, hosts: hosts) }, symbol: device.tileSymbol(on: on),
                     kind: device.kind.rawValue, isOn: on, level: level(device), stateText: scrub(stateText, hosts: hosts),
                     tintRGB: on || scene ? tint(device) : nil,
                     interactive: tapAction(for: device, scene: scene) != nil, isScene: scene,
                     available: device.isAvailable, pending: pending)
    }

    /// The section for the favorites in order. Without `.ok` or `.stale` no device is written.
    public static func section(status: WidgetSnapshot.HomeStatus, updatedAt: Date, privateMode: Bool, favorites: [SmartDevice],
                               salt: Data, stateText: (SmartDevice) -> String, pending: (SmartDevice) -> Bool = { _ in false },
                               hosts: [String] = []) -> WidgetSnapshot.HomeSection {
        let catalog = favorites.prefix(WidgetSnapshot.HomeSection.maxCatalog).map {
            tile($0, salt: salt, stateText: privateMode ? "" : stateText($0), pending: pending($0), hosts: hosts)
        }
        return .init(status: status, updatedAt: updatedAt, privateMode: privateMode,
                     tiles: Array(catalog.prefix(WidgetSnapshot.HomeSection.maxTiles)), favoriteCount: favorites.count,
                     catalog: catalog)
    }

    // MARK: Pieces

    /// Brightness of a lit dimmable light, speed of a running fan, a cover's position.
    static func level(_ device: SmartDevice) -> Double? {
        guard device.isAvailable else { return nil }
        switch device.kind {
        case .light: return device.isActive && device.supportsBrightness ? device.brightnessPercent.map { Double($0) / 100 } : nil
        case .fan: return device.isActive && device.supportsSpeed ? device.speedPercent.map { Double($0) / 100 } : nil
        case .cover: return device.state.position.map { Double($0) / 100 }
        default: return nil
        }
    }

    /// A light's own color nudged toward white (as the notch fills it); otherwise the kind's accent.
    static func tint(_ device: SmartDevice) -> [Double] {
        if device.kind == .light {
            let rgb = SmartLightColor.rgb(of: device) ?? SmartLightColor.RGB(red: 1, green: 0.76, blue: 0.42)
            return [rgb.red, rgb.green, rgb.blue].map { $0 + (1 - $0) * 0.12 }
        }
        switch device.kind {
        case .switch, .plug: return [0.45, 0.8, 1]
        case .fan: return [0.38, 0.82, 0.98]
        case .cover: return [0.6, 0.75, 1]
        case .climate: return [1, 0.6, 0.4]
        case .media: return [0.85, 0.6, 1]
        case .lock: return [1, 0.62, 0.3]
        case .binarySensor: return [0.5, 0.9, 0.6]
        case .scene, .script: return [0.8, 0.7, 1]
        case .light, .sensor: return [1, 0.8, 0.35]
        }
    }

    /// A name that spells out a connection's address (a device named after its IP) is left out.
    static func scrub(_ text: String, hosts: [String]) -> String {
        for host in hosts where host.count >= 3 && text.localizedCaseInsensitiveContains(host) { return "" }
        return text
    }
}
