import AppKit
import AudioToolbox
import CoreAudio
import Observation

/// One sound output the user can pick.
struct OutputDevice: Identifiable, Equatable {
    typealias Transport = AudioTransport
    let id: AudioObjectID
    let uid: String
    let name: String
    let transport: Transport

    /// Product symbol for known names (AirPods, HomePod), otherwise the connection type's.
    var symbol: String { DeviceSymbols.named(name) ?? transport.symbol }

    /// A private notch keeps owner-given names out ("Hasan's AirPods" -> "AirPods", a named AirPlay room ->
    /// "Output"); the Mac's own speakers and jack keep their system name.
    @MainActor func displayName(isPrivate: Bool) -> String {
        guard isPrivate else { return name }
        switch transport {
        case .builtIn, .headphones: return name
        case .bluetooth, .continuity: return DeviceSymbols.family(name) ?? L("bluetooth.device")
        default: return DeviceSymbols.family(name) ?? L("audio.output")
        }
    }
}

/// Symbols for well-known product names; product names are not translated.
enum DeviceSymbols {
    /// Ordered: the more specific name first ("airpods pro" before "airpods").
    private static let products: [(match: String, symbol: String, family: String)] = [
        ("airpods max", "airpodsmax", "AirPods Max"),
        ("airpods pro", "airpodspro", "AirPods Pro"),
        ("airpods", "airpods", "AirPods"),
        ("powerbeats", "beats.powerbeats.pro", "Powerbeats"),
        ("studio buds", "beats.studiobuds", "Beats Studio Buds"),
        ("fit pro", "beats.fitpro", "Beats Fit Pro"),
        ("solo buds", "beats.solobuds", "Beats Solo Buds"),
        ("beats pill", "beats.pill", "Beats Pill"),
        ("beats", "beats.headphones", "Beats"),
        ("homepod mini", "homepodmini", "HomePod mini"),
        ("homepod", "homepod", "HomePod"),
        ("magic mouse", "magicmouse", "Magic Mouse"),
        ("magic trackpad", "rectangle.and.hand.point.up.left", "Magic Trackpad"),
        ("magic keyboard", "keyboard", "Magic Keyboard"),
        ("dualsense", "gamecontroller", "DualSense"),
        ("dualshock", "gamecontroller", "DualShock"),
        ("xbox", "gamecontroller", "Xbox"),
        ("pencil", "applepencil", "Apple Pencil")
    ]

    static func named(_ name: String) -> String? {
        let lower = name.lowercased()
        return products.first { lower.contains($0.match) }.map { available($0.symbol) }
    }

    /// The product family without the owner's name ("Hasan's AirPods Pro" -> "AirPods Pro"), for private notches.
    static func family(_ name: String) -> String? {
        let lower = name.lowercased()
        return products.first { lower.contains($0.match) }?.family
    }

    /// Newer product symbols fall back to a generic one on systems that lack them.
    static func available(_ symbol: String) -> String {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil ? symbol : "headphones"
    }
}

/// The default sound output through documented Core Audio HAL properties: device list, the default
/// output, its volume and mute. Listeners only (system list, default device, the current device's
/// volume, mute and data source); nothing polls.
@MainActor @Observable final class OutputDeviceController {
    static let shared = OutputDeviceController()

    private(set) var devices: [OutputDevice] = []
    private(set) var defaultDeviceID: AudioObjectID = kAudioObjectUnknown
    private(set) var volume: Double = 0
    private(set) var muted = false
    private(set) var canSetVolume = false
    private(set) var canMute = false

    @ObservationIgnored private var started = false
    @ObservationIgnored private var listenedDevice: AudioObjectID = kAudioObjectUnknown
    @ObservationIgnored private var gallery = false

    var current: OutputDevice? { devices.first { $0.id == defaultDeviceID } }
    /// Icon for the current level, as the system HUD draws it.
    var levelSymbol: String { Self.levelSymbol(volume: volume, muted: muted) }

    static func levelSymbol(volume: Double, muted: Bool) -> String {
        if muted || volume <= 0.001 { return "speaker.slash.fill" }
        if volume < 0.34 { return "speaker.wave.1.fill" }
        if volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    // MARK: Lifecycle

    /// Who needs the listeners; they run while any client does.
    enum Client: Hashable, Sendable {
        /// The device hub: audio module or volume HUD.
        case notch
        /// The keyboard sound waiting for its picked output to come back.
        case keySound
        /// Views on screen that show outputs (counted).
        case views
    }

    @ObservationIgnored private var demand = ListenerDemand<Client>()

    /// Idempotent per owner: the system listeners are installed with the first client and removed with the last.
    func setNeeded(_ needed: Bool, by client: Client) {
        guard !gallery, demand.set(client, needed: needed) else { return }
        applyDemand()
    }

    /// A view showing outputs appeared; pair with `viewDisappeared`.
    func viewAppeared() {
        guard !gallery, demand.retain(.views) else { return }
        applyDemand()
    }

    func viewDisappeared() {
        guard !gallery, demand.release(.views) else { return }
        applyDemand()
    }

    private func applyDemand() {
        if demand.isActive { start() } else { stop() }
    }

    /// Installs the system listeners and reads the current state once.
    private func start() {
        guard !started, !gallery else { return }
        started = true
        for selector in Self.systemSelectors {
            var address = HAL.address(selector)
            AudioObjectAddPropertyListener(HAL.system, &address, outputListener, nil)
        }
        reload()
    }

    private func stop() {
        guard started else { return }
        started = false
        for selector in Self.systemSelectors {
            var address = HAL.address(selector)
            AudioObjectRemovePropertyListener(HAL.system, &address, outputListener, nil)
        }
        listenDevice(kAudioObjectUnknown)
    }

    private static let systemSelectors = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice]
    private static let deviceSelectors: [(AudioObjectPropertySelector, AudioObjectPropertyScope)] = [
        (kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput),
        (kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput),
        (kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput),
        (kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput),
    ]

    /// A level change from outside Nova (Control Center, headphone buttons, another app); key echoes, Nova's own
    /// controls and device switches never call it.
    @ObservationIgnored var onExternalChange: (() -> Void)?

    /// Re-reads everything; called from listeners.
    fileprivate func reload() {
        guard started else { return }
        // Built-in first, then by name: a stable order that does not jump when the default changes.
        devices = HAL.objectList(HAL.system, kAudioHardwarePropertyDevices).compactMap(Self.describe).sorted { lhs, rhs in
            let left = lhs.transport.isLocal, right = rhs.transport.isLocal
            return left != right ? left : lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        defaultDeviceID = HAL.defaultOutputDevice ?? kAudioObjectUnknown
        let device = defaultDeviceID
        VolumeKeyTap.tracker { tracker in tracker.deviceIs(device, at: ProcessInfo.processInfo.systemUptime) }
        listenDevice(defaultDeviceID)
        readLevel(fromListener: false)
    }

    /// `fromListener`: a level listener fired (not a reload), so a change nobody made through Nova is reported.
    fileprivate func readLevel(fromListener: Bool) {
        let device = defaultDeviceID
        guard device != kAudioObjectUnknown else { volume = 0; muted = false; canSetVolume = false; canMute = false; return }
        let previousVolume = volume, previousMuted = muted
        var reading = 1.0
        if let level = VolumeHAL.volume(device) {
            reading = level
            canSetVolume = VolumeHAL.canSetVolume(device)
        } else {
            canSetVolume = false
        }
        let isMuted = VolumeHAL.muted(device) ?? false
        muted = isMuted
        canMute = VolumeHAL.canMute(device)
        let level = reading
        let observed = VolumeKeyTap.tracker { tracker in
            tracker.observe(volume: level, muted: isMuted, previousVolume: previousVolume, previousMuted: previousMuted,
                            device: device, at: ProcessInfo.processInfo.systemUptime)
        }
        switch observed {
        case .inFlight(let pending):
            // An older echo of a key press: keep showing the level Nova just wrote.
            volume = pending
        case .external:
            volume = reading
            if fromListener { onExternalChange?() }
        case .settled, .expected:
            volume = reading
        }
        // The data source (headphones in the jack) changes the built-in device's icon.
        if let index = devices.firstIndex(where: { $0.id == device }), let fresh = Self.describe(device), fresh != devices[index] {
            devices[index] = fresh
        }
    }

    private func listenDevice(_ device: AudioObjectID) {
        guard device != listenedDevice else { return }
        if listenedDevice != kAudioObjectUnknown {
            for (selector, scope) in Self.deviceSelectors {
                var address = HAL.address(selector, scope)
                AudioObjectRemovePropertyListener(listenedDevice, &address, outputListener, nil)
            }
        }
        listenedDevice = device
        guard device != kAudioObjectUnknown else { return }
        for (selector, scope) in Self.deviceSelectors {
            var address = HAL.address(selector, scope)
            if AudioObjectHasProperty(device, &address) {
                AudioObjectAddPropertyListener(device, &address, outputListener, nil)
            }
        }
    }

    // MARK: Control

    /// Sets the default output volume (0…1). Raising it above zero unmutes, like the system keys.
    /// The HAL write runs on `VolumeHAL.writes`, never on the main thread (a slider drag sends many).
    func setVolume(_ value: Double) {
        let level = min(1, max(0, value.isFinite ? value : 0))
        guard !gallery else { volume = level; return }
        let device = defaultDeviceID
        guard device != kAudioObjectUnknown, canSetVolume else { return }
        VolumeKeyTap.tracker { tracker in
            let now = ProcessInfo.processInfo.systemUptime
            tracker.internalChange(at: now)
            tracker.wrote(level, device: device, at: now)
        }
        VolumeHAL.writes.async { VolumeHAL.setVolume(device, level) }
        volume = level
        if level > 0, muted { setMuted(false) }
    }

    func setMuted(_ value: Bool) {
        guard !gallery else { muted = value; return }
        let device = defaultDeviceID
        guard device != kAudioObjectUnknown, canMute else { return }
        VolumeKeyTap.tracker { tracker in tracker.internalChange(at: ProcessInfo.processInfo.systemUptime) }
        // Queued behind any volume write so the order matches the user's.
        VolumeHAL.writes.async { VolumeHAL.setMuted(device, value) }
        muted = value
    }

    /// The key tap changed `device`'s level off the main thread; show it before the listener echo arrives.
    func noteKeyLevel(device: AudioObjectID, volume level: Double, muted isMuted: Bool) {
        guard !gallery, started else { return }
        guard device == defaultDeviceID else { reload(); return }
        volume = level
        muted = isMuted
    }

    func toggleMute() { setMuted(!muted) }

    /// Makes `device` the default output (and the alert sound output, as Sound settings does).
    func select(_ device: OutputDevice) {
        guard !gallery else { defaultDeviceID = device.id; return }
        var id = device.id
        let size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = HAL.address(kAudioHardwarePropertyDefaultOutputDevice)
        VolumeKeyTap.tracker { tracker in tracker.internalChange(at: ProcessInfo.processInfo.systemUptime) }
        guard AudioObjectSetPropertyData(HAL.system, &address, 0, nil, size, &id) == noErr else { return }
        var system = HAL.address(kAudioHardwarePropertyDefaultSystemOutputDevice)
        AudioObjectSetPropertyData(HAL.system, &system, 0, nil, size, &id)
        reload()
    }

    // MARK: Reading

    private static func describe(_ device: AudioObjectID) -> OutputDevice? {
        guard !HAL.objectList(device, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput).isEmpty,
              let uid = HAL.string(device, kAudioDevicePropertyDeviceUID),
              // Nova's own private per-app volume aggregates are never offered.
              !uid.hasPrefix("com.limoncreatif.nova"),
              (HAL.value(device, kAudioDevicePropertyIsHidden, initial: UInt32(0)) ?? 0) == 0 else { return nil }
        let name = HAL.string(device, kAudioObjectPropertyName) ?? uid
        // User aggregates and multi-output devices are offered (Nova's own private ones are filtered above).
        let transportType = HAL.value(device, kAudioDevicePropertyTransportType, initial: UInt32(0)) ?? 0
        // 'hdpn': headphones in the built-in jack.
        let jack = transportType == kAudioDeviceTransportTypeBuiltIn
            && HAL.value(device, kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput, initial: UInt32(0)) == 0x6864_706E
        return OutputDevice(id: device, uid: uid, name: name, transport: AudioTransport(code: transportType, headphonesSource: jack))
    }

    #if DEBUG
    /// Gallery only: real devices are read once, then changes stay in memory.
    func galleryReadOnce() {
        start()
        let snapshot = (devices, defaultDeviceID, volume, muted, canSetVolume, canMute)
        stop()
        gallery = true
        (devices, defaultDeviceID, volume, muted, canSetVolume, canMute) = snapshot
    }

    /// Gallery only (after `galleryReadOnce`): a fixture output list for layout checks; returns the
    /// previous list so the caller can put the real one back.
    @discardableResult
    func galleryFixture(devices fixture: [OutputDevice], current: AudioObjectID) -> ([OutputDevice], AudioObjectID) {
        let previous = (devices, defaultDeviceID)
        devices = fixture; defaultDeviceID = current
        return previous
    }
    #endif
}

/// C listener (not a block) so removal matches registration; HAL calls it on its own thread.
private func outputListener(_ object: AudioObjectID, _ count: UInt32, _ addresses: UnsafePointer<AudioObjectPropertyAddress>,
                            _ context: UnsafeMutableRawPointer?) -> OSStatus {
    var structural = false
    for index in 0..<Int(count) {
        let selector = addresses[index].mSelector
        if selector == kAudioHardwarePropertyDevices || selector == kAudioHardwarePropertyDefaultOutputDevice { structural = true }
    }
    Task { @MainActor in
        if structural { OutputDeviceController.shared.reload() } else { OutputDeviceController.shared.readLevel(fromListener: true) }
    }
    return noErr
}

/// The default output's level through documented HAL properties: the virtual main volume when the device has
/// one, otherwise its main or first two channel scalars. Plain C calls, safe on any thread; the volume key tap
/// uses them on its own thread.
enum VolumeHAL {
    /// Every level write, in order, off the main thread.
    static let writes = DispatchQueue(label: "com.limoncreatif.nova.volume-writes", qos: .userInteractive)

    private static let scalarSize = UInt32(MemoryLayout<Float32>.size)

    private static var mainVolume: AudioObjectPropertyAddress {
        HAL.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    }

    private static func channel(_ element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: element)
    }

    /// The main element when the device has one, otherwise its first two (stereo) channels.
    static func volumeChannels(_ device: AudioObjectID) -> [AudioObjectPropertyElement] {
        let present: (AudioObjectPropertyElement) -> Bool = { element in
            var address = channel(element)
            return AudioObjectHasProperty(device, &address)
        }
        if present(kAudioObjectPropertyElementMain) { return [kAudioObjectPropertyElementMain] }
        return [1, 2].filter(present)
    }

    static func settable(_ device: AudioObjectID, _ address: inout AudioObjectPropertyAddress) -> Bool {
        var settable = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    /// nil when the device has no software volume.
    static func volume(_ device: AudioObjectID) -> Double? {
        var address = mainVolume
        if AudioObjectHasProperty(device, &address) {
            return Double(HAL.value(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                    scope: kAudioDevicePropertyScopeOutput, initial: Float32(0)) ?? 0)
        }
        guard let first = volumeChannels(device).first else { return nil }
        address = channel(first)
        var value = Float32(0)
        var size = scalarSize
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? Double(value) : 0
    }

    /// Re-validated on every key press: a new default output (AirPods) may lack software volume.
    static func canSetVolume(_ device: AudioObjectID) -> Bool {
        var address = mainVolume
        if AudioObjectHasProperty(device, &address) { return settable(device, &address) }
        guard let first = volumeChannels(device).first else { return false }
        address = channel(first)
        return settable(device, &address)
    }

    /// nil when the device has no mute control.
    static func muted(_ device: AudioObjectID) -> Bool? {
        var address = HAL.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        return (HAL.value(device, kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, initial: UInt32(0)) ?? 0) != 0
    }

    static func canMute(_ device: AudioObjectID) -> Bool {
        var address = HAL.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        return AudioObjectHasProperty(device, &address) && settable(device, &address)
    }

    static func setVolume(_ device: AudioObjectID, _ level: Double) {
        var scalar = Float32(min(1, max(0, level)))
        var address = mainVolume
        if AudioObjectHasProperty(device, &address) {
            AudioObjectSetPropertyData(device, &address, 0, nil, scalarSize, &scalar)
            return
        }
        for element in volumeChannels(device) {
            var channelAddress = channel(element)
            AudioObjectSetPropertyData(device, &channelAddress, 0, nil, scalarSize, &scalar)
        }
    }

    @discardableResult static func setMuted(_ device: AudioObjectID, _ value: Bool) -> Bool {
        var flag = UInt32(value ? 1 : 0)
        var address = HAL.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &flag) == noErr
    }
}
