import SwiftUI

/// The Sound tab's device list: every output and the paired Bluetooth audio devices, in two columns.
/// The current output is filled and checked; a tap on another output switches to it and folds the list,
/// a tap on a paired Bluetooth device connects it. The Bluetooth permission takes one row.
struct NotchOutputPicker: View {
    let store: AppStore
    let isPrivate: Bool
    let done: () -> Void
    @Environment(\.notchControls) private var controls
    private var output: OutputDeviceController { OutputDeviceController.shared }
    private var bluetooth: BluetoothController { BluetoothController.shared }
    static let itemHeight: CGFloat = 36
    static let spacing: CGFloat = 4
    static let maxRows = 4

    enum Item: Identifiable {
        case output(OutputDevice, BluetoothPeripheral?)
        case bluetooth(BluetoothPeripheral)

        var id: String {
            switch self {
            case .output(let device, _): "output:\(device.uid)"
            case .bluetooth(let peripheral): "bluetooth:\(peripheral.id)"
            }
        }
    }

    static func items(outputs: [OutputDevice], peripherals: [BluetoothPeripheral]) -> [Item] {
        let entries = SoundDeviceList.entries(
            outputs: outputs.map { .init(id: $0.uid, name: $0.name, bluetooth: $0.transport == .bluetooth) },
            peripherals: peripherals.map { .init(id: $0.id, name: $0.name, connected: $0.connected, audio: $0.audio) })
        return entries.compactMap { entry in
            switch entry {
            case .output(let uid, let peripheral):
                outputs.first { $0.uid == uid }.map { .output($0, peripherals.first { $0.id == peripheral }) }
            case .bluetooth(let id):
                peripherals.first { $0.id == id }.map { .bluetooth($0) }
            }
        }
    }

    var body: some View {
        let peripherals = bluetooth.access == .allowed && bluetooth.poweredOn ? bluetooth.devices : []
        let items = Self.items(outputs: output.devices, peripherals: peripherals)
        let rows = (items.count + 1) / 2
        VStack(alignment: .leading, spacing: Self.spacing) {
            if rows > Self.maxRows {
                NotchScroll { grid(items) }
                    .frame(height: CGFloat(Self.maxRows) * Self.itemHeight + CGFloat(Self.maxRows - 1) * Self.spacing
                           + Self.itemHeight / 2)
            } else {
                grid(items)
            }
            if bluetooth.access != .allowed {
                NotchAudioStateRow(symbol: "lock.fill", tint: Color.white.opacity(0.5), text: L("bluetooth.permission"),
                                   action: (L(bluetooth.access == .denied ? "settings.systemSettings" : "permission.allow"),
                                            { PermissionCenter.shared.prime(.bluetooth) { if $0 { bluetooth.startIfAllowed() } } }))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("audio.output"))
        .onAppear { bluetooth.refresh() }
    }

    private func grid(_ items: [Item]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: Self.spacing) {
            ForEach(items) { item in
                switch item {
                case .output(let device, let peripheral): outputItem(device, peripheral: peripheral)
                case .bluetooth(let peripheral): bluetoothItem(peripheral)
                }
            }
        }
    }

    private func outputItem(_ device: OutputDevice, peripheral: BluetoothPeripheral?) -> some View {
        let selected = device.id == output.defaultDeviceID
        let name = device.displayName(isPrivate: isPrivate)
        return cell(selected: selected) {
            Button {
                guard !controls.previewOnly else { return }
                if !selected { output.select(device) }
                done()
            } label: {
                label(symbol: device.symbol, name: name, selected: selected, dimmed: false) {
                    if let battery = peripheral?.battery { NotchBatteryLabel(percent: battery, locale: store.locale) }
                    if selected {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .accessibilityHidden(true)
                    }
                }
            }
            .buttonStyle(.plain)
            .help(name)
            .accessibilityLabel(name)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if let peripheral { disconnectButton(peripheral, name: name) }
        }
    }

    private func bluetoothItem(_ peripheral: BluetoothPeripheral) -> some View {
        let name = displayName(peripheral)
        let busy = bluetooth.busy.contains(peripheral.id)
        return cell(selected: false) {
            Button {
                if !controls.previewOnly, !peripheral.connected { bluetooth.toggleConnection(peripheral) }
            } label: {
                label(symbol: peripheral.symbol, name: name, selected: false, dimmed: !peripheral.connected) {
                    if let battery = peripheral.battery, peripheral.connected {
                        NotchBatteryLabel(percent: battery, locale: store.locale)
                    }
                    if busy {
                        ProgressView().controlSize(.mini)
                    } else if !peripheral.connected {
                        Text(L("action.connect"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.6))
                            .lineLimit(1)
                            .accessibilityHidden(true)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(busy || peripheral.connected)
            .help(name)
            .accessibilityLabel(peripheral.connected ? name : L("action.connect") + ", " + name)
            .accessibilityValue(L(peripheral.connected ? "bluetooth.connected" : "bluetooth.disconnected"))
            if peripheral.connected, !busy { disconnectButton(peripheral, name: name) }
        }
    }

    /// One grid cell: the hover and selection fill around the item's button and its accessory.
    private func cell<Content: View>(selected: Bool, @ViewBuilder content: () -> Content) -> some View {
        NotchPickerCell(selected: selected, content: content())
    }

    private func label<Trailing: View>(symbol: String, name: String, selected: Bool, dimmed: Bool,
                                       @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? Color.black : Color.white.opacity(dimmed ? 0.45 : 0.8))
                .frame(width: 24, height: 24)
                .background(selected ? Color.white : Color.white.opacity(0.08), in: Circle())
                .accessibilityHidden(true)
            Text(name)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(Color.white.opacity(selected ? 1 : dimmed ? 0.5 : 0.8))
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            trailing()
        }
        .frame(height: Self.itemHeight)
        .contentShape(Rectangle())
    }

    private func disconnectButton(_ peripheral: BluetoothPeripheral, name: String) -> some View {
        Button { if !controls.previewOnly { bluetooth.toggleConnection(peripheral) } } label: {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.6))
                .frame(width: 18, height: 18)
                .background(Color.white.opacity(0.08), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(NotchControlStyle(shape: .circle))
        .help(L("bluetooth.disconnect"))
        .accessibilityLabel(L("bluetooth.disconnect") + ", " + name)
    }

    private func displayName(_ peripheral: BluetoothPeripheral) -> String {
        isPrivate ? DeviceSymbols.family(peripheral.name) ?? L("bluetooth.device") : peripheral.name
    }
}

/// Selection fill, or the notch hover fill, behind one picker item.
private struct NotchPickerCell<Content: View>: View {
    let selected: Bool
    let content: Content
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 6) { content }
            .padding(.horizontal, 6)
            .frame(height: NotchOutputPicker.itemHeight)
            .background(Color.white.opacity(selected ? 0.1 : hovered ? 0.06 : 0),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onHover { hovered = $0 }
            .animation(.smooth(duration: 0.16), value: hovered)
    }
}

/// Battery symbol and percent a device publishes; red at 20 % and below.
struct NotchBatteryLabel: View {
    let percent: Int
    let locale: Locale

    var body: some View {
        let low = percent <= 20
        let symbol = switch percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
            Text(NotchLive.percent(Double(percent), locale: locale))
                .font(.system(size: 10, weight: .medium)).monospacedDigit()
        }
        .foregroundStyle(low ? NotchLive.alertRed : Color.white.opacity(0.6))
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement()
        .accessibilityLabel(L("system.battery"))
        .accessibilityValue(NotchLive.percent(Double(percent), locale: locale))
    }
}
