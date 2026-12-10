import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Clipboard history settings, shown while the notch's Clipboard tab is on: system access state,
/// retention, persistence, hot key, screenshots, excluded apps and clear.
struct ClipboardSettingsSection: View {
    @Bindable var store: AppStore
    @State private var access = ClipboardMonitor.access
    private var clipboard: ClipboardStore { ClipboardStore.shared }

    var body: some View {
        Section(L("notch.content.clipboard")) {
            accessRow
            Picker(selection: Binding(get: { clipboard.settings.retention },
                                      set: { value in clipboard.updateSettings { $0.retention = value } })) {
                ForEach(ClipboardRetention.allCases, id: \.self) { retention in
                    Text(L("clipboard.retention." + retention.rawValue)).tag(retention)
                }
            } label: {
                Label(L("clipboard.retention"), systemImage: "clock.arrow.circlepath")
            }
            .pickerStyle(.segmented)
            Toggle(isOn: Binding(get: { clipboard.settings.pinnedOnlyPersistent },
                                 set: { value in clipboard.updateSettings { $0.pinnedOnlyPersistent = value } })) {
                Label(L("clipboard.pinnedOnly"), systemImage: "pin")
            }
            .toggleStyle(.nova)
            Toggle(isOn: Binding(get: { clipboard.settings.hotKeyEnabled },
                                 set: { value in clipboard.updateSettings { $0.hotKeyEnabled = value } })) {
                HStack(spacing: 8) {
                    Label(L("clipboard.hotKey"), systemImage: "keyboard")
                    Text("⌃⌥V").font(.system(.body, design: .rounded).weight(.semibold)).foregroundStyle(.secondary)
                    if clipboard.hotKeyUnavailable {
                        Label(L("clipboard.hotKey.taken"), systemImage: "exclamationmark.triangle.fill")
                            .labelStyle(.titleAndIcon).foregroundStyle(.orange).font(.caption)
                    }
                }
            }
            .toggleStyle(.nova)
            screenshotRows
            excludedApps
            LabeledContent {
                Button(L("clipboard.clear"), role: .destructive) { clipboard.clearUnpinned() }
                    .disabled(!clipboard.entries.contains { !$0.pinned })
            } label: {
                Label(clipboard.entries.count.formatted(.number.locale(store.locale)) + " " + L("clipboard.items"),
                      systemImage: "doc.on.clipboard")
            }
        }
        .onAppear { clipboard.load() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Changed in System Settings while Nova was in the background.
            access = ClipboardMonitor.access
            // The save folder may have changed in the Screenshot app.
            ScreenshotWatcher.shared.refreshScope()
        }
    }

    // MARK: Screenshots

    @ViewBuilder private var screenshotRows: some View {
        Toggle(isOn: Binding(get: { clipboard.settings.captureScreenshots },
                             set: { value in clipboard.updateSettings { $0.captureScreenshots = value } })) {
            HStack(spacing: 8) {
                Label(L("clipboard.screenshot.capture"), systemImage: "camera.viewfinder")
                if clipboard.settings.captureScreenshots && clipboard.screenshotsUnavailable {
                    Label(L("clipboard.screenshot.unavailable"), systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(.titleAndIcon).foregroundStyle(.orange).font(.caption)
                }
            }
        }
        .toggleStyle(.nova)
        LabeledContent {
            Button(L("clipboard.screenshot.openApp")) {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: ClipboardCoordinator.screenshotAppPath),
                                                   configuration: NSWorkspace.OpenConfiguration())
            }
        } label: {
            Label(L("clipboard.screenshot.thumbnail"), systemImage: "rectangle.bottomthird.inset.filled")
        }
    }

    /// The system's Paste from Other Apps state for Nova, as AppKit reports it.
    @ViewBuilder private var accessRow: some View {
        if access != .notApplicable {
            HStack(spacing: 10) {
                Image(systemName: accessSymbol).foregroundStyle(accessColor).frame(width: 20).accessibilityHidden(true)
                Text(L("clipboard.access")).foregroundStyle(.secondary)
                Spacer()
                Text(L("clipboard.access." + accessKey)).foregroundStyle(access == .denied ? Color.orange : .primary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var accessKey: String {
        switch access {
        case .notApplicable, .systemDefault: "default"
        case .ask: "ask"
        case .allowed: "allowed"
        case .denied: "denied"
        }
    }

    private var accessSymbol: String {
        switch access {
        case .allowed: "checkmark.circle.fill"
        case .denied: "hand.raised.fill"
        default: "questionmark.circle"
        }
    }

    private var accessColor: Color {
        switch access {
        case .allowed: .green
        case .denied: .orange
        default: .secondary
        }
    }

    // MARK: Excluded apps

    @ViewBuilder private var excludedApps: some View {
        DisclosureGroup {
            ForEach(clipboard.settings.excludedBundleIDs, id: \.self) { bundleID in
                HStack(spacing: 10) {
                    if let icon = clipboard.appIcon(bundleID: bundleID) {
                        Image(nsImage: icon).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
                    } else {
                        Image(systemName: "app.dashed").frame(width: 20, height: 20).foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    Text(Self.appName(bundleID)).lineLimit(1)
                    Spacer()
                    Button {
                        clipboard.updateSettings { $0.excludedBundleIDs.removeAll { $0 == bundleID } }
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L("clipboard.excluded.remove") + ", " + Self.appName(bundleID))
                }
            }
            Button { addApps() } label: { Label(L("clipboard.excluded.add"), systemImage: "plus") }
                .buttonStyle(.borderless)
        } label: {
            Label(L("clipboard.excluded") + " (" + clipboard.settings.excludedBundleIDs.count.formatted(.number.locale(store.locale)) + ")",
                  systemImage: "lock.shield")
        }
    }

    private static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func addApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = L("clipboard.excluded.add")
        guard panel.runModal() == .OK else { return }
        let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        guard !ids.isEmpty else { return }
        clipboard.updateSettings { $0.excludedBundleIDs += ids }
    }
}
