import Foundation

// CLIP v2 resources as one lenient shape (full reads and event patches alike), the bridge's resources kept by ID,
// event merging, and the mapping to `SmartDevice`s: lights (plugs among them) and scenes.

public struct HueReference: Hashable, Codable, Sendable {
    public var rid: String
    public var rtype: String
    public init(rid: String, rtype: String) { self.rid = rid.lowercased(); self.rtype = rtype }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(rid: try values.decode(String.self, forKey: .rid), rtype: try values.decode(String.self, forKey: .rtype))
    }

    private enum CodingKeys: String, CodingKey { case rid, rtype }
}

/// One CLIP v2 resource or a patch of one: every field but `id` and `type` is optional. Fields Nova does not use
/// are ignored; a field of the wrong shape reads as missing.
public struct HueResource: Hashable, Sendable, Decodable {
    public struct ColorTemperature: Hashable, Sendable {
        public var mirek: Int?
        /// Whether `mirek` is the light's current setting (false while it shows an xy color).
        public var mirekValid: Bool?
        public var minimum: Int?
        public var maximum: Int?
        /// The patch named `mirek`, even as null.
        var hasMirek = false

        public init(mirek: Int? = nil, mirekValid: Bool? = nil, minimum: Int? = nil, maximum: Int? = nil) {
            self.mirek = mirek
            self.mirekValid = mirekValid
            self.minimum = minimum
            self.maximum = maximum
            hasMirek = mirek != nil
        }
    }

    public struct Color: Hashable, Sendable {
        public var xy: HueXY?
        public var gamut: HueGamut?
        public init(xy: HueXY? = nil, gamut: HueGamut? = nil) { self.xy = xy; self.gamut = gamut }
    }

    public var id: String
    public var type: String
    public var name: String?
    /// `metadata.archetype` (a light's `plug`, a room's `living_room`).
    public var archetype: String?
    /// A device's `product_data.product_archetype`.
    public var productArchetype: String?
    public var owner: HueReference?
    public var on: Bool?
    /// Light brightness 0–100.
    public var brightness: Double?
    public var colorTemperature: ColorTemperature?
    public var color: Color?
    public var children: [HueReference]?
    public var services: [HueReference]?
    /// A scene's room or zone.
    public var group: HueReference?
    /// `zigbee_connectivity.status` (`connected`, `connectivity_issue`…) or a scene's `status.active`.
    public var status: String?
    /// The `bridge` resource's ID.
    public var bridgeID: String?

    public init(id: String, type: String, name: String? = nil, archetype: String? = nil, productArchetype: String? = nil,
                owner: HueReference? = nil, on: Bool? = nil, brightness: Double? = nil, colorTemperature: ColorTemperature? = nil,
                color: Color? = nil, children: [HueReference]? = nil, services: [HueReference]? = nil,
                group: HueReference? = nil, status: String? = nil, bridgeID: String? = nil) {
        self.id = id.lowercased()
        self.type = type
        self.name = name
        self.archetype = archetype
        self.productArchetype = productArchetype
        self.owner = owner
        self.on = on
        self.brightness = brightness
        self.colorTemperature = colorTemperature
        self.color = color
        self.children = children
        self.services = services
        self.group = group
        self.status = status
        self.bridgeID = bridgeID
    }

    private enum Keys: String, CodingKey {
        case id, type, metadata, product_data, owner, on, dimming, color_temperature, color, children, services, group,
             status, bridge_id, name, archetype, product_archetype, brightness, mirek, mirek_valid, mirek_schema,
             mirek_minimum, mirek_maximum, xy, x, y, gamut, gamut_type, red, green, blue, active
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        let id = try values.decode(String.self, forKey: .id), type = try values.decode(String.self, forKey: .type)
        guard HueAPI.isValidResourceID(id), !type.isEmpty, type.count <= 64 else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: values, debugDescription: "Not a resource")
        }
        func nested(_ key: Keys) -> KeyedDecodingContainer<Keys>? { try? values.nestedContainer(keyedBy: Keys.self, forKey: key) }
        func string(_ container: KeyedDecodingContainer<Keys>?, _ key: Keys) -> String? {
            (try? container?.decodeIfPresent(String.self, forKey: key)).flatMap { $0 }
        }
        func number(_ container: KeyedDecodingContainer<Keys>?, _ key: Keys) -> Double? {
            (try? container?.decodeIfPresent(Double.self, forKey: key)).flatMap { $0 }.flatMap { $0.isFinite ? $0 : nil }
        }
        func xy(_ container: KeyedDecodingContainer<Keys>?) -> HueXY? {
            guard let x = number(container, .x), let y = number(container, .y) else { return nil }
            return HueXY(x: x, y: y)
        }
        func references(_ key: Keys) -> [HueReference]? {
            (try? values.decodeIfPresent([Lenient<HueReference>].self, forKey: key)).flatMap { $0 }?.compactMap(\.value)
        }

        let metadata = nested(.metadata)
        var colorTemperature: ColorTemperature?
        if let ct = nested(.color_temperature) {
            let schema = (try? ct.nestedContainer(keyedBy: Keys.self, forKey: .mirek_schema))
            var value = ColorTemperature(mirek: number(ct, .mirek).map { Int($0.rounded()) },
                                         mirekValid: (try? ct.decodeIfPresent(Bool.self, forKey: .mirek_valid)).flatMap { $0 },
                                         minimum: number(schema, .mirek_minimum).map { Int($0.rounded()) },
                                         maximum: number(schema, .mirek_maximum).map { Int($0.rounded()) })
            value.hasMirek = ct.contains(.mirek)
            colorTemperature = value
        }
        var color: Color?
        if let c = nested(.color) {
            let gamutValues = try? c.nestedContainer(keyedBy: Keys.self, forKey: .gamut)
            var gamut: HueGamut?
            if let red = xy(try? gamutValues?.nestedContainer(keyedBy: Keys.self, forKey: .red)),
               let green = xy(try? gamutValues?.nestedContainer(keyedBy: Keys.self, forKey: .green)),
               let blue = xy(try? gamutValues?.nestedContainer(keyedBy: Keys.self, forKey: .blue)) {
                gamut = HueGamut(red: red, green: green, blue: blue)
            }
            color = Color(xy: xy(try? c.nestedContainer(keyedBy: Keys.self, forKey: .xy)),
                          gamut: gamut ?? HueGamut.named(string(c, .gamut_type)))
        }
        let status = string(values, .status) ?? string(nested(.status), .active)

        self.init(id: id, type: type,
                  name: string(metadata, .name),
                  archetype: string(metadata, .archetype),
                  productArchetype: string(nested(.product_data), .product_archetype),
                  owner: (try? values.decodeIfPresent(HueReference.self, forKey: .owner)).flatMap { $0 },
                  on: (try? nested(.on)?.decodeIfPresent(Bool.self, forKey: .on)).flatMap { $0 },
                  brightness: number(nested(.dimming), .brightness),
                  colorTemperature: colorTemperature, color: color,
                  children: references(.children), services: references(.services),
                  group: (try? values.decodeIfPresent(HueReference.self, forKey: .group)).flatMap { $0 },
                  status: status,
                  bridgeID: string(values, .bridge_id))
    }

    /// This resource with the fields `patch` carries (an event's partial resource) put over it.
    public func merged(with patch: HueResource) -> HueResource {
        var copy = self
        if let name = patch.name { copy.name = name }
        if let archetype = patch.archetype { copy.archetype = archetype }
        if let product = patch.productArchetype { copy.productArchetype = product }
        if let owner = patch.owner { copy.owner = owner }
        if let on = patch.on { copy.on = on }
        if let brightness = patch.brightness { copy.brightness = brightness }
        if let ct = patch.colorTemperature {
            var merged = copy.colorTemperature ?? ColorTemperature()
            if ct.hasMirek { merged.mirek = ct.mirek; merged.hasMirek = true }
            if let valid = ct.mirekValid { merged.mirekValid = valid }
            if let minimum = ct.minimum { merged.minimum = minimum }
            if let maximum = ct.maximum { merged.maximum = maximum }
            copy.colorTemperature = merged
        }
        if let color = patch.color {
            var merged = copy.color ?? Color()
            if let xy = color.xy {
                merged.xy = xy
                // A new xy means the light shows a color now, unless the same patch says otherwise.
                if patch.colorTemperature?.mirekValid == nil, var ct = copy.colorTemperature {
                    ct.mirekValid = false
                    copy.colorTemperature = ct
                }
            }
            if let gamut = color.gamut { merged.gamut = gamut }
            copy.color = merged
        }
        if let children = patch.children { copy.children = children }
        if let services = patch.services { copy.services = services }
        if let group = patch.group { copy.group = group }
        if let status = patch.status { copy.status = status }
        if let bridgeID = patch.bridgeID { copy.bridgeID = bridgeID }
        return copy
    }
}

/// One entry of an event stream message.
public struct HueEvent: Equatable, Sendable, Decodable {
    public enum Kind: String, Sendable { case add, update, delete }

    public var kind: Kind
    public var resources: [HueResource]

    public init(kind: Kind, resources: [HueResource]) {
        self.kind = kind
        self.resources = resources
    }

    private enum CodingKeys: String, CodingKey { case type, data }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let kind = Kind(rawValue: try values.decode(String.self, forKey: .type)) else {
            throw DecodingError.dataCorruptedError(forKey: .type, in: values, debugDescription: "Unknown event type")
        }
        self.kind = kind
        resources = ((try? values.decodeIfPresent([Lenient<HueResource>].self, forKey: .data)).flatMap { $0} ?? []).compactMap(\.value)
    }

    /// The events in one SSE `data` payload (a JSON array); unknown or broken entries are skipped.
    public static func parse(_ payload: String) -> [HueEvent] {
        guard let data = payload.data(using: .utf8),
              let list = try? JSONDecoder().decode([Lenient<HueEvent>].self, from: data) else { return [] }
        return list.compactMap(\.value)
    }
}

/// What an event changed among the devices Nova shows.
public struct HueChange: Equatable, Sendable {
    /// Light and scene IDs whose device should be sent again.
    public var changed: Set<String> = []
    /// Light and scene IDs that are gone.
    public var removed: Set<String> = []
    public init(changed: Set<String> = [], removed: Set<String> = []) { self.changed = changed; self.removed = removed }
}

/// A bridge's resources by ID, built from a full read and kept current by events.
public struct HueResources: Sendable, Equatable {
    public private(set) var byID: [String: HueResource] = [:]

    public init(_ resources: [HueResource] = []) {
        for resource in resources { byID[resource.id] = resource }
    }

    public subscript(id: String) -> HueResource? { byID[id.lowercased()] }

    private func all(_ type: String) -> [HueResource] { byID.values.filter { $0.type == type } }

    /// Lights and scenes: the IDs that become devices.
    public var deviceIDs: Set<String> { Set(byID.values.filter { $0.type == "light" || $0.type == "scene" }.map(\.id)) }

    // MARK: Events

    public mutating func apply(_ events: [HueEvent]) -> HueChange {
        var change = HueChange()
        for event in events {
            for patch in event.resources {
                let previous = byID[patch.id]
                switch event.kind {
                case .delete:
                    byID[patch.id] = nil
                    if patch.type == "light" || patch.type == "scene" {
                        change.removed.insert(patch.id)
                        change.changed.remove(patch.id)
                    } else if previous != nil {
                        change.changed.formUnion(affected(by: previous ?? patch))
                    }
                case .add, .update:
                    if let previous {
                        byID[patch.id] = previous.merged(with: patch)
                    } else if event.kind == .add || patch.type != "light" && patch.type != "scene" {
                        // An update for something not read yet only counts once it is a whole resource (add).
                        byID[patch.id] = patch
                    } else {
                        continue
                    }
                    change.changed.formUnion(affected(by: byID[patch.id] ?? patch))
                    change.removed.remove(patch.id)
                }
            }
        }
        change.changed = change.changed.filter { byID[$0] != nil }
        return change
    }

    /// The light and scene IDs whose shown device depends on `resource`.
    private func affected(by resource: HueResource) -> Set<String> {
        switch resource.type {
        case "light", "scene": return [resource.id]
        case "zigbee_connectivity":
            guard let device = resource.owner?.rid else { return [] }
            return Set(all("light").filter { $0.owner?.rid == device }.map(\.id))
        case "device":
            return Set(all("light").filter { $0.owner?.rid == resource.id }.map(\.id))
        case "room", "zone":
            // Rare; names and memberships can move many lights and scenes.
            return deviceIDs
        default: return []
        }
    }

    // MARK: Devices

    /// Every light (plugs included) and scene of the bridge `accountID`, by room then name.
    public func devices(accountID: String) -> [SmartDevice] {
        deviceIDs.compactMap { device(id: $0, accountID: accountID) }
            .sorted { ($0.kind == .scene ? 1 : 0, $0.room ?? "\u{10FFFF}", $0.name, $0.id.nativeID)
                < ($1.kind == .scene ? 1 : 0, $1.room ?? "\u{10FFFF}", $1.name, $1.id.nativeID) }
    }

    /// The device for a light or scene ID; nil for anything else.
    public func device(id: String, accountID: String) -> SmartDevice? {
        guard let resource = self[id] else { return nil }
        let deviceID = SmartDeviceID(provider: .hue, accountID: accountID, nativeID: resource.id)
        switch resource.type {
        case "light": return light(resource, id: deviceID)
        case "scene":
            let group = resource.group.flatMap { self[$0.rid] }
            return SmartDevice(id: deviceID, name: resource.name ?? "", room: group?.name, kind: .scene, capabilities: .activate,
                               state: SmartDeviceState(rawState: resource.status))
        default: return nil
        }
    }

    private func light(_ resource: HueResource, id: SmartDeviceID) -> SmartDevice {
        let owner = resource.owner.flatMap { self[$0.rid] }
        let isPlug = resource.archetype == "plug" || owner?.productArchetype == "plug"
        var capabilities: SmartCapabilities = .power
        let isOn = resource.on ?? false
        var state = SmartDeviceState(reachable: reachable(device: owner?.id), isOn: resource.on)
        if !isPlug {
            if let brightness = resource.brightness {
                capabilities.insert(.brightness)
                if isOn { state.brightness = min(100, max(1, Int(brightness.rounded()))) }
            }
            let ct = resource.colorTemperature
            if let ct {
                capabilities.insert(.colorTemperature)
                let kelvinMin = ct.maximum.flatMap(HueColor.kelvin(mirek:)), kelvinMax = ct.minimum.flatMap(HueColor.kelvin(mirek:))
                state.kelvinMin = kelvinMin.map { min(SmartAction.kelvinRange.upperBound, max(SmartAction.kelvinRange.lowerBound, $0)) }
                state.kelvinMax = kelvinMax.map { min(SmartAction.kelvinRange.upperBound, max(SmartAction.kelvinRange.lowerBound, $0)) }
                if ct.mirekValid != false, let mirek = ct.mirek, let kelvin = HueColor.kelvin(mirek: mirek) {
                    state.kelvin = min(SmartAction.kelvinRange.upperBound, max(SmartAction.kelvinRange.lowerBound, kelvin))
                }
            }
            if let color = resource.color {
                capabilities.insert(.color)
                state.hs = color.xy.flatMap { HueColor.hs($0, gamut: color.gamut) }
            }
            if state.kelvin != nil, ct?.mirekValid != false {
                state.colorMode = .temperature
            } else if state.hs != nil {
                state.colorMode = .color
            }
        }
        return SmartDevice(id: id, name: resource.name ?? owner?.name ?? "", room: room(of: resource, device: owner),
                           kind: isPlug ? .plug : .light, capabilities: capabilities, state: state)
    }

    /// The device's zigbee link; unknown counts as reachable.
    private func reachable(device: String?) -> Bool {
        guard let device, let link = all("zigbee_connectivity").first(where: { $0.owner?.rid == device }),
              let status = link.status else { return true }
        return status == "connected"
    }

    /// The room holding the light's device, else a zone holding the light.
    private func room(of light: HueResource, device: HueResource?) -> String? {
        if let device, let room = all("room").sorted(by: { $0.id < $1.id })
            .first(where: { $0.children?.contains { $0.rid == device.id } == true }) {
            return room.name
        }
        return all("zone").sorted(by: { $0.id < $1.id })
            .first { $0.children?.contains { $0.rid == light.id } == true }?.name
    }
}
