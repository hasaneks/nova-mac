import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct KeySoundSettingsView: View {
    @Bindable var store: AppStore
    private var controller: KeySoundController { .shared }
    private var outputs: OutputDeviceController { .shared }
    private var preferences: KeySoundPreferences { store.document.keySound }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { preferences.enabled }, set: { enabled in
                    update { $0.enabled = enabled }
                    // Turning the module on is the request for access; launch never prompts.
                    if enabled, !KeyEventListener.hasAccess { PermissionCenter.shared.prime(.inputMonitoring) }
                })) { Label(L("keySound.title"), systemImage: "keyboard") }
                    .toggleStyle(.nova)
                accessRow
                KeyDetectionRow()
            }

            Section {
                HStack(spacing: 8) {
                    ForEach(KeySoundPack.allCases, id: \.self) { packTile($0) }
                    Button { controller.preview(preferences.pack) } label: {
                        Image(systemName: "play.fill").font(.system(size: 14, weight: .semibold))
                            .frame(width: 40, height: 40)
                    }
                    .help(L("routine.preview"))
                    .accessibilityLabel(L("routine.preview"))
                }
                LabeledContent {
                    HStack(spacing: 8) {
                        Slider(value: binding(\.volume), in: KeySoundPreferences.volumeRange)
                            .labelsHidden()
                            .accessibilityLabel(L("keySound.volume"))
                            .accessibilityValue(Text(preferences.volume, format: .percent.precision(.fractionLength(0))))
                        Text(preferences.volume, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                } label: { Label(L("keySound.volume"), systemImage: "speaker.wave.2") }
                Toggle(isOn: binding(\.pressOnly)) { Label(L("keySound.pressOnly"), systemImage: "arrow.down.circle") }
                    .toggleStyle(.nova)
                Toggle(isOn: binding(\.roomEcho)) { Label(L("keySound.roomEcho"), systemImage: "dot.radiowaves.right") }
                    .toggleStyle(.nova)
                Toggle(isOn: binding(\.modifierSounds)) { Label(L("keySound.modifiers"), systemImage: "shift") }
                    .toggleStyle(.nova)
                Picker(selection: binding(\.outputDeviceUID)) {
                    Label(L("keySound.output.system"), systemImage: "speaker.wave.2").tag(String?.none)
                    if !outputs.devices.isEmpty { Divider() }
                    ForEach(outputs.devices) { device in
                        Label(device.name, systemImage: device.symbol).tag(String?.some(device.uid))
                    }
                    // A saved device that is unplugged stays selected; sound falls back to the default meanwhile.
                    if let uid = preferences.outputDeviceUID, !outputs.devices.contains(where: { $0.uid == uid }) {
                        Label(uid, systemImage: "speaker.slash").tag(String?.some(uid))
                    }
                } label: { Label(L("audio.output"), systemImage: "hifispeaker") }
            } header: { Text(L("keySound.pack")) }

            Section {
                Toggle(isOn: binding(\.muteDuringCalls)) { Label(L("keySound.muteCalls"), systemImage: "phone") }
                    .toggleStyle(.nova)
                if let app = controller.callMuteApp { CallMuteRow(identity: AppIdentity(bundleID: app)) }
                Toggle(isOn: binding(\.respectQuietHours)) { Label(L("routine.quietHours"), systemImage: "moon") }
                    .toggleStyle(.nova)
            } header: { Text(L("keySound.rules")) }

            Section {
                ForEach(preferences.excludedBundleIDs, id: \.self) { bundleID in
                    excludedRow(bundleID)
                }
                HStack {
                    Button { chooseApps() } label: { Label(L("keySound.addApp"), systemImage: "plus") }
                    if let recent = controller.recentAppBundleID, !preferences.isExcluded(recent) {
                        let app = AppIdentity(bundleID: recent)
                        Button { update { $0.exclude(recent) } } label: {
                            HStack(spacing: 6) {
                                Image(nsImage: app.icon).resizable().frame(width: 16, height: 16).accessibilityHidden(true)
                                Text(app.name)
                            }
                        }
                        .help(L("keySound.addRecent"))
                        .accessibilityLabel(L("keySound.addRecent") + ", " + app.name)
                    }
                }
            } header: { Text(L("keySound.excluded")) }
        }
        .formStyle(.grouped)
        .onAppear { outputs.viewAppeared() }
        .onDisappear { outputs.viewDisappeared() }
    }

    // MARK: Rows

    private var accessRow: some View {
        let mode = controller.listenMode
        let symbol = switch mode {
        case .inputMonitoring, .accessibility: "checkmark.circle.fill"
        case .none: controller.hasAccess ? "pause.circle" : "lock"
        }
        let title = switch mode {
        case .inputMonitoring: L("keySound.listen.inputMonitoring")
        case .accessibility: L("keySound.listen.accessibility")
        case .none: L(controller.hasAccess ? "keySound.listen.off" : "keySound.access.needed")
        }
        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(mode != .none ? Color.green : .secondary)
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(mode != .none ? .primary : .secondary)
            Spacer()
            if !controller.hasAccess {
                Button(L("permission.allow")) { PermissionCenter.shared.prime(.inputMonitoring) }
                Button(L("settings.systemSettings")) { NSWorkspace.shared.open(KeyEventListener.inputMonitoringSettingsURL) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func packTile(_ pack: KeySoundPack) -> some View {
        let selected = preferences.pack == pack
        return Button {
            update { $0.pack = pack }
            controller.preview(pack)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: Self.symbol(pack)).font(.system(size: 18, weight: .medium))
                    .frame(height: 22)
                Text(L("keySound.pack." + pack.rawValue)).font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("keySound.pack." + pack.rawValue))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    static func symbol(_ pack: KeySoundPack) -> String {
        switch pack {
        case .linear: "arrow.down.to.line"
        case .tactile: "hand.tap"
        case .clicky: "cursorarrow.click.2"
        case .typewriter: "text.cursor"
        }
    }

    private func excludedRow(_ bundleID: String) -> some View {
        let app = AppIdentity(bundleID: bundleID)
        return HStack(spacing: 10) {
            Image(nsImage: app.icon).resizable().frame(width: 22, height: 22).accessibilityHidden(true)
            Text(app.name)
            Spacer()
            Button { update { $0.include(bundleID) } } label: { Image(systemName: "minus.circle.fill").font(.title3) }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L("shelf.remove"))
                .accessibilityLabel(L("shelf.remove") + ", " + app.name)
        }
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK else { return }
        let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        update { preferences in ids.forEach { preferences.exclude($0) } }
    }

    // MARK: Editing

    private func update(_ change: (inout KeySoundPreferences) -> Void) {
        var updated = store.document.keySound
        change(&updated)
        store.updateKeySoundPreferences(updated)
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<KeySoundPreferences, Value>) -> Binding<Value> {
        Binding(get: { store.document.keySound[keyPath: keyPath] }, set: { value in
            update { $0[keyPath: keyPath] = value }
        })
    }
}

/// A dot that flashes when the detected-key count changes; dim while nothing listens.
/// Its own view, so a key event redraws this row only, not the whole settings page.
private struct KeyDetectionRow: View {
    private var controller: KeySoundController { .shared }

    /// Lights for every key event that reaches the controller; shows the count only, never the key.
    var body: some View {
        HStack(spacing: 10) {
            KeyDetectionDot(count: controller.detectedCount, active: controller.isListening)
            Text(L("keySound.detected"))
                .foregroundStyle(controller.isListening ? .primary : .secondary)
            Text(controller.detectedCount, format: .number)
                .monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            if let result = controller.testResult { testResultLabel(result) }
            pauseButton
            Button(L("keySound.test")) { controller.test() }
        }
        .accessibilityElement(children: .contain)
    }

    /// Silences Nova's key sound for 10 s, so a sound still heard while typing comes from somewhere else.
    private var pauseButton: some View {
        let left = controller.pauseRemaining
        let title = left > 0 ? String(format: L("keySound.pause.remaining"), left) : L("keySound.pause")
        return Button { controller.togglePause() } label: {
            Label(title, systemImage: left > 0 ? "speaker.slash.fill" : "speaker.slash").monospacedDigit()
        }
        .controlSize(.small)
        .tint(left > 0 ? .orange : nil)
        .disabled(!controller.isListening && left == 0)
        .accessibilityLabel(title)
    }

    private func testResultLabel(_ result: KeySoundController.TestResult) -> some View {
        let (symbol, key, tint): (String, String, Color) = switch result {
        case .played: ("speaker.wave.2.fill", "keySound.test.played", .green)
        case .failed: ("speaker.slash.fill", "keySound.test.failed", .orange)
        case .muted(.disabled): ("power", "keySound.muted.disabled", .secondary)
        case .muted(.excludedApp): ("app.badge.checkmark", "keySound.muted.excludedApp", .secondary)
        case .muted(.quietHours): ("moon.fill", "routine.quietNow", .secondary)
        case .muted(.call): ("phone.fill", "keySound.muted.call", .secondary)
        case .muted(.paused): ("speaker.slash.fill", "keySound.muted.paused", .secondary)
        }
        let app = result == .muted(.call) ? controller.callMuteApp.map { AppIdentity(bundleID: $0).name } : nil
        return Label(app.map { L(key) + " · " + $0 } ?? L(key), systemImage: symbol)
            .font(.callout)
            .foregroundStyle(tint)
            .transition(.opacity)
    }
}

private struct KeyDetectionDot: View {
    let count: Int
    let active: Bool
    @State private var lit = false

    var body: some View {
        Circle()
            .fill(lit ? Color.green : Color.secondary.opacity(active ? 0.45 : 0.2))
            .frame(width: 9, height: 9)
            .scaleEffect(lit ? 1.25 : 1)
            .frame(width: 18)
            .accessibilityHidden(true)
            .onChange(of: count) {
                lit = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    withAnimation(.easeOut(duration: 0.35)) { lit = false }
                }
            }
    }
}

/// Keys are silent because a call is running: the app's icon and name, so the mute is never a mystery.
private struct CallMuteRow: View {
    let identity: AppIdentity

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.slash.fill").foregroundStyle(.orange).frame(width: 18).accessibilityHidden(true)
            Image(nsImage: identity.icon).resizable().frame(width: 18, height: 18).accessibilityHidden(true)
            Text(L("keySound.muted.call") + " · " + identity.name)
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Name and icon for a bundle ID; an app that is no longer installed shows its ID and a generic icon.
struct AppIdentity {
    let name: String
    let icon: NSImage

    /// Rows build an identity in their bodies on every render; LaunchServices and the icon are read once per app.
    @MainActor private static var cache: [String: AppIdentity] = [:]

    @MainActor init(bundleID: String) {
        if let cached = Self.cache[bundleID] { self = cached; return }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            icon = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            name = bundleID
            icon = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        Self.cache[bundleID] = self
    }
}
