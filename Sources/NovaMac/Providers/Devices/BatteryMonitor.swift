import Foundation
import IOKit.ps

/// Charger, full, low-battery and Low Power Mode transitions from the documented IOKit power source
/// notification and `NSProcessInfoPowerStateDidChange`. No polling; Macs without an internal battery
/// only report Low Power Mode.
@MainActor final class BatteryMonitor {
    static let shared = BatteryMonitor()

    var onMoment: ((BatteryMoment, BatteryReading) -> Void)?
    private(set) var reading: BatteryReading?
    /// The reading before the latest change; the charging moment fills from its level.
    private(set) var previous: BatteryReading?
    private var source: CFRunLoopSource?
    private var powerObserver: NSObjectProtocol?

    func start() {
        guard source == nil else { return }
        reading = Self.read()
        if let loop = IOPSNotificationCreateRunLoopSource(powerSourceCallback, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), loop, .defaultMode)
            source = loop
        }
        powerObserver = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil,
                                                               queue: .main) { _ in
            MainActor.assumeIsolated { BatteryMonitor.shared.changed() }
        }
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }
        source = nil
        if let powerObserver { NotificationCenter.default.removeObserver(powerObserver) }
        powerObserver = nil
        reading = nil
        previous = nil
    }

    fileprivate func changed() {
        guard source != nil || powerObserver != nil else { return }
        let new = Self.read()
        let old = reading
        previous = old
        reading = new
        guard let new else { return }
        for moment in BatteryMomentRules.moments(from: old, to: new) { onMoment?(moment, new) }
    }

    /// The internal battery, or a battery-less reading (no percent) that still carries Low Power Mode.
    static func read() -> BatteryReading? {
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return BatteryReading(percent: nil, externalPower: true, lowPowerMode: lowPower)
        }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  (description[kIOPSIsPresentKey] as? NSNumber)?.boolValue != false,
                  let current = (description[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue,
                  let maximum = (description[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue, maximum > 0 else { continue }
            let external = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let percent = Int((100 * min(current, maximum) / maximum).rounded())
            return BatteryReading(percent: percent, externalPower: external, lowPowerMode: lowPower)
        }
        return BatteryReading(percent: nil, externalPower: true, lowPowerMode: lowPower)
    }
}

private func powerSourceCallback(_ context: UnsafeMutableRawPointer?) {
    // Delivered on the main run loop the source was added to.
    MainActor.assumeIsolated { BatteryMonitor.shared.changed() }
}
