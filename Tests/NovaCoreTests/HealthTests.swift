import Foundation
import Testing
import NovaCore

@Test func healthRequiresTwoSamplesAndDeduplicatesTransitions() {
    let id = UUID(), now = Date(timeIntervalSince1970: 100)
    var monitor = HealthMonitorState(endpointID: id)
    #expect(monitor.observe(.failure(statusCode: 500), at: now) == nil)
    #expect(monitor.state == .unknown)
    let outage = monitor.observe(.failure(statusCode: 500), at: now)!
    #expect(outage.kind == .outage && outage.endpointID == id)
    #expect(monitor.state == .down)
    #expect(monitor.observe(.failure(statusCode: 503), at: now) == nil)
    #expect(monitor.incidentID == outage.incidentID)
    #expect(monitor.observe(.success(statusCode: 200), at: now) == nil)
    #expect(monitor.state == .down)
    let recovery = monitor.observe(.success(statusCode: 200), at: now)!
    #expect(recovery.kind == .recovery && recovery.incidentID == outage.incidentID)
    #expect(recovery.id != outage.id)
    #expect(monitor.state == .healthy)
    #expect(monitor.observe(.success(statusCode: 200), at: now) == nil)
    #expect(monitor.incidentID == nil)
}

@Test func intermittentFailuresNeverConfirmAnOutage() {
    var monitor = HealthMonitorState(endpointID: UUID())
    for _ in 0..<20 {
        #expect(monitor.observe(.failure(statusCode: 500), at: .now) == nil)
        #expect(monitor.observe(.success(statusCode: 200), at: .now) == nil)
    }
    #expect(monitor.state == .unknown)
    #expect(monitor.observe(.success(statusCode: 200), at: .now) == nil)
    #expect(monitor.state == .healthy)
}

@Test func networkAndSleepPauseDoNotCauseOutageOrDuplicateExistingIncident() {
    var monitor = HealthMonitorState(endpointID: UUID())
    #expect(monitor.observe(.failure(statusCode: nil), at: .now) == nil)
    #expect(monitor.observe(.networkUnavailable, at: .now) == nil)
    #expect(monitor.state == .networkUnavailable)
    #expect(monitor.observe(.failure(statusCode: 500), at: .now) == nil)
    let outage = monitor.observe(.failure(statusCode: 500), at: .now)!
    #expect(monitor.observe(.paused(.systemSleep), at: .now) == nil)
    #expect(monitor.state == .paused(.systemSleep))
    #expect(monitor.observe(.failure(statusCode: 500), at: .now) == nil)
    #expect(monitor.observe(.failure(statusCode: 500), at: .now) == nil)
    #expect(monitor.incidentID == outage.incidentID)
    #expect(monitor.observe(.success(statusCode: 200), at: .now) == nil)
    #expect(monitor.observe(.success(statusCode: 200), at: .now)?.incidentID == outage.incidentID)
}

@Test func healthConfigurationRejectsCredentialsAndInvalidRanges() throws {
    #expect(throws: HealthConfigurationError.invalidURL) { try HealthEndpoint(name: "Bad", url: URL(string: "https://user:password@example.com")!).validate() }
    #expect(throws: HealthConfigurationError.invalidURL) { try HealthEndpoint(name: "Bad", url: URL(string: "file:///tmp/health")!).validate() }
    #expect(throws: HealthConfigurationError.invalidStatusRange) { try HealthEndpoint(name: "Bad", url: URL(string: "https://example.com")!, expectedStatusMin: 300, expectedStatusMax: 200).validate() }
    #expect(throws: HealthConfigurationError.invalidTiming) { try HealthEndpoint(name: "Bad", url: URL(string: "https://example.com")!, timeout: .nan).validate() }
    let endpoint = HealthEndpoint(name: "API", url: URL(string: "https://example.com/health")!, method: .head, expectedStatusMin: 204, expectedStatusMax: 204)
    #expect(try JSONDecoder().decode(HealthEndpoint.self, from: JSONEncoder().encode(endpoint)) == endpoint)
}

@Test func healthCheckerUsesConfiguredHTTPMethodAndStatusRange() async throws {
    let endpoint = HealthEndpoint(name: "API", url: URL(string: "https://example.com/health")!, method: .head, expectedStatusMin: 204, expectedStatusMax: 204, timeout: 4)
    let checker = HealthChecker { request in
        #expect(request.httpMethod == "HEAD")
        #expect(request.timeoutInterval == 4)
        return HTTPResult(data: Data(), statusCode: 204, url: request.url!)
    }
    #expect(try await checker.check(endpoint) == .success(statusCode: 204))
    let down = HealthChecker { request in HTTPResult(data: Data(), statusCode: 200, url: request.url!) }
    #expect(try await down.check(endpoint) == .failure(statusCode: 200))
    let insecureRedirect = HealthChecker { _ in HTTPResult(data: Data(), statusCode: 200, url: URL(string: "http://example.com")!) }
    #expect(try await insecureRedirect.check(endpoint) == .failure(statusCode: nil))
}

@Test func healthCheckerHandlesNetworkLossDisabledAndCancellation() async throws {
    var endpoint = HealthEndpoint(name: "API", url: URL(string: "https://example.com")!)
    let network = HealthChecker { _ in throw URLError(.notConnectedToInternet) }
    #expect(try await network.check(endpoint) == .networkUnavailable)
    let timeout = HealthChecker { _ in throw URLError(.timedOut) }
    #expect(try await timeout.check(endpoint) == .failure(statusCode: nil))
    let cancelled = HealthChecker { _ in throw CancellationError() }
    await #expect(throws: CancellationError.self) { try await cancelled.check(endpoint) }
    endpoint.enabled = false
    #expect(try await cancelled.check(endpoint) == .paused(.disabled))
}

@Test func healthATSCheckerDistinguishesLocalPolicyFromTLSFailure() async throws {
    for scheme in ["http", "https"] {
        let endpoint = HealthEndpoint(name: "Policy fixture", url: URL(string: scheme + "://example.com/health")!)
        // URLSession errors bridge through NSError; test the actual public -1022 code as well as Swift's type.
        let bridged = HealthChecker { _ in throw NSError(domain: NSURLErrorDomain, code: -1022) }
        #expect(try await bridged.check(endpoint) == .connectionBlocked)
        let typed = HealthChecker { _ in throw URLError(.appTransportSecurityRequiresSecureConnection) }
        #expect(try await typed.check(endpoint) == .connectionBlocked)
        let tls = HealthChecker { _ in throw URLError(.secureConnectionFailed) }
        #expect(try await tls.check(endpoint) == .failure(statusCode: nil))
        let certificate = HealthChecker { _ in throw URLError(.serverCertificateUntrusted) }
        #expect(try await certificate.check(endpoint) == .failure(statusCode: nil))
    }
}

@Test func healthConnectionBlockedCannotCreateIncident() {
    var monitor = HealthMonitorState(endpointID: UUID())
    for second in 0..<10 {
        let now = Date(timeIntervalSince1970: Double(second))
        #expect(monitor.observe(.connectionBlocked, at: now) == nil)
        #expect(monitor.state == .connectionBlocked)
        #expect(monitor.lastChecked == now && monitor.lastStatusCode == nil)
        #expect(monitor.incidentID == nil)
    }
    #expect(monitor.observe(.failure(statusCode: 503), at: .now) == nil)
    #expect(monitor.state == .unknown)
    #expect(monitor.observe(.failure(statusCode: 503), at: .now)?.kind == .outage)
}

@Test func healthConnectionBlockedResetsUnconfirmedSampleStreaks() {
    var monitor = HealthMonitorState(endpointID: UUID())
    #expect(monitor.observe(.success(statusCode: 200), at: .now) == nil)
    #expect(monitor.observe(.connectionBlocked, at: .now) == nil)
    #expect(monitor.observe(.success(statusCode: 200), at: .now) == nil)
    #expect(monitor.state == .unknown)
    #expect(monitor.observe(.success(statusCode: 200), at: .now) == nil)
    #expect(monitor.state == .healthy)
    #expect(monitor.observe(.failure(statusCode: 503), at: .now) == nil)
    #expect(monitor.observe(.connectionBlocked, at: .now) == nil)
    #expect(monitor.observe(.failure(statusCode: 503), at: .now) == nil)
    #expect(monitor.state == .healthy && monitor.incidentID == nil)
    #expect(monitor.observe(.failure(statusCode: 503), at: .now)?.kind == .outage)
}

@Test func healthConnectionBlockedPreservesConfirmedIncidentAndRecoveryIdentity() {
    var monitor = HealthMonitorState(endpointID: UUID())
    #expect(monitor.observe(.failure(statusCode: 503), at: .now) == nil)
    let outage = monitor.observe(.failure(statusCode: 503), at: .now)!
    #expect(monitor.observe(.success(statusCode: 200), at: .now) == nil)
    let blockedAt = Date(timeIntervalSince1970: 123)
    #expect(monitor.observe(.connectionBlocked, at: blockedAt) == nil)
    #expect(monitor.state == .connectionBlocked && monitor.incidentID == outage.incidentID)
    #expect(monitor.lastChecked == blockedAt && monitor.lastStatusCode == nil)
    #expect(monitor.observe(.success(statusCode: 200), at: .now) == nil)
    #expect(monitor.state == .down && monitor.incidentID == outage.incidentID)
    let recovery = monitor.observe(.success(statusCode: 200), at: .now)!
    #expect(recovery.kind == .recovery && recovery.incidentID == outage.incidentID)
    #expect(monitor.state == .healthy && monitor.incidentID == nil)
    #expect(monitor.observe(.connectionBlocked, at: .now) == nil)
    #expect(monitor.observe(.success(statusCode: 200), at: .now) == nil)
    #expect(monitor.observe(.success(statusCode: 200), at: .now) == nil)
    #expect(monitor.incidentID == nil)
}

@Test func healthCheckerClientAuthenticationDenialDoesNotBecomeHTTPStatusFailure() async throws {
    let endpoint = HealthEndpoint(name: "Client authentication fixture", url: URL(string: "https://example.com/health")!)
    for code in [URLError.Code.clientCertificateRequired, .clientCertificateRejected, .userAuthenticationRequired] {
        let checker = HealthChecker { _ in throw URLError(code) }
        #expect(try await checker.check(endpoint) == .credentialsUnavailable)
    }
    for status in [401, 403] {
        let checker = HealthChecker { request in HTTPResult(data: Data(), statusCode: status, url: request.url!) }
        #expect(try await checker.check(endpoint) == .failure(statusCode: status))
    }
}

private actor HealthConcurrencyProbe {
    private var active = 0
    private(set) var peak = 0
    private(set) var calls = 0
    private var released = false
    private var pending: [CheckedContinuation<Void, Never>] = []
    private var ready: CheckedContinuation<Void, Never>?
    let expected: Int
    init(expected: Int) { self.expected = expected }
    func operation() async {
        active += 1; calls += 1; peak = max(peak, active)
        if calls == expected { ready?.resume(); ready = nil }
        if !released { await withCheckedContinuation { pending.append($0) } }
        active -= 1
    }
    func waitUntilOccupied() async {
        if calls >= expected { return }
        await withCheckedContinuation { ready = $0 }
    }
    func release() {
        released = true
        pending.forEach { $0.resume() }
        pending.removeAll()
    }
}

@Test(.timeLimit(.minutes(1))) func healthLimiterCapsTwentyConcurrentChecksAtFour() async throws {
    let limiter = HealthCheckLimiter(limit: 4)
    let probe = HealthConcurrencyProbe(expected: 4)
    let tasks = (0..<20).map { _ in Task { try await limiter.withPermit { await probe.operation() } } }
    await probe.waitUntilOccupied()
    #expect(await probe.peak == 4)
    await probe.release()
    for task in tasks { try await task.value }
    #expect(await probe.calls == 20)
    #expect(await probe.peak == 4)
}

@Test(.timeLimit(.minutes(1))) func cancelledPermitWaiterDoesNotExecuteOrLeakCapacity() async throws {
    let limiter = HealthCheckLimiter(limit: 1)
    let probe = HealthConcurrencyProbe(expected: 1)
    let occupied = Task { try await limiter.withPermit { await probe.operation() } }
    await probe.waitUntilOccupied()
    let cancelled = Task { try await limiter.withPermit { await probe.operation() } }
    await Task.yield()
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await probe.calls == 1)
    await probe.release()
    try await occupied.value
    try await limiter.withPermit { await probe.operation() }
    #expect(await probe.calls == 2)
    #expect(await probe.peak == 1)
}
