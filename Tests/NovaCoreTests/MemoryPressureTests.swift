import Foundation
import Testing
import NovaCore

@Test func memoryPressureReadsTheKernelLevels() {
    #expect(MemoryPressureLevel(sysctlValue: 1) == .normal)
    #expect(MemoryPressureLevel(sysctlValue: 2) == .warning)
    #expect(MemoryPressureLevel(sysctlValue: 4) == .critical)
    // Undocumented values are hidden, never guessed.
    #expect(MemoryPressureLevel(sysctlValue: 0) == nil)
    #expect(MemoryPressureLevel(sysctlValue: 3) == nil)
    #expect(MemoryPressureLevel(sysctlValue: -1) == nil)
    #expect(MemoryPressureLevel.warning.localizationKey == "memory.pressure.warning")
    #expect(Set(MemoryPressureLevel.allCases.map(\.localizationKey)).count == 3)
}

@Test func memoryHogsRankHeaviestRegularAppsFirst() {
    func hog(_ pid: Int32, _ name: String, _ gb: Double, regular: Bool = true) -> MemoryHog {
        MemoryHog(pid: pid, name: name, bundleIdentifier: nil, footprintBytes: UInt64(gb * 1_073_741_824), isRegularApp: regular)
    }
    let candidates = [
        hog(10, "Safari", 2.1), hog(11, "Xcode", 6.4), hog(12, "Nova", 0.3), hog(13, "WindowServer", 9, regular: false),
        hog(14, "Mail", 0.8), hog(15, "Music", 0.8), hog(16, "Notes", 0.2), hog(17, "Preview", 0.5), hog(18, "Zombie", 0)
    ]
    let ranked = MemoryHog.ranked(candidates, excludingPID: 12)
    #expect(ranked.map(\.name) == ["Xcode", "Safari", "Mail", "Music", "Preview"])
    #expect(!ranked.contains { $0.pid == 12 || !$0.isRegularApp || $0.footprintBytes == 0 })
    #expect(MemoryHog.ranked(candidates, excludingPID: 12, limit: 2).map(\.name) == ["Xcode", "Safari"])
    #expect(MemoryHog.ranked(candidates, excludingPID: 12, limit: 0).isEmpty)
    #expect(MemoryHog.ranked([], excludingPID: 1).isEmpty)
}
