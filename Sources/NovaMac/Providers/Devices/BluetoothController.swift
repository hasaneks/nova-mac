import AppKit
import CoreBluetooth
import IOBluetooth
import IOKit
import Observation

/// A paired Bluetooth device as the notch lists it.
struct BluetoothPeripheral: Identifiable, Equatable {
    let id: String          // normalized address, aa-bb-cc-dd-ee-ff
    let name: String
    let connected: Bool
    let symbol: String
    /// Apple peripherals that publish it in the IOKit registry; never AirPods per-bud levels.
    let battery: Int?
    /// Headphones, headsets, speakers and car audio: the Sound tab lists these among the outputs.
    var audio = false
}

/// Paired devices, connect/disconnect and connection notifications through the public IOBluetooth
/// framework. Nothing touches IOBluetooth before the Bluetooth privacy grant exists or the user asks,
/// so no prompt appears on its own. Notifications only; no polling.
@MainActor @Observable final class BluetoothController {
    static let shared = BluetoothController()

    enum Access: Equatable { case notDetermined, denied, allowed }

    private(set) var access: Access = BluetoothController.currentAccess()
    private(set) var poweredOn = true
    private(set) var devices: [BluetoothPeripheral] = []
    /// Addresses with a connect or disconnect in flight.
    private(set) var busy: Set<String> = []
    /// Connect (true) or disconnect (false) after start; the moment source.
    @ObservationIgnored var onConnectionChange: ((BluetoothPeripheral, Bool) -> Void)?

    @ObservationIgnored private var started = false
    @ObservationIgnored private var gallery = false
    @ObservationIgnored private let target = BluetoothNotificationTarget()
    @ObservationIgnored private var connectNotification: IOBluetoothUserNotification?
    @ObservationIgnored private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    @ObservationIgnored private var connected: Set<String> = []
    @ObservationIgnored private var permissionManager: CBCentralManager?
    @ObservationIgnored private var powerObservers: [NSObjectProtocol] = []
    /// `closeConnection` is synchronous (it waits for the link to drop); it runs here, never on the main thread.
    private nonisolated static let disconnectQueue = DispatchQueue(label: "app.nova.bluetooth.disconnect", qos: .userInitiated)

    private init() {}

    static func currentAccess() -> Access {
        switch CBManager.authorization {
        case .allowedAlways: .allowed
        case .notDetermined: .notDetermined
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
    }

    static let privacySettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!

    // MARK: Lifecycle

    /// Starts notifications only when access was already granted.
    func startIfAllowed() {
        guard !gallery else { return }
        access = Self.currentAccess()
        guard access == .allowed, !started else { return }
        started = true
        target.controller = self
        // Registration also reports devices already connected; those are the baseline, not moments.
        connected = Set(pairedDevices().filter { $0.isConnected() }.compactMap { Self.address($0) })
        for device in pairedDevices() where device.isConnected() { watchDisconnect(device) }
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: target,
                                                         selector: #selector(BluetoothNotificationTarget.connected(_:device:)))
        // The documented host controller notifications keep the "Bluetooth is off" state current.
        for name in [NSNotification.Name.IOBluetoothHostControllerPoweredOn, .IOBluetoothHostControllerPoweredOff] {
            powerObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil,
                                                                         queue: .main) { _ in
                MainActor.assumeIsolated { BluetoothController.shared.refresh() }
            })
        }
        refresh()
    }

    func stop() {
        guard started else { return }
        started = false
        connectNotification?.unregister(); connectNotification = nil
        powerObservers.forEach { NotificationCenter.default.removeObserver($0) }
        powerObservers.removeAll()
        disconnectNotifications.values.forEach { $0.unregister() }
        disconnectNotifications.removeAll()
        connected.removeAll()
    }

    /// The user's explicit request: shows the system Bluetooth prompt once, then starts on a grant.
    func requestAccess() {
        guard !gallery else { return }
        access = Self.currentAccess()
        switch access {
        case .allowed: startIfAllowed()
        case .denied: NSWorkspace.shared.open(Self.privacySettingsURL)
        case .notDetermined:
            target.controller = self
            permissionManager = CBCentralManager(delegate: target, queue: .main)
        }
    }

    fileprivate func accessAnswered() {
        access = Self.currentAccess()
        // The manager stays alive while the prompt is open.
        guard access != .notDetermined else { return }
        permissionManager = nil
        startIfAllowed()
    }

    /// Re-reads the paired list (on appear and after notifications).
    func refresh() {
        guard started else { return }
        poweredOn = IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON
        let batteries = Self.registryBatteries()
        devices = pairedDevices().compactMap { device in
            guard let id = Self.address(device) else { return nil }
            let name = device.name ?? device.nameOrAddress ?? id
            let symbol = Self.symbol(device, name: name)
            return BluetoothPeripheral(id: id, name: name, connected: device.isConnected(), symbol: symbol,
                                       battery: batteries.address[id] ?? batteries.product[name],
                                       audio: device.deviceClassMajor == UInt32(kBluetoothDeviceClassMajorAudio)
                                           || Self.isAudio(symbol: symbol))
        }
        .sorted { lhs, rhs in lhs.connected != rhs.connected ? lhs.connected : lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
    }

    // MARK: Control

    func toggleConnection(_ peripheral: BluetoothPeripheral) {
        guard started, !busy.contains(peripheral.id),
              let device = pairedDevices().first(where: { Self.address($0) == peripheral.id }) else { return }
        if device.isConnected() {
            guard let address = device.addressString else { return }
            let id = peripheral.id
            busy.insert(id)
            // The disconnect notification clears `busy`; a failed close clears it when the call returns.
            Self.disconnectQueue.async { @Sendable in
                let status = IOBluetoothDevice(addressString: address)?.closeConnection() ?? kIOReturnNotFound
                Task { @MainActor in BluetoothController.shared.disconnectReturned(id, status: status) }
            }
        } else {
            busy.insert(peripheral.id)
            // With a target the connection opens asynchronously; connectionComplete reports back.
            if device.openConnection(target) != kIOReturnSuccess { busy.remove(peripheral.id) }
        }
    }

    private func disconnectReturned(_ id: String, status: IOReturn) {
        guard busy.contains(id) else { return }
        let stillConnected = pairedDevices().first(where: { Self.address($0) == id })?.isConnected() ?? false
        guard status != kIOReturnSuccess || !stillConnected else {
            // A notification that never arrives must not leave the row spinning.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(8))
                BluetoothController.shared.busy.remove(id)
                BluetoothController.shared.refresh()
            }
            return
        }
        busy.remove(id)
        refresh()
    }

    // MARK: Notifications

    fileprivate func didConnect(_ device: IOBluetoothDevice) {
        guard started, let id = Self.address(device) else { return }
        busy.remove(id)
        watchDisconnect(device)
        refresh()
        guard connected.insert(id).inserted, let peripheral = devices.first(where: { $0.id == id }) else { return }
        onConnectionChange?(peripheral, true)
    }

    fileprivate func didDisconnect(_ device: IOBluetoothDevice) {
        guard started, let id = Self.address(device) else { return }
        busy.remove(id)
        disconnectNotifications.removeValue(forKey: id)?.unregister()
        let known = devices.first(where: { $0.id == id })
        refresh()
        guard connected.remove(id) != nil else { return }
        let name = device.name ?? known?.name ?? id
        onConnectionChange?(BluetoothPeripheral(id: id, name: name, connected: false, symbol: Self.symbol(device, name: name),
                                                battery: nil), false)
    }

    fileprivate func connectionFinished(_ device: IOBluetoothDevice, status: IOReturn) {
        guard let id = Self.address(device) else { return }
        busy.remove(id)
        refresh()
    }

    private func watchDisconnect(_ device: IOBluetoothDevice) {
        guard let id = Self.address(device), disconnectNotifications[id] == nil else { return }
        disconnectNotifications[id] = device.register(forDisconnectNotification: target,
                                                      selector: #selector(BluetoothNotificationTarget.disconnected(_:device:)))
    }

    // MARK: Reading

    private func pairedDevices() -> [IOBluetoothDevice] {
        (IOBluetoothDevice.pairedDevices() ?? []).compactMap { $0 as? IOBluetoothDevice }
    }

    private static func address(_ device: IOBluetoothDevice) -> String? {
        device.addressString.map(normalized)
    }

    private static func normalized(_ address: String) -> String {
        address.lowercased().replacingOccurrences(of: ":", with: "-")
    }

    /// Audio product symbols, for devices whose class of device is not audio.
    static func isAudio(symbol: String) -> Bool {
        ["headphones", "headset", "hifispeaker", "earbuds", "car"].contains(symbol)
            || ["airpods", "beats", "homepod"].contains { symbol.hasPrefix($0) }
    }

    private static func symbol(_ device: IOBluetoothDevice, name: String) -> String {
        if let symbol = DeviceSymbols.named(name) { return symbol }
        let lower = name.lowercased()
        if lower.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
        if lower.contains("mouse") { return "magicmouse" }
        if lower.contains("keyboard") { return "keyboard" }
        if lower.contains("controller") || lower.contains("gamepad") { return "gamecontroller" }
        if lower.contains("speaker") || lower.contains("soundbar") { return "hifispeaker" }
        if lower.contains("buds") { return "earbuds" }
        let minor = device.deviceClassMinor
        switch device.deviceClassMajor {
        case UInt32(kBluetoothDeviceClassMajorAudio):
            switch minor {
            case UInt32(kBluetoothDeviceClassMinorAudioLoudspeaker), UInt32(kBluetoothDeviceClassMinorAudioPortable),
                 UInt32(kBluetoothDeviceClassMinorAudioHiFi):
                return "hifispeaker"
            case UInt32(kBluetoothDeviceClassMinorAudioCar): return "car"
            case UInt32(kBluetoothDeviceClassMinorAudioHeadset), UInt32(kBluetoothDeviceClassMinorAudioHandsFree):
                return "headset"
            default: return "headphones"
            }
        case UInt32(kBluetoothDeviceClassMajorPeripheral):
            if minor & 0x0F == 0x02 || minor & 0x0F == 0x01 { return "gamecontroller" }
            if minor & 0x20 != 0 { return "computermouse" }
            if minor & 0x10 != 0 { return "keyboard" }
            return "dot.radiowaves.left.and.right"
        case UInt32(kBluetoothDeviceClassMajorPhone): return "iphone"
        case UInt32(kBluetoothDeviceClassMajorComputer): return "laptopcomputer"
        default: return "dot.radiowaves.left.and.right"
        }
    }

    /// Battery levels Apple HID peripherals (Magic Keyboard, Mouse, Trackpad) publish in the
    /// public IOKit registry, keyed by address and by product name.
    static func registryBatteries() -> (address: [String: Int], product: [String: Int]) {
        var byAddress: [String: Int] = [:], byProduct: [String: Int] = [:]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"),
                                           &iterator) == KERN_SUCCESS else { return ([:], [:]) }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard let percent = (property("BatteryPercent") as? NSNumber)?.intValue, (0...100).contains(percent) else { continue }
            if let address = property("DeviceAddress") as? String { byAddress[normalized(address)] = percent }
            if let product = property("Product") as? String { byProduct[product] = percent }
        }
        return (byAddress, byProduct)
    }

    #if DEBUG
    func galleryFixture(_ devices: [BluetoothPeripheral], access: Access) {
        gallery = true
        self.devices = devices
        self.access = access
    }
    #endif
}

/// Objective-C target for IOBluetooth's selector callbacks and the one-time permission manager.
/// IOBluetooth delivers on the main run loop; CoreBluetooth uses the main queue given above.
@MainActor private final class BluetoothNotificationTarget: NSObject, @preconcurrency CBCentralManagerDelegate {
    weak var controller: BluetoothController?

    // IOBluetooth may post these from CoreBluetooth's own queue (a connection event), not the main thread;
    // each hops to the main actor before touching the controller.
    @objc nonisolated func connected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        nonisolated(unsafe) let device = device
        Self.onMain { BluetoothController.shared.didConnect(device) }
    }

    @objc nonisolated func disconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        nonisolated(unsafe) let device = device
        Self.onMain { BluetoothController.shared.didDisconnect(device) }
    }

    @objc nonisolated func connectionComplete(_ device: IOBluetoothDevice, status: IOReturn) {
        nonisolated(unsafe) let device = device
        Self.onMain { BluetoothController.shared.connectionFinished(device, status: status) }
    }

    private nonisolated static func onMain(_ body: @escaping @Sendable @MainActor () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated(body) } else { DispatchQueue.main.async { MainActor.assumeIsolated(body) } }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        controller?.accessAnswered()
    }
}
