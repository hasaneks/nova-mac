import Foundation
import Testing
@testable import NovaCore

@Test func healthHeaderNamesAreTokensAndForbiddenRoutingHeadersAreRejected() throws {
    for name in ["Authorization", "X-API-Key", "X_Nova.Check!", String(repeating: "a", count: 64)] { try HealthHeaderValidation.validateName(name) }
    for name in ["", "X Test", "X:Test", "Ünicode", "X\r\nInjected", String(repeating: "a", count: 65)] {
        #expect(throws: HealthHeaderError.invalidName) { try HealthHeaderValidation.validateName(name) }
    }
    for name in ["HOST", "Cookie", "content-length", "Connection", "Proxy-Authorization", "Proxy-Other", "Forwarded", "X-Forwarded-Proto", "TE", "Trailer", "Transfer-Encoding", "Upgrade", "Via", "Keep-Alive"] {
        #expect(throws: HealthHeaderError.forbiddenName) { try HealthHeaderValidation.validateName(name) }
    }
}
@Test func healthHeadersRejectDuplicatesAndBoundCount() throws {
    let id = UUID()
    #expect(throws: HealthHeaderError.duplicateName) { try HealthHeaderValidation.validate([.init(name: "Authorization"), .init(name: "authorization")]) }
    #expect(throws: HealthHeaderError.duplicateID) { try HealthHeaderValidation.validate([.init(id: id, name: "X-A"), .init(id: id, name: "X-B")]) }
    try HealthHeaderValidation.validate((0..<8).map { .init(name: "X-\($0)") })
    #expect(throws: HealthHeaderError.tooManyHeaders) { try HealthHeaderValidation.validate((0..<9).map { .init(name: "X-\($0)") }) }
}
@Test func healthHeaderValuesRejectInjectionAndBoundUTF8Bytes() throws {
    try HealthHeaderValidation.validateValue("Bearer fixture-only")
    try HealthHeaderValidation.validateValue(String(repeating: "x", count: 4096))
    for value in ["", "   ", "x\r\nHost: wrong", "x\tvalue", "x\0value", "x\u{7f}", "x\u{85}", String(repeating: "x", count: 4097), String(repeating: "é", count: 2049)] {
        #expect(throws: HealthHeaderError.invalidValue) { try HealthHeaderValidation.validateValue(value) }
    }
}
@Test func healthHeaderReferencesRoundTripAndLegacyDefaultsContainNoValue() throws {
    let endpoint = HealthEndpoint(name: "Fixture", url: URL(string: "https://example.invalid")!, headers: [.init(name: "Authorization")])
    let data = try JSONEncoder().encode(endpoint)
    #expect(try JSONDecoder().decode(HealthEndpoint.self, from: data) == endpoint)
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let headers = try #require(object["headers"] as? [[String: Any]])
    #expect(Set(headers[0].keys) == ["id", "name"])
    object.removeValue(forKey: "headers")
    #expect(try JSONDecoder().decode(HealthEndpoint.self, from: JSONSerialization.data(withJSONObject: object)).headers.isEmpty)
    #expect(throws: HealthHeaderError.requiresHTTPS) { try HealthEndpoint(name: "Fixture", url: URL(string: "http://example.invalid")!, headers: endpoint.headers).validate() }
    try HealthEndpoint(name: "Fixture", url: URL(string: "http://example.invalid")!).validate()
}
@Test func healthCredentialsBindToExactHTTPSOriginAndHeaderFreeRedirectsRemainCompatible() {
    let origin = URL(string: "https://example.invalid/check")!
    for url in ["https://example.invalid/next", "https://EXAMPLE.invalid:443/next"] {
        #expect(HealthRedirectRules.allowsRedirect(from: origin, to: URL(string: url)!, hasCredentials: true))
    }
    for url in ["https://example.invalid:444/next", "https://other.invalid/next", "http://example.invalid/next", "https://user:pass@example.invalid/next"] {
        #expect(!HealthRedirectRules.allowsRedirect(from: origin, to: URL(string: url)!, hasCredentials: true))
    }
    #expect(HealthRedirectRules.allowsRedirect(from: origin, to: URL(string: "https://example.invalid:444")!, hasCredentials: false))
    #expect(HealthRedirectRules.allowsRedirect(from: URL(string: "http://example.invalid:80")!, to: URL(string: "https://example.invalid:444")!, hasCredentials: false))
}
private actor HeaderRequestProbe {
    var calls = 0
    func run(_ request: URLRequest) -> HTTPResult {
        calls += 1
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-only")
        #expect(request.value(forHTTPHeaderField: "X-Key") == "fixture-key")
        return .init(data: Data(), statusCode: 204, url: request.url!)
    }
}
@Test func checkerResolvesOnlyConfiguredReferencesAndSendsValidatedValues() async throws {
    let endpoint = HealthEndpoint(name: "Fixture", url: URL(string: "https://example.invalid")!, headers: [.init(name: "Authorization"), .init(name: "X-Key")])
    let probe = HeaderRequestProbe()
    let checker = HealthChecker(transport: { await probe.run($0) }, credentials: { id, ref in
        #expect(id == endpoint.id); #expect(endpoint.headers.contains(ref))
        return ref.name == "Authorization" ? "Bearer fixture-only" : "fixture-key"
    })
    #expect(try await checker.check(endpoint) == .success(statusCode: 204))
    #expect(await probe.calls == 1)
}
@Test func missingDeniedAndMalformedCredentialsNeverCallNetworkOrBecomeOutages() async throws {
    let endpoint = HealthEndpoint(name: "Fixture", url: URL(string: "https://example.invalid")!, headers: [.init(name: "Authorization")])
    let probe = HeaderRequestProbe()
    for error in [HealthCredentialError.missing, .denied, .unavailable] {
        let checker = HealthChecker(transport: { await probe.run($0) }, credentials: { _, _ in throw error })
        #expect(try await checker.check(endpoint) == .credentialsUnavailable)
    }
    let malformed = HealthChecker(transport: { await probe.run($0) }, credentials: { _, _ in "bad\nvalue" })
    #expect(try await malformed.check(endpoint) == .credentialsUnavailable)
    #expect(try await HealthChecker().check(endpoint) == .credentialsUnavailable)
    #expect(await probe.calls == 0)
    var monitor = HealthMonitorState(endpointID: endpoint.id)
    #expect(monitor.observe(.failure(statusCode: 503), at: .now) == nil)
    for _ in 0..<3 { #expect(monitor.observe(.credentialsUnavailable, at: .now) == nil) }
    #expect(monitor.state == .credentialsUnavailable && monitor.incidentID == nil)
    #expect(monitor.observe(.failure(statusCode: 503), at: .now) == nil)
    let event = monitor.observe(.failure(statusCode: 503), at: .now)
    let incident = try #require(event)
    #expect(monitor.observe(.credentialsUnavailable, at: .now) == nil)
    #expect(monitor.incidentID == incident.incidentID)
    #expect(monitor.observe(.success(statusCode: 200), at: .now) == nil)
    #expect(monitor.observe(.success(statusCode: 200), at: .now)?.incidentID == incident.incidentID)
}
@Test func transport401RemainsActualFailureAndUnsafeFinalOriginRejected() async throws {
    let endpoint = HealthEndpoint(name: "Fixture", url: URL(string: "https://example.invalid")!, headers: [.init(name: "Authorization")])
    let unauthorized = HealthChecker(transport: { .init(data: Data(), statusCode: 401, url: $0.url!) }, credentials: { _, _ in "fixture" })
    #expect(try await unauthorized.check(endpoint) == .failure(statusCode: 401))
    let crossPort = HealthChecker(transport: { _ in .init(data: Data(), statusCode: 200, url: URL(string: "https://example.invalid:444")!) }, credentials: { _, _ in "fixture" })
    #expect(try await crossPort.check(endpoint) == .failure(statusCode: nil))
    let cancelled = HealthChecker(transport: { _ in Issue.record("Must not send after resolver cancellation"); throw CancellationError() }, credentials: { _, _ in throw CancellationError() })
    await #expect(throws: CancellationError.self) { try await cancelled.check(endpoint) }
}
