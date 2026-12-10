import Foundation
import AppKit
import Darwin
import IOKit
import IOKit.ps
import Observation

/// CPU is normalized across all logical CPUs. Memory is Activity Monitor's "Memory Used" (app, wired and
/// compressed pages; file cache excluded). Rates are bytes per second. Nil means unavailable on this Mac
/// or still waiting for a baseline; the UI hides or dashes those, never invents them.
struct SystemSnapshot: Sendable, Equatable {
    let cpuPercent: Double?
    let usedMemoryBytes: UInt64
    let totalMemoryBytes: UInt64
    var gpuPercent: Double? = nil
    var diskReadRate: Double? = nil
    var diskWriteRate: Double? = nil
    var diskFreeBytes: Int64? = nil
    var diskTotalBytes: Int64? = nil
    var networkDownRate: Double? = nil
    var networkUpRate: Double? = nil
    let batteryPercent: Double?
    let isCharging: Bool?
    /// Minutes to empty on battery, or to full while charging; nil while macOS is still estimating.
    var batteryMinutes: Int? = nil
    /// `kIOPSBatteryHealthKey`: "Good", "Fair" or "Poor".
    var batteryHealth: String? = nil
    var batteryPhase: BatteryPhase? = nil
    var thermal: ThermalLevel = .normal
    /// `kern.memorystatus_vm_pressure_level`; nil where the kernel gives no documented value.
    var memoryPressure: MemoryPressureLevel? = nil
    /// Swap in use (`vm.swapusage`); nil when it cannot be read.
    var swapUsedBytes: UInt64? = nil
    let sampledAt: Date

    var memoryPercent: Double? {
        totalMemoryBytes > 0 ? Double(usedMemoryBytes) / Double(totalMemoryBytes) * 100 : nil
    }

    var storage: StorageSummary? { StorageSummary(totalBytes: diskTotalBytes, freeBytes: diskFreeBytes) }
}

@MainActor @Observable
final class SystemProvider {
    private(set) var snapshot: SystemSnapshot?
    /// The last minute of readings for the charts; kept across pauses and trimmed by time.
    private(set) var history = SystemHistory()
    @ObservationIgnored private var samplingTask: Task<Void, Never>?
    @ObservationIgnored private var sampler: SystemSampler?
    @ObservationIgnored private var requestedInterval: TimeInterval?
    @ObservationIgnored private var runningInterval: TimeInterval?
    @ObservationIgnored private var isSleeping = false
    @ObservationIgnored private var workspaceObservers: SystemWorkspaceObservers?

    init() {
        let center = NSWorkspace.shared.notificationCenter
        let sleep = center.addObserver(forName: NSWorkspace.willSleepNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pauseForSleep() }
            }
        let wake = center.addObserver(forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resumeAfterWake() }
            }
        workspaceObservers = SystemWorkspaceObservers(center: center, tokens: [sleep, wake])
    }

    func start(interval: TimeInterval = 3) {
        let seconds = interval.isFinite ? min(60, max(1, interval)) : 3
        requestedInterval = seconds
        guard !isSleeping else { return }
        guard let sampler, samplingTask != nil, let running = runningInterval else {
            beginSampling(interval: seconds)
            return
        }
        guard running != seconds else { return }
        runningInterval = seconds
        // The same sampler and snapshot carry on: no blank tiles and no new baseline. A faster cadence
        // takes effect now; a slower one when the current wait ends.
        if seconds < running { runLoop(sampler) }
    }

    func stop() {
        requestedInterval = nil
        cancelSampling()
    }

    private func beginSampling(interval seconds: TimeInterval) {
        cancelSampling()
        runningInterval = seconds
        // A fresh run owns a fresh baseline; only stop and sleep end a run.
        let sampler = SystemSampler()
        self.sampler = sampler
        runLoop(sampler)
    }

    /// The loop reads the current cadence after every reading. A cancelled loop cannot publish.
    private func runLoop(_ sampler: SystemSampler) {
        samplingTask?.cancel()
        samplingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                let value = await sampler.sample()
                guard !Task.isCancelled else { return }
                self?.publish(value)
                let seconds = self?.runningInterval ?? 3
                do { try await Task.sleep(for: .seconds(seconds)) }
                catch { return }
            }
        }
    }

    private func publish(_ value: SystemSnapshot?) {
        snapshot = value
        guard let value else { return }
        history.record(SystemSample(date: value.sampledAt, cpu: value.cpuPercent.map { min(100, max(0, $0)) },
                                    memory: value.memoryPercent, gpu: value.gpuPercent,
                                    diskRead: value.diskReadRate, diskWrite: value.diskWriteRate,
                                    networkDown: value.networkDownRate, networkUp: value.networkUpRate),
                       interval: runningInterval ?? 3)
    }

    private func cancelSampling() {
        samplingTask?.cancel()
        samplingTask = nil
        sampler = nil
        runningInterval = nil
        snapshot = nil
    }

    private func pauseForSleep() {
        isSleeping = true
        cancelSampling()
    }

    private func resumeAfterWake() {
        isSleeping = false
        if let requestedInterval, samplingTask == nil { beginSampling(interval: requestedInterval) }
    }
}

/// The heaviest running apps, read only on demand: the memory detail polls this while it is open, never the
/// background sampler. Regular (Dock) apps only, measured by their physical footprint as Activity Monitor does.
@MainActor enum MemoryHogReader {
    struct Row: Identifiable {
        let hog: MemoryHog
        let icon: NSImage?
        var id: Int32 { hog.pid }
    }

    static func heaviest(limit: Int = 5) async -> [Row] {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        let pids = apps.map(\.processIdentifier)
        let sizes = await Task.detached(priority: .utility) { Self.footprints(pids) }.value
        let candidates = apps.compactMap { app -> MemoryHog? in
            guard let bytes = sizes[app.processIdentifier] else { return nil }
            return MemoryHog(pid: app.processIdentifier, name: app.localizedName ?? app.bundleIdentifier ?? "—",
                             bundleIdentifier: app.bundleIdentifier, footprintBytes: bytes, isRegularApp: true)
        }
        let ranked = MemoryHog.ranked(candidates, excludingPID: ProcessInfo.processInfo.processIdentifier, limit: limit)
        let icons = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        return ranked.map { Row(hog: $0, icon: icons[$0.pid]?.icon) }
    }

    /// `proc_pid_rusage` works for the user's own processes without extra rights; others are skipped.
    nonisolated private static func footprints(_ pids: [Int32]) -> [Int32: UInt64] {
        var result: [Int32: UInt64] = [:]
        for pid in pids {
            var info = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            if status == 0 { result[pid] = info.ri_phys_footprint }
        }
        return result
    }
}

/// The bag owns local NotificationCenter tokens; ARC removes them on owner release.
final class SystemWorkspaceObservers {
    private let center: NotificationCenter
    private let tokens: [NSObjectProtocol]
    init(center: NotificationCenter, tokens: [NSObjectProtocol]) {
        self.center = center
        self.tokens = tokens
    }
    deinit { tokens.forEach { center.removeObserver($0) } }
}

/// Mach, BSD and IOKit sampling runs on this actor, never on the main-actor UI executor.
/// Every read is a public API; GPU utilization is read only where the accelerator publishes it.
/// Internal (not private) so the native widget writer can keep its own slow sampler (WidgetKitBridge).
actor SystemSampler {
    private var previousTicks: [UInt32]?
    private var previousUptime: TimeInterval?
    private var previousDisk: (read: [UInt64: UInt64], write: [UInt64: UInt64])?
    private var previousNetwork: (down: [String: UInt32], up: [String: UInt32])?
    private var freeSpace: (bytes: Int64?, total: Int64?, checked: TimeInterval)?

    func sample() -> SystemSnapshot? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard let memory = memoryUsage(host: host) else {
            previousTicks = nil
            return nil
        }
        let uptime = ProcessInfo.processInfo.systemUptime
        let elapsed = previousUptime.map { uptime - $0 } ?? 0
        previousUptime = uptime
        let ticks = cpuTicks(host: host)
        let cpuPercent = ticks.flatMap { SystemCPULoad.percent(previous: previousTicks, current: $0) }
        previousTicks = ticks

        let disk = diskCounters()
        var diskRead: Double?, diskWrite: Double?
        if let disk, let previousDisk, elapsed > 0 {
            diskRead = Double(SystemRates.delta(previous: previousDisk.read, current: disk.read)) / elapsed
            diskWrite = Double(SystemRates.delta(previous: previousDisk.write, current: disk.write)) / elapsed
        }
        previousDisk = disk

        let network = networkCounters()
        var down: Double?, up: Double?
        if let previousNetwork, elapsed > 0 {
            down = Double(SystemRates.delta(previous: previousNetwork.down, current: network.down)) / elapsed
            up = Double(SystemRates.delta(previous: previousNetwork.up, current: network.up)) / elapsed
        }
        previousNetwork = network

        let battery = batteryStatus()
        let space = diskSpace(uptime: uptime)
        return SystemSnapshot(cpuPercent: cpuPercent, usedMemoryBytes: memory.used, totalMemoryBytes: memory.total,
            gpuPercent: gpuUtilization(), diskReadRate: diskRead, diskWriteRate: diskWrite,
            diskFreeBytes: space.free, diskTotalBytes: space.total, networkDownRate: down, networkUpRate: up,
            batteryPercent: battery.percent, isCharging: battery.charging, batteryMinutes: battery.minutes,
            batteryHealth: battery.health, batteryPhase: battery.phase, thermal: ThermalLevel(ProcessInfo.processInfo.thermalState),
            memoryPressure: memoryPressure(), swapUsedBytes: swapUsed(), sampledAt: Date())
    }

    /// The kernel's own pressure signal: 1 normal, 2 warning, 4 critical.
    private func memoryPressure() -> MemoryPressureLevel? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0,
              size == MemoryLayout<Int32>.size else { return nil }
        return MemoryPressureLevel(sysctlValue: level)
    }

    private func swapUsed() -> UInt64? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0, size == MemoryLayout<xsw_usage>.size else { return nil }
        return usage.xsu_used
    }

    private func cpuTicks(host: host_t) -> [UInt32]? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        let result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &count)
        // Mach allocates the out-of-line array. Release it on every return path.
        defer {
            if let info {
                vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                              vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride))
            }
        }
        guard result == KERN_SUCCESS, let info, cpuCount > 0,
              Int(count) == Int(cpuCount) * Int(CPU_STATE_MAX) else { return nil }
        return UnsafeBufferPointer(start: info, count: Int(count)).map { UInt32(bitPattern: $0) }
    }

    private func memoryUsage(host: host_t) -> (used: UInt64, total: UInt64)? {
        var basic = host_basic_info_data_t()
        var basicCount = mach_msg_type_number_t(MemoryLayout<host_basic_info_data_t>.size / MemoryLayout<integer_t>.stride)
        let basicResult = withUnsafeMutablePointer(to: &basic) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(basicCount)) {
                host_info(host, HOST_BASIC_INFO, $0, &basicCount)
            }
        }
        var statistics = vm_statistics64_data_t()
        var statisticsCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.stride)
        let statisticsResult = withUnsafeMutablePointer(to: &statistics) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(statisticsCount)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &statisticsCount)
            }
        }
        var pageSize: vm_size_t = 0
        guard basicResult == KERN_SUCCESS, statisticsResult == KERN_SUCCESS,
              host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0,
              basic.max_mem > 0 else { return nil }
        // Physical compressor pages only; never the compressor's uncompressed equivalent or swap.
        guard let used = SystemMemory.usedBytes(internalPages: UInt64(statistics.internal_page_count),
                                                purgeablePages: UInt64(statistics.purgeable_count),
                                                wiredPages: UInt64(statistics.wire_count),
                                                compressorPages: UInt64(statistics.compressor_page_count),
                                                pageSize: UInt64(pageSize), totalBytes: basic.max_mem) else { return nil }
        return (used, basic.max_mem)
    }

    /// `IOBlockStorageDriver` statistics per driver, keyed by registry entry ID (keys from
    /// IOKit/storage/IOBlockStorageDriver.h). Deltas are taken per device, so a disk that attaches or
    /// ejects between samples never shows up as a burst or a drop.
    private func diskCounters() -> (read: [UInt64: UInt64], write: [UInt64: UInt64])? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        var read: [UInt64: UInt64] = [:], write: [UInt64: UInt64] = [:]
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var entryID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS,
                  let statistics = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any],
                  let bytesRead = (statistics["Bytes (Read)"] as? NSNumber)?.uint64Value,
                  let bytesWritten = (statistics["Bytes (Write)"] as? NSNumber)?.uint64Value else { continue }
            read[entryID] = bytesRead
            write[entryID] = bytesWritten
        }
        return read.isEmpty ? nil : (read, write)
    }

    /// Free and total space on the startup volume as Finder reports them; refreshed once a minute.
    private func diskSpace(uptime: TimeInterval) -> (free: Int64?, total: Int64?) {
        if let freeSpace, uptime - freeSpace.checked < 60 { return (freeSpace.bytes, freeSpace.total) }
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                                             .volumeTotalCapacityKey])
        let bytes = values?.volumeAvailableCapacityForImportantUsage.flatMap { $0 >= 0 ? $0 : nil }
        let total = values?.volumeTotalCapacity.flatMap { $0 > 0 ? Int64($0) : nil }
        freeSpace = (bytes, total, uptime)
        return (bytes, total)
    }

    /// Per-interface byte counters of running physical links. Loopback, tunnels and peer-to-peer
    /// links are skipped: they would count the same traffic twice.
    private func networkCounters() -> (down: [String: UInt32], up: [String: UInt32]) {
        var down: [String: UInt32] = [:], up: [String: UInt32] = [:]
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return (down, up) }
        defer { freeifaddrs(list) }
        let skipped = ["lo", "utun", "awdl", "llw", "bridge", "gif", "stf", "anpi", "ipsec", "ap"]
        let running = UInt32(IFF_UP | IFF_RUNNING)
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK), let data = entry.ifa_data,
                  entry.ifa_flags & running == running, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            let name = String(cString: entry.ifa_name)
            guard !skipped.contains(where: { name.hasPrefix($0) }) else { continue }
            let counters = data.assumingMemoryBound(to: if_data.self).pointee
            down[name] = counters.ifi_ibytes
            up[name] = counters.ifi_obytes
        }
        return (down, up)
    }

    /// Utilization the GPU driver publishes in its registry statistics; nil (hidden) where absent.
    private func gpuUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        var busiest: Double?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let statistics = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any],
                  let value = (statistics["Device Utilization %"] as? NSNumber)?.doubleValue,
                  value.isFinite, (0...100).contains(value) else { continue }
            busiest = max(busiest ?? 0, value)
        }
        return busiest
    }

    private func batteryStatus() -> (percent: Double?, charging: Bool?, minutes: Int?, health: String?, phase: BatteryPhase?) {
        guard let information = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(information)?.takeRetainedValue() as? [CFTypeRef] else {
            return (nil, nil, nil, nil, nil)
        }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(information, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  (description[kIOPSIsPresentKey] as? NSNumber)?.boolValue != false else { continue }
            let charging = (description[kIOPSIsChargingKey] as? NSNumber)?.boolValue
            let health = description[kIOPSBatteryHealthKey] as? String
            // Time to full while charging, time to empty on battery; -1 while macOS is still estimating.
            let onBattery = description[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue
            let key = charging == true ? kIOPSTimeToFullChargeKey : onBattery ? kIOPSTimeToEmptyKey : nil
            let minutes = key.flatMap { (description[$0] as? NSNumber)?.intValue }.flatMap { (1..<(24 * 60)).contains($0) ? $0 : nil }
            guard let current = (description[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue,
                  let maximum = (description[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue,
                  maximum.isFinite, current.isFinite, maximum > 0, current >= 0,
                  current <= maximum else { return (nil, charging, nil, health, nil) }
            let percent = 100 * current / maximum
            let phase = BatteryPhase(onExternalPower: description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                                     charging: charging, charged: (description[kIOPSIsChargedKey] as? NSNumber)?.boolValue,
                                     percent: percent)
            return (percent, charging, minutes, health, phase)
        }
        // Desktop Macs and UPS devices must not be presented as an internal battery.
        return (nil, nil, nil, nil, nil)
    }
}

/// Four public Mach tick states per logical CPU; wrap each counter before summing.
enum SystemCPULoad {
    static func percent(previous: [UInt32]?, current: [UInt32]) -> Double? {
        guard let previous, previous.count == current.count, !current.isEmpty,
              current.count.isMultiple(of: Int(CPU_STATE_MAX)) else { return nil }
        var total: UInt64 = 0
        var idle: UInt64 = 0
        for index in current.indices {
            let delta = UInt64(current[index] &- previous[index])
            total += delta
            if index % Int(CPU_STATE_MAX) == Int(CPU_STATE_IDLE) { idle += delta }
        }
        guard total > 0 else { return nil }
        return 100 * Double(total - idle) / Double(total)
    }
}
