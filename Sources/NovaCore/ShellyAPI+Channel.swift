import Foundation

/// The Nova side of a Gen2+ WebSocket (`ws://<host>/rpc`) conversation, without the socket. It asks for the
/// configuration and status (a device sends notifications to a peer only after that peer's first request, keyed by
/// its `src`), answers an authentication challenge once with the password, and turns `NotifyStatus` /
/// `NotifyFullStatus` frames into device updates by merging the partial status into the last full one.
public struct ShellyRPCChannel: Sendable {
    /// What one incoming frame leads to.
    public struct Output: Equatable, Sendable {
        /// Frames to send, in order.
        public var send: [Data] = []
        public var updates: [SmartDeviceUpdate] = []
        /// The conversation cannot go on (wrong or missing password, an error answer); close the socket.
        public var failure: SmartHomeFailure?

        public init(send: [Data] = [], updates: [SmartDeviceUpdate] = [], failure: SmartHomeFailure? = nil) {
            self.send = send
            self.updates = updates
            self.failure = failure
        }
    }

    public let source: String
    let info: ShellyDeviceInfo
    let accountID: String
    let credential: ShellyCredential?
    /// Devices to report; empty reports all.
    let watched: Set<SmartDeviceID>

    private var nextID = 1
    private var pending: [Int: ShellyRPCCall] = [:]
    private var auth: ShellyRPCAuth?
    private var authAttempts = 0
    private var status: [String: JSONValue]?
    private var config: [String: JSONValue]?

    /// `source` names Nova as the peer (`nova-<random>`); `cnonce` is the client nonce for the auth object.
    public init(info: ShellyDeviceInfo, accountID: String, credential: ShellyCredential?, watched: Set<SmartDeviceID> = [],
                source: String = "nova-" + String(ShellyDigest.makeCnonce().prefix(12))) {
        self.info = info
        self.accountID = accountID
        self.credential = credential
        self.watched = watched
        self.source = source
    }

    /// The opening frames: configuration first (names), then the status, which also subscribes.
    public mutating func start() -> [Data] {
        [request(.getConfig), request(.getStatus)]
    }

    private mutating func request(_ call: ShellyRPCCall) -> Data {
        let id = nextID
        nextID += 1
        pending[id] = call
        return call.frame(id: id, source: source, auth: auth)
    }

    /// Handles one text or binary frame from the device. Anything that is not JSON-RPC is ignored.
    public mutating func receive(_ data: Data) -> Output {
        guard case .object(let frame)? = try? JSONDecoder().decode(JSONValue.self, from: data) else { return Output() }
        if let method = frame["method"]?.stringValue {
            return notification(method, params: frame["params"]?.objectValue ?? [:])
        }
        guard let id = frame["id"]?.intValue, let call = pending.removeValue(forKey: id) else { return Output() }
        if let error = frame["error"] { return answer(error, to: call) }
        guard let result = frame["result"]?.objectValue else { return Output(failure: .invalidResponse) }
        switch call.method {
        case ShellyRPCCall.getConfig.method: config = result
        case ShellyRPCCall.getStatus.method: status = result
        default: return Output()
        }
        authAttempts = 0
        return Output(updates: snapshot())
    }

    private mutating func answer(_ error: JSONValue, to call: ShellyRPCCall) -> Output {
        guard error["code"]?.intValue == 401 else { return Output(failure: ShellyAPI.rpcFailure(error)) }
        // A challenge is answered once per request; a second 401 means the password is wrong.
        guard let credential, authAttempts < 2, let message = error["message"]?.stringValue,
              let challenge = ShellyDigest.rpcChallenge(errorMessage: message) else { return Output(failure: .invalidCredentials) }
        authAttempts += 1
        auth = ShellyDigest.rpcAuth(realm: challenge.realm, nonce: challenge.nonce, username: ShellyAPI.username,
                                    password: credential.password, cnonce: Int64.random(in: 1...Int64(UInt32.max)))
        return Output(send: [request(call)])
    }

    private mutating func notification(_ method: String, params: [String: JSONValue]) -> Output {
        var changes = params
        changes["ts"] = nil
        switch method {
        case "NotifyFullStatus":
            status = changes
            return Output(updates: snapshot())
        case "NotifyStatus":
            guard var merged = status else { return Output() }
            for (key, value) in changes { merged[key] = merged[key].map { $0.merging(value) } ?? value }
            status = merged
            let touched = Set(changes.keys)
            let devices = currentDevices().filter { touched.contains($0.id.nativeID) && isWatched($0.id) }
            return Output(updates: devices.map(SmartDeviceUpdate.changed))
        default:
            // NotifyEvent (button presses, sleep) carries no state Nova shows.
            return Output()
        }
    }

    private func isWatched(_ id: SmartDeviceID) -> Bool { watched.isEmpty || watched.contains(id) }

    private func currentDevices() -> [SmartDevice] {
        guard let status, let config else { return [] }
        return ShellyAPI.gen2Devices(status: status, config: config, info: info, accountID: accountID)
    }

    /// Every watched device once both the configuration and the status are known.
    private func snapshot() -> [SmartDeviceUpdate] {
        guard status != nil, config != nil else { return [] }
        return [.snapshot(currentDevices().filter { isWatched($0.id) })]
    }
}
