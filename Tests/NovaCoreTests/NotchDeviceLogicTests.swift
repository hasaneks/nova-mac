import XCTest
@testable import NovaCore

final class NotchDeviceLogicTests: XCTestCase {
    private func data1(code: Int, state: Int, repeating: Bool = false) -> Int {
        (code << 16) | (state << 8) | (repeating ? 1 : 0)
    }

    func testKeyUpFollowsItsKeyDown() throws {
        let down = try XCTUnwrap(MediaKeyEvent(subtype: 8, data1: data1(code: 0, state: 0x0A)))
        let up = try XCTUnwrap(MediaKeyEvent(subtype: 8, data1: data1(code: 0, state: 0x0B)))
        let muteUp = try XCTUnwrap(MediaKeyEvent(subtype: 8, data1: data1(code: 7, state: 0x0B)))
        var pairing = MediaKeyPairing()
        // Passed-through down: its up passes too.
        XCTAssertFalse(pairing.swallow(down) { false })
        XCTAssertFalse(pairing.swallow(up) { XCTFail("ups are not handled"); return true })
        // Handled down: its up is swallowed once, another key's up is not.
        XCTAssertTrue(pairing.swallow(down) { true })
        XCTAssertFalse(pairing.swallow(muteUp) { true })
        XCTAssertTrue(pairing.swallow(up) { false })
        XCTAssertFalse(pairing.swallow(up) { true })
    }

    func testMediaKeyDecodesSoundKeysOnly() {
        XCTAssertEqual(MediaKeyEvent(subtype: 8, data1: data1(code: 0, state: 0x0A))?.key, .volumeUp)
        XCTAssertEqual(MediaKeyEvent(subtype: 8, data1: data1(code: 1, state: 0x0A))?.key, .volumeDown)
        XCTAssertEqual(MediaKeyEvent(subtype: 8, data1: data1(code: 7, state: 0x0B))?.key, .mute)
        XCTAssertEqual(MediaKeyEvent(subtype: 8, data1: data1(code: 7, state: 0x0B))?.isDown, false)
        XCTAssertEqual(MediaKeyEvent(subtype: 8, data1: data1(code: 0, state: 0x0A, repeating: true))?.isRepeat, true)
        // Brightness (2, 3), keyboard backlight (21, 22) and play (16) pass through.
        for code in [2, 3, 16, 21, 22] { XCTAssertNil(MediaKeyEvent(subtype: 8, data1: data1(code: code, state: 0x0A))) }
        // Other subtypes (e.g. power key, 1) are not media keys.
        XCTAssertNil(MediaKeyEvent(subtype: 1, data1: data1(code: 0, state: 0x0A)))
        XCTAssertNil(MediaKeyEvent(subtype: 8, data1: data1(code: 0, state: 0x05)))
    }

    func testVolumeStepsSnapAndClamp() {
        XCTAssertEqual(VolumeStep.next(0.5, up: true, fine: false), 9.0 / 16)
        XCTAssertEqual(VolumeStep.next(0.5, up: false, fine: false), 7.0 / 16)
        XCTAssertEqual(VolumeStep.next(0.5, up: true, fine: true), 33.0 / 64)
        XCTAssertEqual(VolumeStep.next(0.53, up: true, fine: false), 9.0 / 16)
        XCTAssertEqual(VolumeStep.next(1, up: true, fine: false), 1)
        XCTAssertEqual(VolumeStep.next(0, up: false, fine: true), 0)
        XCTAssertEqual(VolumeStep.next(.nan, up: true, fine: false), 1.0 / 16)
    }

    func testMeetingLinkFindsKnownHttpsHostsOnly() {
        XCTAssertEqual(MeetingLink.find(in: [nil, "Join: https://us02web.zoom.us/j/123?pwd=x thanks"])?.host(), "us02web.zoom.us")
        XCTAssertEqual(MeetingLink.find(in: ["https://meet.google.com/abc-defg-hij"])?.absoluteString, "https://meet.google.com/abc-defg-hij")
        XCTAssertNotNil(MeetingLink.find(in: ["Teams <https://teams.microsoft.com/l/meetup-join/19%3a>"]))
        XCTAssertNil(MeetingLink.find(in: ["http://zoom.us/j/1"]))
        XCTAssertNil(MeetingLink.find(in: ["https://evilzoom.us/j/1", "https://example.com"]))
        XCTAssertNil(MeetingLink.find(in: []))
    }

    func testBatteryMomentsAreTransitionsOnly() {
        let base = BatteryReading(percent: 50, externalPower: false, lowPowerMode: false)
        XCTAssertEqual(BatteryMomentRules.moments(from: nil, to: base), [])
        XCTAssertEqual(BatteryMomentRules.moments(from: base, to: base), [])
        var plugged = base; plugged.externalPower = true
        XCTAssertEqual(BatteryMomentRules.moments(from: base, to: plugged), [.pluggedIn(percent: 50)])
        let almost = BatteryReading(percent: 99, externalPower: true, lowPowerMode: false)
        var full = almost; full.percent = 100
        XCTAssertEqual(BatteryMomentRules.moments(from: almost, to: full), [.full])
        XCTAssertEqual(BatteryMomentRules.moments(from: full, to: full), [])
        let low = BatteryReading(percent: 21, externalPower: false, lowPowerMode: false)
        var crossed = low; crossed.percent = 20
        XCTAssertEqual(BatteryMomentRules.moments(from: low, to: crossed), [.low(percent: 20)])
        var deep = low; deep.percent = 9
        XCTAssertEqual(BatteryMomentRules.moments(from: low, to: deep), [.low(percent: 10)])
        var charging = crossed; charging.externalPower = true
        XCTAssertEqual(BatteryMomentRules.moments(from: low, to: charging), [.pluggedIn(percent: 20)])
        var saver = base; saver.lowPowerMode = true
        XCTAssertEqual(BatteryMomentRules.moments(from: base, to: saver), [.lowPowerMode(enabled: true)])
    }

    func testMacWithoutBatteryOnlyReportsLowPowerMode() {
        let desktop = BatteryReading(percent: nil, externalPower: true, lowPowerMode: false)
        XCTAssertFalse(desktop.hasBattery)
        var saver = desktop; saver.lowPowerMode = true
        XCTAssertEqual(BatteryMomentRules.moments(from: desktop, to: saver), [.lowPowerMode(enabled: true)])
        let battery = BatteryReading(percent: 99, externalPower: false, lowPowerMode: false)
        XCTAssertEqual(BatteryMomentRules.moments(from: battery, to: desktop), [])
        XCTAssertEqual(BatteryMomentRules.moments(from: desktop, to: battery), [])
    }

    func testShelfListKeepsNewestUniqueAndCaps() {
        let existing = Array(1...30)
        let result = ShelfList.adding([31, 5], to: existing, key: { $0 })
        XCTAssertEqual(result.count, ShelfList.maximum)
        XCTAssertEqual(Array(result.prefix(3)), [31, 5, 1])
        XCTAssertFalse(result.contains(30))
        XCTAssertEqual(result.filter { $0 == 5 }.count, 1)
    }
}
