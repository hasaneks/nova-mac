import XCTest
@testable import NovaCore

final class SoundTabListTests: XCTestCase {
    func testBluetoothOutputCarriesItsConnectedDeviceAndOthersFollow() {
        let outputs = [
            SoundDeviceList.Output(id: "builtin", name: "MacBook Pro Speakers", bluetooth: false),
            SoundDeviceList.Output(id: "airpods", name: "AirPods Pro", bluetooth: true),
        ]
        let peripherals = [
            SoundDeviceList.Peripheral(id: "bt-mouse", name: "Magic Mouse", connected: true, audio: false),
            SoundDeviceList.Peripheral(id: "bt-pill", name: "Beats Pill", connected: false, audio: true),
            SoundDeviceList.Peripheral(id: "bt-airpods", name: "airpods pro", connected: true, audio: true),
        ]
        XCTAssertEqual(SoundDeviceList.entries(outputs: outputs, peripherals: peripherals), [
            .output(id: "builtin", peripheral: nil),
            .output(id: "airpods", peripheral: "bt-airpods"),
            .bluetooth(id: "bt-pill"),
        ])
    }

    func testSameNameOnAWiredOutputOrADisconnectedDeviceDoesNotPair() {
        let outputs = [SoundDeviceList.Output(id: "usb", name: "Headset", bluetooth: false)]
        let peripherals = [SoundDeviceList.Peripheral(id: "bt", name: "Headset", connected: false, audio: true)]
        XCTAssertEqual(SoundDeviceList.entries(outputs: outputs, peripherals: peripherals),
                       [.output(id: "usb", peripheral: nil), .bluetooth(id: "bt")])
    }

    func testRenamedBluetoothOutputPairsByAddressInItsUID() {
        // Core Audio names the output "Hasan's Headphones"; IOBluetooth still reports the old name.
        let outputs = [SoundDeviceList.Output(id: "AC-1F-74-AA-BB-CC:output", name: "Hasan's Headphones", bluetooth: true)]
        let peripherals = [
            SoundDeviceList.Peripheral(id: "ac-1f-74-aa-bb-cc", name: "WH-1000XM5", connected: true, audio: true),
            SoundDeviceList.Peripheral(id: "11-22-33-44-55-66", name: "Beats Pill", connected: true, audio: true),
        ]
        XCTAssertEqual(SoundDeviceList.entries(outputs: outputs, peripherals: peripherals),
                       [.output(id: "AC-1F-74-AA-BB-CC:output", peripheral: "ac-1f-74-aa-bb-cc"), .bluetooth(id: "11-22-33-44-55-66")])
    }

    func testAddressMatchIgnoresCaseAndSeparatorsAndBeatsAnotherDeviceWithTheSameName() {
        let outputs = [SoundDeviceList.Output(id: "ac1f74aabbcc", name: "Headset", bluetooth: true)]
        let peripherals = [
            SoundDeviceList.Peripheral(id: "00-00-00-00-00-01", name: "Headset", connected: true, audio: true),
            SoundDeviceList.Peripheral(id: "AC:1F:74:AA:BB:CC", name: "Other", connected: true, audio: true),
        ]
        XCTAssertEqual(SoundDeviceList.entries(outputs: outputs, peripherals: peripherals),
                       [.output(id: "ac1f74aabbcc", peripheral: "AC:1F:74:AA:BB:CC"), .bluetooth(id: "00-00-00-00-00-01")])
    }

    func testAddressInAWiredOrDisconnectedUIDDoesNotPair() {
        let outputs = [SoundDeviceList.Output(id: "AC-1F-74-AA-BB-CC:output", name: "Speaker", bluetooth: false),
                       SoundDeviceList.Output(id: "11-22-33-44-55-66:output", name: "Phones", bluetooth: true)]
        let peripherals = [
            SoundDeviceList.Peripheral(id: "ac-1f-74-aa-bb-cc", name: "Speaker", connected: true, audio: true),
            SoundDeviceList.Peripheral(id: "11-22-33-44-55-66", name: "Phones", connected: false, audio: true),
        ]
        XCTAssertEqual(SoundDeviceList.entries(outputs: outputs, peripherals: peripherals), [
            .output(id: "AC-1F-74-AA-BB-CC:output", peripheral: nil), .output(id: "11-22-33-44-55-66:output", peripheral: nil),
            .bluetooth(id: "ac-1f-74-aa-bb-cc"), .bluetooth(id: "11-22-33-44-55-66"),
        ])
        XCTAssertNil(SoundDeviceList.address("builtin"))
        XCTAssertEqual(SoundDeviceList.address("AC_1F.74 aa:bb-cc"), "ac1f74aabbcc")
    }

    func testAppListFoldsAfterFourAndCountsTheRest() {
        XCTAssertEqual(SoundAppList.visibleCount(total: 1, expanded: false), 1)
        XCTAssertEqual(SoundAppList.visibleCount(total: 6, expanded: false), 4)
        XCTAssertEqual(SoundAppList.visibleCount(total: 6, expanded: true), 6)
        XCTAssertEqual(SoundAppList.hiddenCount(total: 4), 0)
        XCTAssertEqual(SoundAppList.hiddenCount(total: 6), 2)
    }

    func testListHeightDependsOnlyOnRowsAndTheOpenStrip() {
        XCTAssertEqual(SoundAppList.height(rows: 0, equalizer: false, rowHeight: 32, spacing: 4, equalizerHeight: 36), 0)
        XCTAssertEqual(SoundAppList.height(rows: 4, equalizer: false, rowHeight: 32, spacing: 4, equalizerHeight: 36), 140)
        XCTAssertEqual(SoundAppList.height(rows: 4, equalizer: true, rowHeight: 32, spacing: 4, equalizerHeight: 36), 180)
    }
}
