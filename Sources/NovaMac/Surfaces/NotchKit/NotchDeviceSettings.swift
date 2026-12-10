import AppKit
import SwiftUI

/// Behavior rows for the notch HUD: the toggle and, while it lacks the grant, the Accessibility row.
struct NotchHUDSettingsRows: View {
    @Bindable var store: AppStore
    @State private var trusted = VolumeKeyTap.trusted

    private var enabled: Bool { store.document.notch.volumeHUDEnabled }

    var body: some View {
        Toggle(isOn: Binding(get: { enabled }, set: { value in
            var preferences = store.document.notch
            preferences.volumeHUDEnabled = value
            store.setNotchPreferences(preferences)
            if value && !VolumeKeyTap.trusted { NotchDeviceHub.shared.requestHUDTrust() }
        })) {
            Label(L("notch.hud"), systemImage: "speaker.wave.2.fill")
        }
        .toggleStyle(.nova)
        if enabled {
            NotchPermissionRow(granted: trusted, symbol: "accessibility", text: L(trusted ? "permission.accessibility.allowed" : "permission.accessibility"),
                               action: L("permission.allow")) { NotchDeviceHub.shared.requestHUDTrust() }
                .task(id: trusted) {
                    // No notification exists for this grant; look every two seconds while this row waits for it.
                    while !trusted, !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(2))
                        if VolumeKeyTap.trusted {
                            trusted = true
                            NotchDeviceHub.shared.apply()
                        }
                    }
                }
        }
    }
}

/// Module permission rows: calendar access and Bluetooth, shown while their module is on.
struct NotchModulePermissionRows: View {
    @Bindable var store: AppStore
    /// Limits the rows to one module's (its settings sheet); nil shows every enabled module's.
    var only: NotchContent? = nil
    private var calendar: CalendarProvider { CalendarProvider.shared }
    private var bluetooth: BluetoothController { BluetoothController.shared }
    private var enabled: [NotchContent] { store.document.notch.enabledContents.filter { only == nil || $0 == only } }

    var body: some View {
        if enabled.contains(.calendar) {
            NotchPermissionRow(granted: calendar.access == .allowed, symbol: "calendar",
                               text: L(calendar.access == .allowed ? "calendar.allowed"
                                       : calendar.access == .denied ? "calendar.denied" : "calendar.permission"),
                               action: L(calendar.access == .denied ? "settings.systemSettings" : "permission.allow")) {
                PermissionCenter.shared.prime(.calendar) { if $0 { calendar.startIfAllowed() } }
            }
            // Google calendars reach EventKit once the account is added in System Settings; no OAuth here.
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(L("calendar.google")).foregroundStyle(.secondary)
                Spacer()
                Button(L("calendar.google.add")) { NSWorkspace.shared.open(CalendarProvider.internetAccountsURL) }
            }
            .accessibilityElement(children: .combine)
        }
        if enabled.contains(.audio) {
            NotchPermissionRow(granted: bluetooth.access == .allowed, symbol: "wave.3.right",
                               text: L(bluetooth.access == .allowed ? "bluetooth.allowed" : "bluetooth.permission"),
                               action: L(bluetooth.access == .denied ? "settings.systemSettings" : "permission.allow")) {
                PermissionCenter.shared.prime(.bluetooth) { if $0 { bluetooth.startIfAllowed() } }
            }
        }
    }
}

/// Icon, status and one action; a check replaces the action once granted.
struct NotchPermissionRow: View {
    let granted: Bool
    let symbol: String
    let text: String
    let action: String
    let run: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : symbol)
                .foregroundStyle(granted ? Color.green : .secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(text).foregroundStyle(granted ? .primary : .secondary)
            Spacer()
            if !granted { Button(action, action: run) }
        }
        .accessibilityElement(children: .combine)
    }
}
