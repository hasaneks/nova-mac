import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Home: connections (one row per account with its state and Manage), Add (the scan sheet),
/// favorites in the user's order across providers, the device picker grouped by room or kind, and the
/// private mode and haptics switches. Without Pro only a short Pro card shows; nothing saved is removed.
struct HomeSettingsPage: View {
    @Bindable var store: AppStore
    static let page = "home"

    @State private var scanning = false
    @State private var managed: SmartHomeAccount?
    @State private var search = ""
    @State private var dragging: SmartDeviceID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var home: SmartHomeStore { SmartHomeStore.shared }
    private var theme: Theme { store.mode.theme }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                connections.novaRiseIn(0)
                if !home.settings.accounts.isEmpty {
                    favorites.novaRiseIn(1)
                    picker.novaRiseIn(2)
                }
                appearance.novaRiseIn(3)
            }
            .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 28)
            .animation(spring, value: home.settings)
        }
        .toggleStyle(.nova)
        .environment(\.locale, store.locale)
        .sheet(isPresented: $scanning) { SmartHomeScanSheet(store: store) }
        .sheet(item: $managed) { account in HomeAccountSheet(store: store, key: account.key) }
        .task(id: home.settings.accounts.map(\.key)) {
            for account in home.settings.accounts { await home.loadCatalogIfNeeded(account.key) }
        }
    }

    // MARK: Connections

    private var connections: some View {
        VStack(alignment: .leading, spacing: 12) {
            NotchCardSection(title: L("home.connections"), theme: theme) {
                if home.settings.accounts.isEmpty {
                    Label(L("home.noConnections"), systemImage: "house").foregroundStyle(.secondary)
                        .environment(\.notchRowTint, .gray)
                } else {
                    ForEach(home.settings.accounts) { account in
                        AccountRow(account: account) { managed = account }
                    }
                }
            }
            Button(L("home.add"), systemImage: "plus") { scanning = true }
                .buttonStyle(.novaProminent(store.sceneAppearance.accent.color, large: false))
                .padding(.leading, 4)
        }
    }

    // MARK: Favorites

    private var favorites: some View {
        let ids = home.settings.activeFavorites
        return NotchCardSection(title: L("home.favorites") + "  \(ids.count)/\(SmartHomeFavorites.maximumCount)", theme: theme) {
            if ids.isEmpty {
                Label(L("home.noFavorites"), systemImage: "star").foregroundStyle(.secondary)
                    .environment(\.notchRowTint, .gray)
            }
            ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                FavoriteRow(device: home.device(id) ?? home.placeholder(id), index: index, count: ids.count,
                            move: { move(id, by: $0) }, remove: { home.toggleFavorite(id) })
                    .opacity(dragging == id ? 0.5 : 1)
                    .onDrag {
                        dragging = id
                        return NSItemProvider(object: id.stringValue as NSString)
                    }
                    .onDrop(of: [.text], delegate: FavoriteDropDelegate(target: id, dragging: $dragging) { moving in
                        move(moving, before: id)
                    })
            }
        }
    }

    private func move(_ id: SmartDeviceID, by offset: Int) {
        let ids = home.settings.favorites.ids
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + offset) else { return }
        withAnimation(spring) { home.moveFavorites(from: [index], to: offset > 0 ? index + offset + 1 : index + offset) }
    }

    private func move(_ id: SmartDeviceID, before target: SmartDeviceID) {
        let ids = home.settings.favorites.ids
        guard id != target, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target) else { return }
        withAnimation(spring) { home.moveFavorites(from: [from], to: to > from ? to + 1 : to) }
    }

    // MARK: Picker

    private var catalog: [SmartDevice] {
        home.settings.accounts.flatMap { home.catalog(for: $0.key) }
    }

    private var matching: [SmartDevice] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return catalog }
        return catalog.filter {
            $0.name.localizedStandardContains(query) || ($0.room?.localizedStandardContains(query) ?? false)
                || $0.id.nativeID.localizedStandardContains(query)
        }
    }

    /// Rooms when the providers report them, otherwise kinds; rooms in name order, devices without one last.
    private var groups: [DeviceGroup] {
        let devices = matching
        if devices.contains(where: { $0.room != nil }) {
            let rooms = Set(devices.compactMap(\.room)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            var result = rooms.map { room in DeviceGroup(id: "room:" + room, title: room, symbol: "door.left.hand.open",
                                                         devices: devices.filter { $0.room == room }) }
            let loose = devices.filter { $0.room == nil }
            if !loose.isEmpty { result.append(DeviceGroup(id: "room:", title: L("home.room.other"), symbol: "square.grid.2x2", devices: loose)) }
            return result
        }
        return SmartDeviceKind.allCases.compactMap { kind in
            let found = devices.filter { $0.kind == kind }
            return found.isEmpty ? nil : DeviceGroup(id: "kind:" + kind.rawValue, title: HomeText.kind(kind), symbol: kind.symbol, devices: found)
        }
    }

    private var picker: some View {
        NotchCardSection(title: L("home.addFavorite"), theme: theme) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(text: $search, prompt: Text(L("action.search"))) { Text(L("action.search")) }
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .autocorrectionDisabled()
            }
            if catalog.isEmpty {
                pickerStatus
            } else {
                let searching = !search.trimmingCharacters(in: .whitespaces).isEmpty
                let found = groups
                if found.isEmpty {
                    Label(L("home.error.notFound"), systemImage: "magnifyingglass").foregroundStyle(.secondary)
                        .environment(\.notchRowTint, .gray)
                }
                ForEach(found) { group in
                    DeviceGroupRow(group: group, expanded: searching || found.count == 1, multipleAccounts: home.settings.accounts.count > 1)
                }
            }
        }
    }

    /// Why the picker is empty: reading, a failure, or nothing offered.
    @ViewBuilder private var pickerStatus: some View {
        if let failed = home.latestFailure {
            Label(HomeText.failure(failed.failure, provider: failed.provider), systemImage: HomeText.failureSymbol(failed.failure))
                .foregroundStyle(.orange).environment(\.notchRowTint, .orange)
        } else if home.settings.accounts.contains(where: { home.canRead($0.key) && !home.status($0.key).catalogLoaded }) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("status.loading")).font(.system(size: 13)).foregroundStyle(.secondary)
            }
        } else {
            Label(L("home.pair.noDevices"), systemImage: "square.dashed").foregroundStyle(.secondary)
                .environment(\.notchRowTint, .gray)
        }
    }

    // MARK: Appearance

    private var appearance: some View {
        NotchCardSection(title: L("home.appearance"), theme: theme) {
            NotchToggleRow(title: L("home.privateMode"), symbol: "eye.slash.fill", color: .indigo,
                           isOn: Binding(get: { store.document.notch.hideSensitiveData },
                                         set: { value in store.editNotch { $0.hideSensitiveData = value } }))
            NotchToggleRow(title: L("notch.haptics"), symbol: "hand.tap.fill", color: .pink,
                           isOn: Binding(get: { store.document.notch.hapticsEnabled },
                                         set: { value in store.editNotch { $0.hapticsEnabled = value } }))
        }
    }
}

// MARK: - Rows

/// One connection: provider tile, name, device count or what is wrong, a status dot and Manage.
private struct AccountRow: View {
    let account: SmartHomeAccount
    let manage: () -> Void
    private var home: SmartHomeStore { SmartHomeStore.shared }

    var body: some View {
        HStack(spacing: 12) {
            NovaIconTile(symbol: account.provider.symbol, color: account.provider.tint, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title)
                    .font(.system(size: 13)).lineLimit(1)
                Text(detail).font(.system(size: 11)).foregroundStyle(problem == nil ? Color.secondary : Color.orange).lineLimit(1)
            }
            Spacer(minLength: 8)
            Circle().fill(dot).frame(width: 7, height: 7).accessibilityHidden(true)
            Button(action: manage) {
                HStack(spacing: 4) {
                    Text(L("home.manage")).font(.system(size: 12))
                    Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).frame(height: 24)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("home.manage") + ", " + title)
        }
        .accessibilityElement(children: .combine)
    }

    private var status: SmartHomeStore.AccountStatus { home.status(account.key) }

    private var title: String {
        if !account.displayName.isEmpty { return account.displayName }
        return status.info?.name ?? HomeText.provider(account.provider)
    }

    /// What needs the user, if anything.
    private var problem: String? {
        if account.awaitingVerification { return L("home.testNewAddress") }
        if status.locked || home.secretState(for: account) == .locked { return L("revenue.keychainLocked") }
        if let failure = status.failure { return HomeText.failure(failure, provider: account.provider) }
        if !home.isConfigured(account), home.secretState(for: account) == .missing { return L("home.secret.missing") }
        return nil
    }

    private var detail: String {
        if let problem { return problem }
        let provider = HomeText.provider(account.provider)
        guard status.catalogLoaded else { return provider }
        return provider + " · " + String(format: L("home.deviceCount"), home.catalog(for: account.key).count)
    }

    private var dot: Color {
        if problem != nil { return .orange }
        return status.loaded ? .green : Color.secondary.opacity(0.35)
    }
}

/// A favorite: device tile, name, room and provider, the remove button and the drag handle.
private struct FavoriteRow: View {
    let device: SmartDevice
    let index: Int
    let count: Int
    let move: (Int) -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            NovaIconTile(symbol: device.kind.symbol, color: device.isAvailable ? device.id.provider.tint : .gray, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: device.name).font(.system(size: 13)).lineLimit(1)
                HStack(spacing: 4) {
                    Image(systemName: device.id.provider.symbol).font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
                    Text(verbatim: [device.room, HomeText.provider(device.id.provider)].compactMap { $0 }.joined(separator: " · "))
                        .lineLimit(1)
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(action: remove) {
                Image(systemName: "minus.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .red).font(.system(size: 16))
            }
            .buttonStyle(.plain)
            .help(L("revenue.key.remove"))
            .accessibilityLabel(L("revenue.key.remove") + ", " + device.name)
            Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .medium)).foregroundStyle(.tertiary)
                .help(L("notch.reorder"))
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button(L("notch.moveUp")) { move(-1) }.disabled(index == 0)
            Button(L("notch.moveDown")) { move(1) }.disabled(index == count - 1)
            Divider()
            Button(L("revenue.key.remove"), role: .destructive, action: remove)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(device.name)
        .accessibilityActions {
            if index > 0 { Button(L("notch.moveUp")) { move(-1) } }
            if index < count - 1 { Button(L("notch.moveDown")) { move(1) } }
            Button(L("revenue.key.remove"), action: remove)
        }
    }
}

/// Moves the dragged favorite as the pointer crosses rows; the drop only ends the drag.
private struct FavoriteDropDelegate: DropDelegate {
    let target: SmartDeviceID
    @Binding var dragging: SmartDeviceID?
    let move: (SmartDeviceID) -> Void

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

struct DeviceGroup: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let devices: [SmartDevice]
}

/// One room's or kind's devices with star toggles; collapsed unless searching. Long groups show the first 60.
private struct DeviceGroupRow: View {
    let group: DeviceGroup
    let expanded: Bool
    let multipleAccounts: Bool
    @State private var open = false
    private static let limit = 60
    private var home: SmartHomeStore { SmartHomeStore.shared }

    var body: some View {
        DisclosureGroup(isExpanded: Binding(get: { open || expanded }, set: { open = $0 })) {
            VStack(spacing: 0) {
                ForEach(group.devices.prefix(Self.limit)) { device in row(device) }
                if group.devices.count > Self.limit {
                    Text(verbatim: "+\(group.devices.count - Self.limit)").font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                }
            }
            .padding(.leading, 26)
        } label: {
            HStack(spacing: 12) {
                NovaIconTile(symbol: group.symbol, color: .teal, size: 26)
                Text(verbatim: group.title).font(.system(size: 13)).lineLimit(1)
                Spacer()
                Text(verbatim: "\(group.devices.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture { open.toggle() }
        }
    }

    private func row(_ device: SmartDevice) -> some View {
        let favorite = home.settings.favorites.contains(device.id)
        return Button {
            home.toggleFavorite(device.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: device.kind.symbol).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: device.name).font(.system(size: 12.5)).lineLimit(1)
                    if multipleAccounts {
                        Text(HomeText.provider(device.id.provider)).font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: favorite ? "star.fill" : "star")
                    .foregroundStyle(favorite ? Color.yellow : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!favorite && home.settings.favorites.isFull)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(favorite ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Provider look

extension SmartHomeProviderID {
    /// The provider's tile color.
    var tint: Color {
        switch self {
        case .homeAssistant: Color(red: 0.1, green: 0.62, blue: 0.95)
        case .hue: Color(red: 0.98, green: 0.55, blue: 0.15)
        case .shelly: Color(red: 0.2, green: 0.45, blue: 0.95)
        case .elgato: Color(red: 0.36, green: 0.38, blue: 0.45)
        case .wled: Color(red: 0.62, green: 0.35, blue: 0.95)
        case .nanoleaf: Color(red: 0.2, green: 0.72, blue: 0.4)
        case .esphome: Color(red: 0.15, green: 0.6, blue: 0.6)
        }
    }
}

extension AppRuntime {
    /// Opens Settings on the Home page (the notch Home tab's and home widgets' setup shortcut).
    func showHomeSetup() {
        SettingsRouter.shared.open(HomeSettingsPage.page)
    }
}
