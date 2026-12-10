import AppKit
import SwiftUI

// The Notch page's Behavior, Appearance and Displays sub-pages.

private extension AppStore {
    func notchBinding<Value>(_ keyPath: WritableKeyPath<NotchPreferences, Value>) -> Binding<Value> {
        Binding(get: { self.document.notch[keyPath: keyPath] }, set: { value in self.editNotch { $0[keyPath: keyPath] = value } })
    }
}

struct NotchBehaviorPage: View {
    @Bindable var store: AppStore
    private var theme: Theme { store.mode.theme }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            NotchCardSection(title: L("notch.behavior.opening"), theme: theme) {
                NotchChoiceRow(title: L("notch.clickAction"), symbol: "cursorarrow.click", color: .blue,
                               selection: store.notchBinding(\.clickAction),
                               choices: NotchClickAction.allCases.map { .init(value: $0, title: L("notch.clickAction." + $0.rawValue), symbol: clickSymbol($0)) })
                NotchChoiceRow(title: L("notch.hoverAction"), symbol: "cursorarrow.rays", color: .indigo,
                               selection: store.notchBinding(\.hoverAction),
                               choices: NotchHoverAction.allCases.map { .init(value: $0, title: L("notch.hoverAction." + $0.rawValue), symbol: hoverSymbol($0)) })
                NotchRow(title: L("notch.hoverDelay"), symbol: "cursorarrow.motionlines", color: .purple) {
                    HStack(spacing: 10) {
                        Slider(value: Binding(get: { Double(store.document.notch.hoverDelayMilliseconds) }, set: { value in
                            store.editNotch { $0.hoverDelayMilliseconds = Int(value.rounded()) }
                        }), in: Double(NotchPreferences.hoverDelayRange.lowerBound)...Double(NotchPreferences.hoverDelayRange.upperBound), step: 20)
                        .frame(width: 170)
                        .accessibilityLabel(L("notch.hoverDelay"))
                        .accessibilityValue(hoverDelayText)
                        Text(hoverDelayText).monospacedDigit().foregroundStyle(.secondary)
                            .font(.system(size: 12))
                            .frame(width: 58, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                }
                NotchRow(title: L("notch.autoClose"), symbol: "timer", color: .orange) {
                    HStack(spacing: 8) {
                        Text(autoCloseText).monospacedDigit().foregroundStyle(.secondary).font(.system(size: 12))
                            .contentTransition(.numericText())
                            .accessibilityHidden(true)
                        Stepper(L("notch.autoClose"), value: store.notchBinding(\.pinTimeoutSeconds), in: NotchPreferences.pinTimeoutRange, step: 1)
                            .labelsHidden()
                            .accessibilityValue(autoCloseText)
                    }
                }
            }
            .novaRiseIn(0)
            NotchCardSection(title: L("notch.behavior.gestures"), theme: theme) {
                NotchToggleRow(title: L("notch.gestures"), symbol: "hand.draw", color: .teal, isOn: store.notchBinding(\.gesturesEnabled))
                NotchToggleRow(title: L("notch.reverseSwipe"), symbol: "arrow.left.arrow.right", color: .cyan, isOn: store.notchBinding(\.reverseSwipe))
                    .disabled(!store.document.notch.gesturesEnabled)
                NotchToggleRow(title: L("notch.haptics"), symbol: "hand.tap", color: .pink, isOn: store.notchBinding(\.hapticsEnabled))
            }
            .novaRiseIn(1)
            NotchCardSection(title: L("notch.behavior.activity"), theme: theme) {
                NotchHUDSettingsRows(store: store).environment(\.notchRowTint, .indigo)
                NotchToggleRow(title: L("notch.downloadActivity"), symbol: "arrow.down.circle", color: .blue, isOn: store.notchBinding(\.downloadActivity))
                if store.document.notch.downloadActivity, DownloadMonitor.shared.access == .denied {
                    LabeledContent {
                        Button(L("notch.downloadActivity.openSettings")) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.novaPlain(store.sceneAppearance.accent.color))
                    } label: {
                        Label(L("notch.downloadActivity.denied"), systemImage: "lock").environment(\.notchRowTint, .gray)
                            .foregroundStyle(.secondary)
                    }
                }
                NotchToggleRow(title: L("notch.hideInFullScreen"), symbol: "arrow.up.left.and.arrow.down.right", color: .gray,
                               isOn: store.notchBinding(\.hideInFullScreen))
                NotchRow(title: L("notch.tabMemory"), symbol: "clock.arrow.circlepath", color: .green) {
                    Picker(L("notch.tabMemory"), selection: store.notchBinding(\.tabMemoryMinutes)) {
                        ForEach(NotchTabMemory<String>.windowChoices, id: \.self) { minutes in
                            Text(tabMemoryText(minutes)).tag(minutes)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            .novaRiseIn(2)
            NotchCardSection(title: L("notch.behavior.shortcuts"), theme: theme) {
                LauncherSettingsSection(store: store).environment(\.notchRowTint, .gray)
            }
            .novaRiseIn(3)
        }
    }

    private func tabMemoryText(_ minutes: Int) -> String {
        guard minutes > 0 else { return L("notch.tabMemory.never") }
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.minutes], width: .abbreviated).locale(store.locale))
    }

    private var autoCloseText: String {
        let seconds = store.document.notch.pinTimeoutSeconds
        guard seconds > 0 else { return L("notch.autoClose.now") }
        return Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated).locale(store.locale))
    }

    private var hoverDelayText: String {
        Duration.milliseconds(store.document.notch.hoverDelayMilliseconds)
            .formatted(.units(allowed: [.milliseconds], width: .abbreviated).locale(store.locale))
    }

    private func clickSymbol(_ action: NotchClickAction) -> String {
        switch action {
        case .open: "rectangle.expand.vertical"
        case .pin: "pin"
        case .playPause: "playpause"
        }
    }

    private func hoverSymbol(_ action: NotchHoverAction) -> String {
        switch action {
        case .peek: "rectangle.compress.vertical"
        case .open: "rectangle.expand.vertical"
        }
    }
}

struct NotchAppearancePage: View {
    @Bindable var store: AppStore
    /// The display picked under the preview; the size card edits it.
    let displayID: String
    /// Opened from the display's size link: the size card starts on that display.
    var sizeForDisplay = false
    private var theme: Theme { store.mode.theme }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            NotchCardSection(title: L("notch.tabBar"), theme: theme) {
                NotchTabBarPlacementPicker(selection: Binding(get: { store.document.notch.tabBarPlacement },
                                                              set: { placement in store.editNotch { $0.chooseTabBarPlacement(placement) } }))
            }
            .novaRiseIn(0)
            NotchCardSection(title: L("notch.appearance.content"), theme: theme) {
                NotchToggleRow(title: L("notch.hideSensitiveData"), symbol: "eye.slash", color: .gray, isOn: store.notchBinding(\.hideSensitiveData))
                NotchChoiceRow(title: L("notch.routineWings"), symbol: "eye", color: .red,
                               selection: store.notchBinding(\.routineWings),
                               choices: NotchRoutineWings.allCases.map { .init(value: $0, title: L("notch.routineWings." + $0.rawValue),
                                                                              symbol: $0 == .pulse ? "waveform.path" : "infinity") })
            }
            .novaRiseIn(1)
            NotchSizeSection(store: store, displayID: displayID, startsOnDisplay: sizeForDisplay)
                .novaRiseIn(2)
        }
    }
}

/// Panel size for every display, or for the display picked under the preview.
struct NotchSizeSection: View {
    @Bindable var store: AppStore
    let displayID: String
    var startsOnDisplay = false
    @State private var scope: Scope
    private enum Scope: Hashable { case shared, display }

    init(store: AppStore, displayID: String, startsOnDisplay: Bool = false) {
        self.store = store
        self.displayID = displayID
        self.startsOnDisplay = startsOnDisplay
        _scope = State(initialValue: startsOnDisplay || store.document.notch.hasOwnSize(displayID) ? .display : .shared)
    }

    private var theme: Theme { store.mode.theme }
    private var display: DisplayInfo? { store.displays.first { $0.id == displayID } }
    private var scopeID: String? { scope == .display ? displayID : nil }
    private var size: NotchSize { store.document.notch.size(for: scopeID) }
    private var hasHousing: Bool { (display?.notchHeight ?? 0) > 0 }
    /// The width "Auto" gives on the picked display.
    private var autoWidth: Int {
        Int(NotchSizing.expandedWidth(cutoutWidth: display?.notchWidth ?? 0, screenWidth: display?.width ?? 1512,
                                      size: NotchSize(maxBodyHeight: size.maxBodyHeight)).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            sizeCard
            bandCard
        }
        .animation(.snappy(duration: 0.25), value: scope)
        .onDisappear { AppRuntime.shared.holdNotchOpen(displayID: nil, false) }
        // Another display picked under the preview: its own size if it has one, else the shared one.
        .onChange(of: displayID) { _, id in
            scope = startsOnDisplay || store.document.notch.hasOwnSize(id) ? .display : .shared
        }
    }

    private var sizeCard: some View {
        NotchCardSection(title: L("notch.size"), theme: theme) {
            HStack(spacing: 10) {
                NotchSegmentedControl(selection: $scope, items: [
                    .init(value: .shared, title: L("notch.size.allDisplays"), symbol: "rectangle.on.rectangle"),
                    .init(value: .display, title: display?.name ?? L("notch.size.thisDisplay"),
                          symbol: hasHousing ? "laptopcomputer" : "display")
                ], compact: true)
                .fixedSize()
                .accessibilityLabel(L("notch.size.scope"))
                Spacer(minLength: 8)
                if scope == .display, store.document.notch.hasOwnSize(displayID) {
                    Button {
                        store.editNotch { $0.resetSize(for: displayID) }
                    } label: {
                        Label(L("notch.size.reset"), systemImage: "arrow.counterclockwise").font(.system(size: 12))
                    }
                    .buttonStyle(.novaPlain(store.sceneAppearance.accent.color))
                    .transition(.opacity)
                }
            }
            NotchRow(title: L("notch.size.width"), symbol: "arrow.left.and.right", color: .blue) {
                HStack(spacing: 10) {
                    Toggle(L("notch.size.auto"), isOn: Binding(get: { size.expandedWidth == nil }, set: { auto in
                        edit { $0.expandedWidth = auto ? nil : autoWidth.clamped(to: NotchSize.expandedWidthRange) }
                    }))
                    .toggleStyle(.button).controlSize(.small)
                    .accessibilityLabel(L("notch.size.auto"))
                    slider(L("notch.size.width"), value: size.expandedWidth ?? autoWidth, range: NotchSize.expandedWidthRange, step: 10,
                           text: size.expandedWidth.map(String.init) ?? L("notch.size.auto")) { value in
                        edit { $0.expandedWidth = value }
                    }
                }
            }
            NotchRow(title: L("notch.size.height"), symbol: "arrow.up.and.down", color: .indigo) {
                slider(L("notch.size.height"), value: size.maxBodyHeight, range: NotchSize.maxBodyHeightRange, step: 10,
                       text: String(size.maxBodyHeight)) { value in edit { $0.maxBodyHeight = value } }
            }
        }
    }

    /// Narrowest closed width the picked display allows: its camera housing.
    private var closedRange: ClosedRange<Int> {
        let housing = Int((display?.notchWidth ?? 0).rounded(.up))
        return max(NotchSize.idleWidthRange.lowerBound, min(housing, NotchSize.idleWidthRange.upperBound))...NotchSize.idleWidthRange.upperBound
    }
    private var closedWidth: Int {
        Int(NotchSizing.closedWidth(cutoutWidth: display?.notchWidth ?? 0, size: size).rounded())
    }

    /// The closed notch: its width on every screen (idle, live-activity wings and the peek row's floor); the
    /// presets and the height only where no camera housing sets them. Sliding keeps the notch closed.
    private var bandCard: some View {
        NotchCardSection(title: L("notch.size.band"), theme: theme) {
            if !hasHousing { presetRow }
            NotchRow(title: L("notch.size.bandWidth"), symbol: "arrow.left.and.right.square", color: .gray) {
                slider(L("notch.size.bandWidth"), value: closedWidth, range: closedRange, step: 2,
                       text: String(closedWidth), holdsOpen: false) { value in edit { $0.idleWidth = value } }
            }
            if !hasHousing {
                NotchRow(title: L("notch.size.bandHeight"), symbol: "arrow.up.and.down.square", color: .gray) {
                    slider(L("notch.size.bandHeight"), value: size.idleHeight, range: NotchSize.idleHeightRange, step: 1,
                           text: String(size.idleHeight), holdsOpen: false) { value in edit { $0.idleHeight = value } }
                }
            }
        }
    }

    private var presetRow: some View {
            NotchRow(title: L("notch.size.preset"), symbol: "capsule", color: .gray) {
                NotchSegmentedControl(selection: Binding(get: { size.idlePreset }, set: { preset in
                    if let preset { edit { $0.apply(preset) } }
                }), items: NotchSize.IdlePreset.allCases.map {
                    .init(value: Optional($0), title: L("notch.size.preset." + $0.rawValue), symbol: presetSymbol($0))
                }, compact: true)
                .fixedSize()
                .accessibilityLabel(L("notch.size.preset"))
            }
    }

    /// The row's slider and its value; while an open-panel slider moves, the real notch stays open to show the size.
    private func slider(_ title: String, value: Int, range: ClosedRange<Int>, step: Double, text: String,
                        holdsOpen: Bool = true, set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 10) {
            Slider(value: Binding(get: { Double(value) }, set: { set(Int($0.rounded()).clamped(to: range)) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: step,
                   onEditingChanged: { editing in
                       if holdsOpen { AppRuntime.shared.holdNotchOpen(displayID: scopeID, editing) }
                   })
                .frame(width: 150)
                .accessibilityLabel(title)
                .accessibilityValue(text)
            Text(text).monospacedDigit().foregroundStyle(.secondary)
                .font(.system(size: 12))
                .frame(width: 40, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    /// Edits the scope's size; a display without its own size starts from the shared one.
    private func edit(_ change: (inout NotchSize) -> Void) {
        let id = scopeID
        store.editNotch { preferences in
            var size = preferences.size(for: id)
            change(&size)
            preferences.setSize(size, for: id)
        }
    }

    private func presetSymbol(_ preset: NotchSize.IdlePreset) -> String {
        switch preset {
        case .small: "s.circle"
        case .medium: "m.circle"
        case .large: "l.circle"
        }
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}

struct NotchDisplaysPage: View {
    @Bindable var store: AppStore
    /// Opens the size card for a display.
    var showSize: (String) -> Void = { _ in }
    private var theme: Theme { store.mode.theme }

    private func sizeLink(_ display: DisplayInfo) -> some View {
        let size = store.document.notch.size(for: display.id)
        let summary = size.expandedWidth.map(String.init) ?? L("notch.size.auto")
        return NotchRow(title: L("notch.size"), symbol: "arrow.up.left.and.arrow.down.right", color: .orange) {
            Button { showSize(display.id) } label: {
                HStack(spacing: 4) {
                    Text(summary).font(.system(size: 12)).monospacedDigit()
                    Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("notch.size") + ", " + display.name)
            .accessibilityValue(summary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            let builtIn = store.displays.filter { $0.notchHeight > 0 || $0.isBuiltIn }
            let others = store.displays.filter { $0.notchHeight == 0 && !$0.isBuiltIn }
            if store.displays.isEmpty {
                Label(L("notch.display.none"), systemImage: "display.trianglebadge.exclamationmark")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
            }
            if !builtIn.isEmpty {
                NotchCardSection(title: L("notch.display.builtIn"), theme: theme) {
                    ForEach(builtIn) { display in
                        if display.notchHeight > 0 {
                            NotchRow(title: display.name, symbol: "laptopcomputer", color: .indigo) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 16))
                                    .accessibilityLabel(L("settings.status.on"))
                            }
                        } else {
                            // No camera housing: the top panel is a choice, on by default.
                            NotchToggleRow(title: display.name, symbol: "laptopcomputer", color: .indigo,
                                           isOn: additionalBinding(display))
                        }
                    }
                }
                .novaRiseIn(0)
            }
            if !others.isEmpty {
                NotchCardSection(title: L("notch.additionalDisplays"), theme: theme) {
                    ForEach(others) { display in
                        NotchToggleRow(title: display.name, symbol: "display", color: .blue, isOn: additionalBinding(display))
                        if store.document.notch.additionalDisplayIDs.contains(display.id) {
                            sizeLink(display)
                        }
                    }
                }
                .novaRiseIn(1)
            }
        }
    }

    private func additionalBinding(_ display: DisplayInfo) -> Binding<Bool> {
        Binding(get: { store.document.notch.additionalDisplayIDs.contains(display.id) },
                set: { enabled in
                    store.editNotch { preferences in
                        preferences.additionalDisplayIDs.removeAll { $0 == display.id }
                        if enabled { preferences.additionalDisplayIDs.append(display.id) }
                    }
                })
    }
}
