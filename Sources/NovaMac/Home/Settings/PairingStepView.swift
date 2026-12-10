import AppKit
import Observation
import SwiftUI

/// One pairing after the user's Connect: follows the provider's `pair` stream (connecting, waiting for a button,
/// a secret, paired), saves the connection, then offers favorites with the first four suggested. A typed secret
/// goes only into the provider's `pair` input (which stores it in the Keychain); it is never kept or logged here.
@MainActor @Observable final class SmartHomePairing: Identifiable {
    enum Phase: Equatable {
        case connecting
        case waitingForButton(remaining: Int)
        case needsSecret
        case paired
        case pickFavorites
        case failed(SmartHomeFailure)
    }

    let id = UUID()
    let candidate: SmartHomeCandidate
    private(set) var phase: Phase = .connecting
    /// The saved connection once paired.
    private(set) var account: SmartHomeAccount?
    /// The last secret was refused; the field asks again.
    private(set) var secretRejected = false
    var selection: Set<SmartDeviceID> = []

    @ObservationIgnored private let store: SmartHomeStore
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var gallery = false

    init(candidate: SmartHomeCandidate, store: SmartHomeStore = .shared) {
        self.candidate = candidate
        self.store = store
    }

    /// Seconds the button window lasts, for the countdown ring.
    var buttonSeconds: Int { candidate.pairing.buttonSeconds ?? 30 }

    /// Starts (or retries) pairing; `secret` is handed to the provider once and not kept.
    func start(secret: String? = nil) {
        guard !gallery else { return }
        task?.cancel()
        guard let provider = store.provider(candidate.provider) else { phase = .failed(.unsupported); return }
        phase = .connecting
        let stream = provider.pair(candidate, input: PairingInput(secret: secret))
        let sentSecret = secret != nil
        task = Task { @MainActor [weak self] in
            do {
                for try await step in stream {
                    guard let self, !Task.isCancelled else { return }
                    self.apply(step)
                }
                guard let self, !Task.isCancelled else { return }
                // A stream that ends without an answer did not pair.
                if self.phase == .connecting || { if case .waitingForButton = self.phase { true } else { false } }() {
                    self.phase = .failed(.invalidResponse)
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                let failure = error as? SmartHomeFailure ?? .unreachable
                if failure == .invalidCredentials, sentSecret || self.candidate.pairing.mayNeedSecret {
                    self.secretRejected = sentSecret
                    self.phase = .needsSecret
                } else {
                    self.phase = .failed(failure)
                }
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    private func apply(_ step: PairingStep) {
        switch step {
        case .connecting: phase = .connecting
        case .waitingForButton(let remaining): phase = .waitingForButton(remaining: max(0, remaining))
        case .needsSecret: phase = .needsSecret
        case .paired(let paired):
            secretRejected = false
            account = store.addPaired(paired)
            phase = .paired
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.2))
                await self?.showFavorites()
            }
        }
    }

    // MARK: Favorites

    var devices: [SmartDevice] { account.map { store.catalog(for: $0.key) } ?? [] }

    var loadingDevices: Bool {
        guard let account else { return false }
        let status = store.status(account.key)
        return !status.catalogLoaded && status.failure == nil
    }

    var loadFailure: SmartHomeFailure? { account.flatMap { store.status($0.key).failure } }

    private func showFavorites() async {
        guard phase == .paired, let account else { return }
        phase = .pickFavorites
        await store.loadCatalogIfNeeded(account.key)
        selection = Set(SmartHomeFavoriteSuggestion.suggested(from: devices, existing: store.settings.favorites))
    }

    func toggle(_ id: SmartDeviceID) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    /// Adds the picked devices to the favorites, in the provider's order.
    func saveFavorites() {
        let picked = devices.map(\.id).filter { selection.contains($0) && !store.settings.favorites.contains($0) }
        guard !picked.isEmpty else { return }
        store.updateSettings { settings in for id in picked { settings.favorites.toggle(id) } }
    }

    #if DEBUG
    /// Debug gallery only: a fixed phase; nothing is sent or saved.
    func galleryFixture(_ phase: Phase, account: SmartHomeAccount? = nil, selection: Set<SmartDeviceID> = [], secretRejected: Bool = false) {
        gallery = true
        self.phase = phase
        self.account = account
        self.selection = selection
        self.secretRejected = secretRejected
    }
    #endif
}

/// The pairing screen inside the scan sheet: the device, then what the current step asks for.
struct PairingStepView: View {
    let pairing: SmartHomePairing
    let theme: Theme
    let onDone: () -> Void

    @State private var secret = ""
    @FocusState private var secretFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var candidate: SmartHomeCandidate { pairing.candidate }
    private var tint: Color { candidate.provider.tint }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    stage
                        .frame(height: pairing.phase == .pickFavorites ? 96 : 170)
                        .scaleEffect(pairing.phase == .pickFavorites ? 0.7 : 1)
                        .padding(.top, 8)
                    content
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24).padding(.bottom, 20)
            }
            .scrollIndicators(.never)
            footer
        }
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86), value: pairing.phase)
        .onAppear { if pairing.phase == .connecting { pairing.start() } }
        .onDisappear { pairing.cancel() }
    }

    // MARK: Stage

    @ViewBuilder private var stage: some View {
        switch pairing.phase {
        case .waitingForButton:
            switch candidate.pairing.illustration {
            case .pressLinkButton: BridgeLinkIllustration(tint: tint)
            case .holdPowerButton: HoldPowerIllustration(tint: tint)
            case .device: deviceTile
            }
        case .paired, .pickFavorites:
            SuccessCheck(tint: .green).transition(.scale.combined(with: .opacity))
        case .failed(let failure):
            ZStack {
                Circle().fill(Color.orange.opacity(0.14)).frame(width: 112, height: 112)
                Image(systemName: HomeText.failureSymbol(failure)).font(.system(size: 42, weight: .semibold)).foregroundStyle(.orange)
            }
            .accessibilityHidden(true)
        case .connecting, .needsSecret:
            deviceTile
        }
    }

    private var deviceTile: some View {
        NovaIconTile(symbol: candidate.provider.symbol, color: tint, size: 84)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        VStack(spacing: 4) {
            Text(verbatim: candidate.name).font(.system(size: 17, weight: .semibold, design: .rounded)).lineLimit(1)
            Text(verbatim: HomeText.provider(candidate.provider) + " · " + candidate.host)
                .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)

        switch pairing.phase {
        case .connecting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("home.pair.connecting")).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            }
            .padding(.top, 6)
        case .waitingForButton(let remaining):
            VStack(spacing: 12) {
                Label(L(candidate.pairing.illustration == .holdPowerButton ? "home.pair.holdPower" : "home.pair.pressLink"),
                      systemImage: candidate.pairing.illustration == .holdPowerButton ? "power" : "hand.tap.fill")
                    .font(.system(size: 14, weight: .semibold))
                CountdownRing(remaining: remaining, total: pairing.buttonSeconds, tint: tint)
            }
            .padding(.top, 4)
        case .needsSecret:
            secretForm
        case .paired:
            Label(L("home.pair.success"), systemImage: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.green)
        case .pickFavorites:
            favoritesPicker
        case .failed(let failure):
            Text(HomeText.failure(failure, provider: candidate.provider))
                .font(.system(size: 13, weight: .medium)).foregroundStyle(.orange)
        }
    }

    private var secretForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                SecureField(text: $secret, prompt: Text(L(secretKey))) { Text(L(secretKey)) }
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($secretFocused)
                    .onSubmit(submitSecret)
            }
            .padding(.horizontal, 12).frame(height: 36)
            .background { NovaCardSurface(theme: theme, cornerRadius: 10) }
            if pairing.secretRejected {
                Label(L(candidate.provider == .homeAssistant ? "home.error.invalidToken" : "home.error.invalidCredentials"),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(.orange)
            }
            if candidate.provider == .homeAssistant, let page = tokenPage {
                Button(L("home.token.create"), systemImage: "arrow.up.right.square") { NSWorkspace.shared.open(page) }
                    .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
                    .help(page.absoluteString)
            }
        }
        .frame(maxWidth: 320)
        .onAppear { secretFocused = true }
    }

    private var secretKey: String { candidate.pairing == .token ? "home.pair.token" : "home.pair.password" }

    private var tokenPage: URL? {
        candidate.account(hasSecret: false).baseURL.flatMap(HomeAssistantAPI.tokenPage(base:))
    }

    private func submitSecret() {
        let value = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        secret = ""
        pairing.start(secret: value)
    }

    // MARK: Favorites

    @ViewBuilder private var favoritesPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("home.pair.pickFavorites")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.leading, 8)
                .accessibilityAddTraits(.isHeader)
            if pairing.devices.isEmpty {
                HStack(spacing: 8) {
                    if pairing.loadingDevices {
                        ProgressView().controlSize(.small)
                    } else if let failure = pairing.loadFailure {
                        Label(HomeText.failure(failure, provider: candidate.provider), systemImage: HomeText.failureSymbol(failure))
                            .foregroundStyle(.orange)
                    } else {
                        Label(L("home.pair.noDevices"), systemImage: "square.dashed").foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background { NovaCardSurface(theme: theme, cornerRadius: 14) }
            } else {
                NovaCard(theme: theme, padding: 0) {
                    ForEach(Array(pairing.devices.prefix(60).enumerated()), id: \.element.id) { index, device in
                        if index > 0 { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 50) }
                        PickRow(device: device, selected: pairing.selection.contains(device.id), tint: tint) { pairing.toggle(device.id) }
                            .novaRiseIn(index)
                    }
                }
            }
        }
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        HStack(spacing: 10) {
            Spacer()
            switch pairing.phase {
            case .needsSecret:
                Button(L("action.save"), systemImage: "checkmark") { submitSecret() }
                    .buttonStyle(.novaProminent(tint))
                    .disabled(secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
            case .failed:
                Button(L("home.pair.retry"), systemImage: "arrow.clockwise") { pairing.start() }
                    .buttonStyle(.novaProminent(tint))
                    .keyboardShortcut(.defaultAction)
            case .pickFavorites:
                Button(L("action.done"), systemImage: "checkmark") {
                    pairing.saveFavorites()
                    onDone()
                }
                .buttonStyle(.novaProminent(tint))
                .keyboardShortcut(.defaultAction)
            case .connecting, .waitingForButton, .paired:
                EmptyView()
            }
            Spacer()
        }
        .frame(height: 64)
    }
}

/// A found device in the favorites step: its glyph, name and room, and a check.
private struct PickRow: View {
    let device: SmartDevice
    let selected: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                NovaIconTile(symbol: device.kind.symbol, color: selected ? tint : .gray, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: device.name).font(.system(size: 13)).lineLimit(1)
                    Text(verbatim: device.room ?? HomeText.kind(device.kind)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "star.fill" : "star")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected ? Color.yellow : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, 14).frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityHint(L("home.favorites"))
    }
}

// MARK: - Illustrations

/// Seconds left in the button window, as a draining ring.
private struct CountdownRing: View {
    let remaining: Int
    let total: Int
    let tint: Color

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: 4)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(Double(remaining) / Double(max(total, 1)), 0), 1)))
                .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: remaining)
            Text(verbatim: "\(remaining)").font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
        }
        .frame(width: 48, height: 48)
        .accessibilityElement()
        .accessibilityLabel(Text(Duration.seconds(remaining).formatted(.units(allowed: [.seconds], width: .wide))))
    }
}

/// A bridge seen from above with its round link button pulsing.
private struct BridgeLinkIllustration: View {
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var pulse = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .fill(LinearGradient(colors: colorScheme == .dark ? [Color(white: 0.32), Color(white: 0.2)] : [.white, Color(white: 0.9)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                .frame(width: 140, height: 140)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
            ForEach(0..<2) { ring in
                Circle().stroke(tint.opacity(0.7), lineWidth: 2)
                    .frame(width: 50, height: 50)
                    .scaleEffect(pulse && !reduceMotion ? 1.9 : 1.15)
                    .opacity(pulse && !reduceMotion ? 0 : (reduceMotion ? 0.35 : 0.8))
                    .animation(reduceMotion ? nil : .easeOut(duration: 1.6).repeatForever(autoreverses: false).delay(Double(ring) * 0.8), value: pulse)
            }
            Circle()
                .fill(LinearGradient(colors: [tint.mix(with: .white, by: 0.25), tint], startPoint: .top, endPoint: .bottom))
                .frame(width: 50, height: 50)
                .overlay(Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1))
                .scaleEffect(pulse && !reduceMotion ? 0.94 : 1)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
            Image(systemName: "hand.point.up.left.fill")
                .font(.system(size: 30))
                .foregroundStyle(.primary.opacity(0.75))
                .offset(x: 30, y: pulse && !reduceMotion ? 26 : 34)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
        }
        .onAppear { pulse = true }
        .accessibilityHidden(true)
    }
}

/// A hexagon panel's controller with its power button held: a ring fills while the finger stays.
private struct HoldPowerIllustration: View {
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var hold = false

    var body: some View {
        ZStack {
            Hexagon()
                .fill(LinearGradient(colors: [tint.mix(with: .white, by: 0.35), tint.mix(with: .black, by: 0.1)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 150, height: 132)
                .opacity(0.9)
                .shadow(color: tint.opacity(0.35), radius: 16, y: 8)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.16) : .white)
                .frame(width: 58, height: 76)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: reduceMotion ? 0.7 : (hold ? 1 : 0))
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .linear(duration: 5).repeatForever(autoreverses: false), value: hold)
                Image(systemName: "power").font(.system(size: 15, weight: .bold)).foregroundStyle(tint)
            }
            .frame(width: 36, height: 36)
            .offset(y: -12)
            Image(systemName: "hand.point.up.left.fill")
                .font(.system(size: 28))
                .foregroundStyle(.primary.opacity(0.75))
                .offset(x: 26, y: 14)
        }
        .onAppear { hold = true }
        .accessibilityHidden(true)
    }
}

private struct Hexagon: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + w * 0.25, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.75, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.75, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.25, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

/// A check drawn into a filled circle.
private struct SuccessCheck: View {
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.16)).frame(width: 120, height: 120)
                .scaleEffect(drawn || reduceMotion ? 1 : 0.6)
            Circle().fill(LinearGradient(colors: [tint.mix(with: .white, by: 0.2), tint], startPoint: .top, endPoint: .bottom))
                .frame(width: 84, height: 84)
                .shadow(color: tint.opacity(0.4), radius: 12, y: 5)
                .scaleEffect(drawn || reduceMotion ? 1 : 0.4)
            CheckShape()
                .trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                .frame(width: 38, height: 30)
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.65)) { drawn = true }
        }
        .accessibilityHidden(true)
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.05))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}
