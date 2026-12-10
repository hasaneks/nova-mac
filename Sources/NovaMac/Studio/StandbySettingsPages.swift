import SwiftUI
import UniformTypeIdentifiers

// The Standby page's four sub-pages.

// MARK: - Pages

/// The slideshow as an ordered list of page cards, the clock face, and the pages that can be added.
struct StandbyPagesTab: View {
    @Bindable var store: AppStore
    var session: StandbySession
    @State private var dragging: StandbyPage.ID?
    @Namespace private var pageMotion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var theme: Theme { store.mode.theme }
    private var preferences: StandbyPreferences { store.document.standby }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8) }
    private var available: [StandbyLayout] {
        let used = Set(preferences.playlist.map(\.layout))
        return StandbyLayout.allCases.filter { !used.contains($0) }
    }
    private var full: Bool { preferences.playlist.count >= StandbyPreferences.maxPages }
    /// The page the stage shows right now.
    private var currentID: StandbyPage.ID? {
        let pages = StandbyPlaylist.pages(store)
        return pages.isEmpty ? nil : pages[session.pageIndex % pages.count].id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            playlist
            VStack(alignment: .leading, spacing: 8) {
                header(L("standby.clockFace"))
                StandbyClockFacePicker(store: store, selection: store.standbyBinding(\.clockFace))
            }
            if !available.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    header(L("standby.addPage"))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        ForEach(available, id: \.self) { layout in addCard(layout) }
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private func header(_ title: String, trailing: String? = nil) -> some View {
        HStack {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let trailing {
                Text(trailing).font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
    }

    // MARK: Playlist

    private var playlist: some View {
        VStack(alignment: .leading, spacing: 8) {
            header(L("standby.pages"), trailing: "\(preferences.playlist.count)/\(StandbyPreferences.maxPages)")
            NovaCard(theme: theme, padding: 0) {
                ForEach(Array(preferences.playlist.enumerated()), id: \.element.id) { index, page in
                    if index > 0 {
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 154)
                    }
                    pageRow(page, index: index)
                        .onDrag {
                            dragging = page.id
                            return NSItemProvider(object: page.id.uuidString as NSString)
                        }
                        .onDrop(of: [.text], delegate: StandbyPageDropDelegate(target: page.id, dragging: $dragging) { move($0, before: page.id) })
                        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .top)),
                                                removal: .opacity.combined(with: .scale(scale: 0.9))))
                }
            }
        }
    }

    private func pageRow(_ page: StandbyPage, index: Int) -> some View {
        let count = preferences.playlist.count
        let name = L("standby.layout." + page.layout.rawValue)
        let current = page.id == currentID
        let note = status(page.layout, current: current)
        return HStack(spacing: 12) {
            Button {
                remove(page)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .red)
                    .font(.system(size: 17))
            }
            .buttonStyle(.plain)
            .disabled(count < 2)
            .opacity(count < 2 ? 0.35 : 1)
            .accessibilityLabel(L("standby.removePage") + ", " + name)
            .help(L("standby.removePage"))
            Button { jump(to: page) } label: {
                StandbyPageThumbnail(store: store, layout: page.layout, cornerRadius: 8)
                    .frame(width: 96, height: 96 * StandbyPageThumbnail.aspect)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(current ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.clear), lineWidth: 2)
                    }
                    .matchedGeometryEffect(id: page.layout, in: pageMotion)
            }
            .buttonStyle(StandbyPressableStyle())
            .accessibilityLabel(name)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                if let note {
                    Label(note.text, systemImage: note.symbol)
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(note.color)
                        .lineLimit(1)
                        .transition(.opacity)
                }
            }
            .animation(spring, value: current)
            Spacer(minLength: 8)
            StandbyDurationMenu(store: store, page: page)
                .disabled(!preferences.rotationEnabled || count < 2)
                .opacity(!preferences.rotationEnabled || count < 2 ? 0.45 : 1)
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.tertiary)
                .help(L("standby.moveDown"))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .contentShape(Rectangle())
        .opacity(dragging == page.id ? 0.5 : 1)
        .contextMenu {
            Button(L("standby.moveUp")) { move(page, by: -1) }.disabled(index == 0)
            Button(L("standby.moveDown")) { move(page, by: 1) }.disabled(index == count - 1)
            Divider()
            Button(L("standby.removePage"), role: .destructive) { remove(page) }.disabled(count < 2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
        .accessibilityActions {
            if index > 0 { Button(L("standby.moveUp") + ", " + name) { move(page, by: -1) } }
            if index < count - 1 { Button(L("standby.moveDown") + ", " + name) { move(page, by: 1) } }
        }
    }

    /// A short note under a page: what keeps it from showing, or that the stage shows it now.
    private func status(_ layout: StandbyLayout, current: Bool) -> (text: String, symbol: String, color: Color)? {
        switch StandbyPlaylist.state(of: layout, store: store) {
        case .hidden: (L("settings.status.off"), "eye.slash", .secondary)
        case .empty: (L("standby.page.needsLocation"), "location.slash", .orange)
        case .ready: current ? (L("standby.page.onScreen"), "play.fill", store.sceneAppearance.accent.color) : nil
        }
    }

    // MARK: Add

    private func addCard(_ layout: StandbyLayout) -> some View {
        let name = L("standby.layout." + layout.rawValue)
        return Button {
            withAnimation(spring) { store.editStandby { $0.playlist.append(StandbyPage(id: StandbyPage.stableID(for: layout), layout: layout)) } }
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                StandbyPageThumbnail(store: store, layout: layout, cornerRadius: 9)
                    .aspectRatio(1 / StandbyPageThumbnail.aspect, contentMode: .fit)
                    .matchedGeometryEffect(id: layout, in: pageMotion)
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    Image(systemName: "plus.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .green)
                        .font(.system(size: 17))
                }
                .padding(.horizontal, 2)
            }
            .padding(8)
            .background { NovaCardSurface(theme: theme, cornerRadius: 16) }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(StandbyPressableStyle())
        .disabled(full)
        .opacity(full ? 0.5 : 1)
        .accessibilityLabel(L("standby.addPage") + ", " + name)
    }

    // MARK: Changes

    private func remove(_ page: StandbyPage) {
        guard preferences.playlist.count > 1 else { return }
        withAnimation(spring) { store.editStandby { $0.playlist.removeAll { $0.id == page.id } } }
    }

    private func move(_ page: StandbyPage, by delta: Int) {
        withAnimation(spring) {
            store.editStandby { preferences in
                guard let index = preferences.playlist.firstIndex(where: { $0.id == page.id }),
                      preferences.playlist.indices.contains(index + delta) else { return }
                preferences.playlist.swapAt(index, index + delta)
            }
        }
    }

    /// Live reorder while dragging: the dragged page takes the hovered row's place.
    private func move(_ id: StandbyPage.ID, before target: StandbyPage.ID) {
        withAnimation(spring) {
            store.editStandby { preferences in
                guard id != target, let from = preferences.playlist.firstIndex(where: { $0.id == id }),
                      let to = preferences.playlist.firstIndex(where: { $0.id == target }) else { return }
                preferences.playlist.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
            }
        }
    }

    private func jump(to page: StandbyPage) {
        guard let index = StandbyPlaylist.pages(store).firstIndex(where: { $0.id == page.id }) else { return }
        session.show(index)
    }
}

/// Moves the dragged page as the pointer crosses rows; the drop only ends the drag.
private struct StandbyPageDropDelegate: DropDelegate {
    let target: StandbyPage.ID
    @Binding var dragging: StandbyPage.ID?
    let move: (StandbyPage.ID) -> Void

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }
    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        move(dragging)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// A page's own time as a capsule menu: the shared time, or one of the steps.
private struct StandbyDurationMenu: View {
    var store: AppStore
    var page: StandbyPage

    var body: some View {
        let preferences = store.document.standby
        let custom = page.durationSeconds
        Menu {
            Button { set(nil) } label: {
                Text(L("standby.duration.default") + " · " + StandbyFormat.seconds(preferences.rotationSeconds, locale: store.locale))
            }
            Divider()
            ForEach(StandbyPreferences.rotationSteps, id: \.self) { seconds in
                Button { set(seconds) } label: { Text(StandbyFormat.seconds(seconds, locale: store.locale)) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "timer").font(.system(size: 10.5, weight: .semibold))
                Text(StandbyFormat.seconds(preferences.duration(of: page), locale: store.locale)).monospacedDigit()
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.6)
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(custom == nil ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(.tint))
            .padding(.horizontal, 10).frame(height: 24)
            .background(Capsule().fill(custom == nil ? AnyShapeStyle(Color.primary.opacity(0.06)) : AnyShapeStyle(.tint.opacity(0.14))))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L("standby.duration"))
        .accessibilityValue(StandbyFormat.seconds(preferences.duration(of: page), locale: store.locale))
        .help(L("standby.duration"))
    }

    private func set(_ seconds: Int?) {
        store.editStandby { preferences in
            guard let index = preferences.playlist.firstIndex(where: { $0.id == page.id }) else { return }
            preferences.playlist[index].durationSeconds = seconds
        }
    }
}

/// Cards that sink slightly while pressed.
struct StandbyPressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Schedule

/// When standby opens and how the pages turn.
struct StandbyScheduleTab: View {
    @Bindable var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var preferences: StandbyPreferences { store.document.standby }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.82) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            NotchCardSection(title: nil, theme: store.mode.theme) {
                NotchChoiceRow(title: L("standby.trigger"), symbol: "power", color: .indigo,
                               selection: Binding(get: { preferences.trigger }, set: { value in
                                   withAnimation(spring) { store.editStandby { $0.trigger = value } }
                                   AppRuntime.shared.refreshStandbyStatus()
                               }),
                               choices: [.init(value: .manual, title: L("standby.trigger.manual"), symbol: "hand.tap.fill"),
                                         .init(value: .idle, title: L("standby.trigger.idle"), symbol: "moon.zzz.fill"),
                                         .init(value: .idleOnPower, title: L("standby.trigger.idleOnPower"), symbol: "powerplug.fill")])
                if preferences.trigger != .manual {
                    StandbyStepSlider(title: L("standby.idleMinutes"), symbol: "hourglass", color: .orange,
                                      steps: StandbyPreferences.idleSteps,
                                      value: Binding(get: { preferences.idleMinutes }, set: { value in store.editStandby { $0.idleMinutes = value } }),
                                      format: { StandbyFormat.minutes($0, locale: store.locale) })
                    StandbyStatusRow()
                }
                NotchRow(title: L("standby.shortcut"), symbol: "keyboard", color: .gray) {
                    if StandbyStatus.shared.hotKeyAvailable {
                        StandbyShortcutKeys()
                    } else {
                        Label(L("standby.shortcut.taken"), systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.orange)
                    }
                }
            }
            NotchCardSection(title: nil, theme: store.mode.theme) {
                NotchToggleRow(title: L("standby.rotation"), symbol: "rectangle.stack", color: .blue,
                               isOn: Binding(get: { preferences.rotationEnabled }, set: { value in
                                   withAnimation(spring) { store.editStandby { $0.rotationEnabled = value } }
                               }))
                if preferences.rotationEnabled {
                    StandbyStepSlider(title: L("standby.interval"), symbol: "timer", color: .teal,
                                      steps: StandbyPreferences.rotationSteps,
                                      value: Binding(get: { preferences.rotationSeconds }, set: { value in store.editStandby { $0.rotationSeconds = value } }),
                                      format: { StandbyFormat.seconds($0, locale: store.locale) })
                }
            }
        }
    }
}

/// Why standby will or will not open by itself right now, in a few words.
private struct StandbyStatusRow: View {
    private var status: StandbyStatus { StandbyStatus.shared }

    var body: some View {
        let (title, symbol, color) = describe()
        NotchRow(title: L("standby.status"), symbol: "checklist", color: .gray) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
        .onAppear { AppRuntime.shared.refreshStandbyStatus() }
    }

    private func describe() -> (String, String, Color) {
        switch status.blocker {
        case .onBattery: return (L("standby.status.onBattery"), "battery.50percent", .orange)
        case .frontAppHoldsDisplay: return (L("standby.status.frontApp"), "play.rectangle.fill", .orange)
        case .locked: return (L("standby.status.locked"), "lock.fill", .secondary)
        case .suspended: return (L("standby.status.suspended"), "moon.fill", .secondary)
        case .manual, nil:
            if status.displaySleepsFirst { return (L("standby.status.beforeDisplaySleep"), "display", .green) }
            return (L("standby.status.ready"), "checkmark.circle.fill", .green)
        }
    }
}

/// A tiled title with its value, and a slider that snaps to `steps` under it.
private struct StandbyStepSlider: View {
    let title: String
    let symbol: String
    let color: Color
    let steps: [Int]
    @Binding var value: Int
    let format: (Int) -> String

    var body: some View {
        let index = StandbyPreferences.stepIndex(of: value, in: steps)
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent {
                Text(format(value))
                    .font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.tint)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: value)
            } label: {
                Label(title, systemImage: symbol).environment(\.notchRowTint, color)
            }
            Slider(value: Binding(get: { Double(index) }, set: { value = steps[min(steps.count - 1, max(0, Int($0.rounded())))] }),
                   in: 0...Double(steps.count - 1), step: 1)
                .controlSize(.small)
                .padding(.leading, 38)
                .accessibilityLabel(title)
                .accessibilityValue(format(value))
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Night

/// The night window on a 24-hour ring, with start and end steppers.
struct StandbyNightTab: View {
    @Bindable var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var preferences: StandbyPreferences { store.document.standby }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.8) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            NotchCardSection(title: nil, theme: store.mode.theme) {
                NotchToggleRow(title: L("standby.night"), symbol: "moon.haze.fill", color: .indigo,
                               isOn: Binding(get: { preferences.nightEnabled }, set: { value in
                                   withAnimation(spring) { store.editStandby { $0.nightEnabled = value } }
                               }))
            }
            NovaCard(theme: store.mode.theme, padding: 20) {
                HStack(spacing: 28) {
                    StandbyNightRing(start: preferences.nightStartMinute, end: preferences.nightEndMinute,
                                     enabled: preferences.nightEnabled, now: store.now, locale: store.locale)
                        .frame(width: 196, height: 196)
                    VStack(alignment: .leading, spacing: 14) {
                        timeStepper(L("standby.nightStart"), symbol: "moon.fill", color: .indigo, keyPath: \.nightStartMinute)
                        timeStepper(L("standby.nightEnd"), symbol: "sunrise.fill", color: .orange, keyPath: \.nightEndMinute)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity)
            }
            .opacity(preferences.nightEnabled ? 1 : 0.55)
            .saturation(preferences.nightEnabled ? 1 : 0.3)
            .disabled(!preferences.nightEnabled)
        }
    }

    private func timeStepper(_ title: String, symbol: String, color: Color, keyPath: WritableKeyPath<StandbyPreferences, Int>) -> some View {
        let minute = preferences[keyPath: keyPath]
        return VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .labelStyle(NotchRowLabelStyle())
                .environment(\.notchRowTint, color)
            HStack(spacing: 8) {
                stepButton("minus", title: title) { shift(keyPath, by: -30) }
                Text(StandbyFormat.clock(minute))
                    .font(.system(size: 26, weight: .light, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
                    .frame(minWidth: 84)
                stepButton("plus", title: title) { shift(keyPath, by: 30) }
            }
            .padding(.leading, 38)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(StandbyFormat.clock(minute))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: shift(keyPath, by: 30)
            case .decrement: shift(keyPath, by: -30)
            @unknown default: break
            }
        }
    }

    private func stepButton(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol) }
            .buttonStyle(NovaCircleButtonStyle(size: 28))
            .buttonRepeatBehavior(.enabled)
    }

    private func shift(_ keyPath: WritableKeyPath<StandbyPreferences, Int>, by delta: Int) {
        withAnimation(spring) {
            store.editStandby { $0[keyPath: keyPath] = StandbyPreferences.shiftedMinute($0[keyPath: keyPath] - $0[keyPath: keyPath] % 30, by: delta) }
        }
    }
}

// MARK: - Displays

/// Which displays show standby, and whether a charging Mac keeps them on.
struct StandbyDisplaysTab: View {
    @Bindable var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var preferences: StandbyPreferences { store.document.standby }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            NotchCardSection(title: L("standby.displays"), theme: store.mode.theme) {
                HStack(spacing: 12) {
                    ForEach(StandbyDisplays.allCases, id: \.self) { option in card(option) }
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L("standby.displays"))
            }
            NotchCardSection(title: nil, theme: store.mode.theme) {
                NotchToggleRow(title: L("standby.keepAwake"), symbol: "bolt.fill", color: .green,
                               isOn: store.standbyBinding(\.keepDisplayAwakeOnPower))
            }
            if let saver = StandbyScreenSaver.embedded {
                NotchCardSection(title: nil, theme: store.mode.theme) {
                    NotchRow(title: L("standby.saver"), symbol: "lock.display", color: .purple) {
                        Button(StandbyScreenSaver.isInstalled ? L("standby.saver.open") : L("standby.saver.install")) {
                            if StandbyScreenSaver.isInstalled { StandbyScreenSaver.openSettings() } else { NSWorkspace.shared.open(saver) }
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private func card(_ option: StandbyDisplays) -> some View {
        let selected = preferences.displays == option
        let name = L("standby.displays." + option.rawValue)
        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.72)) { store.editStandby { $0.displays = option } }
        } label: {
            VStack(spacing: 9) {
                StandbyDisplaysSketch(option: option, accent: store.sceneAppearance.accent.color)
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.1)), lineWidth: selected ? 2.5 : 0.75)
                    }
                    .scaleEffect(selected ? 1 : 0.97)
                StandbyCheckTitle(title: name, selected: selected)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The clock screen saver bundled in Nova. It is the only Nova content macOS shows while the Mac is locked.
enum StandbyScreenSaver {
    static var embedded: URL? {
        let url = Bundle.main.bundleURL.appending(path: "Contents/Library/Screen Savers/NovaSaver.saver")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static var isInstalled: Bool {
        let library = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Screen Savers/NovaSaver.saver")
        return FileManager.default.fileExists(atPath: library.path)
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension") { NSWorkspace.shared.open(url) }
    }
}

/// A check circle and the option's title under a visual choice card.
struct StandbyCheckTitle: View {
    let title: String
    let selected: Bool
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 13))
                .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.6)))
                .contentTransition(.symbolEffect(.replace))
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .lineLimit(1)
        }
    }
}
