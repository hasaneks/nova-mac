import Foundation
import Testing
import NovaCore

private func base64URL(_ text: String) -> String {
    Data(text.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

/// Shaped like a Home Assistant long-lived access token: HS256 header, `iss`/`iat`/`exp` claims, 43-character signature.
private let accessToken = base64URL(#"{"alg":"HS256","typ":"JWT"}"#) + "."
    + base64URL(#"{"iss":"5f1c2a9e0d8b4c7aa3e6f9b2d1c0e8f7","iat":1760000000,"exp":2075360000}"#) + "."
    + "Qm9ndXNTaWduYXR1cmVGb3JUZXN0c09ubHlfLTEyMzQ"

@Test func homeAssistantAddressDefaults() {
    func normalized(_ text: String) -> String? { HomeAssistantAPI.normalizedBaseURL(text)?.absoluteString }
    // Without a scheme: http:// and port 8123.
    #expect(normalized("192.168.31.235") == "http://192.168.31.235:8123")
    #expect(normalized("192.168.31.235:8123") == "http://192.168.31.235:8123")
    #expect(normalized("homeassistant.local") == "http://homeassistant.local:8123")
    #expect(normalized("HomeAssistant.LOCAL:8124/") == "http://homeassistant.local:8124")
    #expect(normalized("homeassistant") == "http://homeassistant:8123")
    #expect(normalized("[fe80::1]") == "http://[fe80::1]:8123")
    // Nabu Casa without a scheme is https on its default port.
    #expect(normalized("abcdef123.ui.nabu.casa") == "https://abcdef123.ui.nabu.casa")
    // An explicit scheme keeps the port as typed (a reverse proxy on 80/443).
    #expect(normalized("http://192.168.31.235") == "http://192.168.31.235")
    #expect(normalized("https://ha.example.com") == "https://ha.example.com")
    // A browser address bar copy loses its path.
    #expect(normalized("http://192.168.31.235:8123/lovelace/0?edit=1#x") == "http://192.168.31.235:8123")
    // Refused.
    #expect(normalized("192.168.31.235:99999") == nil)
    #expect(normalized("user:pw@homeassistant.local") == nil)
    #expect(normalized("ftp://homeassistant.local") == nil)
    #expect(normalized("home assistant") == nil)
    #expect(normalized("   ") == nil)
    // A mistyped scheme is not a host named http.
    #expect(normalized("http:/ha.local") == nil)
    #expect(normalized("HTTPS:/ha.local") == nil)
    #expect(normalized("http//ha.local") == nil)
    #expect(normalized("https") == nil)
    #expect(normalized("http://https:8123") == nil)
    #expect(normalized("ha.local:8123/http:/x") == "http://ha.local:8123")
}

@Test func homeAssistantTokenPage() {
    let base = HomeAssistantAPI.normalizedBaseURL("192.168.31.235")!
    #expect(HomeAssistantAPI.tokenPage(base: base)?.absoluteString == "http://192.168.31.235:8123/profile/security")
}

@Test func homeAssistantDiscoveryTXT() {
    // Keys as Home Assistant's zeroconf integration announces them.
    let full = HomeAssistantServer(serviceName: "Ev", txt: [
        "location_name": "Ev", "uuid": "8f2a1c", "version": "2026.10.1",
        "base_url": "http://192.168.31.235:8123", "internal_url": "http://homeassistant.local:8123",
        "external_url": "https://abc.ui.nabu.casa", "requires_api_password": "True"])
    #expect(full?.name == "Ev")
    #expect(full?.version == "2026.10.1")
    #expect(full?.url?.absoluteString == "http://homeassistant.local:8123")
    #expect(full?.externalURL?.absoluteString == "https://abc.ui.nabu.casa")
    #expect(full?.displayAddress == "http://homeassistant.local:8123")
    #expect(full?.needsResolving == false)

    // No internal_url: base_url next.
    let base = HomeAssistantServer(serviceName: "Home", txt: ["base_url": "http://192.168.1.5:8123/", "internal_url": ""])
    #expect(base?.url?.absoluteString == "http://192.168.1.5:8123")
    #expect(base?.name == "Home")

    // Only an external address: resolved to the peer; the external one is never filled in.
    var remote = HomeAssistantServer(serviceName: "Yazlık", txt: ["external_url": "https://x.ui.nabu.casa", "internal_url": "nonsense"])
    #expect(remote?.needsResolving == true)
    #expect(remote?.url == nil)
    remote?.resolvedURL = HomeAssistantServer.resolvedURL(host: "192.168.1.9", port: 8123)
    #expect(remote?.url?.absoluteString == "http://192.168.1.9:8123")
    #expect(remote?.needsResolving == false)

    // Empty TXT and odd values.
    let bare = HomeAssistantServer(serviceName: "  Home Assistant  ", txt: [:])
    #expect(bare?.name == "Home Assistant")
    #expect(bare?.url == nil)
    #expect(bare?.displayAddress == nil)
    #expect(HomeAssistantServer(serviceName: " ", txt: [:]) == nil)
    let long = HomeAssistantServer(serviceName: "s", txt: ["location_name": String(repeating: "a", count: 500), "version": "1\n2"])
    #expect(long?.name.count == 80)
    #expect(long?.version == "12")
}

@Test func homeAssistantDiscoveryIdentity() {
    let txt = ["uuid": "8f2a1c", "internal_url": "http://192.168.1.5:8123"]
    // The same service on two interfaces: one row.
    #expect(HomeAssistantServer(serviceName: "Ev", txt: txt)?.id == HomeAssistantServer(serviceName: "Ev", txt: txt)?.id)
    // The same name and UUID with another address: a separate row, never a replacement.
    let spoof = HomeAssistantServer(serviceName: "Ev", txt: ["uuid": "8f2a1c", "internal_url": "http://192.168.1.66:8123"])
    #expect(spoof?.id != HomeAssistantServer(serviceName: "Ev", txt: txt)?.id)
    // Another service name with the same UUID: separate.
    #expect(HomeAssistantServer(serviceName: "Ev (2)", txt: txt)?.id != HomeAssistantServer(serviceName: "Ev", txt: txt)?.id)
}

@Test func homeAssistantDiscoveryLocalOnly() {
    // A TXT address outside the local network is not filled in with one tap.
    var server = HomeAssistantServer(serviceName: "Ev", txt: ["internal_url": "https://evil.example.com", "base_url": "http://8.8.8.8:8123"])
    #expect(server?.url == nil)
    #expect(server?.needsResolving == true)
    server?.resolvedURL = HomeAssistantServer.resolvedURL(host: "192.168.1.9", port: 8123)
    #expect(server?.url?.absoluteString == "http://192.168.1.9:8123")
    // A TXT address that is the resolved peer counts, even outside the private ranges.
    var peer = HomeAssistantServer(serviceName: "Ev", txt: ["internal_url": "http://100.64.1.2:8123"])
    #expect(peer?.url == nil)
    peer?.resolvedURL = HomeAssistantServer.resolvedURL(host: "100.64.1.2", port: 8123)
    #expect(peer?.url?.absoluteString == "http://100.64.1.2:8123")

    for host in ["homeassistant.local", "HA.LOCAL.", "10.0.0.2", "172.16.0.1", "172.31.255.255", "192.168.0.1", "169.254.3.4",
                 "fd00::1", "fc12::1", "fe80::1", "[fe80::1%en0]", "febf::1"] {
        #expect(HomeAssistantServer.isLocalNetworkHost(host), "\(host)")
    }
    for host in [".local", "local", "example.com", "ha.local.example.com", "8.8.8.8", "172.32.0.1", "172.15.0.1", "192.169.0.1",
                 "100.64.0.1", "127.0.0.1", "2001:db8::1", "fec0::1", "::1", "10.0.0.1.nip.io", ""] {
        #expect(!HomeAssistantServer.isLocalNetworkHost(host), "\(host)")
    }
}

@Test func homeAssistantResolvedAddress() {
    #expect(HomeAssistantServer.resolvedURL(host: "192.168.1.9", port: 8123)?.absoluteString == "http://192.168.1.9:8123")
    // The IPv6 zone stays, percent-encoded.
    #expect(HomeAssistantServer.resolvedURL(host: "fe80::1%en0", port: 8123)?.absoluteString == "http://[fe80::1%25en0]:8123")
    #expect(HomeAssistantServer.resolvedURL(host: "fe80::1%en/0", port: 8123)?.absoluteString == "http://[fe80::1]:8123")
    #expect(HomeAssistantServer.resolvedURL(host: "homeassistant.local.", port: 8123)?.absoluteString == "http://homeassistant.local:8123")
    #expect(HomeAssistantServer.resolvedURL(host: "", port: 8123) == nil)
    #expect(HomeAssistantServer.resolvedURL(host: "1.2.3.4", port: 0) == nil)
    let server = HomeAssistantServer(id: "x", name: "x", resolvedURL: HomeAssistantServer.resolvedURL(host: "fe80::1", port: 8123))
    #expect(server.displayAddress == "http://[fe80::1]:8123")
}

@Test func homeAssistantAccessTokenShape() {
    #expect(accessToken.count >= 100)
    #expect(JWTShape.matches(accessToken))
    #expect(HomeAssistantAPI.isAccessToken(accessToken))
    // Two segments, four segments, padding, spaces, a header without alg, a header that is not JSON.
    let parts = accessToken.split(separator: ".").map(String.init)
    #expect(!JWTShape.matches(parts[0] + "." + parts[1]))
    #expect(!JWTShape.matches(accessToken + ".abc"))
    #expect(!JWTShape.matches(accessToken + "=="))
    #expect(!JWTShape.matches(parts[0] + "." + parts[1] + ". " + parts[2]))
    #expect(!JWTShape.matches(base64URL(#"{"typ":"JWT","kid":"0123456789"}"#) + "." + parts[1] + "." + parts[2]))
    #expect(!JWTShape.matches(base64URL("not json at all, just text") + "." + parts[1] + "." + parts[2]))
    #expect(!JWTShape.matches(base64URL(#"{"alg":"HS256"}"#) + ".e30.c2ln"))  // too short
    #expect(!JWTShape.matches(String(repeating: "a", count: 60) + "." + String(repeating: "b", count: 60) + ".c"))
    // The settings field's looser check still takes it.
    #expect(HomeAssistantAPI.isValidToken(accessToken))
}

@Test func clipboardSecretFilterCatchesAccessTokens() {
    #expect(ClipboardPolicy.containsSecret(accessToken))
    #expect(ClipboardPolicy.containsSecret("Authorization: Bearer " + accessToken))
    #expect(ClipboardPolicy.containsSecret("token: \"\(accessToken)\""))
    // Dotted text that is not a token.
    #expect(!ClipboardPolicy.containsSecret("com.limoncreatif.nova.homeassistant.settings.favorites.v2.backup.json"))
    #expect(!ClipboardPolicy.containsSecret(String(repeating: "word.", count: 30)))
    #expect(!ClipboardPolicy.containsSecret("https://www.home-assistant.io/docs/authentication/#your-account-profile.section.part"))
    #expect(!ClipboardPolicy.containsSecret("2026.10.1"))
    let longDotted = String(repeating: "a", count: 50) + "." + String(repeating: "b", count: 50) + "." + String(repeating: "c", count: 50)
    #expect(!ClipboardPolicy.containsSecret(longDotted))
    // In a URL query or fragment, after a path, or ending a sentence.
    #expect(ClipboardPolicy.containsSecret("http://ha.local:8123/auth?token=x&access=" + accessToken + "&y=1"))
    #expect(ClipboardPolicy.containsSecret("http://ha.local:8123/?a=1&" + accessToken))
    #expect(ClipboardPolicy.containsSecret("http://ha.local:8123/#" + accessToken))
    #expect(ClipboardPolicy.containsSecret("http://ha.local:8123/api/" + accessToken))
    #expect(ClipboardPolicy.containsSecret("My token is " + accessToken + "."))
    #expect(ClipboardPolicy.containsSecret("(token " + accessToken + ".)"))
    #expect(!ClipboardPolicy.containsSecret("https://example.com/a.b.c?x=1&y=2#frag"))
}

@Test func homeAssistantConfigParsing() {
    // Trimmed from GET /api/config (https://developers.home-assistant.io/docs/api/rest/).
    let json = """
    {"components": ["http", "api"], "config_dir": "/config", "elevation": 120, "latitude": 40.19, "longitude": 29.06,
     "location_name": "Ev", "time_zone": "Europe/Istanbul", "unit_system": {"length": "km"}, "version": "2026.10.1",
     "whitelist_external_dirs": [], "state": "RUNNING"}
    """
    #expect(HomeAssistantAPI.parseConfig(Data(json.utf8)) == HomeAssistantServerInfo(version: "2026.10.1", locationName: "Ev"))
    #expect(HomeAssistantAPI.parseConfig(Data(#"{"version": "2026.1.0", "location_name": ""}"#.utf8))
            == HomeAssistantServerInfo(version: "2026.1.0"))
    #expect(HomeAssistantAPI.parseConfig(Data(#"{"location_name": "Ev"}"#.utf8)) == nil)
    #expect(HomeAssistantAPI.parseConfig(Data(#"{"version": 5}"#.utf8)) == nil)
    #expect(HomeAssistantAPI.parseConfig(Data("[]".utf8)) == nil)
    let base = HomeAssistantAPI.normalizedBaseURL("192.168.31.235")!
    #expect(HomeAssistantAPI.configRequest(base: base, token: accessToken)?.url?.absoluteString == "http://192.168.31.235:8123/api/config")
}
