import Foundation
import Security

// MARK: - Snapshot

/// What the Google Analytics card lists under the live count.
public enum AnalyticsBreakdown: String, Codable, CaseIterable, Sendable {
    case pages, countries
    /// The Realtime API dimension.
    public var dimension: String {
        switch self {
        case .pages: "unifiedScreenName"
        case .countries: "country"
        }
    }
}

public struct AnalyticsTopItem: Equatable, Sendable {
    public var name: String
    public var users: Int
    public init(name: String, users: Int) { self.name = name; self.users = users }
}

/// GA4 realtime figures for the last 30 minutes.
public struct AnalyticsSnapshot: Equatable, Sendable {
    /// Distinct active users in the last 30 minutes.
    public var activeUsers: Int
    /// Active users per minute, oldest (29 minutes ago) first; minutes the report omits had none.
    public var perMinute: [Int]
    public var top: [AnalyticsTopItem]
    public var breakdown: AnalyticsBreakdown
    public var fetchedAt: Date

    public init(activeUsers: Int, perMinute: [Int], top: [AnalyticsTopItem], breakdown: AnalyticsBreakdown, fetchedAt: Date) {
        self.activeUsers = activeUsers; self.perMinute = perMinute; self.top = top
        self.breakdown = breakdown; self.fetchedAt = fetchedAt
    }
}

// MARK: - Service account

/// The part of a Google service-account key file needed to mint tokens. The token endpoint is fixed
/// (`token_uri` in the file is ignored), so a crafted file cannot send a signed assertion elsewhere.
public struct GoogleServiceAccount: Codable, Equatable, Sendable {
    public var client_email: String
    public var private_key: String
    public var private_key_id: String?

    public static let maximumBytes = 16_384

    public init(client_email: String, private_key: String, private_key_id: String? = nil) {
        self.client_email = client_email; self.private_key = private_key; self.private_key_id = private_key_id
    }

    private struct File: Decodable {
        var type: String?
        var client_email: String?
        var private_key: String?
        var private_key_id: String?
    }

    /// A full key file or the minimized form; nil unless it is a service account with a parseable RSA key.
    public static func parse(_ text: String) -> GoogleServiceAccount? {
        guard !text.isEmpty, text.utf8.count <= maximumBytes,
              let file = try? JSONDecoder().decode(File.self, from: Data(text.utf8)),
              file.type == nil || file.type == "service_account",
              let email = file.client_email, isValidEmail(email),
              let key = file.private_key, PKCS8.rsaPrivateKey(fromPEM: key) != nil else { return nil }
        let keyID = file.private_key_id.flatMap { id in
            id.count <= 128 && id.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.alphanumerics.contains($0) }) ? id : nil
        }
        return GoogleServiceAccount(client_email: email, private_key: key, private_key_id: keyID)
    }

    /// What the Keychain stores: only the three fields above, sorted.
    public var minimizedJSON: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private static func isValidEmail(_ email: String) -> Bool {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        return email.count <= 320 && parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".")
            && email.unicodeScalars.allSatisfy { $0.isASCII && $0.value > 0x20 && $0.value < 0x7F }
    }
}

// MARK: - PEM / PKCS #8

/// PEM → DER and the PKCS #8 `PrivateKeyInfo` wrapper → PKCS #1 `RSAPrivateKey`, which `SecKeyCreateWithData` takes.
public enum PKCS8 {
    /// The DER bytes of a `-----BEGIN PRIVATE KEY-----` block (JSON key files escape its newlines as `\n`).
    public static func der(fromPEM pem: String) -> Data? {
        let begin = "-----BEGIN PRIVATE KEY-----", end = "-----END PRIVATE KEY-----"
        guard let start = pem.range(of: begin), let stop = pem.range(of: end, range: start.upperBound..<pem.endIndex) else { return nil }
        let body = pem[start.upperBound..<stop.lowerBound].filter { !$0.isWhitespace }
        return Data(base64Encoded: String(body))
    }

    /// rsaEncryption, 1.2.840.113549.1.1.1
    static let rsaOID: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]

    /// `PrivateKeyInfo ::= SEQUENCE { version INTEGER, algorithm AlgorithmIdentifier, privateKey OCTET STRING, … }`
    /// for rsaEncryption; returns the OCTET STRING's contents.
    public static func rsaPrivateKey(fromPKCS8 der: Data) -> Data? {
        var reader = DERReader(Array(der))
        guard var info = reader.read(tag: 0x30), reader.isAtEnd,
              let version = info.read(tag: 0x02), version.bytes == [0x00],
              var algorithm = info.read(tag: 0x30),
              let oid = algorithm.read(tag: 0x06), oid.bytes == rsaOID,
              let key = info.read(tag: 0x04) else { return nil }
        // The wrapped key must itself be a SEQUENCE.
        var inner = DERReader(key.bytes)
        guard inner.read(tag: 0x30) != nil, inner.isAtEnd else { return nil }
        return Data(key.bytes)
    }

    public static func rsaPrivateKey(fromPEM pem: String) -> Data? {
        der(fromPEM: pem).flatMap(rsaPrivateKey(fromPKCS8:))
    }

    /// Wraps a PKCS #1 key in PKCS #8 (used by tests and nothing else would need it).
    public static func wrap(rsaPrivateKey pkcs1: Data) -> Data {
        let algorithm = DERReader.encode(tag: 0x30, DERReader.encode(tag: 0x06, rsaOID) + [0x05, 0x00])
        let body = DERReader.encode(tag: 0x02, [0x00]) + algorithm + DERReader.encode(tag: 0x04, Array(pkcs1))
        return Data(DERReader.encode(tag: 0x30, body))
    }
}

/// Minimal DER TLV reader: definite lengths only, as PKCS #8 uses.
struct DERReader {
    var bytes: [UInt8]
    private var index = 0
    init(_ bytes: [UInt8]) { self.bytes = bytes }
    var isAtEnd: Bool { index == bytes.count }

    mutating func read(tag: UInt8) -> DERReader? {
        guard index + 2 <= bytes.count, bytes[index] == tag else { return nil }
        var cursor = index + 1
        var length = Int(bytes[cursor]); cursor += 1
        if length & 0x80 != 0 {
            let count = length & 0x7F
            guard (1...4).contains(count), cursor + count <= bytes.count else { return nil }
            length = 0
            for _ in 0..<count { length = (length << 8) | Int(bytes[cursor]); cursor += 1 }
        }
        guard length >= 0, cursor + length <= bytes.count else { return nil }
        let value = DERReader(Array(bytes[cursor..<(cursor + length)]))
        index = cursor + length
        return value
    }

    static func encode(tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        let count = content.count
        if count < 0x80 { return [tag, UInt8(count)] + content }
        var length: [UInt8] = []
        var remaining = count
        while remaining > 0 { length.insert(UInt8(remaining & 0xFF), at: 0); remaining >>= 8 }
        return [tag, 0x80 | UInt8(length.count)] + length + content
    }
}

// MARK: - OAuth 2.0 JWT bearer grant

/// Google OAuth 2.0 for server-to-server applications, HTTP/REST flow.
/// Docs: https://developers.google.com/identity/protocols/oauth2/service-account
public enum GoogleJWT {
    public static let scope = "https://www.googleapis.com/auth/analytics.readonly"
    public static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    /// The documented maximum.
    public static let lifetime: TimeInterval = 3600

    struct Header: Encodable { var alg = "RS256"; var kid: String?; var typ = "JWT" }
    struct Claims: Encodable { var aud: String; var exp: Int; var iat: Int; var iss: String; var scope: String }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// `base64url(header).base64url(claims)`, with sorted keys so the bytes are deterministic.
    public static func signingInput(account: GoogleServiceAccount, now: Date) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let issued = Int(now.timeIntervalSince1970.rounded(.down))
        let header = (try? encoder.encode(Header(kid: account.private_key_id))) ?? Data()
        let claims = (try? encoder.encode(Claims(aud: tokenURL.absoluteString, exp: issued + Int(lifetime), iat: issued,
                                                 iss: account.client_email, scope: scope))) ?? Data()
        return base64URL(header) + "." + base64URL(claims)
    }

    /// The signed assertion (RS256: RSASSA-PKCS1-v1_5 with SHA-256).
    public static func assertion(account: GoogleServiceAccount, now: Date) throws -> String {
        guard let pkcs1 = PKCS8.rsaPrivateKey(fromPEM: account.private_key) else { throw MetricsFailure.invalidKey }
        let input = signingInput(account: account, now: now)
        return input + "." + base64URL(try RSASigner.sign(Data(input.utf8), pkcs1DER: pkcs1))
    }

    /// `POST https://oauth2.googleapis.com/token`, form-encoded `grant_type` and `assertion`.
    public static func tokenRequest(assertion: String) -> URLRequest {
        var request = URLRequest(url: tokenURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Base64url and the grant URN only need `:` escaped among form-reserved characters.
        let grant = "urn:ietf:params:oauth:grant-type:jwt-bearer".replacingOccurrences(of: ":", with: "%3A")
        request.httpBody = Data("grant_type=\(grant)&assertion=\(assertion)".utf8)
        return request
    }

    public struct AccessToken: Equatable, Sendable {
        public var value: String
        public var expiresAt: Date
        /// Refreshed a minute early so a request never carries a token about to lapse.
        public func isUsable(at now: Date) -> Bool { now.addingTimeInterval(60) < expiresAt }
    }

    struct TokenResponse: Decodable { var access_token: String; var expires_in: Int?; var token_type: String? }

    struct TokenError: Decodable { var error: String?; var error_description: String? }

    /// A server clock this far from the Mac's is reported as clock skew.
    public static let skewTolerance: TimeInterval = 5 * 60

    /// Labels a refused token request. Google answers a bad or revoked key with 400/401 `invalid_grant`, and an
    /// assertion outside its time window ("Check your iat and exp values") the same way; the description and the
    /// response `Date` tell the two apart. The body is read only to pick a label and never kept.
    public static func tokenFailure(status: Int, body: Data, serverDate: Date?, now: Date) -> MetricsFailure {
        guard status == 400 || status == 401 else { return MetricsFailure.status(status) ?? .invalidResponse }
        let error = try? JSONDecoder().decode(TokenError.self, from: body)
        let code = error?.error?.lowercased() ?? ""
        let description = error?.error_description?.lowercased() ?? ""
        let timeWords = ["iat", "exp ", "exp values", "timeframe", "short-lived", "clock", "expired", "not yet valid"]
        if code == "invalid_grant", timeWords.contains(where: description.contains) { return .clockSkew }
        if let serverDate, abs(serverDate.timeIntervalSince(now)) > skewTolerance { return .clockSkew }
        return .invalidKey
    }

    /// The HTTP `Date` header (IMF-fixdate).
    public static func httpDate(_ header: String?) -> Date? {
        guard let header else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: header.trimmingCharacters(in: .whitespaces))
    }

    public static func decodeToken(_ data: Data, now: Date) throws -> AccessToken {
        guard let response = try? JSONDecoder().decode(TokenResponse.self, from: data), !response.access_token.isEmpty,
              response.token_type.map({ $0.caseInsensitiveCompare("Bearer") == .orderedSame }) != false
        else { throw MetricsFailure.invalidResponse }
        let seconds = min(max(response.expires_in ?? Int(lifetime), 0), Int(lifetime))
        return AccessToken(value: response.access_token, expiresAt: now.addingTimeInterval(TimeInterval(seconds)))
    }
}

/// RSA PKCS #1 v1.5 SHA-256 signatures with the Security framework.
public enum RSASigner {
    public static func sign(_ message: Data, pkcs1DER: Data) throws -> Data {
        let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                                         kSecAttrKeyClass as String: kSecAttrKeyClassPrivate]
        guard let key = SecKeyCreateWithData(pkcs1DER as CFData, attributes as CFDictionary, nil),
              SecKeyIsAlgorithmSupported(key, .sign, .rsaSignatureMessagePKCS1v15SHA256),
              let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, message as CFData, nil)
        else { throw MetricsFailure.invalidKey }
        return signature as Data
    }
}

// MARK: - Data API realtime report

/// Google Analytics Data API v1beta `properties/{id}:runRealtimeReport` (last 30 minutes by default).
/// Docs: https://developers.google.com/analytics/devguides/reporting/data/v1/rest/v1beta/properties/runRealtimeReport,
/// https://developers.google.com/analytics/devguides/reporting/data/v1/realtime-api-schema
public enum GoogleAnalyticsAPI {
    public static let base = URL(string: "https://analyticsdata.googleapis.com/v1beta/")!

    /// The three reports one read makes: the 30-minute total, users per minute, and the top three of the breakdown.
    public enum Report: Equatable, Sendable {
        case total, perMinute, top(AnalyticsBreakdown)
    }

    struct Named: Encodable { var name: String }
    struct OrderBy: Encodable {
        struct Metric: Encodable { var metricName: String }
        var metric: Metric
        var desc: Bool
    }
    struct Body: Encodable {
        var dimensions: [Named]?
        var metrics: [Named]
        var limit: String?
        var orderBys: [OrderBy]?
    }

    static func body(_ report: Report) -> Body {
        let users = [Named(name: "activeUsers")]
        switch report {
        case .total: return Body(metrics: users)
        case .perMinute: return Body(dimensions: [Named(name: "minutesAgo")], metrics: users, limit: "30")
        case .top(let breakdown):
            return Body(dimensions: [Named(name: breakdown.dimension)], metrics: users, limit: "3",
                        orderBys: [OrderBy(metric: .init(metricName: "activeUsers"), desc: true)])
        }
    }

    public static func request(propertyID: String, report: Report, accessToken: String) -> URLRequest? {
        guard MetricsCredentialValidation.isValidProjectID(propertyID, for: .googleAnalytics), !accessToken.isEmpty,
              let url = URL(string: "properties/\(propertyID):runRealtimeReport", relativeTo: base)?.absoluteURL else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(body(report)) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("Bearer " + accessToken, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// `RunRealtimeReportResponse`: `{dimensionHeaders, metricHeaders, rows: [{dimensionValues: [{value}], metricValues: [{value}]}], rowCount}`.
    struct Response: Decodable {
        struct Value: Decodable { var value: String? }
        struct Row: Decodable { var dimensionValues: [Value]?; var metricValues: [Value]? }
        var rows: [Row]?
    }

    static func rows(_ data: Data) throws -> [(dimension: String?, users: Int)] {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { throw MetricsFailure.invalidResponse }
        return try (response.rows ?? []).map { row in
            guard let text = row.metricValues?.first?.value, let users = Int(text), users >= 0 else { throw MetricsFailure.invalidResponse }
            return (row.dimensionValues?.first?.value, users)
        }
    }

    /// No rows means nobody is active.
    public static func total(_ data: Data) throws -> Int {
        try rows(data).first?.users ?? 0
    }

    /// Thirty values, oldest first. `minutesAgo` is "00" for the current minute up to "29".
    public static func perMinute(_ data: Data) throws -> [Int] {
        var minutes = Array(repeating: 0, count: 30)
        for row in try rows(data) {
            guard let text = row.dimension, let ago = Int(text), (0..<30).contains(ago) else { continue }
            minutes[29 - ago] = row.users
        }
        return minutes
    }

    public static func top(_ data: Data) throws -> [AnalyticsTopItem] {
        try rows(data).prefix(3).compactMap { row in
            guard let name = row.dimension?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
            return AnalyticsTopItem(name: String(name.prefix(80)), users: row.users)
        }
    }
}
