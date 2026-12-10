import Foundation

// What the notch tab and the desktop widget decide about favorites from several providers at once: when a tile
// carries its provider's glyph, which tiles are stale because their connection failed, and how the rooms style
// groups and lays out rows. No view code; surfaces draw what these return.

/// One connection's last read as surfaces see it.
public struct SmartAccountHealth: Hashable, Sendable {
    public var key: SmartHomeAccountKey
    /// A read succeeded since the address or secret last changed.
    public var loaded: Bool
    /// The last read failed (or the Keychain was locked at it).
    public var failed: Bool

    public init(key: SmartHomeAccountKey, loaded: Bool, failed: Bool) {
        self.key = key
        self.loaded = loaded
        self.failed = failed
    }
}

/// Favorites in one room, in favorite order; `room` nil for devices whose provider reports none.
public struct SmartRoomGroup: Hashable, Sendable {
    public var room: String?
    public var devices: [SmartDevice]

    public init(room: String?, devices: [SmartDevice]) {
        self.room = room
        self.devices = devices
    }
}

/// One line of the rooms style.
public enum SmartRoomLine: Hashable, Sendable {
    /// A room name; nil for the devices without a room.
    case header(String?)
    case device(SmartDeviceID)
    /// The last line when not everything fits: how many devices are left out.
    case overflow(Int)
}

public enum SmartHomeSurface {
    /// A tile shows its provider's glyph only when the shown favorites come from more than one provider, and
    /// never in private mode.
    public static func showsProviderGlyph(_ devices: [SmartDevice], isPrivate: Bool) -> Bool {
        guard !isPrivate, let first = devices.first?.id.provider else { return false }
        return devices.contains { $0.id.provider != first }
    }

    /// Connections whose shown tiles get a small stale badge: failed ones, while another shown connection is still
    /// live. When every shown connection failed, one notice above the tiles says so instead.
    public static func staleAccounts(shown devices: [SmartDevice], health: [SmartAccountHealth]) -> Set<SmartHomeAccountKey> {
        let failed = Set(health.filter(\.failed).map(\.key))
        let shown = Set(devices.map(\.id.account))
        let stale = shown.intersection(failed)
        return stale.count < shown.count ? stale : []
    }

    /// Every connection failed and none has anything to show: the one case for a full error card.
    public static func allFailed(_ health: [SmartAccountHealth]) -> Bool {
        !health.isEmpty && health.allSatisfy { $0.failed && !$0.loaded }
    }

    /// Rooms in the order their first favorite appears, devices in favorite order within each. Room names match
    /// ignoring case and surrounding spaces (two providers may spell "Salon" alike); the first spelling is shown.
    /// Devices without a room come last.
    public static func rooms(_ devices: [SmartDevice]) -> [SmartRoomGroup] {
        var groups: [SmartRoomGroup] = []
        var index: [String: Int] = [:]
        var unassigned: [SmartDevice] = []
        for device in devices {
            let name = device.room?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty else { unassigned.append(device); continue }
            let key = name.lowercased()
            if let position = index[key] {
                groups[position].devices.append(device)
            } else {
                index[key] = groups.count
                groups.append(SmartRoomGroup(room: name, devices: [device]))
            }
        }
        if !unassigned.isEmpty { groups.append(SmartRoomGroup(room: nil, devices: unassigned)) }
        return groups
    }

    /// Room headers are left out when there is nothing to tell apart: one group without a room.
    public static func showsRoomHeaders(_ groups: [SmartRoomGroup]) -> Bool {
        !(groups.count == 1 && groups[0].room == nil)
    }

    /// Lines of the rooms style in `columns` columns of `height` points: a header before each room's first row
    /// in a column (repeated when a room continues in the next column), never a header without a row under it.
    /// When not everything fits, the last line of the last column is an overflow count.
    public static func roomLayout(_ groups: [SmartRoomGroup], height: Double, headerHeight: Double, rowHeight: Double,
                                  columns: Int) -> [[SmartRoomLine]] {
        let headers = showsRoomHeaders(groups)
        let total = groups.reduce(0) { $0 + $1.devices.count }
        guard total > 0, columns > 0, rowHeight > 0 else { return [] }
        var result: [[SmartRoomLine]] = []
        var current: [SmartRoomLine] = []
        var used = 0.0
        var placed = 0

        func overflow() -> [[SmartRoomLine]] {
            // Room for one row is always kept in the last column, so the count fits.
            current.append(.overflow(total - placed))
            result.append(current)
            return result
        }

        for group in groups {
            var headed = false
            for device in group.devices {
                while true {
                    let header = headers && !headed ? headerHeight : 0
                    let need = header + rowHeight
                    let last = result.count == columns - 1
                    let isFinal = placed == total - 1
                    // In the last column a row goes in only if a row is still left for the overflow count after it.
                    let fits = used + need <= height + 0.5 && (!last || isFinal || used + need + rowHeight <= height + 0.5)
                    if fits {
                        if header > 0 { current.append(.header(group.room)); headed = true }
                        current.append(.device(device.id))
                        used += need
                        placed += 1
                        break
                    }
                    if last { return used + rowHeight <= height + 0.5 || !current.isEmpty ? overflow() : result }
                    result.append(current)
                    current = []
                    used = 0
                    headed = false
                }
            }
        }
        result.append(current)
        return result
    }
}
