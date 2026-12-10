import Foundation

/// Where the face model is published: an https URL and the archive's SHA-256, read from Info.plist.
/// No address means the model is honestly unavailable; nothing pretends otherwise.
public struct FaceModelSource: Equatable, Sendable {
    public let url: URL
    public let sha256: String

    /// `sha256` falls back to the pinned digest when the plist leaves it empty; a malformed digest
    /// or a non-https address yields no source at all.
    public init?(url: String?, sha256: String?, pinnedSHA256: String) {
        guard let text = url?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let url = URL(string: text), url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty else { return nil }
        let given = (sha256 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digest = given.isEmpty ? pinnedSHA256.lowercased() : given
        guard Self.isDigest(digest) else { return nil }
        self.url = url
        self.sha256 = digest
    }

    public static func isDigest(_ text: String) -> Bool {
        text.count == 64 && text.allSatisfy { $0.isHexDigit }
    }

    public static func matches(_ computed: String, expected: String) -> Bool {
        isDigest(computed) && computed.lowercased() == expected.lowercased()
    }
}

/// Why a model download or install stopped.
public enum FaceModelFailure: String, Sendable, Equatable {
    case network, checksum, unpack, compile
}

/// The model's lifecycle on this Mac.
public enum FaceModelPhase: Sendable, Equatable {
    case unavailable
    case missing
    case downloading(Double)
    case verifying
    case installing
    case ready
    case failed(FaceModelFailure)

    public var isBusy: Bool {
        switch self {
        case .downloading, .verifying, .installing: true
        default: false
        }
    }
}

/// The download and install state machine. Events that make no sense in the current phase are refused,
/// so a late progress report or a double tap can never move the model into a wrong state.
public struct FaceModelMachine: Sendable, Equatable {
    public enum Event: Sendable, Equatable {
        /// Files on disk were checked; `sourceAvailable` says whether a download address exists.
        case refreshed(installed: Bool, sourceAvailable: Bool)
        case startDownload
        case progress(Double)
        case downloaded
        /// A local archive (debug install) goes straight to verification.
        case installLocal
        case verified
        case installed
        case failed(FaceModelFailure)
        case cancelled
        case removed(sourceAvailable: Bool)
    }

    public private(set) var phase: FaceModelPhase

    public init(phase: FaceModelPhase = .missing) { self.phase = phase }

    @discardableResult
    public mutating func handle(_ event: Event) -> Bool {
        switch (event, phase) {
        case (.refreshed(let installed, let available), let current) where !current.isBusy:
            if installed { phase = .ready }
            else if case .failed = current, available { return false }   // keep the failure visible for retry
            else { phase = available ? .missing : .unavailable }
        case (.startDownload, .missing), (.startDownload, .failed):
            phase = .downloading(0)
        case (.progress(let fraction), .downloading(let old)):
            let clamped = fraction.isFinite ? min(1, max(0, fraction)) : old
            guard clamped != old else { return false }
            phase = .downloading(clamped)
        case (.downloaded, .downloading):
            phase = .verifying
        case (.installLocal, let current) where !current.isBusy:
            phase = .verifying
        case (.verified, .verifying):
            phase = .installing
        case (.installed, .installing):
            phase = .ready
        case (.failed(let failure), let current) where current.isBusy:
            phase = .failed(failure)
        case (.cancelled, .downloading):
            phase = .missing
        case (.removed(let available), let current) where !current.isBusy || isDownloading(current):
            phase = available ? .missing : .unavailable
        default:
            return false
        }
        return true
    }

    private func isDownloading(_ phase: FaceModelPhase) -> Bool {
        if case .downloading = phase { true } else { false }
    }
}

/// Automatic retries for transient network failures; the user can always retry by hand afterwards.
public enum FaceModelRetryPolicy {
    public static let maximumAttempts = 3

    /// The wait before attempt `attempt + 1`, or nil to give up. `attempt` counts from 0.
    public static func delay(afterAttempt attempt: Int, urlErrorCode: Int?, httpStatus: Int?) -> TimeInterval? {
        guard attempt + 1 < maximumAttempts else { return nil }
        let transient: Bool
        if let status = httpStatus { transient = status >= 500 || status == 408 || status == 429 }
        else if let code = urlErrorCode { transient = transientCodes.contains(code) }
        else { transient = false }
        return transient ? pow(3, Double(attempt)) : nil
    }

    private static let transientCodes: Set<Int> = [
        URLError.timedOut.rawValue, URLError.networkConnectionLost.rawValue, URLError.cannotConnectToHost.rawValue,
        URLError.dnsLookupFailed.rawValue, URLError.cannotFindHost.rawValue, URLError.notConnectedToInternet.rawValue,
    ]
}
