import SwiftUI

/// One macOS notification permission covers routines, prayer and services, so every settings
/// page shows the same row: a check when allowed, a request button only when undecided,
/// and a shortcut to System Settings when denied.
struct NotificationPermissionRow: View {
    @Bindable var store: AppStore
    var deliveryFailed = false

    private var status: String { store.routineNotifications.permissionStatus }
    private var allowed: Bool { status == "routine.permission.allowed" }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: allowed ? "checkmark.circle.fill" : status == "routine.permission.denied" ? "bell.slash" : "bell")
                .foregroundStyle(allowed ? Color.green : .secondary)
                .accessibilityHidden(true)
            Text(L(deliveryFailed ? "routine.notification.failed" : status))
                .foregroundStyle(allowed ? .primary : .secondary)
            Spacer()
            switch status {
            case "routine.permission.allowed": EmptyView()
            case "routine.permission.denied", "routine.permission.soundDisabled":
                Button(L("settings.systemSettings")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                }
            default:
                Button(L("routine.permission.request")) {
                    PermissionCenter.shared.prime(.notifications) { _ in Task { await refresh() } }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user may have changed the permission in System Settings meanwhile.
            Task { await refresh() }
        }
    }

    private func refresh() async {
        await store.routineNotifications.refreshPermission()
        await store.healthNotifications.refreshPermission()
    }
}
