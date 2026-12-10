import Foundation
import Security

/// Plain URLSession for one smart home provider; no SDK. Ephemeral (no cache, cookies or credential storage),
/// redirects never followed, bodies counted while they arrive and cut at a cap, and by default only hosts on the
/// local network. Failures come back as `SmartHomeFailure`, which carries no URL, token or response text.
/// Requests and body collection run off the main actor. Nothing here logs.
struct SmartHomeHTTP: Sendable {
    struct Policy: Sendable {
        /// Largest body read; a declared or actual size over it fails the read.
        var maximumBytes = 1_000_000
        var requestTimeout: TimeInterval = 10
        var resourceTimeout: TimeInterval = 20
        /// Home Assistant may be reached through its remote (Nabu Casa) address; device providers may not.
        var allowsRemoteHosts = false
        /// Evaluates the server's certificate for providers that pin their own CA (Hue's bridge certificate,
        /// whose common name is the bridge ID). nil leaves the system's evaluation in place.
        var trust: (@Sendable (_ trust: SecTrust, _ host: String) -> Bool)?
    }

    let policy: Policy
    private let session: URLSession

    init(policy: Policy = Policy()) {
        self.policy = policy
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = policy.requestTimeout
        configuration.timeoutIntervalForResource = policy.resourceTimeout
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: Delegate(trust: policy.trust), delegateQueue: nil)
    }

    /// An answer whatever its status, for APIs that speak through non-2xx answers (Shelly's digest challenge
    /// arrives as a 401 with `WWW-Authenticate`). A redirect is still a failure.
    struct Response: Sendable {
        var status: Int
        var http: HTTPURLResponse
        var body: Data

        func header(_ name: String) -> String? { http.value(forHTTPHeaderField: name) }
    }

    /// Whether this policy may send a request to `url`: http(s) or ws(s) only, and a local host unless remote
    /// hosts are allowed.
    func permits(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https", "ws", "wss"].contains(scheme),
              let host = url.host(percentEncoded: false), !host.isEmpty else { return false }
        return policy.allowsRemoteHosts || SmartHomeNetwork.isLocalNetworkHost(host)
    }

    /// Ends this session once its running tasks finish, releasing the session and its delegate. One-off sessions
    /// (a pairing, a probe, a replaced client) call it when done; a shared session never does.
    func invalidate() { session.finishTasksAndInvalidate() }

    /// Cancels everything running on this session and releases it.
    func cancelAndInvalidate() { session.invalidateAndCancel() }

    /// A WebSocket on this session (same redirect, trust and cookie rules), not yet resumed. `request` may carry
    /// headers; a secret never goes in its URL. Messages are capped at the policy's size.
    func webSocket(_ request: URLRequest?) throws -> URLSessionWebSocketTask {
        guard let request else { throw SmartHomeFailure.notConfigured }
        guard let scheme = request.url?.scheme?.lowercased(), scheme == "ws" || scheme == "wss", permits(request.url) else {
            throw SmartHomeFailure.notLocal
        }
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = policy.maximumBytes
        return task
    }

    /// Any error as a failure that carries no URL or response text; cancellation stays cancellation. For errors
    /// from a stream or socket opened on a session, which `data` and `open` do not see.
    static func sanitized(_ error: Error) -> Error {
        switch error {
        case let failure as SmartHomeFailure: failure
        case is CancellationError: error
        case let error as URLError: error.code == .cancelled ? CancellationError() : SmartHomeFailure.transport(error.code)
        default: Task.isCancelled ? CancellationError() : SmartHomeFailure.unreachable
        }
    }

    /// The answer as it came, 4xx and 5xx included; a 3xx (never followed) throws `.redirect`.
    @concurrent func response(_ request: URLRequest?) async throws -> Response {
        guard let request else { throw SmartHomeFailure.notConfigured }
        guard permits(request.url) else { throw SmartHomeFailure.notLocal }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            do {
                guard let http = response as? HTTPURLResponse else { throw SmartHomeFailure.invalidResponse }
                if (300..<400).contains(http.statusCode), let failure = SmartHomeFailure.status(http.statusCode) { throw failure }
                guard response.expectedContentLength <= Int64(policy.maximumBytes) else { throw SmartHomeFailure.invalidResponse }
                let body = try await collect(bytes, expected: response.expectedContentLength)
                return Response(status: http.statusCode, http: http, body: body)
            } catch {
                bytes.task.cancel()
                throw error
            }
        } catch {
            throw failure(error)
        }
    }

    /// The body of a 2xx answer. A nil request reads as not configured (a builder refused its input).
    @concurrent func data(_ request: URLRequest?) async throws -> Data {
        let (bytes, response) = try await open(request)
        do {
            return try await collect(bytes, expected: response.expectedContentLength)
        } catch {
            // The rest of the body is not wanted: end the transfer instead of letting it run on.
            bytes.task.cancel()
            throw failure(error)
        }
    }

    /// A 2xx answer as bytes still arriving, for event streams (SSE). The caller cancels `bytes.task` when done.
    @concurrent func open(_ request: URLRequest?) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
        guard let request else { throw SmartHomeFailure.notConfigured }
        guard permits(request.url) else { throw SmartHomeFailure.notLocal }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            do {
                guard let http = response as? HTTPURLResponse else { throw SmartHomeFailure.invalidResponse }
                if let failure = SmartHomeFailure.status(http.statusCode) { throw failure }
                guard response.expectedContentLength <= Int64(policy.maximumBytes) else { throw SmartHomeFailure.invalidResponse }
                return (bytes, http)
            } catch {
                bytes.task.cancel()
                throw error
            }
        } catch {
            throw failure(error)
        }
    }

    /// Bytes gathered in batches into storage sized for the declared length (up to the cap).
    private func collect(_ bytes: URLSession.AsyncBytes, expected: Int64) async throws -> Data {
        let cap = policy.maximumBytes
        let batchSize = 16_384
        var data = Data()
        data.reserveCapacity(expected > 0 ? Int(min(expected, Int64(cap))) : batchSize)
        var batch: [UInt8] = []
        batch.reserveCapacity(batchSize)
        func flush() throws {
            guard data.count + batch.count <= cap else { throw SmartHomeFailure.invalidResponse }
            data.append(contentsOf: batch)
            batch.removeAll(keepingCapacity: true)
        }
        for try await byte in bytes {
            batch.append(byte)
            if batch.count == batchSize { try flush() }
        }
        try flush()
        return data
    }

    /// Any error as a sanitized failure; cancellation stays cancellation. A request cancelled while its task
    /// was not is a certificate the provider's trust hook refused.
    private func failure(_ error: Error) -> Error {
        switch error {
        case let failure as SmartHomeFailure: return failure
        case is CancellationError: return CancellationError()
        case let error as URLError:
            guard error.code == .cancelled else {
                // Offline, wrong host, Local Network access denied, plain http refused by ATS, or a TLS failure.
                return SmartHomeFailure.transport(error.code)
            }
            return policy.trust != nil && !Task.isCancelled ? SmartHomeFailure.untrustedCertificate : CancellationError()
        default: return SmartHomeFailure.unreachable
        }
    }

    /// Refuses every redirect, so a request carrying a secret never reaches another URL; the 3xx is returned as
    /// is and reads as `SmartHomeFailure.redirect`. Server trust goes to the provider's hook when it has one.
    /// HTTP authentication challenges are never answered by the system: the 401 comes back to the provider.
    private final class Delegate: NSObject, URLSessionTaskDelegate, Sendable {
        private static let httpAuthentication: Set<String> = [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest,
                                                               NSURLAuthenticationMethodDefault, NSURLAuthenticationMethodNTLM,
                                                               NSURLAuthenticationMethodNegotiate]
        let trust: (@Sendable (SecTrust, String) -> Bool)?

        init(trust: (@Sendable (SecTrust, String) -> Bool)?) { self.trust = trust }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(SmartHomeRedirectPolicy.follow(request, from: task.originalRequest))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let method = challenge.protectionSpace.authenticationMethod
            if Self.httpAuthentication.contains(method) {
                // Ends the exchange with the 401; a provider answers a challenge itself (Shelly's digest).
                completionHandler(.rejectProtectionSpace, nil)
                return
            }
            guard let trust, method == NSURLAuthenticationMethodServerTrust,
                  let serverTrust = challenge.protectionSpace.serverTrust else {
                completionHandler(.performDefaultHandling, nil)
                return
            }
            if trust(serverTrust, challenge.protectionSpace.host) {
                completionHandler(.useCredential, URLCredential(trust: serverTrust))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        }
    }
}
