import AppKit
import IOKit.pwr_mgt
import Observation

/// "Keep awake": one power assertion that stops idle display (and so system) sleep while held.
/// Started only by the user, released on expiry, on stop and on quit; never persisted across launches.
/// Lid close, the Apple menu's Sleep and low battery still sleep the Mac as usual.
@MainActor @Observable final class KeepAwakeController {
    private(set) var session: KeepAwakeSession?
    var isActive: Bool { session != nil }
    @ObservationIgnored private var assertion: IOPMAssertionID?
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    @ObservationIgnored private var observers: SystemWorkspaceObservers?

    static let assertionName = "Nova keep awake" as CFString

    init() {
        let center = NSWorkspace.shared.notificationCenter
        // The expiry sleep may run late across system sleep; settle it as soon as the Mac wakes.
        let wake = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.expireIfNeeded() }
        }
        observers = SystemWorkspaceObservers(center: center, tokens: [wake])
    }

    /// Replaces any running hold. Returns false when the request is empty or the assertion is refused.
    @discardableResult func start(_ duration: KeepAwakeDuration, now: Date = Date()) -> Bool {
        guard let next = KeepAwakeSession(duration, now: now) else { return false }
        if assertion == nil {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                     IOPMAssertionLevel(kIOPMAssertionLevelOn), Self.assertionName, &id)
            guard result == kIOReturnSuccess else { stop(); return false }
            assertion = id
        }
        session = next
        scheduleExpiry()
        return true
    }

    func stop() {
        expiryTask?.cancel()
        expiryTask = nil
        if let assertion { IOPMAssertionRelease(assertion) }
        assertion = nil
        session = nil
    }

    private func scheduleExpiry() {
        expiryTask?.cancel()
        guard let remaining = session?.remaining(at: Date()) else { expiryTask = nil; return }
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled else { return }
            self?.expireIfNeeded()
        }
    }

    private func expireIfNeeded() {
        guard let session else { return }
        if session.isExpired(at: Date()) { stop() } else { scheduleExpiry() }
    }

    #if DEBUG
    /// Gallery renders show a session without holding a real assertion.
    func galleryFixture(_ session: KeepAwakeSession?) {
        stop()
        self.session = session
    }

    /// Whether macOS lists this process's assertion right now (`--keep-awake-probe`).
    var assertionRegistered: Bool {
        var list: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&list) == kIOReturnSuccess,
              let byProcess = list?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        let mine = byProcess[NSNumber(value: ProcessInfo.processInfo.processIdentifier)] ?? []
        return mine.contains { $0[kIOPMAssertionNameKey] as? String == Self.assertionName as String }
    }
    #endif
}
