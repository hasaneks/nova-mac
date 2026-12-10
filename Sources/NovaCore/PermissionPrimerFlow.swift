import Foundation

extension PermissionKind {
    /// macOS reports this grant to Nova. Automation is per target app, so Nova only learns it by asking; local
    /// network access has no status API at all (a refusal only shows as a failed Bonjour browse).
    public var statusIsKnown: Bool { self != .automation && self != .localNetwork }
}

/// The primer's decisions, with every system call injected so the flow is testable without TCC.
/// "Later" (or Esc) never reaches the system request; a denied grant only opens System Settings.
@MainActor public final class PermissionPrimerFlow {
    public enum Phase: Equatable, Sendable {
        case idle
        /// The primer is on screen with this step's button.
        case asking(PermissionPrimerStep)
        /// The request is out (or System Settings is open); the primer waits for the grant.
        case waiting
        /// Closed: `true` when the grant is there (or, for automation, was asked for).
        case finished(Bool)
    }

    public struct Actions {
        public var state: @MainActor () async -> PermissionState
        public var request: @MainActor () async -> Void
        public var openSettings: @MainActor () -> Void
        public var sleep: @MainActor (Duration) async throws -> Void

        public init(state: @escaping @MainActor () async -> PermissionState,
                    request: @escaping @MainActor () async -> Void,
                    openSettings: @escaping @MainActor () -> Void,
                    sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
            self.state = state; self.request = request; self.openSettings = openSettings; self.sleep = sleep
        }
    }

    /// Accessibility and Input Monitoring change in System Settings with no notification; look once a second.
    public static let pollInterval: Duration = .seconds(1)
    /// Two minutes of looking, then the primer gives up.
    public static let pollLimit = 120

    public let kind: PermissionKind
    public private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { onChange?(phase) } }
    }
    public var onChange: ((Phase) -> Void)?
    private let actions: Actions
    private var generation = 0

    public init(kind: PermissionKind, actions: Actions) {
        self.kind = kind
        self.actions = actions
    }

    public var isFinished: Bool { if case .finished = phase { true } else { false } }

    /// Reads the grant: already there finishes at once without any UI.
    public func start() async {
        let state = await actions.state()
        guard phase == .idle else { return }
        let step = PermissionPrimerStep.resolve(state)
        phase = step == .done ? .finished(true) : .asking(step)
    }

    /// The primary button.
    public func allow() async {
        guard case .asking(let step) = phase else { return }
        generation += 1
        let token = generation
        switch step {
        case .done:
            phase = .finished(true)
        case .openSettings:
            actions.openSettings()
            phase = .waiting
            await poll(token: token, stopOnDenial: false)
        case .prime:
            phase = .waiting
            await actions.request()
            guard generation == token, phase == .waiting else { return }
            guard kind.statusIsKnown else { phase = .finished(true); return }
            let state = await actions.state()
            guard generation == token, phase == .waiting else { return }
            let promptAnswered = !kind.grantedInSystemSettings
            if state == .granted {
                phase = .finished(true)
            } else if promptAnswered, state.needsSystemSettings {
                phase = .finished(false)
            } else {
                // A prompt still open (Bluetooth, location) or a System Settings switch: wait for it.
                await poll(token: token, stopOnDenial: promptAnswered)
            }
        }
    }

    /// "Later", Esc or closing the panel: no request, and any waiting stops.
    public func later() {
        generation += 1
        guard !isFinished else { return }
        phase = .finished(false)
    }

    private func poll(token: Int, stopOnDenial: Bool) async {
        for _ in 0..<Self.pollLimit {
            do { try await actions.sleep(Self.pollInterval) } catch { return }
            guard generation == token, phase == .waiting else { return }
            let state = await actions.state()
            guard generation == token, phase == .waiting else { return }
            if state == .granted { phase = .finished(true); return }
            if stopOnDenial, state.needsSystemSettings { phase = .finished(false); return }
        }
        guard generation == token, phase == .waiting else { return }
        phase = .finished(false)
    }
}
