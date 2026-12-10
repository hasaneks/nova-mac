import Foundation

// Home Assistant WebSocket API: https://developers.home-assistant.io/docs/api/websocket/
// Area, device and entity registries: the `config/*_registry/list` commands Home Assistant's own frontend uses.

/// Rooms from Home Assistant's registries: an entity is in its own area, otherwise in its device's area.
public struct HomeAssistantRegistry: Equatable, Sendable {
    /// `area_id` → area name.
    public var areas: [String: String]
    /// `device_id` → `area_id`.
    public var deviceAreas: [String: String]
    /// `entity_id` → its own `area_id` and its `device_id`.
    public var entities: [String: Entry]

    public struct Entry: Equatable, Sendable {
        public var areaID: String?
        public var deviceID: String?

        public init(areaID: String? = nil, deviceID: String? = nil) {
            self.areaID = areaID
            self.deviceID = deviceID
        }
    }

    public init(areas: [String: String] = [:], deviceAreas: [String: String] = [:], entities: [String: Entry] = [:]) {
        self.areas = areas
        self.deviceAreas = deviceAreas
        self.entities = entities
    }

    /// Areas were read: rooms can be named.
    public var hasRooms: Bool { !areas.isEmpty }

    /// The area name of `entityID`: `entity.area_id ?? device.area_id`; nil when it has none or it is unknown.
    public func room(for entityID: String) -> String? {
        guard let entry = entities[entityID] else { return nil }
        let area = entry.areaID ?? entry.deviceID.flatMap { deviceAreas[$0] }
        return area.flatMap { areas[$0] }
    }

    /// `entity` as a device in its room.
    public func device(_ entity: HomeAssistantEntity, accountID: String) -> SmartDevice {
        SmartDevice(homeAssistant: entity, accountID: accountID, room: room(for: entity.entityID))
    }

    // MARK: Parsing

    /// `config/area_registry/list`: `[{"area_id": "living_room", "name": "Living Room", …}]`.
    public static func areas(from result: Any?) -> [String: String] {
        var areas: [String: String] = [:]
        for case let item as [String: Any] in (result as? [Any] ?? []).prefix(maximumItems) {
            guard let id = identifier(item["area_id"]), let name = HomeAssistantServer.clean(item["name"] as? String, limit: 80) else { continue }
            areas[id] = name
        }
        return areas
    }

    /// `config/device_registry/list`: `[{"id": "…", "area_id": "kitchen" | null, …}]`.
    public static func deviceAreas(from result: Any?) -> [String: String] {
        var devices: [String: String] = [:]
        for case let item as [String: Any] in (result as? [Any] ?? []).prefix(maximumItems) {
            guard let id = identifier(item["id"]), let area = identifier(item["area_id"]) else { continue }
            devices[id] = area
        }
        return devices
    }

    /// `config/entity_registry/list_for_display` (`{"entities": [{"ei", "ai", "di"}]}`) or
    /// `config/entity_registry/list` (`[{"entity_id", "area_id", "device_id"}]`); entries without either ID are skipped.
    public static func entities(from result: Any?) -> [String: Entry] {
        let compact = (result as? [String: Any])?["entities"] as? [Any]
        let list = compact ?? (result as? [Any]) ?? []
        let keys = compact != nil ? (entity: "ei", area: "ai", device: "di") : (entity: "entity_id", area: "area_id", device: "device_id")
        var entities: [String: Entry] = [:]
        for case let item as [String: Any] in list.prefix(maximumItems) {
            guard let id = item[keys.entity] as? String, HomeAssistantAPI.isValidEntityID(id) else { continue }
            let entry = Entry(areaID: identifier(item[keys.area]), deviceID: identifier(item[keys.device]))
            if entry.areaID != nil || entry.deviceID != nil { entities[id] = entry }
        }
        return entities
    }

    static let maximumItems = 20_000

    private static func identifier(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, text.count <= 255 else { return nil }
        return text
    }
}

/// One Home Assistant WebSocket session as a pure state machine: frames in, frames to send and device updates
/// out. The provider owns the socket; this owns the protocol.
///
/// 1. `auth_required` → `{"type":"auth","access_token":…}`; `auth_invalid` ends with `.invalidCredentials`.
/// 2. `auth_ok` → the area, device and entity registries, `subscribe_events` for `state_changed`, then
///    `get_states`, each with its own message ID. Subscribing before reading means no change falls between.
/// 3. With the states (and the registries answered, or failed: rooms are optional) → `.connected` and a
///    `.snapshot` of the watched entities; a watched entity Home Assistant does not have is `.removed`.
/// 4. Each `state_changed` of a watched entity → `.changed` (`.removed` when its new state is null).
/// The token goes only into the auth frame; nothing here logs.
public struct HomeAssistantWebSocket: Sendable {
    public enum Phase: Equatable, Sendable {
        /// Waiting for `auth_required`.
        case connecting
        /// The token was sent.
        case authenticating
        /// Registries and states requested.
        case syncing
        /// The snapshot went out; changes follow.
        case live
        /// Refused or broken; the caller closes the socket.
        case closed
    }

    public struct Output: Equatable, Sendable {
        /// Text frames to send, in order.
        public var send: [String] = []
        public var updates: [SmartDeviceUpdate] = []
        /// Set when the session cannot go on; the caller closes the socket and ends the stream with it.
        public var failure: SmartHomeFailure?

        public init(send: [String] = [], updates: [SmartDeviceUpdate] = [], failure: SmartHomeFailure? = nil) {
            self.send = send
            self.updates = updates
            self.failure = failure
        }
    }

    /// The heartbeat's answer: a ping frame to send, nothing yet (still authenticating), or the session is dead
    /// (the last ping went unanswered, or authentication did not finish within a beat).
    public enum Heartbeat: Equatable, Sendable {
        case send(String)
        case wait
        case dead
    }

    private enum Request: Equatable, Sendable {
        case areas, devices, entitiesForDisplay, entities, subscribe, states, ping
    }

    public private(set) var phase: Phase = .connecting
    /// Rooms as read at this connection; the provider keeps them for REST reads too.
    public private(set) var registry = HomeAssistantRegistry()

    private let token: String
    private let accountID: String
    private let watched: Set<String>
    private var nextID = 1
    private var pending: [Int: Request] = [:]
    /// Registry reads not answered yet; the snapshot waits for them.
    private var registryPending: Set<Request> = []
    /// Watched entities as last known: from `get_states`, then from changes.
    private var states: [String: HomeAssistantEntity] = [:]
    private var statesLoaded = false
    private var outstandingPing: Int?
    private var waitedForAuthentication = false

    /// `watched` are entity IDs; invalid ones are dropped.
    public init(token: String, accountID: String, watched: Set<String>) {
        self.token = token
        self.accountID = accountID
        self.watched = watched.filter(HomeAssistantAPI.isValidEntityID)
    }

    /// `ws://host:port/api/websocket` for `http`, `wss://` for `https`; the token never goes into the URL.
    public static func url(base: URL) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        components.scheme = scheme == "https" ? "wss" : "ws"
        components.percentEncodedPath = "/api/websocket"
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        return components.url
    }

    // MARK: Receiving

    /// One text or binary frame. A frame may hold one message or a JSON array of them (coalesced).
    public mutating func receive(_ frame: Data) -> Output {
        var output = Output()
        guard phase != .closed else { return output }
        guard frame.count <= HomeAssistantWebSocket.maximumFrameBytes,
              let json = try? JSONSerialization.jsonObject(with: frame) else { return output }
        let messages = (json as? [Any])?.compactMap { $0 as? [String: Any] } ?? (json as? [String: Any]).map { [$0] } ?? []
        for message in messages {
            handle(message, into: &output)
            if output.failure != nil {
                phase = .closed
                break
            }
        }
        return output
    }

    public mutating func receive(_ text: String) -> Output { receive(Data(text.utf8)) }

    /// Every 30 s: a `ping` message, or `.dead` when the previous one has not been answered. Before `auth_ok`
    /// nothing may be sent but the auth frame; authentication still running at the second beat is dead.
    public mutating func heartbeat() -> Heartbeat {
        switch phase {
        case .closed: return .dead
        case .connecting, .authenticating:
            if waitedForAuthentication { return .dead }
            waitedForAuthentication = true
            return .wait
        case .syncing, .live: break
        }
        if outstandingPing != nil { return .dead }
        let id = take(.ping)
        outstandingPing = id
        return .send(Self.frame(["id": id, "type": "ping"]))
    }

    public static let heartbeatInterval: TimeInterval = 30
    /// A full `get_states` of a large home with its registries; larger frames are not Home Assistant's.
    public static let maximumFrameBytes = 16_000_000

    private mutating func handle(_ message: [String: Any], into output: inout Output) {
        switch message["type"] as? String {
        case "auth_required":
            guard phase == .connecting else { return }
            guard HomeAssistantAPI.isValidToken(token) else {
                output.failure = .notConfigured
                return
            }
            phase = .authenticating
            output.send.append(Self.frame(["type": "auth", "access_token": token]))
        case "auth_ok":
            guard phase == .authenticating else { return }
            phase = .syncing
            registryPending = [.areas, .devices, .entitiesForDisplay]
            output.send.append(command(.areas, type: "config/area_registry/list"))
            output.send.append(command(.devices, type: "config/device_registry/list"))
            output.send.append(command(.entitiesForDisplay, type: "config/entity_registry/list_for_display"))
            output.send.append(command(.subscribe, type: "subscribe_events", ["event_type": "state_changed"]))
            output.send.append(command(.states, type: "get_states"))
        case "auth_invalid":
            output.failure = .invalidCredentials
        case "result":
            result(message, into: &output)
        case "pong":
            if let id = message["id"] as? Int, id == outstandingPing {
                outstandingPing = nil
                pending[id] = nil
            }
        case "event":
            event(message, into: &output)
        default:
            break
        }
    }

    private mutating func result(_ message: [String: Any], into output: inout Output) {
        guard let id = message["id"] as? Int, let request = pending.removeValue(forKey: id) else { return }
        let success = message["success"] as? Bool ?? false
        let result = message["result"]
        switch request {
        case .areas:
            if success { registry.areas = HomeAssistantRegistry.areas(from: result) }
            registryPending.remove(.areas)
        case .devices:
            if success { registry.deviceAreas = HomeAssistantRegistry.deviceAreas(from: result) }
            registryPending.remove(.devices)
        case .entitiesForDisplay:
            registryPending.remove(.entitiesForDisplay)
            if success {
                registry.entities = HomeAssistantRegistry.entities(from: result)
            } else {
                // Older servers only know the full list.
                registryPending.insert(.entities)
                output.send.append(command(.entities, type: "config/entity_registry/list"))
            }
        case .entities:
            if success { registry.entities = HomeAssistantRegistry.entities(from: result) }
            registryPending.remove(.entities)
        case .subscribe:
            // Without the subscription there is no push; the caller falls back to polling.
            if !success { output.failure = Self.failure(message) }
            return
        case .states:
            guard success, let list = result as? [Any] else {
                output.failure = Self.failure(message)
                return
            }
            for case let object as [String: Any] in list.prefix(HomeAssistantAPI.maximumEntities) {
                guard let id = object["entity_id"] as? String, watched.contains(id), let entity = Self.entity(object) else { continue }
                states[id] = entity
            }
            statesLoaded = true
        case .ping:
            return
        }
        sendSnapshotIfReady(into: &output)
    }

    private mutating func sendSnapshotIfReady(into output: inout Output) {
        guard phase == .syncing, statesLoaded, registryPending.isEmpty else { return }
        phase = .live
        output.updates.append(.connected)
        let found = watched.sorted().compactMap { states[$0] }.map { registry.device($0, accountID: accountID) }
        output.updates.append(.snapshot(found))
        for id in watched.sorted() where states[id] == nil {
            output.updates.append(.removed(SmartDeviceID(provider: .homeAssistant, accountID: accountID, nativeID: id)))
        }
    }

    /// `{"type":"event","event":{"event_type":"state_changed","data":{"entity_id","old_state","new_state"}}}`.
    private mutating func event(_ message: [String: Any], into output: inout Output) {
        guard let event = message["event"] as? [String: Any], event["event_type"] as? String == "state_changed",
              let data = event["data"] as? [String: Any], let id = data["entity_id"] as? String, watched.contains(id) else { return }
        let entity = (data["new_state"] as? [String: Any]).flatMap(Self.entity)
        if let entity { states[id] = entity } else { states[id] = nil }
        // Before the snapshot a change only updates what the snapshot will carry.
        guard phase == .live else { return }
        if let entity {
            output.updates.append(.changed(registry.device(entity, accountID: accountID)))
        } else {
            output.updates.append(.removed(SmartDeviceID(provider: .homeAssistant, accountID: accountID, nativeID: id)))
        }
    }

    // MARK: Frames

    private mutating func take(_ request: Request) -> Int {
        let id = nextID
        nextID += 1
        pending[id] = request
        return id
    }

    private mutating func command(_ request: Request, type: String, _ fields: [String: Any] = [:]) -> String {
        var object = fields
        object["id"] = take(request)
        object["type"] = type
        return Self.frame(object)
    }

    private static func frame(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static func entity(_ object: [String: Any]) -> HomeAssistantEntity? {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? HomeAssistantAPI.parseState(data)
    }

    /// `{"success": false, "error": {"code": "unauthorized"}}` reads as refused credentials; anything else as an
    /// answer Nova cannot use.
    private static func failure(_ message: [String: Any]) -> SmartHomeFailure {
        let code = (message["error"] as? [String: Any])?["code"] as? String
        return code == "unauthorized" ? .invalidCredentials : .invalidResponse
    }
}
