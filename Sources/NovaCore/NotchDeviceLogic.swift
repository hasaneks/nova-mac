import Foundation

/// A hardware media key from an `NX_SYSDEFINED` event (subtype 8, aux control buttons).
/// Only the three sound keys are decoded; brightness, keyboard backlight and playback keys stay with macOS.
public struct MediaKeyEvent: Equatable, Sendable {
    public enum Key: Hashable, Sendable { case volumeUp, volumeDown, mute }
    public static let auxControlSubtype = 8
    public let key: Key
    public let isDown: Bool
    public let isRepeat: Bool

    public init?(subtype: Int, data1: Int) {
        guard subtype == Self.auxControlSubtype else { return nil }
        let code = (data1 & 0xFFFF_0000) >> 16
        let flags = data1 & 0xFFFF
        let state = (flags & 0xFF00) >> 8
        switch code {
        case 0: key = .volumeUp      // NX_KEYTYPE_SOUND_UP
        case 1: key = .volumeDown    // NX_KEYTYPE_SOUND_DOWN
        case 7: key = .mute          // NX_KEYTYPE_MUTE
        default: return nil
        }
        switch state {
        case 0x0A: isDown = true
        case 0x0B: isDown = false
        default: return nil
        }
        isRepeat = flags & 0x1 == 1
    }
}

/// Keeps each sound key's down and up together: an up is swallowed only when its down was handled, so a
/// key-down the system received never loses its key-up (and the reverse).
public struct MediaKeyPairing: Sendable, Equatable {
    private var handledDowns: Set<MediaKeyEvent.Key> = []
    public init() {}

    /// True swallows the event. `handleDown` runs for key-downs only and says whether Nova took the key.
    public mutating func swallow(_ event: MediaKeyEvent, handleDown: () -> Bool) -> Bool {
        guard event.isDown else { return handledDowns.remove(event.key) != nil }
        let handled = handleDown()
        if handled { handledDowns.insert(event.key) } else { handledDowns.remove(event.key) }
        return handled
    }
}

/// Volume steps like the system HUD: 16 per range, 64 with Option+Shift.
public enum VolumeStep {
    public static let coarse = 16.0
    public static let fine = 64.0

    public static func next(_ value: Double, up: Bool, fine: Bool) -> Double {
        let steps = fine ? Self.fine : Self.coarse
        let current = value.isFinite ? min(1, max(0, value)) : 0
        let index = (current * steps).rounded() + (up ? 1 : -1)
        return min(1, max(0, index / steps))
    }
}

/// Finds a video meeting link in an event's URL, location or notes. Only https links on known hosts.
public enum MeetingLink {
    public static let hosts = ["zoom.us", "zoomgov.com", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                               "webex.com", "facetime.apple.com", "whereby.com", "meet.jit.si", "chime.aws"]

    public static func isMeeting(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host()?.lowercased() else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    public static func find(in texts: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap({ $0 }) where !text.isEmpty {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, options: [], range: range) {
                if let url = match.url, isMeeting(url) { return url }
            }
        }
        return nil
    }
}

/// Internal battery reading used to decide notch battery moments. `percent` is nil on a Mac
/// without an internal battery; such a reading only carries Low Power Mode.
public struct BatteryReading: Equatable, Sendable {
    public var percent: Int?
    public var externalPower: Bool
    public var lowPowerMode: Bool
    public var hasBattery: Bool { percent != nil }
    public init(percent: Int?, externalPower: Bool, lowPowerMode: Bool) {
        self.percent = percent; self.externalPower = externalPower; self.lowPowerMode = lowPowerMode
    }
}

public enum BatteryMoment: Equatable, Sendable {
    case pluggedIn(percent: Int)
    case full
    case low(percent: Int)
    case lowPowerMode(enabled: Bool)
}

/// Transitions only: nothing on the first reading, so launch never shows a stale moment.
public enum BatteryMomentRules {
    public static let lowThresholds = [20, 10]

    public static func moments(from old: BatteryReading?, to new: BatteryReading) -> [BatteryMoment] {
        guard let old else { return [] }
        var result: [BatteryMoment] = []
        if let oldPercent = old.percent, let newPercent = new.percent {
            if !old.externalPower && new.externalPower { result.append(.pluggedIn(percent: newPercent)) }
            if new.externalPower && oldPercent < 100 && newPercent >= 100 { result.append(.full) }
            if !new.externalPower {
                // The lowest threshold crossed wins when a sleep skips several.
                if let crossed = lowThresholds.filter({ oldPercent > $0 && newPercent <= $0 }).min() {
                    result.append(.low(percent: crossed))
                }
            }
        }
        if old.lowPowerMode != new.lowPowerMode { result.append(.lowPowerMode(enabled: new.lowPowerMode)) }
        return result
    }
}

/// Shelf order and size: newest first, duplicates collapse, at most `maximum` items.
public enum ShelfList {
    public static let maximum = 30

    public static func adding<Item, Key: Hashable>(_ new: [Item], to items: [Item], key: (Item) -> Key) -> [Item] {
        var seen = Set<Key>()
        let merged = (new + items).filter { seen.insert(key($0)).inserted }
        return Array(merged.prefix(maximum))
    }
}

/// The Sound tab's device list: every output in its order, a Bluetooth output paired with the connected
/// Bluetooth device of the same name (for battery and disconnect), then Bluetooth audio devices that are
/// not an output now. Non-audio Bluetooth devices (mice, keyboards) never appear.
public enum SoundDeviceList {
    public struct Output: Equatable, Sendable {
        public let id: String, name: String, bluetooth: Bool
        public init(id: String, name: String, bluetooth: Bool) { self.id = id; self.name = name; self.bluetooth = bluetooth }
    }
    public struct Peripheral: Equatable, Sendable {
        public let id: String, name: String, connected: Bool, audio: Bool
        public init(id: String, name: String, connected: Bool, audio: Bool) {
            self.id = id; self.name = name; self.connected = connected; self.audio = audio
        }
    }
    public enum Entry: Equatable, Sendable {
        case output(id: String, peripheral: String?)
        case bluetooth(id: String)
    }

    public static func entries(outputs: [Output], peripherals: [Peripheral]) -> [Entry] {
        let audio = peripherals.filter(\.audio)
        func match(_ output: Output) -> Peripheral? {
            guard output.bluetooth else { return nil }
            let connected = audio.filter(\.connected)
            // A Bluetooth output's Core Audio UID carries the device address; a renamed device still pairs.
            let uid = normalized(output.id)
            if let byAddress = connected.first(where: { address($0.id).map(uid.contains) == true }) { return byAddress }
            return connected.first { $0.name.caseInsensitiveCompare(output.name) == .orderedSame }
        }
        let listed = outputs.map { Entry.output(id: $0.id, peripheral: match($0)?.id) }
        let matched = Set(outputs.compactMap { match($0)?.id })
        return listed + audio.filter { !matched.contains($0.id) }.map { Entry.bluetooth(id: $0.id) }
    }

    /// Lowercased, without the separators addresses and UIDs use ("AC-1F:74_aa bb" -> "ac1f74aabb").
    static func normalized(_ text: String) -> String {
        String(text.lowercased().filter { !"-:_. ".contains($0) })
    }

    /// The 12 hex digits of a Bluetooth address in any common spelling; nil for anything else.
    static func address(_ text: String) -> String? {
        let digits = normalized(text)
        guard digits.count == 12, digits.allSatisfy(\.isHexDigit) else { return nil }
        return digits
    }
}

/// The Sound tab's app rows: the first `collapsed` apps, "+N" for the rest, all of them once unfolded.
public enum SoundAppList {
    public static let collapsed = 4

    public static func visibleCount(total: Int, expanded: Bool) -> Int { expanded ? total : min(total, collapsed) }
    public static func hiddenCount(total: Int) -> Int { max(0, total - collapsed) }

    /// Fixed-height rows, so the list height depends only on the row count and the open EQ strip.
    public static func height(rows: Int, equalizer: Bool, rowHeight: Double, spacing: Double, equalizerHeight: Double) -> Double {
        guard rows > 0 else { return 0 }
        return Double(rows) * rowHeight + Double(rows - 1) * spacing + (equalizer ? equalizerHeight + spacing : 0)
    }
}
