import Foundation
import Combine
import SwiftUI
import GraceAppsLibrary
import RevenueCat
import RevenueCatUI

/// Centralized coordinator managing RevenueCat subscriptions, entitlements, debug 3-way overrides,
/// and automatic paywall/ad pacing synchronization across Grace Apps.
@MainActor
public final class UniversalPurchaseCoordinator: NSObject, ObservableObject {
    public static let shared = UniversalPurchaseCoordinator()

    public static let defaultOverrideStorageKey = "GraceApps_Debug_EntitlementOverride"

    // MARK: - Published State

    /// The effective Pro status (respects 3-way debug overrides in DEBUG builds).
    @Published public private(set) var isPro: Bool = false

    /// The raw purchase/entitlement status directly reported by the Store / RevenueCat.
    @Published public private(set) var storeIsPro: Bool = false

    /// The latest customer info retrieved from RevenueCat.
    @Published public private(set) var customerInfo: CustomerInfo? = nil

    /// Controls presenting the RevenueCat paywall sheet.
    @Published public var showPaywall: Bool = false

    /// An optional specific offering identifier to present in the paywall (useful for testing paywall variants).
    @Published public var selectedOfferingIdentifier: String? = nil

    #if DEBUG
    /// The active 3-way debug override: Automatic / Force Pro / Force Free.
    @Published public var debugOverride: DebugEntitlementOverride = .automatic {
        didSet {
            UserDefaults.standard.set(debugOverride.rawValue, forKey: overrideStorageKey)
            syncEffective()
        }
    }
    #endif

    // MARK: - Configuration Properties

    public private(set) var entitlementId: String = "pro"
    public private(set) var tierName: String = "Pro"
    public private(set) var freeLimits: [String: Int] = [:]
    public var syncedStorageKey: String? = nil
    public var overrideStorageKey: String = defaultOverrideStorageKey

    /// Custom closure to evaluate whether a user is entitled from `CustomerInfo`.
    /// When nil, defaults to checking `customerInfo.entitlements[entitlementId]?.isActive == true`.
    public var isEntitledEvaluator: ((CustomerInfo) -> Bool)? = nil

    /// Callback invoked whenever effective `isPro` status changes (e.g. to clear AdMob ad cache).
    public var onProStatusChanged: ((Bool) -> Void)? = nil

    private var customerInfoStreamTask: Task<Void, Never>? = nil
    private var bonusStoreObserver: NSObjectProtocol? = nil
    private var timedPassStoreObserver: NSObjectProtocol? = nil
    #if canImport(UIKit) && !os(watchOS)
    private var foregroundObserver: NSObjectProtocol? = nil
    #endif

    private override init() {
        super.init()
        wirePacingEngines()
        bonusStoreObserver = NotificationCenter.default.addObserver(
            forName: FreeLimitBonusStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.objectWillChange.send()
            }
        }
        timedPassStoreObserver = NotificationCenter.default.addObserver(
            forName: TimedPassStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.objectWillChange.send()
            }
        }
        #if canImport(UIKit) && !os(watchOS)
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.objectWillChange.send()
            }
        }
        #endif
    }

    public func wirePacingEngines() {
        PaywallPacingEngine.shared.isProUser = { [weak self] in self?.isPro ?? false }
        AdPacingEngine.shared.isProUser = { [weak self] in self?.isPro ?? false }
        UXFlowOrchestrator.shared.policy.setPrecondition(actionId: .interstitialAd) { [weak self] in
            MainActor.assumeIsolated {
                !(self?.isPro ?? false)
            }
        }
    }

    // MARK: - Free-Tier Limits

    /// Registers named free-tier item limits (e.g. `["photo_sets": 2, "photos_per_set": 10]`).
    internal func configureLimits(_ limits: [String: Int]) {
        self.freeLimits = limits
    }

    /// Overload for raw-representable limit key enums.
    public func configureLimits<T: Hashable & RawRepresentable>(_ limits: [T: Int]) where T.RawValue == String {
        var mapped: [String: Int] = [:]
        for (key, value) in limits {
            mapped[key.rawValue] = value
        }
        self.freeLimits = mapped
    }

    /// Returns `true` if the user is Pro, no limit is registered for `key`, or `currentCount < limit + earnedCredits`.
    internal func isWithinFreeLimit(_ key: String, currentCount: Int) -> Bool {
        if isPro { return true }
        guard let limit = freeLimits[key] else { return true }
        let credits = FreeLimitBonusStore.shared.credits(for: key)
        return currentCount < (limit + credits)
    }

    /// Overload for raw-representable limit key enums.
    public func isWithinFreeLimit<T: RawRepresentable>(_ key: T, currentCount: Int) -> Bool where T.RawValue == String {
        isWithinFreeLimit(key.rawValue, currentCount: currentCount)
    }

    /// Overload using persisted `recordedUsage(for: key)` as `currentCount`.
    public func isWithinFreeLimit<T: RawRepresentable>(_ key: T) -> Bool where T.RawValue == String {
        isWithinFreeLimit(key.rawValue, currentCount: recordedUsage(for: key))
    }

    /// Returns persisted earned bonus credits for the given limit key.
    public func earnedCredits<T: RawRepresentable>(for key: T) -> Int where T.RawValue == String {
        FreeLimitBonusStore.shared.credits(for: key.rawValue)
    }

    /// Returns persisted usage count for the given limit key.
    public func recordedUsage<T: RawRepresentable>(for key: T) -> Int where T.RawValue == String {
        UserDefaults.standard.integer(forKey: "GraceApps_FreeLimit_Usage_\(key.rawValue)")
    }

    /// Returns remaining free uses (`max(0, baseLimit + earnedCredits - usedCount)`), or `Int.max` if Pro or unconfigured.
    public func remainingFreeLimit<T: RawRepresentable>(for key: T, currentCount: Int? = nil) -> Int where T.RawValue == String {
        if isPro { return Int.max }
        guard let limit = freeLimits[key.rawValue] else { return Int.max }
        let used = currentCount ?? recordedUsage(for: key)
        return max(0, (limit + earnedCredits(for: key)) - used)
    }

    /// Increments persisted usage count for the given limit key.
    public func recordUsage<T: RawRepresentable>(for key: T, amount: Int = 1) where T.RawValue == String {
        let storageKey = "GraceApps_FreeLimit_Usage_\(key.rawValue)"
        let updated = UserDefaults.standard.integer(forKey: storageKey) + amount
        UserDefaults.standard.set(updated, forKey: storageKey)
        objectWillChange.send()
    }

    // MARK: - Timed Feature Passes

    /// Returns `true` if the user is Pro or holds an active timed pass in `TimedPassStore` for `key`.
    public func hasAccess(toPassKey key: String, at date: Date = Date()) -> Bool {
        isPro || TimedPassStore.shared.hasActivePass(for: key, at: date)
    }

    /// Overload for raw-representable rewarded pass trigger enums.
    public func hasAccess<T: RawRepresentable>(toPass key: T, at date: Date = Date()) -> Bool where T.RawValue == String {
        hasAccess(toPassKey: key.rawValue, at: date)
    }

    /// Returns a compact localized label for remaining pass time (e.g. `"24h left"`), or `nil` if inactive or Pro.
    public func remainingPassTime(forPassKey key: String, at date: Date = Date()) -> String? {
        guard !isPro else { return nil }
        return TimedPassStore.shared.remainingTimeFormatted(for: key, at: date)
    }

    /// Overload for raw-representable rewarded pass trigger enums.
    public func remainingPassTime<T: RawRepresentable>(for key: T, at date: Date = Date()) -> String? where T.RawValue == String {
        remainingPassTime(forPassKey: key.rawValue, at: date)
    }

    /// Adds earned bonus credits (e.g. from rewarded ads) for the given limit key.
    public func earnCredits<T: RawRepresentable>(_ amount: Int, for key: T) where T.RawValue == String {
        FreeLimitBonusStore.shared.addCredits(amount, for: key.rawValue)
    }

    /// Resets persisted usage and earned credits for the given limit key (e.g. upon Pro upgrade).
    public func resetCreditsAndUsage<T: RawRepresentable>(for key: T) where T.RawValue == String {
        UserDefaults.standard.set(0, forKey: "GraceApps_FreeLimit_Usage_\(key.rawValue)")
        FreeLimitBonusStore.shared.resetCredits(for: key.rawValue)
        objectWillChange.send()
    }

    /// Checks `isWithinFreeLimit(_:currentCount:)`. If blocked, presents the paywall via `UniversalPaywallPresenter.present(trigger:offeringIdentifier:)` and returns `false`.
    @discardableResult
    internal func checkLimitOrPresentPaywall(
        _ key: String,
        currentCount: Int,
        trigger: String? = nil,
        offeringIdentifier: String? = nil
    ) -> Bool {
        if isWithinFreeLimit(key, currentCount: currentCount) {
            return true
        }
        UniversalPaywallPresenter.present(
            trigger: trigger ?? "\(key)_limit",
            offeringIdentifier: offeringIdentifier
        )
        return false
    }

    /// Overload for raw-representable limit key enums (uses default `"\(key.rawValue)_limit"` trigger).
    @discardableResult
    public func checkLimitOrPresentPaywall<K: RawRepresentable>(
        _ key: K,
        currentCount: Int,
        offeringIdentifier: String? = nil
    ) -> Bool where K.RawValue == String {
        checkLimitOrPresentPaywall(
            key.rawValue,
            currentCount: currentCount,
            trigger: nil,
            offeringIdentifier: offeringIdentifier
        )
    }

    /// Overload for raw-representable limit key and paywall trigger enums.
    @discardableResult
    public func checkLimitOrPresentPaywall<K: RawRepresentable, T: RawRepresentable>(
        _ key: K,
        currentCount: Int,
        trigger: T,
        offeringIdentifier: String? = nil
    ) -> Bool where K.RawValue == String, T.RawValue == String {
        checkLimitOrPresentPaywall(
            key.rawValue,
            currentCount: currentCount,
            trigger: trigger.rawValue,
            offeringIdentifier: offeringIdentifier
        )
    }

    // MARK: - Public Configuration

    /// Configures RevenueCat and wires up entitlement checking, storage synchronization, and pacing engines.
    public func configure(
        apiKey: String,
        entitlementId: String = "pro",
        tierName: String = "Pro",
        syncedStorageKey: String? = nil,
        isEntitledEvaluator: ((CustomerInfo) -> Bool)? = nil,
        onProStatusChanged: ((Bool) -> Void)? = nil
    ) {
        self.entitlementId = entitlementId
        self.tierName = tierName
        self.syncedStorageKey = syncedStorageKey
        self.isEntitledEvaluator = isEntitledEvaluator
        self.onProStatusChanged = onProStatusChanged

        // 1. Seed store status synchronously from cached storage so UI doesn't flicker on launch
        let args = ProcessInfo.processInfo.arguments
        let isMockOrReset = args.contains("-USE_MOCK_DATA") || args.contains("-RESET_USER_DEFAULTS") || args.contains("-FORCE_FREE")
        if let key = syncedStorageKey {
            if isMockOrReset && !args.contains("-FORCE_PRO") && !args.contains("-ForcePro") {
                self.storeIsPro = false
            } else {
                self.storeIsPro = UserDefaults.standard.bool(forKey: key)
            }
        }

        // 2. Load debug override from arguments or storage
        #if DEBUG
        self.initDebugOverride()
        #endif

        // 3. Connect to GAL pacing engines and UX flow preconditions automatically
        wirePacingEngines()

        // 4. Resolve initial effective state immediately
        self.syncEffective()

        // Skip RevenueCat SDK initialization inside unit-test hosts
        if GraceLaunchFlags.isUnitTestingActive() {
            return
        }

        // 5. Configure RevenueCat SDK
        #if DEBUG
        Purchases.logLevel = .debug
        #else
        Purchases.logLevel = .warn
        #endif

        Purchases.configure(withAPIKey: apiKey)
        Purchases.shared.delegate = self

        // 6. Refresh CustomerInfo asynchronously and listen to stream
        Task { [weak self] in
            await self?.refreshCustomerInfo()
        }

        customerInfoStreamTask?.cancel()
        customerInfoStreamTask = Task { [weak self] in
            for await info in Purchases.shared.customerInfoStream {
                guard let self = self else { break }
                self.handleCustomerInfoUpdated(info)
            }
        }
    }

    // MARK: - CustomerInfo Handling

    public func refreshCustomerInfo() async {
        guard Purchases.isConfigured else { return }
        do {
            let info = try await Purchases.shared.customerInfo()
            handleCustomerInfoUpdated(info)
        } catch {
            GraceLogger.paywall("Failed to fetch CustomerInfo: \(error.localizedDescription)", level: .error)
        }
    }

    private func handleCustomerInfoUpdated(_ info: CustomerInfo) {
        self.customerInfo = info
        let isEntitled: Bool
        if let customEvaluator = self.isEntitledEvaluator {
            isEntitled = customEvaluator(info)
        } else {
            isEntitled = info.entitlements[entitlementId]?.isActive == true
        }

        setStoreStatus(isEntitled)
    }

    /// Sets the store purchase status directly (useful for testing or fallback).
    public func setStoreStatus(_ purchased: Bool) {
        let wasNotPro = !self.storeIsPro
        self.storeIsPro = purchased
        if purchased && wasNotPro {
            PaywallPacingEngine.shared.recordTriggerPurchased("active_paywall")
        }
        syncEffective()
    }

    /// Restores previously purchased transactions via RevenueCat.
    @discardableResult
    public func restorePurchases() async throws -> CustomerInfo {
        let info = try await Purchases.shared.restorePurchases()
        handleCustomerInfoUpdated(info)
        return info
    }

    /// Loads all available paywall offerings configured in RevenueCat.
    public func loadOfferings() async -> [Offering] {
        guard Purchases.isConfigured else { return [] }
        do {
            let offerings = try await Purchases.shared.offerings()
            return Array(offerings.all.values).sorted { $0.identifier < $1.identifier }
        } catch {
            GraceLogger.paywall("Failed to load offerings: \(error.localizedDescription)", level: .error)
            return []
        }
    }

    // MARK: - Effective Status Synchronization

    public func syncEffective() {
        #if DEBUG
        self.isPro = debugOverride.resolve(storeStatus: storeIsPro)
        #else
        self.isPro = storeIsPro
        #endif

        if let key = syncedStorageKey {
            let isEphemeral = ProcessInfo.processInfo.arguments.contains("-FORCE_PRO")
                || ProcessInfo.processInfo.arguments.contains("-ForcePro")
                || ProcessInfo.processInfo.arguments.contains("-FORCE_FREE")
                || ProcessInfo.processInfo.arguments.contains("-ForceFree")
            if !isEphemeral {
                UserDefaults.standard.set(self.isPro, forKey: key)
            }
        }

        onProStatusChanged?(self.isPro)
    }

    #if DEBUG
    private func initDebugOverride() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-ForcePro") || args.contains("-FORCE_PRO") || args.contains("-forcePro") {
            self._debugOverride = Published(wrappedValue: .forcePro)
        } else if args.contains("-ForceFree") || args.contains("-FORCE_FREE") || args.contains("-forceFree") || args.contains("-UI_TEST_FREE_TIER") {
            self._debugOverride = Published(wrappedValue: .forceFree)
        } else if args.contains("-USE_MOCK_DATA") || args.contains("-RESET_USER_DEFAULTS") {
            self._debugOverride = Published(wrappedValue: .automatic)
        } else if let saved = UserDefaults.standard.string(forKey: overrideStorageKey),
                  let parsed = DebugEntitlementOverride(rawValue: saved) {
            self._debugOverride = Published(wrappedValue: parsed)
        }
    }
    #endif
}

// MARK: - PurchasesDelegate

extension UniversalPurchaseCoordinator: PurchasesDelegate {
    nonisolated public func purchases(_ purchases: Purchases, receivedUpdated customerInfo: CustomerInfo) {
        Task { @MainActor [weak self] in
            self?.handleCustomerInfoUpdated(customerInfo)
        }
    }
}
