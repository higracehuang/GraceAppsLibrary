import Foundation

/// Persisted telemetry counters tracking user demand and inventory outcomes for a rewarded placement.
public struct RewardedDemandMetrics: Equatable, Sendable {
    public let taps: Int
    public let unlocked: Int
    public let unavailable: Int

    public init(taps: Int = 0, unlocked: Int = 0, unavailable: Int = 0) {
        self.taps = taps
        self.unlocked = unlocked
        self.unavailable = unavailable
    }

    /// Fraction of demand taps that successfully unlocked a pass (`0.0` when `taps == 0`).
    public var fillRate: Double {
        taps > 0 ? Double(unlocked) / Double(taps) : 0
    }
}

/// Shared persisted store for time-boxed feature passes (e.g., 24-hour passes earned from rewarded ads)
/// and per-placement demand telemetry counters. Companion to `FreeLimitBonusStore`.
public final class TimedPassStore: @unchecked Sendable {
    public static let shared = TimedPassStore()
    public static let didChangeNotification = Notification.Name("GraceApps_TimedPassStore_DidChange")

    /// Default pass duration (24 hours).
    public static let defaultPassDuration: TimeInterval = 24 * 60 * 60

    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    // MARK: - Storage Keys

    private func passStorageKey(for key: String) -> String {
        "GraceApps_TimedPass_Expiry_\(key)"
    }

    private func demandTapsKey(for key: String) -> String {
        "GraceApps_RewardedDemand_Taps_\(key)"
    }

    private func demandUnlockedKey(for key: String) -> String {
        "GraceApps_RewardedDemand_Unlocked_\(key)"
    }

    private func demandUnavailableKey(for key: String) -> String {
        "GraceApps_RewardedDemand_Unavailable_\(key)"
    }

    private func postChange() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    // MARK: - Pass Lifecycle

    /// Grants or refreshes a timed pass for `key` starting at `startDate`.
    public func grantPass(
        duration: TimeInterval = TimedPassStore.defaultPassDuration,
        for key: String,
        from startDate: Date = Date()
    ) {
        guard duration > 0 else { return }
        let expiry = startDate.addingTimeInterval(duration)
        userDefaults.set(expiry.timeIntervalSince1970, forKey: passStorageKey(for: key))
        postChange()
    }

    /// Grants or refreshes a timed pass using any String-backed enum trigger.
    public func grantPass<T: RawRepresentable>(
        duration: TimeInterval = TimedPassStore.defaultPassDuration,
        for key: T,
        from startDate: Date = Date()
    ) where T.RawValue == String {
        grantPass(duration: duration, for: key.rawValue, from: startDate)
    }

    /// Returns the stored expiration timestamp for `key`, if one is set.
    public func expirationDate(for key: String) -> Date? {
        let storageKey = passStorageKey(for: key)
        guard userDefaults.object(forKey: storageKey) != nil else { return nil }
        let timestamp = userDefaults.double(forKey: storageKey)
        return timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : nil
    }

    /// Returns the stored expiration timestamp using any String-backed enum trigger.
    public func expirationDate<T: RawRepresentable>(for key: T) -> Date? where T.RawValue == String {
        expirationDate(for: key.rawValue)
    }

    /// Returns `true` when `key` has an active unexpired timed pass at `date`.
    public func hasActivePass(for key: String, at date: Date = Date()) -> Bool {
        guard let expiry = expirationDate(for: key) else { return false }
        return expiry > date
    }

    /// Returns `true` when `key` has an active unexpired timed pass at `date`.
    public func hasActivePass<T: RawRepresentable>(for key: T, at date: Date = Date()) -> Bool where T.RawValue == String {
        hasActivePass(for: key.rawValue, at: date)
    }

    /// Returns remaining pass duration in seconds (`0` when expired or missing).
    public func remainingTime(for key: String, at date: Date = Date()) -> TimeInterval {
        guard let expiry = expirationDate(for: key) else { return 0 }
        return max(0, expiry.timeIntervalSince(date))
    }

    /// Returns remaining pass duration in seconds (`0` when expired or missing).
    public func remainingTime<T: RawRepresentable>(for key: T, at date: Date = Date()) -> TimeInterval where T.RawValue == String {
        remainingTime(for: key.rawValue, at: date)
    }

    /// Returns a compact localized label for remaining pass time (e.g. `"24h left"` or `"45m left"`), or `nil` if inactive.
    public func remainingTimeFormatted(for key: String, at date: Date = Date()) -> String? {
        let remaining = remainingTime(for: key, at: date)
        guard remaining > 0 else { return nil }

        let totalMinutes = max(1, Int(ceil(remaining / 60)))
        if totalMinutes >= 60 {
            let hours = totalMinutes / 60
            return String(
                format: NSLocalizedString(Constants.StringKeys.rewardedUnlockRemainingHoursFormat, bundle: .module, comment: ""),
                hours
            )
        } else {
            return String(
                format: NSLocalizedString(Constants.StringKeys.rewardedUnlockRemainingMinutesFormat, bundle: .module, comment: ""),
                totalMinutes
            )
        }
    }

    /// Returns a compact localized label for remaining pass time using any String-backed enum trigger.
    public func remainingTimeFormatted<T: RawRepresentable>(for key: T, at date: Date = Date()) -> String? where T.RawValue == String {
        remainingTimeFormatted(for: key.rawValue, at: date)
    }

    /// Removes expired timestamps for the specified keys and notifies observers if any expired entry was cleaned up.
    public func pruneExpiredPasses(for keys: [String], at date: Date = Date()) {
        var didPrune = false
        for key in keys {
            if let expiry = expirationDate(for: key), expiry <= date {
                userDefaults.removeObject(forKey: passStorageKey(for: key))
                didPrune = true
            }
        }
        if didPrune {
            postChange()
        }
    }

    /// Removes expired timestamps using any String-backed enum triggers.
    public func pruneExpiredPasses<T: RawRepresentable>(for keys: [T], at date: Date = Date()) where T.RawValue == String {
        pruneExpiredPasses(for: keys.map(\.rawValue), at: date)
    }

    /// Immediately clears any pass stored for `key`.
    public func expirePass(for key: String) {
        userDefaults.removeObject(forKey: passStorageKey(for: key))
        postChange()
    }

    /// Immediately clears any pass stored for `key`.
    public func expirePass<T: RawRepresentable>(for key: T) where T.RawValue == String {
        expirePass(for: key.rawValue)
    }

    /// Immediately clears passes for all provided keys.
    public func expireAllPasses(for keys: [String]) {
        for key in keys {
            userDefaults.removeObject(forKey: passStorageKey(for: key))
        }
        postChange()
    }

    /// Immediately clears passes for all provided enum keys.
    public func expireAllPasses<T: RawRepresentable>(for keys: [T]) where T.RawValue == String {
        expireAllPasses(for: keys.map(\.rawValue))
    }

    // MARK: - Demand Telemetry

    /// Increments the tap counter when a user initiates a rewarded-ad unlock for `key`.
    public func recordDemandTap(for key: String) {
        let storageKey = demandTapsKey(for: key)
        userDefaults.set(userDefaults.integer(forKey: storageKey) + 1, forKey: storageKey)
        postChange()
    }

    /// Increments the tap counter using any String-backed enum trigger.
    public func recordDemandTap<T: RawRepresentable>(for key: T) where T.RawValue == String {
        recordDemandTap(for: key.rawValue)
    }

    /// Increments the unlocked counter when a rewarded ad grants a pass for `key`.
    public func recordDemandUnlocked(for key: String) {
        let storageKey = demandUnlockedKey(for: key)
        userDefaults.set(userDefaults.integer(forKey: storageKey) + 1, forKey: storageKey)
        postChange()
    }

    /// Increments the unlocked counter using any String-backed enum trigger.
    public func recordDemandUnlocked<T: RawRepresentable>(for key: T) where T.RawValue == String {
        recordDemandUnlocked(for: key.rawValue)
    }

    /// Increments the unavailable counter when no ad inventory was available for `key`.
    public func recordDemandUnavailable(for key: String) {
        let storageKey = demandUnavailableKey(for: key)
        userDefaults.set(userDefaults.integer(forKey: storageKey) + 1, forKey: storageKey)
        postChange()
    }

    /// Increments the unavailable counter using any String-backed enum trigger.
    public func recordDemandUnavailable<T: RawRepresentable>(for key: T) where T.RawValue == String {
        recordDemandUnavailable(for: key.rawValue)
    }

    /// Returns persisted demand metrics for `key`.
    public func demandMetrics(for key: String) -> RewardedDemandMetrics {
        RewardedDemandMetrics(
            taps: userDefaults.integer(forKey: demandTapsKey(for: key)),
            unlocked: userDefaults.integer(forKey: demandUnlockedKey(for: key)),
            unavailable: userDefaults.integer(forKey: demandUnavailableKey(for: key))
        )
    }

    /// Returns persisted demand metrics using any String-backed enum trigger.
    public func demandMetrics<T: RawRepresentable>(for key: T) -> RewardedDemandMetrics where T.RawValue == String {
        demandMetrics(for: key.rawValue)
    }

    /// Resets demand counters for `key`.
    public func resetDemandMetrics(for key: String) {
        userDefaults.removeObject(forKey: demandTapsKey(for: key))
        userDefaults.removeObject(forKey: demandUnlockedKey(for: key))
        userDefaults.removeObject(forKey: demandUnavailableKey(for: key))
        postChange()
    }

    /// Resets demand counters for all provided keys.
    public func resetAllDemandMetrics(for keys: [String]) {
        for key in keys {
            userDefaults.removeObject(forKey: demandTapsKey(for: key))
            userDefaults.removeObject(forKey: demandUnlockedKey(for: key))
            userDefaults.removeObject(forKey: demandUnavailableKey(for: key))
        }
        postChange()
    }
}
