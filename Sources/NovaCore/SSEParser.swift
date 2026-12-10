import Foundation

/// One dispatched Server-Sent Event.
public struct SSEEvent: Equatable, Sendable {
    /// The `event:` field; `message` when the stream named none.
    public var type: String
    /// Every `data:` line of the event joined with newlines.
    public var data: String
    /// The last event ID the stream set (it carries over to later events, as the spec says).
    public var lastEventID: String?

    public init(type: String = "message", data: String, lastEventID: String? = nil) {
        self.type = type
        self.data = data
        self.lastEventID = lastEventID
    }
}

/// An incremental `text/event-stream` parser (WHATWG HTML, "Server-sent events"): feed bytes as they arrive in
/// chunks of any size, get the events completed so far. Lines end in CRLF, LF or CR (a CRLF split across chunks
/// counts once); comment lines (`:`) are skipped; a leading BOM is dropped. A line or event growing past
/// `maximumBytes` is discarded instead of growing without bound. Used by every provider with an SSE channel
/// (Hue, Nanoleaf, ESPHome); it knows nothing about their JSON. Feed bytes one at a time (`feed(_:)` with a
/// `UInt8`) while iterating `URLSession.AsyncBytes`, or in chunks.
public struct SSEParser: Sendable {
    public let maximumBytes: Int
    /// The `retry:` value in milliseconds, when the stream sent one.
    public private(set) var retry: Int?
    public private(set) var lastEventID: String?

    private var line: [UInt8] = []
    private var lineOverflow = false
    private var data: [UInt8] = []
    private var hasData = false
    private var eventOverflow = false
    private var eventType: String?
    private var afterCR = false
    private var atStart = true
    private var bomMatched = 0

    public init(maximumBytes: Int = 1_000_000) {
        self.maximumBytes = max(64, maximumBytes)
    }

    public mutating func feed(_ text: String) -> [SSEEvent] { feed(Array(text.utf8)) }

    public mutating func feed<Bytes: Sequence>(_ bytes: Bytes) -> [SSEEvent] where Bytes.Element == UInt8 {
        var events: [SSEEvent] = []
        for byte in bytes {
            if let event = feed(byte) { events.append(event) }
        }
        return events
    }

    /// Feeds one byte as it arrives from a stream; returns the event it completes, if any.
    public mutating func feed(_ byte: UInt8) -> SSEEvent? {
        if atStart {
            // A UTF-8 BOM (EF BB BF) may open the stream once.
            let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
            if byte == bom[bomMatched] {
                bomMatched += 1
                if bomMatched == bom.count { atStart = false }
                return nil
            }
            atStart = false
            if bomMatched > 0 { for partial in bom.prefix(bomMatched) { append(partial) } }
        }
        var events: [SSEEvent] = []
        switch byte {
        case 0x0A:
            if afterCR { afterCR = false; return nil }
            endLine(into: &events)
        case 0x0D:
            afterCR = true
            endLine(into: &events)
        default:
            afterCR = false
            append(byte)
        }
        return events.first
    }

    private mutating func append(_ byte: UInt8) {
        guard !lineOverflow else { return }
        if line.count >= maximumBytes {
            lineOverflow = true
            line.removeAll()
        } else {
            line.append(byte)
        }
    }

    private mutating func endLine(into events: inout [SSEEvent]) {
        defer { line.removeAll(keepingCapacity: true); lineOverflow = false }
        if lineOverflow {
            // The rest of this event cannot be trusted either.
            eventOverflow = true
            return
        }
        if line.isEmpty {
            dispatch(into: &events)
            return
        }
        if line.first == UInt8(ascii: ":") { return }
        let field: [UInt8], value: ArraySlice<UInt8>
        if let colon = line.firstIndex(of: UInt8(ascii: ":")) {
            field = Array(line[..<colon])
            var rest = line[(colon + 1)...]
            if rest.first == UInt8(ascii: " ") { rest = rest.dropFirst() }
            value = rest
        } else {
            field = line
            value = []
        }
        switch String(decoding: field, as: UTF8.self) {
        case "event":
            eventType = String(decoding: value, as: UTF8.self)
        case "data":
            guard !eventOverflow else { return }
            if data.count + value.count + 1 > maximumBytes {
                eventOverflow = true
                data.removeAll()
                return
            }
            if hasData { data.append(0x0A) }
            data.append(contentsOf: value)
            hasData = true
        case "id":
            if !value.contains(0) { lastEventID = String(decoding: value, as: UTF8.self) }
        case "retry":
            if !value.isEmpty, value.allSatisfy({ (0x30...0x39).contains($0) }), value.count <= 9 {
                retry = Int(String(decoding: value, as: UTF8.self))
            }
        default:
            break
        }
    }

    private mutating func dispatch(into events: inout [SSEEvent]) {
        defer {
            data.removeAll(keepingCapacity: true)
            hasData = false
            eventOverflow = false
            eventType = nil
        }
        guard hasData, !eventOverflow else { return }
        let type = eventType.flatMap { $0.isEmpty ? nil : $0 } ?? "message"
        events.append(SSEEvent(type: type, data: String(decoding: data, as: UTF8.self), lastEventID: lastEventID))
    }
}
