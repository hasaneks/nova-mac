import Foundation
import Testing
import NovaCore

@Test func sseParserDispatchesOnBlankLines() {
    var parser = SSEParser()
    let events = parser.feed("data: one\n\ndata: two\ndata: lines\n\n")
    #expect(events == [SSEEvent(data: "one"), SSEEvent(data: "two\nlines")])
}

@Test func sseParserHandlesEveryLineEnding() {
    var parser = SSEParser()
    #expect(parser.feed("data: a\r\n\r\ndata: b\r\rdata: c\n\n") == [SSEEvent(data: "a"), SSEEvent(data: "b"), SSEEvent(data: "c")])
}

@Test func sseParserJoinsChunksAnywhere() {
    let stream = "\u{FEFF}: hi\r\nid: 1634576695:0\r\nevent: update\r\ndata: [{\"type\":\"update\"}]\r\n\r\ndata: x\r\n\r\n"
    let bytes = Array(stream.utf8)
    var expected: [SSEEvent]?
    // Every split point, including inside the BOM and between CR and LF.
    for split in 0...bytes.count {
        var parser = SSEParser()
        let events = parser.feed(bytes[..<split]) + parser.feed(bytes[split...])
        if expected == nil { expected = events }
        #expect(events == expected, "split at \(split)")
    }
    #expect(expected == [SSEEvent(type: "update", data: "[{\"type\":\"update\"}]", lastEventID: "1634576695:0"),
                         SSEEvent(data: "x", lastEventID: "1634576695:0")])
    // Byte by byte too.
    var parser = SSEParser()
    var events: [SSEEvent] = []
    for byte in bytes { events += parser.feed([byte]) }
    #expect(events == expected)
}

@Test func sseParserFollowsFieldRules() {
    var parser = SSEParser()
    // Comments are skipped, one leading space is removed, no colon means an empty value, unknown fields are ignored.
    let events = parser.feed(": keepalive\ndata:no space\ndata:  two spaces\ndata\nfoo: bar\n\n")
    #expect(events == [SSEEvent(data: "no space\n two spaces\n")])
    // An event with no data is not dispatched, and its type does not leak into the next.
    #expect(parser.feed("event: ping\n\ndata: next\n\n") == [SSEEvent(data: "next")])
    #expect(parser.feed("retry: 2500\n\n").isEmpty)
    #expect(parser.retry == 2500)
    _ = parser.feed("retry: soon\n\n")
    #expect(parser.retry == 2500)
    // An empty data line still dispatches an (empty) event.
    #expect(parser.feed("data:\n\n") == [SSEEvent(data: "")])
    // An incomplete event waits for its blank line.
    #expect(parser.feed("data: half").isEmpty)
    #expect(parser.feed("\n\n") == [SSEEvent(data: "half")])
}

@Test func sseParserCapsOversizedEvents() {
    var parser = SSEParser(maximumBytes: 64)
    let long = String(repeating: "x", count: 200)
    #expect(parser.feed("data: \(long)\n\n").isEmpty)
    #expect(parser.feed("data: a\ndata: \(String(repeating: "y", count: 70))\n\n").isEmpty)
    // The parser recovers for the next event.
    #expect(parser.feed("data: ok\n\n") == [SSEEvent(data: "ok")])
}
