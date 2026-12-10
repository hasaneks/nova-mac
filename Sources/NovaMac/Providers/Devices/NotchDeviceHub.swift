import AppKit
import Observation

/// Starts and stops the device providers from the notch settings and turns their events into
/// notch moments. Every provider is listener-based; switching a module off removes its listeners.
@MainActor final class NotchDeviceHub {
    static let shared = NotchDeviceHub()

    private weak var store: AppStore?
    private var running = false
    private var lastEnabled: Set<NotchContent>?
    private var dimmerLevels: [CGDirectDisplayID: Double] = [:]
    private var activationObserver: NSObjectProtocol?
    /// Looks for the Accessibility grant every 2 s while the HUD waits for it, for at most 10 minutes;
    /// afterwards only Nova coming forward re-checks (the grant has no change notification).
    private var trustPoll: Task<Void, Never>?
    private var trustPollExpired = false
    static let trustPollInterval: Duration = .seconds(2)
    static let trustPollLimit: Duration = .seconds(600)
    /// The one-time "allow the volume HUD" moment.
    static let hudPermissionKey = "hud-permission"
    private static let hudPermissionShownDefault = "NotchHUDPermissionMomentShown"

    func start(store: AppStore) {
        guard !running else { return }
        running = true
        self.store = store
        dimmerLevels = DisplayDimmer.shared.levels
        BluetoothController.shared.onConnectionChange = { [weak self] device, connected in self?.bluetoothMoment(device, connected) }
        VolumeKeyTap.shared.onChange = { [weak self] in self?.volumeMoment() }
        OutputDeviceController.shared.onExternalChange = { [weak self] in self?.externalVolumeChange() }
        BatteryMonitor.shared.onMoment = { [weak self] moment, reading in self?.batteryMoment(moment, reading) }
        CalendarProvider.shared.onSoon = { [weak self] item in self?.calendarMoment(item) }
        // Accessibility and privacy grants have no change notification; re-check when Nova comes forward.
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                    object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NotchDeviceHub.shared.apply() }
        }
        apply()
        observe()
        observeDimmer()
    }

    func stop() {
        running = false
        trustPoll?.cancel(); trustPoll = nil
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
        VolumeKeyTap.shared.uninstall()
        OutputDeviceController.shared.onExternalChange = nil
        BluetoothController.shared.stop()
        CalendarProvider.shared.stop()
        PrivacyIndicators.shared.stop()
        BatteryMonitor.shared.stop()
        DownloadMonitor.shared.stop()
        OutputDeviceController.shared.setNeeded(false, by: .notch)
    }

    private func observe() {
        guard running, let store else { return }
        withObservationTracking {
            _ = store.document.notch
            _ = store.document.preferences.notchEnabled
            _ = store.document.keySound.needsMicrophoneSignal
        } onChange: {
            Task { @MainActor in
                NotchDeviceHub.shared.apply()
                NotchDeviceHub.shared.observe()
            }
        }
    }

    /// Re-evaluates which providers run. Safe to call often.
    func apply() {
        guard running, let store else { return }
        let notchOn = store.document.preferences.notchEnabled
        let notch = store.document.notch
        let enabled = notchOn ? Set(notch.enabledContents) : []
        let newlyEnabled = lastEnabled.map { enabled.subtracting($0) } ?? []
        lastEnabled = enabled

        OutputDeviceController.shared.setNeeded(enabled.contains(.audio) || (notchOn && notch.volumeHUDEnabled), by: .notch)
        if enabled.contains(.audio) { BluetoothController.shared.startIfAllowed() } else { BluetoothController.shared.stop() }
        if notchOn && notch.volumeHUDEnabled {
            if !VolumeKeyTap.shared.install() { awaitTrust(store) }
        } else {
            VolumeKeyTap.shared.uninstall()
            trustPoll?.cancel(); trustPoll = nil
        }
        if enabled.contains(.calendar) {
            // Turning the module on is the user's request for access; launch never prompts.
            if newlyEnabled.contains(.calendar), CalendarProvider.currentAccess() == .notDetermined {
                // Nova's primer first; "Allow" then shows the system prompt and starts the provider.
                PermissionCenter.shared.prime(.calendar) { granted in if granted { CalendarProvider.shared.startIfAllowed() } }
            } else {
                CalendarProvider.shared.startIfAllowed()
            }
        } else {
            CalendarProvider.shared.stop()
        }
        if enabled.contains(.shelf) { ShelfStore.shared.load() }
        if notchOn && notch.downloadActivity {
            DownloadMonitor.shared.onFinish = { [weak store] url in
                guard let store else { return }
                store.showNotice(url.lastPathComponent, title: L("download.done"), symbol: "arrow.down.circle.fill",
                                 key: "download:" + url.path, privateText: L("download.done"))
                if store.document.notch.enabledContents.contains(.shelf) { ShelfStore.shared.add([url]) }
            }
            DownloadMonitor.shared.start()
        } else {
            DownloadMonitor.shared.stop()
        }
        if notchOn { BatteryMonitor.shared.start() } else { BatteryMonitor.shared.stop() }
        // The keyboard sound's call rule reads the microphone signal even with the notch off; the camera only with it.
        let privacy = PrivacySignalDemand(notchOn: notchOn, keySoundNeedsMicrophone: store.document.keySound.needsMicrophoneSignal)
        if privacy.microphone {
            PrivacyIndicators.shared.start(camera: privacy.camera, output: privacy.output)
        } else {
            PrivacyIndicators.shared.stop()
        }
    }

    // MARK: Accessibility grant

    /// The HUD is on but the key tap lacks Accessibility: say so once on the notch and watch for the grant,
    /// so the tap goes in as soon as it is given.
    private func awaitTrust(_ store: AppStore) {
        guard !VolumeKeyTap.trusted else { return }
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.hudPermissionShownDefault) {
            defaults.set(true, forKey: Self.hudPermissionShownDefault)
            store.showMoment(NotchMoment(kind: .general, key: Self.hudPermissionKey, symbol: "speaker.wave.2.fill",
                                         title: L("notch.hud"), text: L("notch.hudPermission"), action: .allowAccessibility))
        }
        guard trustPoll == nil, !trustPollExpired else { return }
        trustPoll = Task { @MainActor [weak self] in
            let clock = ContinuousClock()
            let deadline = clock.now + Self.trustPollLimit
            while clock.now < deadline {
                do { try await Task.sleep(for: Self.trustPollInterval) } catch { return }
                guard let self, self.running else { return }
                if VolumeKeyTap.trusted {
                    self.trustPoll = nil
                    self.apply()
                    return
                }
            }
            self?.trustPoll = nil
            self?.trustPollExpired = true
        }
    }

    /// The moment's tap (or the settings row): an explicit request, so the 2 s watch starts over.
    func requestHUDTrust() {
        store?.moments.remove(key: Self.hudPermissionKey)
        // The primer opens the Accessibility pane on "Allow" and watches for the switch itself.
        PermissionCenter.shared.prime(.accessibility) { [weak self] _ in
            self?.trustPollExpired = false
            self?.apply()
        }
    }

    // MARK: Moments

    /// Control Center, headphone buttons or another app changed the level. Only while Nova owns the keys:
    /// without the tap the system shows its own HUD for the keys, and both would appear.
    private func externalVolumeChange() {
        guard let store, store.document.preferences.notchEnabled, store.document.notch.volumeHUDEnabled,
              VolumeKeyTap.shared.isInstalled else { return }
        volumeMoment()
    }

    private func volumeMoment() {
        let output = OutputDeviceController.shared
        let level = output.muted ? 0 : output.volume
        store?.showMoment(NotchMoment(kind: .hud, symbol: output.levelSymbol, title: output.current?.name ?? L("audio.output"),
                                      text: NotchLive.percent(level * 100, locale: Localization.shared.locale), level: level,
                                      tone: output.muted ? .caution : .neutral))
    }

    /// Nova's own external-display dimming, shown like the system brightness HUD (no key interception).
    private func observeDimmer() {
        guard running else { return }
        withObservationTracking {
            _ = DisplayDimmer.shared.levels
        } onChange: {
            Task { @MainActor in
                NotchDeviceHub.shared.dimmerChanged()
                NotchDeviceHub.shared.observeDimmer()
            }
        }
    }

    private func dimmerChanged() {
        let dimmer = DisplayDimmer.shared
        let levels = dimmer.levels
        defer { dimmerLevels = levels }
        guard let store, store.document.notch.volumeHUDEnabled else { return }
        let changed = Set(levels.keys).union(dimmerLevels.keys).filter { levels[$0] != dimmerLevels[$0] }
        guard let display = changed.first, let target = dimmer.targets.first(where: { $0.id == display }) else { return }
        let brightness = 1 - dimmer.level(for: display)
        store.showMoment(NotchMoment(kind: .hud, symbol: "sun.max.fill", title: target.name,
                                     text: DimmingText.value(dimmer.level(for: display), locale: store.locale), level: brightness))
    }

    /// The device's own name and symbol; the battery ring fills in the row. A private notch shows the
    /// product family ("AirPods Pro") instead of a name that may carry the owner's name.
    private func bluetoothMoment(_ device: BluetoothPeripheral, _ connected: Bool) {
        let status = L(connected ? "bluetooth.connected" : "bluetooth.disconnected")
        let battery = connected ? device.battery : nil
        // Without a reading the moment stays a little longer: a late one can still fill its ring.
        let waiting = connected && battery == nil
        store?.showMoment(NotchMoment(kind: .device, key: NotchMoment.Key.device(device.id), symbol: device.symbol,
                                      title: device.name, text: status,
                                      privateText: DeviceSymbols.family(device.name),
                                      level: battery.map { Double($0) / 100 },
                                      tone: connected ? Self.batteryTone(battery) : .neutral,
                                      event: connected ? .connected : .disconnected,
                                      duration: waiting ? .seconds(5) : nil))
        if waiting { rereadBattery(device.id) }
    }

    private static func batteryTone(_ battery: Int?) -> NotchMoment.Tone {
        battery.map { $0 <= 20 } == true ? .warning : .positive
    }

    /// Magic devices publish their level a moment after the link comes up; read once more and fill the
    /// ring of the moment still on screen. Devices without a public battery (most headsets) keep the waves.
    private func rereadBattery(_ id: String) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.running, let store = self.store else { return }
            let bluetooth = BluetoothController.shared
            bluetooth.refresh()
            guard let battery = bluetooth.devices.first(where: { $0.id == id && $0.connected })?.battery else { return }
            store.moments.update(key: NotchMoment.Key.device(id)) { moment in
                guard moment.event == .connected, moment.level == nil else { return }
                moment.level = Double(battery) / 100
                moment.tone = Self.batteryTone(battery)
            }
        }
    }

    /// Battery moments replace each other, never an unrelated moment.
    static let batteryKey = "battery"
    static func calendarKey(_ eventID: String) -> String { "calendar:" + eventID }

    private func batteryMoment(_ moment: BatteryMoment, _ reading: BatteryReading) {
        let locale = Localization.shared.locale
        // A Mac without an internal battery reports no level; it only shows Low Power Mode.
        let level = reading.percent.map { Double($0) / 100 }
        let percent = reading.percent.map { NotchLive.percent(Double($0), locale: locale) }
        let key = Self.batteryKey
        let value: NotchMoment = switch moment {
        case .pluggedIn:
            NotchMoment(kind: .device, key: key, symbol: "battery.100percent.bolt", title: L("system.battery"),
                        text: [L("battery.charging"), percent].compactMap { $0 }.joined(separator: " · "),
                        level: level, tone: (reading.percent ?? 100) <= 20 ? .caution : .positive,
                        event: .charging(from: previousLevel(below: level)))
        case .full:
            NotchMoment(kind: .device, key: key, symbol: "battery.100percent", title: L("system.battery"),
                        text: L("battery.full"), level: 1, tone: .positive, event: .full)
        case .low:
            NotchMoment(kind: .general, key: key, symbol: "battery.25percent", title: L("system.battery"),
                        text: [L("battery.low"), percent].compactMap { $0 }.joined(separator: " · "),
                        level: level, tone: .warning)
        case .lowPowerMode(let enabled):
            NotchMoment(kind: .device, key: key, symbol: enabled ? "leaf.fill" : "leaf",
                        title: L(reading.hasBattery ? "system.battery" : "automation.power"),
                        text: L(enabled ? "battery.lowPowerOn" : "battery.lowPowerOff"), level: level,
                        tone: enabled ? .caution : .neutral)
        }
        store?.showMoment(value)
    }

    /// The level before this change when it was lower; the fill then grows from there, otherwise from empty.
    private func previousLevel(below level: Double?) -> Double? {
        guard let level, let old = BatteryMonitor.shared.previous?.percent else { return nil }
        let value = Double(old) / 100
        return value < level ? value : nil
    }

    /// The event title is sensitive: privacy displays and the global setting show `privateText`.
    private func calendarMoment(_ item: CalendarItem) {
        guard let store, store.document.notch.enabledContents.contains(.calendar) else { return }
        let soon = L("calendar.soon")
        store.showMoment(NotchMoment(kind: .general, key: Self.calendarKey(item.id), symbol: "calendar",
                                     title: L("notch.content.calendar"),
                                     text: item.title.isEmpty ? soon : soon + " · " + item.title,
                                     privateText: soon))
    }
}
