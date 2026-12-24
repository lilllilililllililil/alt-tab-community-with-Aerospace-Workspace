import Cocoa

/// The pure decisions behind asking AeroSpace for its windows: each question starts two `aerospace` processes.
/// See `AeroSpaceRefreshRulesSpecs.md`.
enum AeroSpaceRefreshRules {
    /// The WindowServer reports every menu, tooltip and popover that closes. AeroSpace lists none of them, so
    /// its answer can only have changed when the closed window was in its last one.
    static func needsRefresh(closed wid: CGWindowID, listed: [CGWindowID: String]) -> Bool {
        listed[wid] != nil
    }
}

/// Spaces out the restarts of `aerospace subscribe`, and gives up when it keeps ending without a single event.
struct SubscriptionCircuitBreaker {
    private static let restartDelays: [TimeInterval] = [2, 5, 15, 30]
    /// Failures in a row: an event resets it, time doesn't. The delays add up to 52 s, so counting the failures
    /// of a shorter period would never reach the limit.
    private(set) var failureCount = 0

    /// The delay before the next restart, or nil to stop restarting.
    mutating func recordFailure() -> TimeInterval? {
        failureCount += 1
        return failureCount <= Self.restartDelays.count ? Self.restartDelays[failureCount - 1] : nil
    }

    mutating func reset() { failureCount = 0 }
}
