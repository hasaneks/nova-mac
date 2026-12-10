import AppKit
import Network
import Observation

/// A single local engine supplies every surface. System sleep and connectivity never confirm an outage.
@MainActor @Observable final class HealthCoordinator {
    private(set) var states: [UUID: HealthMonitorState] = [:]
    var onEvent: ((HealthEvent) -> Void)?

    @ObservationIgnored private let checker: HealthChecker
    @ObservationIgnored private let limiter = HealthCheckLimiter(limit: 4)
    @ObservationIgnored private var endpoints: [UUID: HealthEndpoint] = [:]
    @ObservationIgnored private var jobs: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var revisions: [UUID: UUID] = [:]
    @ObservationIgnored private var pauseReason: HealthPauseReason?
    @ObservationIgnored private var networkAvailable = true
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var observationGeneration: UUID?

    @ObservationIgnored private let observeEnvironment: Bool

    init(checker: HealthChecker? = nil, observeEnvironment: Bool = true) {
        self.checker = checker ?? HealthChecker(credentials: { endpointID, header in
            try await HealthCredentialStore.shared.value(endpointID: endpointID, headerID: header.id)
        })
        self.observeEnvironment = observeEnvironment
        startObserving()
    }

    func configure(_ values: [HealthEndpoint]) {
        let restarting = stopped
        if stopped { stopped = false; startObserving() }
        // Duplicate IDs are rejected by document validation; the coordinator remains safe independently.
        var next: [UUID: HealthEndpoint] = [:]
        for endpoint in values.prefix(20) where next[endpoint.id] == nil { next[endpoint.id] = endpoint }
        guard restarting || next != endpoints else { return }
        for id in Array(endpoints.keys) where next[id] == nil {
            cancelJob(id)
            states.removeValue(forKey: id)
        }
        for (id, endpoint) in next {
            guard endpoints[id] != endpoint else {
                if jobs[id] == nil { begin(endpoint) }
                continue
            }
            cancelJob(id)
            let previous = endpoints[id]
            let sameTarget = previous?.url == endpoint.url && previous?.method == endpoint.method
                && previous?.expectedStatusMin == endpoint.expectedStatusMin && previous?.expectedStatusMax == endpoint.expectedStatusMax && previous?.headers == endpoint.headers
            // Renaming, cadence and pause changes retain an existing incident's identity.
            if !sameTarget { states[id] = HealthMonitorState(endpointID: id) }
            endpoints[id] = endpoint
            begin(endpoint)
        }
        endpoints = next
    }

    #if DEBUG
    /// Development gallery only: fixed observations for a disposable store's endpoints, no network.
    func galleryFixture(_ observations: [UUID: [HealthObservation]]) {
        cancelAllJobs()
        for (id, values) in observations {
            var monitor = HealthMonitorState(endpointID: id)
            for value in values { monitor.observe(value, at: Date()) }
            states[id] = monitor
        }
    }
    #endif

    func pause(reason: HealthPauseReason = .systemSleep) {
        pauseReason = reason
        cancelAllJobs()
        for endpoint in endpoints.values {
            apply(.paused(endpoint.enabled ? reason : .disabled), to: endpoint.id)
        }
    }

    func resume() {
        stopped = false
        pauseReason = nil
        startObserving()
        restartChecks()
    }

    func stop() {
        stopped = true
        pauseReason = .user
        cancelAllJobs()
        for endpoint in endpoints.values { apply(.paused(endpoint.enabled ? .user : .disabled), to: endpoint.id) }
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        pathMonitor?.cancel()
        pathMonitor = nil
        observationGeneration = nil
    }

    func refresh() {
        guard !stopped else { return }
        restartChecks()
    }

    private func startObserving() {
        guard observeEnvironment, pathMonitor == nil else { return }
        let generation = UUID()
        observationGeneration = generation
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        observers.append(workspaceCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.observationGeneration == generation, !self.stopped, self.pauseReason == nil else { return }
                self.pause()
            }
        })
        observers.append(workspaceCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.observationGeneration == generation, !self.stopped, self.pauseReason == .systemSleep else { return }
                self.resume()
            }
        })
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard self?.observationGeneration == generation else { return }
                self?.connectivityChanged(available)
            }
        }
        pathMonitor = monitor
        monitor.start(queue: DispatchQueue(label: "nova.health.connectivity", qos: .utility))
    }

    private func connectivityChanged(_ available: Bool) {
        guard !stopped, networkAvailable != available else { return }
        networkAvailable = available
        guard pauseReason == nil else { return }
        if available { restartChecks() }
        else {
            cancelAllJobs()
            for endpoint in endpoints.values {
                apply(endpoint.enabled ? .networkUnavailable : .paused(.disabled), to: endpoint.id)
            }
        }
    }

    private func restartChecks() {
        cancelAllJobs()
        for endpoint in endpoints.values { begin(endpoint) }
    }

    private func begin(_ endpoint: HealthEndpoint) {
        guard !stopped, jobs[endpoint.id] == nil else { return }
        guard endpoint.enabled else { apply(.paused(.disabled), to: endpoint.id); return }
        if let pauseReason { apply(.paused(pauseReason), to: endpoint.id); return }
        guard networkAvailable else { apply(.networkUnavailable, to: endpoint.id); return }
        do { try endpoint.validate() } catch { return }
        let token = UUID()
        revisions[endpoint.id] = token
        let checker = self.checker
        let limiter = self.limiter
        jobs[endpoint.id] = Task { [weak self] in
            while !Task.isCancelled {
                guard self?.isCurrent(endpoint.id, token: token) == true else { return }
                let start = ContinuousClock.now
                do {
                    let observation = try await limiter.withPermit { try await checker.check(endpoint) }
                    guard !Task.isCancelled, self?.isCurrent(endpoint.id, token: token) == true else { return }
                    self?.apply(observation, to: endpoint.id)
                } catch is CancellationError { return }
                catch {
                    // Invalid configuration never becomes a target outage.
                    return
                }
                // One next check, no attempt to replay intervals missed during sleep.
                let elapsed = start.duration(to: .now)
                let delay = max(Duration.zero, Duration.seconds(endpoint.interval) - elapsed)
                do { try await Task.sleep(for: delay) } catch { return }
            }
        }
    }

    private func isCurrent(_ id: UUID, token: UUID) -> Bool {
        !stopped && pauseReason == nil && networkAvailable && revisions[id] == token && endpoints[id]?.enabled == true
    }

    private func cancelJob(_ id: UUID) {
        revisions.removeValue(forKey: id)
        jobs.removeValue(forKey: id)?.cancel()
    }

    private func cancelAllJobs() {
        revisions.removeAll()
        jobs.values.forEach { $0.cancel() }
        jobs.removeAll()
    }

    private func apply(_ observation: HealthObservation, to id: UUID) {
        var monitor = states[id] ?? HealthMonitorState(endpointID: id)
        let event = monitor.observe(observation, at: Date())
        states[id] = monitor
        if let event { onEvent?(event) }
    }
}
