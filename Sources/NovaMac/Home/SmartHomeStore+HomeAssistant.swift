import Foundation

/// The Home Assistant settings section on the provider-neutral store: one server, its address and its token.
extension SmartHomeStore {
    var homeAssistant: SmartHomeAccount? { settings.accounts(of: .homeAssistant).first }

    /// The saved address (`http://host:port`), empty when none.
    var homeAssistantBaseURL: String { homeAssistant?.baseURL?.absoluteString ?? "" }

    /// Whether the token is stored; nil until looked up (or while the keychain is locked).
    var homeAssistantTokenSaved: Bool? {
        switch secretState(scope: HomeAssistantProvider.tokenScope) {
        case .saved?: true
        case .missing?: false
        case .locked?, nil: nil
        }
    }

    var homeAssistantStatus: AccountStatus { homeAssistant.map { status($0.key) } ?? AccountStatus() }

    /// The keychain was locked at the token lookup or the last read.
    var homeAssistantKeychainLocked: Bool {
        secretState(scope: HomeAssistantProvider.tokenScope) == .locked || homeAssistantStatus.locked
    }

    var homeAssistantConfigured: Bool { homeAssistant?.baseURL != nil && homeAssistantTokenSaved == true }

    /// The address moved to another host while a token was saved: nothing is sent there until Test succeeds.
    var homeAssistantAwaitingTest: Bool { homeAssistant?.awaitingVerification ?? false }

    var homeAssistantCanRead: Bool { homeAssistant.map { canRead($0.key) } ?? false }

    var homeAssistantCatalog: [SmartDevice] { homeAssistant.map { catalog(for: $0.key) } ?? [] }

    /// Sets the address from the settings field; false when it is not a valid http(s) address. Empty removes the
    /// connection but keeps the token and favorites. Another host with a token saved waits for Test.
    @discardableResult func setHomeAssistantAddress(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if let account = homeAssistant { removeAccount(account.key) }
            return true
        }
        guard let url = HomeAssistantAPI.normalizedBaseURL(trimmed) else { return false }
        // A token saved for (or before) another host is not sent to this one until Test.
        let tokenMayExist = homeAssistantTokenSaved != false
        if let current = homeAssistant {
            guard var next = SmartHomeAccount(homeAssistantBaseURL: url.absoluteString, accountID: current.accountID,
                                              displayName: current.displayName, hasSecret: current.hasSecret,
                                              addedAt: current.addedAt, awaitingVerification: current.awaitingVerification) else { return false }
            guard next.baseURL != current.baseURL else { return true }
            if tokenMayExist, url.host() != current.baseURL?.host() { next.awaitingVerification = true }
            upsertAccount(next)
        } else {
            // Favorites kept from a removed address come back with the new one.
            let accountID = settings.orphanedAccountID(for: .homeAssistant) ?? HomeAssistantAPI.serverKey(baseURL: url.absoluteString)
            guard let account = SmartHomeAccount(homeAssistantBaseURL: url.absoluteString, accountID: accountID,
                                                 hasSecret: homeAssistantTokenSaved == true, addedAt: Date(),
                                                 awaitingVerification: tokenMayExist) else { return false }
            upsertAccount(account)
        }
        return true
    }

    func saveHomeAssistantToken(_ token: String) async -> SecretSaveResult {
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HomeAssistantAPI.isValidToken(value) else { return .invalid }
        return await saveSecret(value, provider: .homeAssistant, accountID: homeAssistant?.accountID ?? "")
    }

    func removeHomeAssistantToken() async {
        await removeSecret(provider: .homeAssistant, accountID: homeAssistant?.accountID ?? "")
    }

    func testHomeAssistant() async {
        guard let account = homeAssistant else { return }
        await test(account.key)
    }

    /// The settings section: the token state, then (when it can read) the full list and the server's name.
    func loadHomeAssistantIfNeeded() async {
        await loadSecretStateIfNeeded(provider: .homeAssistant, accountID: homeAssistant?.accountID ?? "")
        if let account = homeAssistant { await loadCatalogIfNeeded(account.key) }
    }

    #if DEBUG
    /// Debug gallery only: Home Assistant fixtures (saved as before multiple providers) on the shared store.
    func galleryHomeAssistant(settings legacy: HomeAssistantSettings, entities: [HomeAssistantEntity],
                              failure: HomeAssistantFailure? = nil, tokenSaved: Bool = true, loaded: Bool = true,
                              serverInfo: HomeAssistantServerInfo? = nil, pendingHostChange: Bool = false,
                              detail: String? = nil, rooms: [String: String] = [:]) {
        let settings = SmartHomeSettings.migrated(from: legacy, pendingHost: pendingHostChange ? legacy.baseURL : nil,
                                                  now: Date(timeIntervalSince1970: 0))
        let accountID = HomeAssistantAPI.serverKey(baseURL: legacy.baseURL)
        let key = SmartHomeAccountKey(provider: .homeAssistant, accountID: accountID)
        let devices = entities.map { entity in
            var device = SmartDevice(homeAssistant: entity, accountID: accountID)
            device.room = rooms[entity.entityID]
            return device
        }
        var status = AccountStatus()
        status.failure = failure.map(SmartHomeFailure.init)
        status.loaded = loaded
        status.catalogLoaded = loaded
        status.info = serverInfo.map { SmartHomeAccountInfo(name: $0.locationName, version: $0.version) }
        galleryFixture(settings: settings, devices: devices, catalogs: [key: devices],
                       secrets: [HomeAssistantProvider.tokenScope: tokenSaved ? .saved : .missing], statuses: [key: status],
                       detail: detail.map { SmartDeviceID(provider: .homeAssistant, accountID: accountID, nativeID: $0) })
    }
    #endif
}
