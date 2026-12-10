#if DEBUG
import Foundation

/// Debug gallery only: connections of any provider with fixture devices on the shared store. Nothing reaches the
/// network, the Keychain or stored settings.
extension SmartHomeStore {
    struct GalleryConnection {
        var account: SmartHomeAccount
        var devices: [SmartDevice]
        /// The last read failed this way; with `loaded` the devices stay on screen as before the failure.
        var failure: SmartHomeFailure?
        var loaded = true
    }

    func galleryConnections(_ connections: [GalleryConnection], favorites: [SmartDeviceID], detail: SmartDeviceID? = nil) {
        let settings = SmartHomeSettings(accounts: connections.map(\.account), favorites: SmartHomeFavorites(favorites))
        var secrets: [String: SecretState] = [:]
        var statuses: [SmartHomeAccountKey: AccountStatus] = [:]
        var catalogs: [SmartHomeAccountKey: [SmartDevice]] = [:]
        for connection in connections {
            let key = connection.account.key
            if connection.account.hasSecret, let scope = secretScope(for: connection.account) { secrets[scope] = .saved }
            var status = AccountStatus()
            status.failure = connection.failure
            status.loaded = connection.loaded
            status.catalogLoaded = connection.loaded
            statuses[key] = status
            catalogs[key] = connection.devices
        }
        galleryFixture(settings: settings, devices: connections.flatMap(\.devices), catalogs: catalogs, secrets: secrets,
                       statuses: statuses, detail: detail)
    }
}
#endif
