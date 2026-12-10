import AppKit
import SwiftUI

/// Finds home devices and connects one: a radar while the 30-second scan runs, found devices rising in live with
/// Connect, devices Nova only names greyed at the bottom, then the pairing steps. Scanning runs only while this
/// sheet is open; local network access is primed once before the first scan.
struct SmartHomeScanSheet: View {
    @Bindable var store: AppStore
    var discovery: SmartHomeDiscovery = .shared
    /// Debug gallery: opens on this pairing or the manual form instead of the list.
    var initialRoute: Route = .scan
    @Environment(\.dismiss) private var dismiss

    enum Route {
        case scan
        case manual
        case pairing(SmartHomePairing)
    }

    @State private var route: Route = .scan
    @State private var started = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let primedKey = "NovaLocalNetworkPrimed"
    private var theme: Theme { store.mode.theme }

    var body: some View {
        VStack(spacing: 0) {
            header
            switch route {
            case .scan: scanList
            case .manual: ManualAddForm(discovery: discovery, theme: theme) { candidate in open(candidate) }
            case .pairing(let pairing): PairingStepView(pairing: pairing, theme: theme) { dismiss() }.id(pairing.id)
            }
        }
        .frame(width: 480, height: 660)
        .background { NovaBackdrop(theme: theme, appearance: store.sceneAppearance).opacity(0.3) }
        .tint(store.sceneAppearance.accent.color)
        .environment(\.locale, store.locale)
        .onAppear {
            route = initialRoute
            begin()
        }
        .onDisappear { discovery.stop() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            if !isScanRoute {
                Button { back() } label: { Label(L("action.back"), systemImage: "chevron.left") }
                    .buttonStyle(NovaCircleButtonStyle(size: 30))
                    .accessibilityLabel(L("action.back"))
            }
            Text(L(headerKey)).font(.system(size: 19, weight: .bold, design: .rounded)).lineLimit(1)
            Spacer()
            Button { dismiss() } label: { Label(L("action.close"), systemImage: "xmark") }
                .buttonStyle(NovaCircleButtonStyle(size: 30))
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(L("action.close"))
        }
        .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 4)
    }

    private var isScanRoute: Bool { if case .scan = route { true } else { false } }

    private var headerKey: String {
        switch route {
        case .scan: "home.scan.title"
        case .manual: "home.scan.manual"
        case .pairing: "home.scan.connect"
        }
    }

    private func back() {
        if case .pairing(let pairing) = route { pairing.cancel() }
        withAnimation(reduceMotion ? nil : NovaMotion.content) { route = .scan }
        if discovery.status == .idle { discovery.start() }
    }

    private func open(_ candidate: SmartHomeCandidate) {
        discovery.stop()
        withAnimation(reduceMotion ? nil : NovaMotion.content) { route = .pairing(SmartHomePairing(candidate: candidate)) }
    }

    /// Primes local network access once, then scans.
    private func begin() {
        guard !started, !discovery.isFixture else { return }
        started = true
        guard isScanRoute else { return }
        let center = PermissionCenter.shared
        if center.state(for: .localNetwork) == .notDetermined, !UserDefaults.standard.bool(forKey: Self.primedKey) {
            UserDefaults.standard.set(true, forKey: Self.primedKey)
            center.prime(.localNetwork) { _ in discovery.start() }
        } else {
            discovery.start()
        }
    }

    // MARK: Scan

    private var scanList: some View {
        let result = discovery.result
        return VStack(spacing: 0) {
            RadarPulse(active: discovery.status == .searching, tint: store.sceneAppearance.accent.color, denied: discovery.status == .denied)
                .frame(height: 112)
            statusLine(result)
                .padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if discovery.status == .denied {
                        deniedCard
                    } else if !result.candidates.isEmpty {
                        NovaCard(theme: theme, padding: 0) {
                            ForEach(Array(result.candidates.enumerated()), id: \.element.id) { index, row in
                                if index > 0 { hairline }
                                CandidateRow(row: row) { open(row.candidate) }
                                    .novaRiseIn(index)
                            }
                        }
                    }
                    if !result.unsupported.isEmpty, discovery.status != .denied {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("home.scan.otherDevices")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                                .padding(.leading, 8)
                                .accessibilityAddTraits(.isHeader)
                            NovaCard(theme: theme, padding: 0) {
                                ForEach(Array(result.unsupported.enumerated()), id: \.element.id) { index, device in
                                    if index > 0 { hairline }
                                    UnsupportedRow(device: device)
                                        .novaRiseIn(result.candidates.count + index)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 22).padding(.bottom, 16)
                .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84), value: result)
            }
            .scrollIndicators(.never)
            footer
        }
    }

    private var hairline: some View {
        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 58)
    }

    @ViewBuilder private func statusLine(_ result: SmartHomeScanResult) -> some View {
        switch discovery.status {
        case .searching, .idle:
            Text(L("home.discovery.searching")).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
        case .finished:
            Text(L(result.candidates.isEmpty ? "home.scan.empty" : "home.scan.finished"))
                .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
        case .denied:
            // The card below says it.
            Color.clear.frame(height: 16)
        }
    }

    private var deniedCard: some View {
        NovaCard(theme: theme) {
            HStack(spacing: 14) {
                NovaIconTile(symbol: "wifi.exclamationmark", color: .orange, size: 36)
                Text(L("home.discovery.denied")).font(.system(size: 13.5, weight: .semibold))
                Spacer(minLength: 8)
                Button(L("home.scan.openSettings"), systemImage: "arrow.up.forward") {
                    NSWorkspace.shared.open(PermissionKind.localNetwork.settingsURL)
                }
                .buttonStyle(.novaProminent(.orange, large: false))
            }
        }
        .novaRiseIn(0)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(L("home.scan.manual"), systemImage: "keyboard") {
                withAnimation(reduceMotion ? nil : NovaMotion.content) { route = .manual }
            }
            .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
            Spacer()
            Button(L("home.scan.rescan"), systemImage: "arrow.clockwise") { discovery.start() }
                .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
                .disabled(discovery.status == .searching)
        }
        .padding(.horizontal, 22).frame(height: 60)
    }
}

/// A device Nova can connect: provider tile, name, provider and address, then Connect (or Connected).
private struct CandidateRow: View {
    let row: SmartHomeScanCandidate
    let connect: () -> Void

    private var candidate: SmartHomeCandidate { row.candidate }

    var body: some View {
        HStack(spacing: 12) {
            NovaIconTile(symbol: candidate.provider.symbol, color: candidate.provider.tint, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: candidate.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(verbatim: HomeText.provider(candidate.provider) + " · " + candidate.host)
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if row.isConnected {
                Label(L("home.scan.connected"), systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.green)
            } else {
                Button(L("home.scan.connect"), action: connect)
                    .buttonStyle(.novaProminent(candidate.provider.tint, large: false))
                    .accessibilityLabel(L("home.scan.connect") + ", " + candidate.name)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }
}

/// A device Nova only names: greyed, with its badge.
private struct UnsupportedRow: View {
    let device: SmartHomeUnsupportedDevice

    var body: some View {
        HStack(spacing: 12) {
            NovaIconTile(symbol: device.service.symbol, color: .gray, size: 32).saturation(0).opacity(0.7)
            Text(verbatim: device.name).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 8)
            Text(L(device.badge.titleKey))
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}

/// "Add by IP": the device type and a local address; the provider checks what answers there.
private struct ManualAddForm: View {
    let discovery: SmartHomeDiscovery
    let theme: Theme
    let found: (SmartHomeCandidate) -> Void

    @State private var provider: SmartHomeProviderID?
    @State private var address = ""
    @State private var searching = false
    @State private var problem: String?

    private var providers: [SmartHomeProviderID] { discovery.providers.map(\.providerID) }
    private var selected: SmartHomeProviderID? { provider ?? providers.first }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    NotchCardSection(title: L("home.manual.provider"), theme: theme) {
                        ForEach(providers, id: \.self) { id in
                            Button { provider = id; problem = nil } label: {
                                HStack(spacing: 12) {
                                    NovaIconTile(symbol: id.symbol, color: id.tint, size: 26)
                                    Text(HomeText.provider(id)).font(.system(size: 13)).foregroundStyle(.primary)
                                    Spacer()
                                    if selected == id {
                                        Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tint)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected == id ? [.isSelected, .isButton] : .isButton)
                        }
                    }
                    NotchCardSection(title: L("home.manual.address"), theme: theme) {
                        HStack(spacing: 10) {
                            Image(systemName: "network").foregroundStyle(.secondary).accessibilityHidden(true)
                            TextField(text: $address, prompt: Text(verbatim: "192.168.1.40")) { Text(L("home.manual.address")) }
                                .textFieldStyle(.plain).font(.system(size: 13).monospacedDigit())
                                .autocorrectionDisabled()
                                .onSubmit(find)
                                .onChange(of: address) { problem = nil }
                        }
                    }
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12)).foregroundStyle(.orange).padding(.leading, 8)
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 12)
            }
            .scrollIndicators(.never)
            HStack {
                Spacer()
                Button(L("home.manual.find"), systemImage: "magnifyingglass", action: find)
                    .buttonStyle(.novaProminent(selected?.tint ?? .accentColor))
                    .disabled(searching || address.trimmingCharacters(in: .whitespaces).isEmpty || selected == nil)
                    .keyboardShortcut(.defaultAction)
                if searching { ProgressView().controlSize(.small) }
                Spacer()
            }
            .frame(height: 64)
        }
    }

    private func find() {
        guard !searching, let selected else { return }
        guard let parsed = SmartHomeManualAddress(address) else { problem = L("home.error.notLocal"); return }
        searching = true
        Task {
            let candidate = await discovery.candidate(at: parsed, provider: selected)
            searching = false
            if let candidate { found(candidate) } else { problem = L("home.error.notFound") }
        }
    }
}

/// Rings spreading from the house while the scan runs; still under Reduce Motion or once it stops.
private struct RadarPulse: View {
    let active: Bool
    let tint: Color
    var denied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = false

    private var moving: Bool { active && !reduceMotion }

    var body: some View {
        ZStack {
            ForEach(0..<3) { ring in
                Circle()
                    .stroke(tint.opacity(moving ? 0.55 : 0.18), lineWidth: 1.5)
                    .frame(width: 60, height: 60)
                    .scaleEffect(moving ? (phase ? 2.1 : 0.8) : 1 + CGFloat(ring) * 0.38)
                    .opacity(moving ? (phase ? 0 : 1) : 1)
                    .animation(moving ? .easeOut(duration: 2.4).repeatForever(autoreverses: false).delay(Double(ring) * 0.8) : .default,
                               value: phase)
            }
            Circle()
                .fill(LinearGradient(colors: [(denied ? Color.orange : tint).mix(with: .white, by: 0.15), denied ? .orange : tint],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 54, height: 54)
                .shadow(color: (denied ? Color.orange : tint).opacity(0.4), radius: 10, y: 4)
            Image(systemName: denied ? "wifi.exclamationmark" : "house.fill")
                .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity)
        .onAppear { phase = true }
        .onChange(of: active) { _, now in
            phase = false
            if now { DispatchQueue.main.async { phase = true } }
        }
        .accessibilityHidden(true)
    }
}
