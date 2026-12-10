import Foundation
import Observation
import ServiceManagement

/// Login item state comes from the system (`SMAppService`), never from the Nova document,
/// so a user change in System Settings > General > Login Items is reflected on refresh.
@MainActor @Observable final class LaunchAtLogin {
    static let shared = LaunchAtLogin()
    private(set) var isEnabled = false
    private(set) var requiresApproval = false
    private(set) var failed = false

    /// False until the first read returns; the switch waits instead of showing a guess.
    private(set) var known = false
    @ObservationIgnored private var reading: Task<Void, Never>?

    private init() { refresh() }

    /// `SMAppService.status` is a synchronous round trip to the system's login item service, which can take
    /// noticeably long on some Macs; it is read off the main thread so opening Settings never waits for it.
    func refresh() {
        guard reading == nil else { return }
        reading = Task { @MainActor [weak self] in
            let status = await Task.detached(priority: .userInitiated) { SMAppService.mainApp.status }.value
            guard let self else { return }
            reading = nil
            apply(status)
        }
    }

    private func apply(_ status: SMAppService.Status) {
        if isEnabled != (status == .enabled) { isEnabled = status == .enabled }
        if requiresApproval != (status == .requiresApproval) { requiresApproval = status == .requiresApproval }
        if !known { known = true }
    }

    func set(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            failed = false
        } catch {
            failed = true
        }
        reading?.cancel(); reading = nil
        refresh()
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
