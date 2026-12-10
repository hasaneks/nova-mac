import Foundation

/// One connection's push channel (SSE, WebSocket) as `SmartHomeStore` drives it: when it may open, whether it is
/// live (and polling stops), and the backoff after it drops. A refused secret stops reconnecting until the
/// connection is reset with a new secret or address; a channel Nova closed itself (sleep, nothing on screen)
/// reopens without waiting.
public struct SmartPushState: Equatable, Sendable {
    /// Drops in a row without the channel coming up in between.
    public private(set) var attempts = 0
    /// No new channel before this time.
    public private(set) var nextAttempt: Date?
    /// Open and confirmed (`.connected`): the store does not poll.
    public private(set) var live = false
    /// The provider refused the secret over the channel; polling reports it, the channel stays shut.
    public private(set) var refused = false

    public init() {}

    /// Whether a channel may be opened now.
    public func canStart(now: Date) -> Bool {
        !refused && now >= (nextAttempt ?? .distantPast)
    }

    /// The channel confirmed it is open: polling stops and the backoff starts over.
    public mutating func connected() {
        live = true
        attempts = 0
        nextAttempt = nil
    }

    /// The channel ended on its own (dropped, failed, or never came up): polling resumes and the next channel
    /// waits 10 s, doubling up to 5 minutes while drops continue.
    public mutating func ended(failure: SmartHomeFailure?, now: Date) {
        live = false
        if failure == .invalidCredentials {
            refused = true
            nextAttempt = nil
            return
        }
        attempts += 1
        nextAttempt = now.addingTimeInterval(SmartPollSchedule.reconnectDelay(attempts: attempts))
    }

    /// Nova closed the channel (sleep, no surface left, favorites changed): no backoff is owed for it.
    public mutating func stopped() {
        live = false
    }

    /// The Mac woke or the session came back: the network changed, so the next channel need not wait out a
    /// backoff earned before.
    public mutating func resumed() {
        nextAttempt = nil
    }
}
