import Foundation

/// What Nova asks a device to do. There is deliberately no unlock: locks (and garage doors) are only shown.
public enum SmartAction: Hashable, Codable, Sendable {
    case toggle, turnOn, turnOff
    /// Light brightness 1–100; 0 turns the light off.
    case brightness(Int)
    /// White color temperature in kelvin.
    case kelvin(Int)
    /// Hue 0–360, saturation 0–100.
    case color(hue: Int, saturation: Int)
    /// Cover position 0 (closed) … 100 (open).
    case position(Int)
    /// Fan speed 1–100; 0 turns the fan off.
    case speed(Int)
    /// One of the device's own presets.
    case preset(String)
    /// Runs a scene or script.
    case activate
    case stop, open, close

    /// Color temperatures Nova sends; lights clamp to their own range as well.
    public static let kelvinRange = 1_000...20_000

    /// Values brought into range: percentages 0–100, hue around the circle, presets at most 64 characters.
    public var clamped: SmartAction {
        switch self {
        case .brightness(let percent): .brightness(min(100, max(0, percent)))
        case .kelvin(let value): .kelvin(min(Self.kelvinRange.upperBound, max(Self.kelvinRange.lowerBound, value)))
        case .color(let hue, let saturation): .color(hue: ((hue % 360) + 360) % 360, saturation: min(100, max(0, saturation)))
        case .position(let percent): .position(min(100, max(0, percent)))
        case .speed(let percent): .speed(min(100, max(0, percent)))
        case .preset(let mode): .preset(String(mode.prefix(64)))
        default: self
        }
    }

    /// Continuous adjustments: while a call to the device runs, only the latest of each slot waits.
    public var slot: String? {
        switch self {
        case .brightness: "brightness"
        case .kelvin, .color: "color"
        case .speed: "speed"
        case .preset: "preset"
        case .position: "position"
        default: nil
        }
    }

    /// On, off or toggle: the newest of these replaces everything waiting for the device.
    public var isPower: Bool {
        switch self {
        case .toggle, .turnOn, .turnOff: true
        default: false
        }
    }

    /// Whether `device` takes this action: it is reachable and reports the capability the action needs.
    /// Locks report none, so nothing ever reaches one.
    public func isAllowed(on device: SmartDevice) -> Bool {
        guard device.isAvailable, device.kind != .lock else { return false }
        let capabilities = device.capabilities
        switch clamped {
        case .toggle: return capabilities.contains(device.kind == .cover ? .openClose : .power)
        case .turnOn, .turnOff: return capabilities.contains(.power)
        case .brightness: return capabilities.contains(.brightness)
        case .kelvin: return capabilities.contains(.colorTemperature)
        case .color: return capabilities.contains(.color)
        case .position: return capabilities.contains(.position)
        case .speed: return capabilities.contains(.speed)
        case .preset(let mode): return capabilities.contains(.presets) && !mode.isEmpty && device.state.presets.contains(mode)
        case .activate: return capabilities.contains(.activate)
        case .stop, .open, .close: return capabilities.contains(.openClose)
        }
    }
}

/// Why a read, a pairing or an action failed. Carries no text from the network, so a token or a URL with one
/// can never end up in the UI or a log through it.
public enum SmartHomeFailure: String, Error, Codable, Equatable, Sendable {
    case notConfigured
    /// The token, key or password was refused.
    case invalidCredentials
    case unreachable, notFound, server, invalidResponse
    /// The device answered with a redirect. Nova never follows one, so a secret cannot reach another host.
    case redirect
    /// App Transport Security refused plain http to a non-local host.
    case insecureConnection
    /// TLS failed: untrusted, expired, not yet valid, self-signed or not the pinned certificate.
    case untrustedCertificate
    /// The address is not on the local network and this provider only talks to local devices.
    case notLocal
    case unsupported
    case rateLimited
    /// The Keychain could not be read without interaction (the screen is locked).
    case locked
    /// A link button or power button was not pressed in time.
    case pairingTimedOut

    public static func status(_ code: Int) -> SmartHomeFailure? {
        switch code {
        case 200..<300: nil
        case 300..<400: .redirect
        case 401, 403: .invalidCredentials
        case 404: .notFound
        case 429: .rateLimited
        case 500..<600: .server
        default: .invalidResponse
        }
    }

    /// A transport error, told apart where the fix differs: use https, trust the certificate, or reach the host.
    public static func transport(_ code: URLError.Code) -> SmartHomeFailure {
        switch code {
        case .appTransportSecurityRequiresSecureConnection: .insecureConnection
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .secureConnectionFailed, .clientCertificateRejected: .untrustedCertificate
        case .httpTooManyRedirects, .redirectToNonExistentLocation: .redirect
        default: .unreachable
        }
    }

    /// Failures that a later read can fix by itself; the others need the user (a new secret, https, a test).
    public var isTransient: Bool {
        switch self {
        case .unreachable, .server, .invalidResponse, .rateLimited, .notFound: true
        default: false
        }
    }
}

/// Requests carry secrets, so no redirect is followed: not to another host, not even to the same one.
public enum SmartHomeRedirectPolicy {
    /// The request URLSession should send instead of `proposed`; always nil, so the 3xx itself comes back.
    public static func follow(_ proposed: URLRequest, from original: URLRequest?) -> URLRequest? { nil }
}

/// Calls in flight per device, adjustments waiting behind them, and the state shown right after a tap until a
/// read confirms it. A power action replaces everything waiting; an adjustment replaces the waiting one of its
/// slot and goes last.
public struct SmartActionQueue: Sendable {
    /// How long an expected state is shown without a read agreeing with it.
    public static let expectationLifetime: TimeInterval = 8

    public struct Expectation: Equatable, Sendable {
        public var device: SmartDevice
        public var expires: Date
    }

    public enum Decision: Equatable, Sendable {
        /// Send this now; `finish` must follow.
        case send(SmartAction)
        /// A call to the device is running; this goes out after it.
        case queued(SmartAction)
        /// Shown but not sent (a preview, or no connection that could send it).
        case shown(SmartAction)
        /// Not allowed on the device.
        case rejected
    }

    public private(set) var running: Set<SmartDeviceID> = []
    public private(set) var waiting: [SmartDeviceID: [SmartAction]] = [:]
    public private(set) var expected: [SmartDeviceID: Expectation] = [:]

    public init() {}

    /// The calls waiting behind a running call once `action` is asked for, or nil when it cannot wait.
    public static func queue(_ action: SmartAction, after queue: [SmartAction]) -> [SmartAction]? {
        if action.isPower { return [action] }
        guard let slot = action.slot else { return nil }
        return queue.filter { $0.slot != slot } + [action]
    }

    /// Whether a queued call still goes out after the running call to the same device failed this way.
    /// Connection, credential and certificate failures would fail it too.
    public static func sendsQueued(after failure: SmartHomeFailure) -> Bool {
        switch failure {
        case .notFound, .server, .invalidResponse, .rateLimited, .unsupported: true
        default: false
        }
    }

    public func isRunning(_ id: SmartDeviceID) -> Bool { running.contains(id) }

    /// A call to this device is running or an adjustment waits behind one.
    public func isSettling(_ id: SmartDeviceID) -> Bool { running.contains(id) || waiting[id] != nil }

    /// The expected state while it lasts.
    public func shown(_ id: SmartDeviceID, now: Date = Date()) -> SmartDevice? {
        guard let expectation = expected[id], expectation.expires > now else { return nil }
        return expectation.device
    }

    /// `action` asked for on `current` (the device as shown). `sending` is false when nothing could be sent:
    /// the expected state is still shown, as a preview.
    public mutating func submit(_ action: SmartAction, to current: SmartDevice, sending: Bool = true, now: Date = Date()) -> Decision {
        let action = action.clamped
        guard action.isAllowed(on: current) else { return .rejected }
        let id = current.id
        let expires = now.addingTimeInterval(Self.expectationLifetime)
        if running.contains(id) {
            var waitingAction = action
            // A waiting toggle goes out as the state it shows now, whatever the running call leaves behind.
            if action == .toggle, current.kind != .cover {
                waitingAction = current.applying(action).isActive ? .turnOn : .turnOff
            }
            guard let queue = Self.queue(waitingAction, after: waiting[id] ?? []) else { return .rejected }
            waiting[id] = queue
            expected[id] = Expectation(device: current.applying(waitingAction), expires: expires)
            return .queued(waitingAction)
        }
        expected[id] = Expectation(device: current.applying(action), expires: expires)
        guard sending else { return .shown(action) }
        running.insert(id)
        return .send(action)
    }

    /// A read after the call: the expected state goes once the device confirms it.
    public mutating func confirm(_ fresh: SmartDevice) {
        if let expectation = expected[fresh.id], fresh.confirms(expectation.device) { expected[fresh.id] = nil }
    }

    /// The running call returned. Returns the waiting actions to submit again, in order: the first goes out,
    /// the rest queue behind it. After a failure the waiting ones go only when `sendsQueued` allows.
    public mutating func finish(_ id: SmartDeviceID, failure: SmartHomeFailure? = nil) -> [SmartAction] {
        if let failure {
            if !Self.sendsQueued(after: failure) { waiting[id] = nil }
            if waiting[id] == nil { expected[id] = nil }
        }
        running.remove(id)
        return waiting.removeValue(forKey: id) ?? []
    }

    /// After a read: an expected state stays only while it is still settling or the read disagrees with it,
    /// and never past its lifetime.
    public mutating func settle(now: Date = Date(), read: (SmartDeviceID) -> SmartDevice?) {
        expected = expected.filter { id, expectation in
            guard expectation.expires > now else { return false }
            return isSettling(id) || read(id).map { !$0.confirms(expectation.device) } == true
        }
    }

    /// Forgets everything for one connection (its address or secret changed, or it was removed).
    public mutating func removeAll(for account: SmartHomeAccountKey) {
        running = running.filter { $0.account != account }
        waiting = waiting.filter { $0.key.account != account }
        expected = expected.filter { $0.key.account != account }
    }

    public mutating func removeAll() {
        running = []; waiting = [:]; expected = [:]
    }
}

/// When a connection reads again. Nothing polls while no home surface is visible and no native widget is placed;
/// a live push channel (SSE, WebSocket) replaces polling entirely.
public enum SmartPollSchedule {
    public enum Surface: Hashable, Sendable {
        /// The notch tab, open in front of the user.
        case notch
        /// Desktop and standby widgets, only glanced at.
        case widget
        /// A placed WidgetKit widget, refreshed in the background.
        case nativeWidget
    }

    public static let visibleInterval: TimeInterval = 10
    public static let widgetInterval: TimeInterval = 30
    public static let nativeWidgetInterval: TimeInterval = 60
    public static let maximumBackoff: TimeInterval = 300

    public static func base(for surface: Surface) -> TimeInterval {
        switch surface {
        case .notch: visibleInterval
        case .widget: widgetInterval
        case .nativeWidget: nativeWidgetInterval
        }
    }

    /// The cadence of the most prominent visible surface; nil when there is none.
    public static func base(for surfaces: some Sequence<Surface>) -> TimeInterval? {
        surfaces.map { base(for: $0) }.min()
    }

    /// `base` while healthy; after `failures` consecutive failures twice that, doubling up to 5 minutes.
    public static func interval(failures: Int, base: TimeInterval = visibleInterval) -> TimeInterval {
        guard failures > 0 else { return base }
        return min(maximumBackoff, base * pow(2, Double(min(failures, 10))))
    }

    /// The wait before the next poll; nil while a push channel is live (nothing polls).
    public static func pollInterval(pushLive: Bool, failures: Int, base: TimeInterval) -> TimeInterval? {
        pushLive ? nil : interval(failures: failures, base: base)
    }

    /// The wait before reopening a dropped push channel: 10 s after the first drop, doubling up to 5 minutes.
    public static func reconnectDelay(attempts: Int) -> TimeInterval {
        guard attempts > 0 else { return 0 }
        return min(maximumBackoff, visibleInterval * pow(2, Double(min(attempts - 1, 10))))
    }
}
