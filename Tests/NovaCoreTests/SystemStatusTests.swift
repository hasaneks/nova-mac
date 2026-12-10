import Foundation
import Testing
import NovaCore

@Test func batteryPhaseReadsThePublicPowerKeys() {
    #expect(BatteryPhase(onExternalPower: false, charging: false, charged: nil, percent: 100) == .onBattery)
    #expect(BatteryPhase(onExternalPower: true, charging: true, charged: nil, percent: 40) == .charging)
    #expect(BatteryPhase(onExternalPower: true, charging: false, charged: true, percent: 98) == .charged)
    #expect(BatteryPhase(onExternalPower: true, charging: false, charged: nil, percent: 100) == .charged)
    // Held below full (optimized charging or a limit): no reason is invented.
    #expect(BatteryPhase(onExternalPower: true, charging: false, charged: nil, percent: 80) == .pluggedIn)
    #expect(BatteryPhase.onBattery.localizationKey == nil)
    #expect(BatteryPhase.pluggedIn.localizationKey == "system.phase.pluggedIn")
}

@Test func batteryNotesTakeTurns() {
    let charging = BatteryPhase.charging
    #expect(charging.notes(minutes: 42) == [.phase, .minutes(42)])
    #expect(charging.notes(minutes: nil) == [.phase])
    #expect(BatteryPhase.onBattery.notes(minutes: nil).isEmpty)
    #expect(BatteryPhase.onBattery.notes(minutes: 90) == [.minutes(90)])
    #expect(BatteryPhase.charged.notes(minutes: 10) == [.phase])
    let start = Date(timeIntervalSinceReferenceDate: 400)
    #expect(charging.note(minutes: 42, at: start) == .phase)
    #expect(charging.note(minutes: 42, at: start.addingTimeInterval(4)) == .minutes(42))
    #expect(charging.note(minutes: 42, at: start.addingTimeInterval(8)) == .phase)
    #expect(BatteryPhase.onBattery.note(minutes: nil, at: start) == nil)
}

@Test func storageSummaryClampsAndFlagsLowSpace() {
    #expect(StorageSummary(totalBytes: nil, freeBytes: 1) == nil)
    #expect(StorageSummary(totalBytes: 0, freeBytes: 0) == nil)
    let roomy = StorageSummary(totalBytes: 1_000_000_000_000, freeBytes: 400_000_000_000)!
    #expect(roomy.usedBytes == 600_000_000_000)
    #expect(abs(roomy.usedFraction - 0.6) < 0.0001)
    #expect(!roomy.isLow)
    #expect(StorageSummary(totalBytes: 1_000_000_000_000, freeBytes: 15_000_000_000)!.isLow)
    // A big disk with plenty of gigabytes but under a twentieth free.
    #expect(StorageSummary(totalBytes: 8_000_000_000_000, freeBytes: 300_000_000_000)!.isLow)
    #expect(StorageSummary(totalBytes: 100, freeBytes: 500)!.freeBytes == 100)
}
