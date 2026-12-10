import Foundation

public struct HTTPResult: Sendable {
    public let data: Data
    public let statusCode: Int
    public let url: URL
    public init(data: Data, statusCode: Int, url: URL) { self.data = data; self.statusCode = statusCode; self.url = url }
}
public typealias HTTPTransport = @Sendable (URLRequest) async throws -> HTTPResult
public enum HTTPClient {
    public static let live: HTTPTransport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, let url = response.url else { throw URLError(.badServerResponse) }
        return HTTPResult(data: data, statusCode: response.statusCode, url: url)
    }
    private static func makeHealthSession(credentialsBound: Bool) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration, delegate: HealthRedirectPolicy(credentialsBound: credentialsBound), delegateQueue: nil)
    }
    private static let healthSession = makeHealthSession(credentialsBound: false)
    private static let credentialHealthSession = makeHealthSession(credentialsBound: true)
    /// Health checks inspect response headers only; an endpoint cannot force an unbounded body allocation.
    public static let health: HTTPTransport = { request in
        let session = (request.allHTTPHeaderFields?.isEmpty == false) ? credentialHealthSession : healthSession
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let response = response as? HTTPURLResponse, let url = response.url else { throw URLError(.badServerResponse) }
        return HTTPResult(data: Data(), statusCode: response.statusCode, url: url)
    }
}

private final class HealthRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    private let credentialsBound: Bool
    init(credentialsBound: Bool) { self.credentialsBound = credentialsBound }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let original = task.originalRequest, let origin = original.url, let destination = request.url,
              HealthRedirectRules.allowsRedirect(from: origin, to: destination, hasCredentials: credentialsBound) else {
            completionHandler(nil); return
        }
        var permitted = request
        if credentialsBound {
            // URLSession may remove Authorization while rebuilding a redirect. Restore only after exact-origin validation.
            for (name, value) in original.allHTTPHeaderFields ?? [:] { permitted.setValue(value, forHTTPHeaderField: name) }
        }
        completionHandler(permitted)
    }
}

/// Cancellation-aware permit queue, shared by all endpoint tasks and retained across configuration changes.
public actor HealthCheckLimiter {
    private let limit: Int
    private var active = 0
    private var waiters: [(UUID, CheckedContinuation<Void, any Error>)] = []
    public init(limit: Int = 4) { self.limit = max(1, limit) }
    public func withPermit<Value: Sendable>(_ operation: @Sendable () async throws -> Value) async throws -> Value {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }
    private func acquire() async throws {
        let identifier = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            if active < limit { active += 1; return }
            try await withCheckedThrowingContinuation { continuation in
                waiters.append((identifier, continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiting(identifier) }
        }
    }
    private func cancelWaiting(_ identifier: UUID) {
        guard let index = waiters.firstIndex(where: { $0.0 == identifier }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.1.resume(throwing: CancellationError())
    }
    private func release() {
        if waiters.isEmpty { active -= 1 }
        else { waiters.removeFirst().1.resume() }
    }
}

public enum HealthMethod: String, Codable, CaseIterable, Sendable { case get = "GET", head = "HEAD" }
public enum HealthConfigurationError: Error, Equatable { case invalidURL, invalidStatusRange, invalidTiming }
public struct HealthEndpoint: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var url: URL
    public var method: HealthMethod
    public var expectedStatusMin: Int
    public var expectedStatusMax: Int
    public var timeout: TimeInterval
    public var interval: TimeInterval
    public var enabled: Bool
    public var headers: [HealthHeaderReference]
    public init(id: UUID = UUID(), name: String, url: URL, method: HealthMethod = .get,
                expectedStatusMin: Int = 200, expectedStatusMax: Int = 299,
                timeout: TimeInterval = 10, interval: TimeInterval = 60, enabled: Bool = true, headers: [HealthHeaderReference] = []) {
        self.id = id; self.name = name; self.url = url; self.method = method
        self.expectedStatusMin = expectedStatusMin; self.expectedStatusMax = expectedStatusMax
        self.timeout = timeout; self.interval = interval; self.enabled = enabled; self.headers = headers
    }
    private enum CodingKeys: String, CodingKey { case id, name, url, method, expectedStatusMin, expectedStatusMax, timeout, interval, enabled, headers }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); name = try c.decode(String.self, forKey: .name)
        url = try c.decode(URL.self, forKey: .url); method = try c.decode(HealthMethod.self, forKey: .method)
        expectedStatusMin = try c.decode(Int.self, forKey: .expectedStatusMin); expectedStatusMax = try c.decode(Int.self, forKey: .expectedStatusMax)
        timeout = try c.decode(TimeInterval.self, forKey: .timeout); interval = try c.decode(TimeInterval.self, forKey: .interval)
        enabled = try c.decode(Bool.self, forKey: .enabled); headers = try c.decodeIfPresent([HealthHeaderReference].self, forKey: .headers) ?? []
    }
    public func validate() throws {
        try HealthHeaderValidation.validate(headers)
        guard headers.isEmpty || url.scheme?.lowercased() == "https" else { throw HealthHeaderError.requiresHTTPS }
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil else { throw HealthConfigurationError.invalidURL }
        guard (100...599).contains(expectedStatusMin), (100...599).contains(expectedStatusMax), expectedStatusMin <= expectedStatusMax else { throw HealthConfigurationError.invalidStatusRange }
        guard timeout.isFinite, interval.isFinite, (1...120).contains(timeout), (5...86400).contains(interval) else { throw HealthConfigurationError.invalidTiming }
    }
}

public enum HealthPauseReason: String, Codable, Sendable { case systemSleep, disabled, user }
public enum HealthState: Equatable, Sendable { case unknown, healthy, down, paused(HealthPauseReason), networkUnavailable, credentialsUnavailable, connectionBlocked }
public enum HealthObservation: Equatable, Sendable { case success(statusCode: Int), failure(statusCode: Int?), networkUnavailable, credentialsUnavailable, connectionBlocked, paused(HealthPauseReason) }
public enum HealthEventKind: String, Codable, Sendable { case outage, recovery }
public struct HealthEvent: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let incidentID: UUID
    public let endpointID: UUID
    public let kind: HealthEventKind
    public let date: Date
}

/// One reducer is shared by all surfaces. Only confirmed transitions return an event.
public struct HealthMonitorState: Sendable {
    public let endpointID: UUID
    public private(set) var state: HealthState = .unknown
    public private(set) var incidentID: UUID?
    public private(set) var lastChecked: Date?
    public private(set) var lastStatusCode: Int?
    private var confirmedState: HealthState = .unknown
    private var successes = 0
    private var failures = 0
    public init(endpointID: UUID) { self.endpointID = endpointID }
    @discardableResult public mutating func observe(_ observation: HealthObservation, at now: Date) -> HealthEvent? {
        switch observation {
        case .paused(let reason):
            state = .paused(reason); successes = 0; failures = 0; return nil
        case .networkUnavailable:
            state = .networkUnavailable; successes = 0; failures = 0; return nil
        case .credentialsUnavailable:
            state = .credentialsUnavailable; successes = 0; failures = 0; lastChecked = now; lastStatusCode = nil; return nil
        case .connectionBlocked:
            // A local transport policy rejection is not evidence of a remote outage or recovery.
            state = .connectionBlocked; successes = 0; failures = 0; lastChecked = now; lastStatusCode = nil; return nil
        case .success(let code):
            lastChecked = now; lastStatusCode = code; failures = 0; successes = min(2, successes + 1)
            if successes < 2 { state = confirmedState; return nil }
            let recovering = confirmedState == .down
            confirmedState = .healthy; state = .healthy
            guard recovering, let incidentID else { return nil }
            let event = HealthEvent(id: UUID(), incidentID: incidentID, endpointID: endpointID, kind: .recovery, date: now)
            self.incidentID = nil
            return event
        case .failure(let code):
            lastChecked = now; lastStatusCode = code; successes = 0; failures = min(2, failures + 1)
            if failures < 2 { state = confirmedState; return nil }
            guard confirmedState != .down else { state = .down; return nil }
            let incident = UUID(); incidentID = incident; confirmedState = .down; state = .down
            return HealthEvent(id: UUID(), incidentID: incident, endpointID: endpointID, kind: .outage, date: now)
        }
    }
}

public actor HealthChecker {
    private let transport: HTTPTransport
    private let credentials: HealthCredentialResolver
    public init(transport: @escaping HTTPTransport = HTTPClient.health,
                credentials: @escaping HealthCredentialResolver) {
        self.transport = transport; self.credentials = credentials
    }
    public init(transport: @escaping HTTPTransport = HTTPClient.health) {
        self.transport = transport; self.credentials = { _, _ in throw HealthCredentialError.missing }
    }
    public func check(_ endpoint: HealthEndpoint) async throws -> HealthObservation {
        try endpoint.validate()
        guard endpoint.enabled else { return .paused(.disabled) }
        var request = URLRequest(url: endpoint.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: endpoint.timeout)
        request.httpMethod = endpoint.method.rawValue
        // Resolve separately: unavailable credentials never count as a remote endpoint failure.
        do {
            for header in endpoint.headers {
                try Task.checkCancellation()
                let value = try await credentials(endpoint.id, header)
                try Task.checkCancellation()
                try HealthHeaderValidation.validateValue(value)
                request.setValue(value, forHTTPHeaderField: header.name)
            }
        } catch is CancellationError { throw CancellationError() }
        catch {
            try Task.checkCancellation()
            if let error = error as? URLError, error.code == .cancelled { throw CancellationError() }
            return .credentialsUnavailable
        }
        do {
            try Task.checkCancellation()
            let result = try await transport(request)
            try Task.checkCancellation()
            guard HealthRedirectRules.allowsRedirect(from: endpoint.url, to: result.url, hasCredentials: !endpoint.headers.isEmpty),
                  (100...599).contains(result.statusCode) else {
                return .failure(statusCode: nil)
            }
            return (endpoint.expectedStatusMin...endpoint.expectedStatusMax).contains(result.statusCode)
                ? .success(statusCode: result.statusCode) : .failure(statusCode: result.statusCode)
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            if error.code == .appTransportSecurityRequiresSecureConnection { return .connectionBlocked }
            if [.clientCertificateRequired, .clientCertificateRejected, .userAuthenticationRequired].contains(error.code) {
                return .credentialsUnavailable
            }
            if [.notConnectedToInternet, .networkConnectionLost].contains(error.code) { return .networkUnavailable }
            return .failure(statusCode: nil)
        } catch { return .failure(statusCode: nil) }
    }
}
