import Foundation
import Testing
import NovaCore

@Test func discoveredServicesNormalizeTheirRecord() {
    let service = DiscoveredService(name: "Hue Bridge", type: "_hue._tcp", txt: ["BridgeID": "001788fffe123456", "modelid": "BSB002"],
                                    host: "192.168.1.40", port: 443)
    #expect(service.txt["bridgeid"] == "001788fffe123456" && service.txt["modelid"] == "BSB002")
    #expect(service.isLocal && service.port == 443)
    #expect(service.id == DiscoveredService(name: "Hue Bridge", type: "_hue._tcp").id)
    #expect(!DiscoveredService(name: "x", type: "_wled._tcp", host: "8.8.8.8").isLocal)
    #expect(!DiscoveredService(name: "x", type: "_wled._tcp").isLocal)
    #expect(DiscoveredService(name: "x", type: "_wled._tcp", port: 70_000).port == nil)
}

@Test func candidatesBecomeAccountsWithoutSecrets() {
    let candidate = SmartHomeCandidate(provider: .hue, accountID: "001788fffe123456", name: "Hue Bridge", host: "192.168.1.40",
                                       port: 443, usesTLS: true, detail: "BSB002", pairing: .linkButton(seconds: 30))
    let account = candidate.account(hasSecret: true, addedAt: Date(timeIntervalSince1970: 5))
    #expect(account.key == candidate.key && account.displayName == "Hue Bridge" && account.hasSecret)
    #expect(account.baseURL?.absoluteString == "https://192.168.1.40:443")
    #expect(!account.awaitingVerification)
    let v6 = SmartHomeCandidate(provider: .elgato, accountID: "kl", name: "Key Light", host: "fe80::1", port: 9123, pairing: .none)
    #expect(v6.account(hasSecret: false).baseURL?.absoluteString == "http://[fe80::1]:9123")
}

@Test func pairingInputNeverPrintsItsSecret() {
    let input = PairingInput(username: "admin", secret: "super-secret-password")
    for text in [input.description, input.debugDescription, String(describing: input), "\(input)"] {
        #expect(!text.contains("super-secret-password") && !text.contains("admin"))
    }
    #expect(PairingInput.empty.secret == nil)
    #expect(PairingStep.waitingForButton(remaining: 30) != PairingStep.connecting)
}

@Test func smartHomeNetworkRecognisesLocalHosts() {
    for host in ["ha.local", "192.168.1.20", "10.0.0.1", "172.16.4.4", "169.254.1.1", "fd00::1", "[fe80::1%en0]", "Hue.LOCAL."] {
        #expect(SmartHomeNetwork.isLocalNetworkHost(host), "\(host)")
    }
    for host in ["", ".local", "example.com", "8.8.8.8", "172.32.0.1", "2001:db8::1", "127.0.0.1"] {
        #expect(!SmartHomeNetwork.isLocalNetworkHost(host), "\(host)")
    }
    // The Home Assistant check is the same one.
    #expect(HomeAssistantServer.isLocalNetworkHost("fd00::1") && !HomeAssistantServer.isLocalNetworkHost("8.8.8.8"))
}

@Test func logDescriptionsDropPathsQueriesAndCredentials() {
    let nanoleaf = URL(string: "http://192.168.1.50:16021/api/v1/SECRETTOKEN/events?id=1")
    #expect(SmartHomeNetwork.logDescription(of: nanoleaf) == "http://192.168.1.50:16021")
    let credentials = URL(string: "http://admin:hunter2@shelly.local/rpc?token=abc")
    let text = SmartHomeNetwork.logDescription(of: credentials)
    #expect(text == "http://shelly.local" && !text.contains("hunter2") && !text.contains("abc"))
    #expect(SmartHomeNetwork.logDescription(of: URL(string: "https://[fd00::1]:443/clip/v2")) == "https://[fd00::1]:443")
    #expect(SmartHomeNetwork.logDescription(of: nil) == "<invalid>")
}

@Test func smartDeviceUpdatesCarryDevices() {
    let id = SmartDeviceID(provider: .wled, accountID: "strip", nativeID: "main")
    let device = SmartDevice(id: id, name: "", kind: .light, capabilities: .power)
    #expect(device.name == "main")
    #expect(SmartDeviceUpdate.changed(device) != SmartDeviceUpdate.removed(id))
    #expect(SmartDeviceUpdate.snapshot([device]) == .snapshot([device]))
}
