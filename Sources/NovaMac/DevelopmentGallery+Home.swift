#if DEBUG
import AppKit
import SwiftUI

/// Debug gallery only: the smart home tab and widget with fixture entities that never reach a Home Assistant,
/// the network or the Keychain, written as `notch-expanded-home*.png` (tiles, one row, light and fan detail strips,
/// everything off, private, setup, no favorites, invalid token, unreachable over shown data, Pro locked; favorites
/// from six providers, a cover's detail strip and one failed connection among live ones) and
/// `styles-home-<state>-<theme>.png` (setup, empty, token and Pro cards; rooms; partial failure). Fixtures go
/// through `SmartHomeStore`.
@MainActor enum HomeGallery {
    static let fixtureURL = "http://homeassistant.local:8123"

    static var entities: [HomeAssistantEntity] {
        [HomeAssistantEntity(entityID: "light.lamba", state: "on", name: "Lamba", brightness: 184,
                             supportedColorModes: ["color_temp", "hs"], colorMode: "color_temp", colorTempKelvin: 2700,
                             minColorTempKelvin: 2000, maxColorTempKelvin: 6535, hsColor: HomeAssistantHS(hue: 28.4, saturation: 65.7)),
         HomeAssistantEntity(entityID: "light.yatak_odasi", state: "on", name: "Yatak odası", brightness: 89,
                             supportedColorModes: ["color_temp", "hs"], colorMode: "hs", minColorTempKelvin: 2700,
                             maxColorTempKelvin: 6500, hsColor: HomeAssistantHS(hue: 272, saturation: 78)),
         HomeAssistantEntity(entityID: "fan.yatak_odasi_f90_max_beyaz_hava_temizleyici", state: "on", name: "Hava temizleyici",
                             percentage: 67, percentageStep: 100.0 / 3, presetModes: ["auto", "sleep", "manual"],
                             presetMode: "sleep", supportedFeatures: 57),
         HomeAssistantEntity(entityID: "light.salon", state: "on", name: "Salon", brightness: 115,
                             supportedColorModes: ["color_temp"], colorMode: "color_temp", colorTempKelvin: 6000,
                             minColorTempKelvin: 2700, maxColorTempKelvin: 6500),
         HomeAssistantEntity(entityID: "light.mutfak", state: "off", name: "Mutfak", supportedColorModes: ["brightness"]),
         HomeAssistantEntity(entityID: "switch.kahve_makinesi", state: "on", name: "Kahve makinesi"),
         HomeAssistantEntity(entityID: "sensor.salon_sicaklik", state: "22.43", name: "Salon sıcaklık",
                             deviceClass: "temperature", unit: "°C"),
         HomeAssistantEntity(entityID: "climate.klima", state: "cool", name: "Klima", currentTemperature: 26.5, targetTemperature: 23),
         HomeAssistantEntity(entityID: "cover.perde", state: "open", name: "Perde"),
         HomeAssistantEntity(entityID: "lock.kapi", state: "locked", name: "Kapı"),
         HomeAssistantEntity(entityID: "switch.priz", state: "unavailable", name: "Balkon prizi"),
         HomeAssistantEntity(entityID: "scene.film", state: "2026-10-18T20:00:00+00:00", name: "Film gecesi"),
         HomeAssistantEntity(entityID: "binary_sensor.pencere", state: "off", name: "Pencere", deviceClass: "window")]
    }

    static var settings: HomeAssistantSettings {
        HomeAssistantSettings(baseURL: fixtureURL, favorites: ["light.lamba", "light.yatak_odasi",
                                                              "fan.yatak_odasi_f90_max_beyaz_hava_temizleyici", "light.salon",
                                                              "light.mutfak", "switch.kahve_makinesi", "sensor.salon_sicaklik",
                                                              "switch.priz"])
    }

    /// The user's own three favorites: two lights and the air purifier.
    static var bedroom: HomeAssistantSettings {
        HomeAssistantSettings(baseURL: fixtureURL, favorites: ["light.lamba", "light.yatak_odasi",
                                                              "fan.yatak_odasi_f90_max_beyaz_hava_temizleyici"])
    }

    /// Rooms of the Home Assistant fixture, as its areas would name them.
    static let rooms = ["light.lamba": "Yatak odası", "light.yatak_odasi": "Yatak odası",
                        "fan.yatak_odasi_f90_max_beyaz_hava_temizleyici": "Yatak odası", "light.salon": "Salon",
                        "light.mutfak": "Mutfak", "switch.kahve_makinesi": "Mutfak", "sensor.salon_sicaklik": "Salon",
                        "climate.klima": "Salon", "cover.perde": "Salon", "lock.kapi": "Giriş", "switch.priz": "Balkon",
                        "binary_sensor.pencere": "Salon"]

    /// The widget style boards draw from this fixture.
    static func prepareWidgets() {
        SmartHomeStore.shared.galleryHomeAssistant(settings: settings, entities: entities, rooms: rooms)
    }

    // MARK: Several providers

    private static let epoch = Date(timeIntervalSince1970: 0)

    private static func account(_ provider: SmartHomeProviderID, _ id: String, host: String, port: Int? = nil,
                                secret: Bool) -> SmartHomeAccount {
        SmartHomeAccount(provider: provider, accountID: id, displayName: id, host: host, port: port, hasSecret: secret, addedAt: epoch)
    }

    private static let homeAssistantAccount = account(.homeAssistant, HomeAssistantAPI.serverKey(baseURL: fixtureURL),
                                                      host: "homeassistant.local", port: 8123, secret: true)
    private static let hueAccount = account(.hue, "001788fffe4a1b2c", host: "192.168.1.20", secret: true)
    private static let shellyAccount = account(.shelly, "shellyplus2pm-a1", host: "192.168.1.31", secret: false)
    private static let wledAccount = account(.wled, "wled-tv", host: "wled-tv.local", secret: false)
    private static let elgatoAccount = account(.elgato, "elgato-key-light", host: "192.168.1.40", port: 9123, secret: false)
    private static let nanoleafAccount = account(.nanoleaf, "nanoleaf-shapes", host: "192.168.1.50", port: 16021, secret: true)

    private static func id(_ account: SmartHomeAccount, _ native: String) -> SmartDeviceID {
        SmartDeviceID(provider: account.provider, accountID: account.accountID, nativeID: native)
    }

    static let hueCeiling = SmartDevice(id: id(hueAccount, "tavan"), name: "Tavan", room: "Salon", kind: .light,
                                        capabilities: [.power, .brightness, .colorTemperature, .color],
                                        state: SmartDeviceState(isOn: true, brightness: 72, kelvin: 3000, kelvinMin: 2000,
                                                                kelvinMax: 6500, colorMode: .temperature))
    static let hueBedside = SmartDevice(id: id(hueAccount, "komodin"), name: "Komodin", room: "Yatak odası", kind: .light,
                                        capabilities: [.power, .brightness, .colorTemperature],
                                        state: SmartDeviceState(isOn: false, kelvinMin: 2200, kelvinMax: 6500))
    static let shellyBlind = SmartDevice(id: id(shellyAccount, "cover:0"), name: "Perde", room: "Salon", kind: .cover,
                                         capabilities: [.openClose, .position],
                                         state: SmartDeviceState(position: 40, cover: .open, rawState: "stopped"))
    static let shellyKettle = SmartDevice(id: id(shellyAccount, "switch:1"), name: "Kettle", room: "Mutfak", kind: .plug,
                                          capabilities: .power, state: SmartDeviceState(isOn: true))
    static let wledStrip = SmartDevice(id: id(wledAccount, "0"), name: "TV şeridi", room: "Salon", kind: .light,
                                       capabilities: [.power, .brightness, .color],
                                       state: SmartDeviceState(isOn: true, brightness: 55, hs: SmartHS(hue: 214, saturation: 86),
                                                               colorMode: .color),
                                       symbol: "light.strip.2.fill")
    static let elgatoKeyLight = SmartDevice(id: id(elgatoAccount, "0"), name: "Key Light", room: "Çalışma odası", kind: .light,
                                            capabilities: [.power, .brightness, .colorTemperature],
                                            state: SmartDeviceState(isOn: true, brightness: 60, kelvin: 4500, kelvinMin: 2900,
                                                                    kelvinMax: 7000, colorMode: .temperature))
    static let nanoleafShapes = SmartDevice(id: id(nanoleafAccount, "panels"), name: "Şekiller", room: "Çalışma odası", kind: .light,
                                            capabilities: [.power, .brightness, .colorTemperature, .color],
                                            state: SmartDeviceState(isOn: true, brightness: 80, hs: SmartHS(hue: 272, saturation: 78),
                                                                    colorMode: .color))
    static let nanoleafSunset = SmartDevice(id: id(nanoleafAccount, "effect:Gün batımı"), name: "Gün batımı", room: "Çalışma odası",
                                            kind: .scene, capabilities: .activate)
    static let purifier = SmartDevice(id: id(homeAssistantAccount, "fan.hava_temizleyici"), name: "Hava temizleyici",
                                      room: "Yatak odası", kind: .fan, capabilities: [.power, .speed, .presets],
                                      state: SmartDeviceState(isOn: true, speed: 67, speedStep: 100.0 / 3,
                                                              presets: ["auto", "sleep", "manual"], preset: "sleep"),
                                      symbol: "air.purifier.fill")
    static let livingTemperature = SmartDevice(id: id(homeAssistantAccount, "sensor.salon_sicaklik"), name: "Sıcaklık", room: "Salon",
                                               kind: .sensor, capabilities: .temperatureReading,
                                               state: SmartDeviceState(reading: SmartReading(value: 22.4, unit: "°C")),
                                               deviceClass: "temperature")

    /// Eight favorites in mixed order across six providers: two notch rows.
    static let multiFavorites = [hueCeiling, shellyBlind, wledStrip, elgatoKeyLight, nanoleafShapes, purifier, hueBedside, shellyKettle]
    /// The widget's rooms board adds a scene and a sensor.
    static let roomFavorites = multiFavorites + [nanoleafSunset, livingTemperature]

    /// Every fixture connection; `failed` marks one connection's last read as failed over the devices it showed.
    static func prepareMultiProvider(favorites: [SmartDevice] = multiFavorites, failed: SmartHomeProviderID? = nil,
                                     detail: SmartDeviceID? = nil) {
        let groups: [(SmartHomeAccount, [SmartDevice])] = [
            (hueAccount, [hueCeiling, hueBedside]), (shellyAccount, [shellyBlind, shellyKettle]), (wledAccount, [wledStrip]),
            (elgatoAccount, [elgatoKeyLight]), (nanoleafAccount, [nanoleafShapes, nanoleafSunset]),
            (homeAssistantAccount, [purifier, livingTemperature])]
        SmartHomeStore.shared.galleryConnections(groups.map { account, devices in
            SmartHomeStore.GalleryConnection(account: account, devices: devices,
                                             failure: account.provider == failed ? .unreachable : nil)
        }, favorites: favorites.map(\.id), detail: detail)
    }

    static func render(store: AppStore, shot: (String, Bool, Bool, NotchTab?, Date?, Bool, Bool) -> Void) {
        let original = store.document.notch
        let home = SmartHomeStore.shared
        var notch = original
        notch.enabledContents.append(.home)
        store.setNotchPreferences(notch)
        let tab = NotchTab.module(.home)

        home.galleryHomeAssistant(settings: settings, entities: entities)
        shot("notch-expanded-home", true, false, tab, nil, false, false)
        home.galleryHomeAssistant(settings: HomeAssistantSettings(baseURL: fixtureURL, favorites: ["light.salon", "cover.perde",
                                                                                            "lock.kapi", "climate.klima"]),
                            entities: entities)
        shot("notch-expanded-home-row", true, false, tab, nil, false, false)
        home.galleryHomeAssistant(settings: settings, entities: entities, detail: "light.lamba", rooms: rooms)
        shot("notch-expanded-home-detail", true, false, tab, nil, false, false)
        home.galleryHomeAssistant(settings: bedroom, entities: entities, detail: "light.yatak_odasi", rooms: rooms)
        shot("notch-expanded-home-detail-color", true, false, tab, nil, false, false)
        home.galleryHomeAssistant(settings: bedroom, entities: entities, detail: "fan.yatak_odasi_f90_max_beyaz_hava_temizleyici",
                                  rooms: rooms)
        shot("notch-expanded-home-detail-fan", true, false, tab, nil, false, false)
        // Favorites from six providers, each tile with its provider's glyph; a Shelly blind's position strip;
        // the Shelly connection down while the others stay live.
        prepareMultiProvider()
        shot("notch-expanded-home-multi", true, false, tab, nil, false, false)
        prepareMultiProvider(detail: shellyBlind.id)
        shot("notch-expanded-home-detail-cover", true, false, tab, nil, false, false)
        prepareMultiProvider(failed: .shelly)
        shot("notch-expanded-home-partial-failure", true, false, tab, nil, false, false)
        home.galleryHomeAssistant(settings: bedroom, entities: entities.map { entity in
            var off = entity
            if entity.domain == .light || entity.domain == .fan { off.state = "off"; off.brightness = nil }
            return off
        })
        shot("notch-expanded-home-off", true, false, tab, nil, false, false)

        // The open detail strip stays hidden in private mode.
        home.galleryHomeAssistant(settings: settings, entities: entities, detail: "light.lamba")
        var hidden = notch
        hidden.hideSensitiveData = true
        store.setNotchPreferences(hidden)
        shot("notch-expanded-home-private", true, false, tab, nil, false, false)
        store.setNotchPreferences(notch)

        home.galleryHomeAssistant(settings: HomeAssistantSettings(), entities: [], tokenSaved: false, loaded: false)
        shot("notch-expanded-home-setup", true, false, tab, nil, false, false)
        home.galleryHomeAssistant(settings: HomeAssistantSettings(baseURL: fixtureURL), entities: entities)
        shot("notch-expanded-home-empty", true, false, tab, nil, false, false)
        home.galleryHomeAssistant(settings: settings, entities: [], failure: .invalidToken, loaded: false)
        shot("notch-expanded-home-token", true, false, tab, nil, false, false)
        home.galleryHomeAssistant(settings: settings, entities: entities, failure: .unreachable)
        shot("notch-expanded-home-unreachable", true, false, tab, nil, false, false)
        // Private with several providers and one down: no glyphs, only the stale badges.
        prepareMultiProvider(failed: .shelly)
        store.setNotchPreferences(hidden)
        shot("notch-expanded-home-multi-private", true, false, tab, nil, false, false)
        store.setNotchPreferences(notch)

        store.setNotchPreferences(original)
    }

    /// Settings › Home and its sheets with fixture connections and scan rows that never reach a device:
    /// `settings-home-<name>-<theme>.png` for the page (connections), the scan sheet (found, denied, empty),
    /// the pairing steps (Hue link button, Nanoleaf power button, password, success, favorites) and Home Assistant's
    /// manage sheet. Fixtures go through `SmartHomeStore`, `SmartHomeDiscovery` and `SmartHomePairing`.
    static func renderSettings(store: AppStore, page: @MainActor (String, AnyView) async -> Void) async {
        let home = SmartHomeStore.shared
        let discovery = SmartHomeDiscovery.shared
        func sheet(_ view: some View) -> AnyView {
            AnyView(view
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
        }

        multiProvider(home)
        await page("home-accounts", AnyView(HomeSettingsPage(store: store)))

        multiProvider(home)
        discovery.galleryFixture(scanResult, status: .searching)
        await page("home-scan", sheet(SmartHomeScanSheet(store: store, discovery: discovery)))
        discovery.galleryFixture(SmartHomeScanResult(), status: .denied)
        await page("home-scan-denied", sheet(SmartHomeScanSheet(store: store, discovery: discovery)))
        discovery.galleryFixture(SmartHomeScanResult(unsupported: Array(scanResult.unsupported.prefix(1))), status: .finished)
        await page("home-scan-empty", sheet(SmartHomeScanSheet(store: store, discovery: discovery)))

        for (name, candidate, phase) in [
            ("pair-hue", hueCandidate, SmartHomePairing.Phase.waitingForButton(remaining: 23)),
            ("pair-nanoleaf", nanoleafCandidate, .waitingForButton(remaining: 18)),
            ("pair-secret", shellyCandidate, .needsSecret),
            ("pair-success", hueCandidate, .paired),
        ] {
            let pairing = SmartHomePairing(candidate: candidate)
            pairing.galleryFixture(phase, secretRejected: name == "pair-secret")
            await page("home-" + name, sheet(SmartHomeScanSheet(store: store, discovery: discovery, initialRoute: .pairing(pairing))))
        }
        let picking = SmartHomePairing(candidate: hueCandidate)
        let hueAccount = hueCandidate.account(hasSecret: true, addedAt: Date(timeIntervalSince1970: 0))
        picking.galleryFixture(.pickFavorites, account: hueAccount, selection: Set(hueDevices.prefix(4).map(\.id)))
        multiProvider(home, hueFavorites: false)
        await page("home-favorites-pick", sheet(SmartHomeScanSheet(store: store, discovery: discovery, initialRoute: .pairing(picking))))

        home.galleryHomeAssistant(settings: settings, entities: entities,
                                  serverInfo: HomeAssistantServerInfo(version: "2026.10.1", locationName: "Ev"))
        let haKey = SmartHomeAccountKey(provider: .homeAssistant, accountID: HomeAssistantAPI.serverKey(baseURL: fixtureURL))
        await page("home-manage", sheet(HomeAccountSheet(store: store, key: haKey)))
        discovery.galleryFixture(SmartHomeScanResult(), status: .idle)
        prepareWidgets()
    }

    // MARK: Multi-provider fixtures

    static let hueCandidate = SmartHomeCandidate(provider: .hue, accountID: "001788fffe6a2b3c", name: "Hue Bridge",
                                                 host: "192.168.1.40", port: 443, usesTLS: true, detail: "BSB002",
                                                 pairing: .linkButton(seconds: 30))
    static let nanoleafCandidate = SmartHomeCandidate(provider: .nanoleaf, accountID: "S19-2A0B", name: "Nanoleaf Shapes",
                                                      host: "192.168.1.41", port: 16021, pairing: .holdPowerButton(seconds: 30))
    static let shellyCandidate = SmartHomeCandidate(provider: .shelly, accountID: "shellyplus1pm-a8032ab12c", name: "Shelly Plus 1PM",
                                                    host: "192.168.1.52", pairing: .password(optional: true))

    static var scanResult: SmartHomeScanResult {
        let ha = SmartHomeCandidate(provider: .homeAssistant, accountID: "homeassistant.local", name: "Ev",
                                    host: "homeassistant.local", port: 8123, pairing: .token)
        return SmartHomeScanResult(
            candidates: [SmartHomeScanCandidate(candidate: hueCandidate, isConnected: false),
                         SmartHomeScanCandidate(candidate: nanoleafCandidate, isConnected: false),
                         SmartHomeScanCandidate(candidate: shellyCandidate, isConnected: false),
                         SmartHomeScanCandidate(candidate: ha, isConnected: true)],
            unsupported: [SmartHomeUnsupportedDevice(name: "Salon HomePod", service: .homeKit),
                          SmartHomeUnsupportedDevice(name: "Eve Energy", service: .matterCommissioning),
                          SmartHomeUnsupportedDevice(name: "Mutfak TV", service: .googleCast)])
    }

    static var hueDevices: [SmartDevice] {
        func light(_ id: String, _ name: String, _ room: String, on: Bool, brightness: Int? = nil) -> SmartDevice {
            SmartDevice(id: SmartDeviceID(provider: .hue, accountID: hueCandidate.accountID, nativeID: id), name: name, room: room,
                        kind: .light, capabilities: [.power, .brightness],
                        state: SmartDeviceState(isOn: on, brightness: brightness))
        }
        return [light("l1", "Tavan", "Salon", on: true, brightness: 180), light("l2", "Abajur", "Salon", on: false),
                light("l3", "Başucu", "Yatak odası", on: true, brightness: 60), light("l4", "Şerit", "Mutfak", on: true, brightness: 255),
                light("l5", "Ayna", "Banyo", on: false), light("l6", "Balkon", "Balkon", on: false)]
    }

    /// Home Assistant (as in the notch fixture), a Hue bridge, a Shelly relay that cannot be reached, and Nanoleaf.
    static func multiProvider(_ home: SmartHomeStore, hueFavorites: Bool = true) {
        let haID = HomeAssistantAPI.serverKey(baseURL: fixtureURL)
        var smart = SmartHomeSettings.migrated(from: settings, pendingHost: nil, now: Date(timeIntervalSince1970: 0))
        let hue = hueCandidate.account(hasSecret: true, addedAt: Date(timeIntervalSince1970: 0))
        let shelly = shellyCandidate.account(hasSecret: false, addedAt: Date(timeIntervalSince1970: 0))
        let nanoleaf = nanoleafCandidate.account(hasSecret: true, addedAt: Date(timeIntervalSince1970: 0))
        for account in [hue, shelly, nanoleaf] { smart.upsert(account) }
        let haDevices = entities.map { SmartDevice(homeAssistant: $0, accountID: haID) }
        let relay = SmartDevice(id: SmartDeviceID(provider: .shelly, accountID: shelly.accountID, nativeID: "switch:0"), name: "Bahçe ışığı",
                                kind: .switch, state: SmartDeviceState(reachable: false))
        let panels = SmartDevice(id: SmartDeviceID(provider: .nanoleaf, accountID: nanoleaf.accountID, nativeID: "panels"),
                                 name: "Altıgenler", room: "Çalışma", kind: .light, capabilities: [.power, .brightness, .color],
                                 state: SmartDeviceState(isOn: true, brightness: 140))
        var ids = smart.favorites.ids.prefix(3).map { $0 }
        if hueFavorites { ids.insert(contentsOf: hueDevices.prefix(2).map(\.id), at: 1) }
        ids.append(panels.id)
        smart.favorites = SmartHomeFavorites(ids)
        func loaded(_ info: SmartHomeAccountInfo? = nil) -> SmartHomeStore.AccountStatus {
            var status = SmartHomeStore.AccountStatus()
            status.loaded = true
            status.catalogLoaded = true
            status.info = info
            return status
        }
        var unreachable = SmartHomeStore.AccountStatus()
        unreachable.failure = .unreachable
        home.galleryFixture(settings: smart, devices: haDevices + hueDevices + [relay, panels],
                            catalogs: [SmartHomeAccountKey(provider: .homeAssistant, accountID: haID): haDevices,
                                       hue.key: hueDevices, shelly.key: [relay], nanoleaf.key: [panels]],
                            secrets: [HomeAssistantProvider.tokenScope: .saved],
                            statuses: [SmartHomeAccountKey(provider: .homeAssistant, accountID: haID):
                                        loaded(SmartHomeAccountInfo(name: "Ev", version: "2026.10.1")),
                                       hue.key: loaded(), shelly.key: unreachable, nanoleaf.key: loaded()])
    }

    /// Setup, no favorites and invalid token cards in both styles, one board each, written through `write`.
    static func renderStates(store: AppStore, theme: Theme, write: (AnyView, String) -> Void) {
        let home = SmartHomeStore.shared
        let states: [(String, () -> Void)] = [
            ("setup", { home.galleryHomeAssistant(settings: HomeAssistantSettings(), entities: [], tokenSaved: false, loaded: false) }),
            ("empty", { home.galleryHomeAssistant(settings: HomeAssistantSettings(baseURL: fixtureURL), entities: entities) }),
            ("token", { home.galleryHomeAssistant(settings: settings, entities: [], failure: .invalidToken, loaded: false) })]
        for (name, apply) in states {
            apply()
            write(AnyView(HomeStatesBoard(store: store).frame(width: 940, height: 256)), "styles-home-\(name)-\(theme.rawValue).png")
        }
        // Rooms across six providers at every board size, then one connection down under each style.
        prepareMultiProvider(favorites: roomFavorites)
        write(AnyView(HomeRoomsBoard(store: store).frame(width: 1640, height: 484)), "styles-home-rooms-\(theme.rawValue).png")
        prepareMultiProvider(favorites: roomFavorites, failed: .shelly)
        write(AnyView(HomeFailureBoard(store: store).frame(width: 1196, height: 728)), "styles-home-partial-failure-\(theme.rawValue).png")
        prepareWidgets()
    }
}

/// The rooms style at the style board's sizes, the tiny dots and a tall card.
private struct HomeRoomsBoard: View {
    @Bindable var store: AppStore

    var body: some View {
        ZStack(alignment: .topLeading) {
            NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance)
            HStack(alignment: .top, spacing: 24) {
                card(CGSize(width: 140, height: 140))
                card(CGSize(width: 200, height: 200))
                card(CGSize(width: 340, height: 200))
                card(CGSize(width: 520, height: 200))
                card(CGSize(width: 340, height: 428))
            }
            .padding(28)
        }
        .environment(\.colorScheme, store.mode.theme == .dark ? .dark : .light)
    }

    private func card(_ size: CGSize) -> some View {
        WidgetCard(widget: WidgetInstance(kind: .home, style: "rooms"), store: store, displayID: "gallery")
            .frame(width: size.width, height: size.height)
    }
}

/// One connection down among live ones, in every style: only its devices carry the badge.
private struct HomeFailureBoard: View {
    @Bindable var store: AppStore

    var body: some View {
        ZStack(alignment: .topLeading) {
            NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance)
            VStack(alignment: .leading, spacing: 24) {
                ForEach(WidgetStyleCatalog.styles(for: .home), id: \.self) { style in
                    HStack(alignment: .top, spacing: 24) {
                        card(style, CGSize(width: 200, height: 200))
                        card(style, CGSize(width: 340, height: 200))
                        card(style, CGSize(width: 520, height: 200))
                    }
                }
            }
            .padding(28)
        }
        .environment(\.colorScheme, store.mode.theme == .dark ? .dark : .light)
    }

    private func card(_ style: String, _ size: CGSize) -> some View {
        WidgetCard(widget: WidgetInstance(kind: .home, style: style), store: store, displayID: "gallery")
            .frame(width: size.width, height: size.height)
    }
}

private struct HomeStatesBoard: View {
    @Bindable var store: AppStore

    var body: some View {
        ZStack(alignment: .topLeading) {
            NovaBackdrop(theme: store.mode.theme, appearance: store.sceneAppearance)
            HStack(alignment: .top, spacing: 24) {
                card("tiles").frame(width: 340, height: 200)
                card("list").frame(width: 340, height: 200)
                card("tiles").frame(width: 140, height: 140)
            }
            .padding(28)
        }
        .environment(\.colorScheme, store.mode.theme == .dark ? .dark : .light)
    }

    private func card(_ style: String) -> some View {
        WidgetCard(widget: WidgetInstance(kind: .home, style: style), store: store, displayID: "gallery")
    }
}
#endif
