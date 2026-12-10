import CryptoKit
import Foundation

// Shelly authentication. Gen2+ protect HTTP with digest authentication (RFC 7616, SHA-256, user `admin`, realm =
// device ID) and RPC frames over WebSocket with an `auth` object built the same way; Gen1 uses basic
// authentication. The password itself never leaves the Mac on Gen2+; only hashes do.

/// A `WWW-Authenticate: Digest …` challenge.
public struct ShellyDigestChallenge: Hashable, Sendable {
    public var realm: String
    public var nonce: String
    /// `auth` when the server offers it; nil for the RFC 2069 form without a client nonce.
    public var qop: String?
    /// `SHA-256` (Shelly) or `MD5`; normalized to upper case.
    public var algorithm: String
    public var opaque: String?

    public init(realm: String, nonce: String, qop: String? = "auth", algorithm: String = "SHA-256", opaque: String? = nil) {
        self.realm = realm
        self.nonce = nonce
        self.qop = qop
        self.algorithm = algorithm.uppercased()
        self.opaque = opaque
    }

    /// Reads a `WWW-Authenticate` header value; nil unless it is a digest challenge with a realm and a nonce.
    public init?(header: String) {
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > 7, trimmed.prefix(7).lowercased() == "digest " else { return nil }
        let parameters = Self.parameters(String(trimmed.dropFirst(7)))
        guard let realm = parameters["realm"], let nonce = parameters["nonce"], !nonce.isEmpty else { return nil }
        // `qop` lists options ("auth,auth-int"); only `auth` (no body hashing) is used.
        let options = parameters["qop"]?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        if let options, !options.contains("auth") { return nil }
        self.init(realm: realm, nonce: nonce, qop: options == nil ? nil : "auth", algorithm: parameters["algorithm"] ?? "MD5",
                  opaque: parameters["opaque"])
    }

    /// `key=value` and `key="quoted, value"` pairs, keys lowercased; backslash escapes inside quotes honored.
    static func parameters(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        var index = text.startIndex
        func skip(_ characters: Set<Character>) {
            while index < text.endIndex, characters.contains(text[index]) { index = text.index(after: index) }
        }
        while index < text.endIndex {
            skip([" ", ",", "\t"])
            let keyStart = index
            while index < text.endIndex, text[index] != "=", text[index] != "," { index = text.index(after: index) }
            let key = text[keyStart..<index].trimmingCharacters(in: .whitespaces).lowercased()
            guard index < text.endIndex, text[index] == "=" else { continue }
            index = text.index(after: index)
            skip([" ", "\t"])
            var value = ""
            if index < text.endIndex, text[index] == "\"" {
                index = text.index(after: index)
                while index < text.endIndex, text[index] != "\"" {
                    if text[index] == "\\", text.index(after: index) < text.endIndex { index = text.index(after: index) }
                    value.append(text[index])
                    index = text.index(after: index)
                }
                if index < text.endIndex { index = text.index(after: index) }
            } else {
                while index < text.endIndex, text[index] != "," { value.append(text[index]); index = text.index(after: index) }
                value = value.trimmingCharacters(in: .whitespaces)
            }
            if !key.isEmpty, result[key] == nil { result[key] = value }
        }
        return result
    }
}

/// The `auth` object of a Gen2+ RPC frame (WebSocket or `POST /rpc` body).
public struct ShellyRPCAuth: Equatable, Sendable {
    public var realm: String
    public var username: String
    public var nonce: Int64
    public var cnonce: Int64
    public var response: String
    public var algorithm: String

    var jsonObject: [String: Any] {
        ["realm": realm, "username": username, "nonce": nonce, "cnonce": cnonce, "response": response, "algorithm": algorithm]
    }
}

public enum ShellyDigest {
    public static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func hash(_ text: String, algorithm: String) -> String? {
        switch algorithm.uppercased() {
        case "SHA-256": sha256Hex(text)
        case "MD5": Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        default: nil
        }
    }

    /// The request-digest of RFC 7616 §3.4.1: `H(H(user:realm:password):nonce:nc:cnonce:qop:H(method:uri))`, or
    /// `H(HA1:nonce:HA2)` without `qop`. nil for an algorithm other than SHA-256 or MD5 (session variants included).
    public static func response(_ challenge: ShellyDigestChallenge, method: String, uri: String, username: String,
                                password: String, nc: Int, cnonce: String) -> String? {
        let algorithm = challenge.algorithm
        guard let ha1 = hash("\(username):\(challenge.realm):\(password)", algorithm: algorithm),
              let ha2 = hash("\(method.uppercased()):\(uri)", algorithm: algorithm) else { return nil }
        guard let qop = challenge.qop else { return hash("\(ha1):\(challenge.nonce):\(ha2)", algorithm: algorithm) }
        return hash("\(ha1):\(challenge.nonce):\(ncText(nc)):\(cnonce):\(qop):\(ha2)", algorithm: algorithm)
    }

    /// The `Authorization` header value answering `challenge`; nil for an unsupported algorithm.
    public static func authorization(_ challenge: ShellyDigestChallenge, method: String, uri: String, username: String,
                                     password: String, nc: Int, cnonce: String) -> String? {
        guard let response = response(challenge, method: method, uri: uri, username: username, password: password,
                                      nc: nc, cnonce: cnonce) else { return nil }
        var parts = ["username=\(quoted(username))", "realm=\(quoted(challenge.realm))", "nonce=\(quoted(challenge.nonce))",
                     "uri=\(quoted(uri))", "algorithm=\(challenge.algorithm)", "response=\(quoted(response))"]
        if let qop = challenge.qop { parts += ["qop=\(qop)", "nc=\(ncText(nc))", "cnonce=\(quoted(cnonce))"] }
        if let opaque = challenge.opaque { parts.append("opaque=\(quoted(opaque))") }
        return "Digest " + parts.joined(separator: ", ")
    }

    /// `Basic base64(user:password)` (Gen1).
    public static func basicAuthorization(username: String, password: String) -> String {
        "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
    }

    /// A fresh client nonce: 16 random bytes as hex.
    public static func makeCnonce() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }

    /// The nonce count as eight hex digits.
    static func ncText(_ nc: Int) -> String {
        let hex = String(max(1, nc), radix: 16)
        return String(repeating: "0", count: max(0, 8 - hex.count)) + hex
    }

    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: RPC frames

    /// Shelly's frame authentication: `response = SHA256(ha1:nonce:nc:cnonce:auth:ha2)` with
    /// `ha1 = SHA256(admin:realm:password)`, `ha2 = SHA256("dummy_method:dummy_uri")` and `nc = 1`.
    public static func rpcAuth(realm: String, nonce: Int64, username: String = ShellyAPI.username, password: String,
                               cnonce: Int64) -> ShellyRPCAuth {
        let ha1 = sha256Hex("\(username):\(realm):\(password)")
        let ha2 = sha256Hex("dummy_method:dummy_uri")
        let response = sha256Hex("\(ha1):\(nonce):1:\(cnonce):auth:\(ha2)")
        return ShellyRPCAuth(realm: realm, username: username, nonce: nonce, cnonce: cnonce, response: response, algorithm: "SHA-256")
    }

    /// The challenge inside a 401 RPC error, whose `message` is itself JSON:
    /// `{"auth_type": "digest", "nonce": 1625038762, "nc": 1, "realm": "shellypro4pm-…", "algorithm": "SHA-256"}`.
    public static func rpcChallenge(errorMessage: String) -> (realm: String, nonce: Int64)? {
        guard let data = errorMessage.data(using: .utf8),
              case .object(let object)? = try? JSONDecoder().decode(JSONValue.self, from: data),
              object["auth_type"]?.stringValue?.lowercased() ?? "digest" == "digest",
              (object["algorithm"]?.stringValue ?? "SHA-256").uppercased() == "SHA-256",
              let realm = object["realm"]?.stringValue, !realm.isEmpty,
              let nonce = object["nonce"]?.intValue else { return nil }
        return (realm, Int64(nonce))
    }
}
