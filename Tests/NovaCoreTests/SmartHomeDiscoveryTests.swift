import Foundation
import Testing
import NovaCore

/// Stands in for the providers: Hue by `bridgeid`, Shelly Gen1 by name on `_http._tcp`, Home Assistant by its TXT URL.
private func fixtureClassify(_ service: DiscoveredService) -> SmartHomeCandidate? {
    switch service.type {
    case "_hue._tcp":
        guard let id = service.txt["bridgeid"], let host = service.host else { return nil }
        return SmartHomeCandidate(provider: .hue, accountID: id, name: service.name, host: host, port: 443, usesTLS: true,
                                  pairing: .linkButton(seconds: 30))
    case "_shelly._tcp", "_http._tcp":
        guard service.name.lowercased().hasPrefix("shelly"), let host = service.host else { return nil }
        let id = service.name.lowercased().replacingOccurrences(of: "shelly", with: "")
        return SmartHomeCandidate(provider: .shelly, accountID: id, name: service.name, host: host, pairing: .password(optional: true))
    case "_home-assistant._tcp":
        guard let url = service.txt["internal_url"].flatMap(URL.init(string:)), let host = url.host() else { return nil }
        return SmartHomeCandidate(provider: .homeAssistant, accountID: host, name: service.name, host: host, port: url.port,
                                  pairing: .token)
    default:
        return nil
    }
}

@Test func scanBrowsesEveryProviderTypeAndTheInfoTypes() {
    let types = SmartHomeDiscoveryRules.allTypes
    #expect(Set(types).isSuperset(of: SmartHomeProviderID.allBonjourTypes))
    for info in SmartHomeInfoService.allCases { #expect(types.contains(info.rawValue)) }
    #expect(types.count == Set(types).count)
    #expect(types.contains("_matterc._udp") && types.contains("_hap._tcp"))
    // Only the registered providers' types are browsed, the info types always.
    let onlyHue = SmartHomeDiscoveryRules.browsedTypes(providers: [.hue])
    #expect(onlyHue.first == "_hue._tcp" && !onlyHue.contains("_wled._tcp") && onlyHue.contains("_sonos._tcp"))
}

@Test func onlyLikelyDevicesAreResolved() {
    #expect(SmartHomeDiscoveryRules.worthResolving(DiscoveredService(name: "Hue Bridge", type: "_hue._tcp")))
    #expect(SmartHomeDiscoveryRules.worthResolving(DiscoveredService(name: "shelly1-AB12", type: "_http._tcp")))
    #expect(!SmartHomeDiscoveryRules.worthResolving(DiscoveredService(name: "HP LaserJet", type: "_http._tcp")))
    #expect(!SmartHomeDiscoveryRules.worthResolving(DiscoveredService(name: "Living Room", type: "_airplay._tcp")))
    #expect(!SmartHomeDiscoveryRules.worthResolving(DiscoveredService(name: "Hue Bridge", type: "_hue._tcp", host: "192.168.1.4", port: 443)))
}

@Test func candidatesFoldAndKeepTheirFirstSeenOrder() {
    let services = [
        DiscoveredService(name: "shellyplus1-A1", type: "_shelly._tcp", host: "192.168.1.30", port: 80),
        DiscoveredService(name: "Hue Bridge", type: "_hue._tcp", txt: ["bridgeid": "B1"], host: "192.168.1.40", port: 443),
        // The same Shelly through `_http._tcp`, and the bridge on a second interface: one row each.
        DiscoveredService(name: "shellyplus1-A1", type: "_http._tcp", host: "192.168.1.30", port: 80),
        DiscoveredService(name: "Hue Bridge", type: "_hue._tcp", domain: "local", txt: ["bridgeid": "B1"], host: "fe80::1", port: 443),
        // A printer on `_http._tcp` is nobody's.
        DiscoveredService(name: "HP LaserJet", type: "_http._tcp", host: "192.168.1.9", port: 80),
    ]
    let hueKey = SmartHomeAccountKey(provider: .hue, accountID: "B1")
    let result = SmartHomeScanClassifier.classify(services, connected: [hueKey], classify: fixtureClassify)
    #expect(result.candidates.map(\.candidate.provider) == [.shelly, .hue])
    #expect(result.candidates.map(\.isConnected) == [false, true])
    #expect(result.candidates[1].candidate.host == "192.168.1.40")
    #expect(result.unsupported.isEmpty && !result.isEmpty)
}

@Test func candidatesAtPublicAddressesAreDropped() {
    // A TXT record can point anywhere; only a local address, or the peer the service resolved to, is trusted.
    let spoof = DiscoveredService(name: "Ev", type: "_home-assistant._tcp", txt: ["internal_url": "http://8.8.8.8:8123"],
                                  host: "192.168.1.5", port: 8123)
    #expect(SmartHomeScanClassifier.classify([spoof], classify: fixtureClassify).candidates.isEmpty)
    let peer = DiscoveredService(name: "Ev", type: "_home-assistant._tcp", txt: ["internal_url": "http://100.64.1.2:8123"],
                                 host: "100.64.1.2", port: 8123)
    #expect(SmartHomeScanClassifier.classify([peer], classify: fixtureClassify).candidates.count == 1)
    let local = DiscoveredService(name: "Ev", type: "_home-assistant._tcp", txt: ["internal_url": "http://homeassistant.local:8123"])
    #expect(SmartHomeScanClassifier.classify([local], classify: fixtureClassify).candidates.first?.candidate.host == "homeassistant.local")
}

@Test func infoServicesBecomeBadgedRowsOncePerDevice() {
    let services = [
        DiscoveredService(name: "Living Room", type: "_airplay._tcp", host: "192.168.1.50"),
        DiscoveredService(name: "Living Room", type: "_hap._tcp", host: "192.168.1.50"),
        DiscoveredService(name: "Kitchen speaker (2)", type: "_googlecast._tcp", txt: ["fn": "Kitchen speaker"]),
        DiscoveredService(name: "kitchen speaker", type: "_sonos._tcp"),
        DiscoveredService(name: "Eve Energy", type: "_matterc._udp"),
        DiscoveredService(name: "\u{0007}  ", type: "_hap._tcp"),
    ]
    let result = SmartHomeScanClassifier.classify(services, classify: fixtureClassify)
    #expect(result.candidates.isEmpty)
    #expect(result.unsupported.map(\.name) == ["Living Room", "Kitchen speaker", "Eve Energy"])
    // HomeKit wins over AirPlay; Sonos over Cast.
    #expect(result.unsupported.map(\.badge) == [.appleHome, .unsupported, .matter])
    #expect(result.unsupported[0].service == .homeKit && result.unsupported[1].service == .sonos)
    #expect(result.unsupported[0].host == "192.168.1.50")
    #expect(SmartHomeUnsupportedBadge.appleHome.titleKey == "home.scan.badge.appleHome")
}

@Test func aDeviceNovaControlsIsNotAlsoListedAsUnsupported() {
    // Hue bridges announce HomeKit too: the HomeKit row folds into the bridge's candidate, by name or by address.
    let services = [
        DiscoveredService(name: "Hue Bridge - 123456", type: "_hap._tcp", host: "192.168.1.40"),
        DiscoveredService(name: "Hue Bridge", type: "_hue._tcp", txt: ["bridgeid": "B1"], host: "192.168.1.40", port: 443),
        DiscoveredService(name: "Nanoleaf Shapes", type: "_hap._tcp"),
        DiscoveredService(name: "Nanoleaf Shapes", type: "_nanoleafapi._tcp", host: "192.168.1.41", port: 16021),
    ]
    let result = SmartHomeScanClassifier.classify(services) { service in
        if service.type == "_nanoleafapi._tcp", let host = service.host {
            return SmartHomeCandidate(provider: .nanoleaf, accountID: "N1", name: service.name, host: host, port: 16021,
                                      pairing: .holdPowerButton(seconds: 30))
        }
        return fixtureClassify(service)
    }
    #expect(result.candidates.count == 2)
    #expect(result.unsupported.isEmpty)
}

@Test func foldedNamesIgnoreCaseAccentsAndDuplicateSuffixes() {
    #expect(SmartHomeScanClassifier.foldedName("Café Lamp (2)") == SmartHomeScanClassifier.foldedName("cafe lamp"))
    #expect(SmartHomeScanClassifier.foldedName("Lamp (x)") != SmartHomeScanClassifier.foldedName("Lamp"))
}

@Test func manualAddressesAreLocalOnly() {
    #expect(SmartHomeManualAddress("192.168.1.40") == SmartHomeManualAddress("192.168.1.40"))
    #expect(SmartHomeManualAddress("192.168.1.40")?.host == "192.168.1.40")
    #expect(SmartHomeManualAddress(" http://192.168.1.40:9123/ ")?.port == 9123)
    #expect(SmartHomeManualAddress("Keylight.LOCAL")?.host == "keylight.local")
    #expect(SmartHomeManualAddress("[fe80::1%en0]:16021")?.host == "fe80::1")
    #expect(SmartHomeManualAddress("[fe80::1%en0]:16021")?.port == 16021)
    #expect(SmartHomeManualAddress("fd00::12")?.port == nil)
    #expect(SmartHomeManualAddress("10.0.0.7:80")?.port == 80)
    for text in ["", "8.8.8.8", "example.com", "192.168.1.40:0", "192.168.1.40:70000", "192.168.1.40/api",
                 "user@192.168.1.40", "192.168.1.40:abc", "127.0.0.1", "my lamp.local", "a_b.local", "[fe80::1",
                 "192.168.1.40?x=1", "2001:db8::1"] {
        #expect(SmartHomeManualAddress(text) == nil, "\(text)")
    }
}

@Test func manualAddressesBecomeTheProvidersService() {
    let address = try! #require(SmartHomeManualAddress("192.168.1.41"))
    let service = SmartHomeProviderID.nanoleaf.manualService(address)
    #expect(service.type == "_nanoleafapi._tcp" && service.host == "192.168.1.41" && service.port == 16021)
    #expect(SmartHomeProviderID.elgato.manualService(SmartHomeManualAddress("192.168.1.42:9999")!).port == 9999)
    for provider in SmartHomeProviderID.allCases { #expect((1...65_535).contains(provider.defaultPort)) }
}

@Test func pairingMethodsPickTheirIllustration() {
    #expect(SmartHomePairingMethod.linkButton(seconds: 30).illustration == .pressLinkButton)
    #expect(SmartHomePairingMethod.holdPowerButton(seconds: 30).illustration == .holdPowerButton)
    #expect(SmartHomePairingMethod.none.illustration == .device)
    #expect(SmartHomePairingMethod.linkButton(seconds: 30).buttonSeconds == 30)
    #expect(SmartHomePairingMethod.holdPowerButton(seconds: 0).buttonSeconds == 1)
    #expect(SmartHomePairingMethod.token.buttonSeconds == nil)
    #expect(SmartHomePairingMethod.password(optional: true).mayNeedSecret && !SmartHomePairingMethod.none.mayNeedSecret)
}

@Test func pairingSuggestsFourControllableFavorites() {
    func device(_ id: String, _ kind: SmartDeviceKind, reachable: Bool = true) -> SmartDevice {
        SmartDevice(id: SmartDeviceID(provider: .hue, accountID: "B1", nativeID: id), name: id, kind: kind,
                    state: SmartDeviceState(reachable: reachable))
    }
    let devices = [device("t", .sensor), device("s", .scene), device("a", .light), device("b", .light, reachable: false),
                   device("c", .plug), device("d", .light), device("e", .fan), device("f", .light)]
    let existing = SmartHomeFavorites([devices[5].id])   // "d"
    let picked = SmartHomeScanSuggestionCheck.ids(SmartHomeFavoriteSuggestion.suggested(from: devices, existing: existing))
    #expect(picked == ["a", "c", "e", "f"])
    #expect(SmartHomeScanSuggestionCheck.ids(SmartHomeFavoriteSuggestion.suggested(from: devices, existing: SmartHomeFavorites(), limit: 6))
            == ["a", "c", "d", "e", "f", "s"])
    let full = SmartHomeFavorites((0..<48).map { SmartDeviceID(provider: .wled, accountID: "w", nativeID: "\($0)") })
    #expect(SmartHomeFavoriteSuggestion.suggested(from: devices, existing: full).isEmpty)
}

private enum SmartHomeScanSuggestionCheck {
    static func ids(_ ids: [SmartDeviceID]) -> [String] { ids.map(\.nativeID) }
}

// MARK: Info.plist

/// `NSBonjourServices` must list every type a scan browses, or macOS silently returns nothing for it.
@Test func infoPlistDeclaresEveryBrowsedBonjourType() throws {
    let plistURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Info-Additions.plist")
    let data = try Data(contentsOf: plistURL)
    let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    let declared = Set(try #require(plist["NSBonjourServices"] as? [String]))
    let needed = Set(SmartHomeProviderID.allBonjourTypes).union(SmartHomeInfoService.allCases.map(\.rawValue))
    #expect(needed.subtracting(declared).isEmpty, "missing: \(needed.subtracting(declared).sorted())")
    #expect(Set(SmartHomeDiscoveryRules.allTypes) == needed)
    let usage = try #require(plist["NSLocalNetworkUsageDescription"] as? String)
    #expect(!usage.isEmpty && !usage.contains("Home Assistant"))
}
