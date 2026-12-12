//
//  UniversalAdCoordinator.swift
//  GraceAppsLibraryAdMob
//
//  Created by Grace Huang on 11/17/26.
//

#if canImport(UIKit)
import UIKit
@_exported import GoogleMobileAds
import GraceAppsLibrary

/// A protocol abstracting full-screen presentable ads (such as GADInterstitialAd).
@MainActor
public protocol UniversalPresentableAd: AnyObject {
    var fullScreenContentDelegate: FullScreenContentDelegate? { get set }
    func present(from rootViewController: UIViewController?)
}

extension InterstitialAd: UniversalPresentableAd {}

/// A protocol abstracting full-screen presentable rewarded ads (such as `RewardedAd`).
@MainActor
public protocol UniversalPresentableRewardedAd: AnyObject {
    var fullScreenContentDelegate: FullScreenContentDelegate? { get set }
    var rewardAmount: Int { get }
    func present(from rootViewController: UIViewController?, userDidEarnRewardHandler: @escaping () -> Void)
}

extension RewardedAd: UniversalPresentableRewardedAd {
    public var rewardAmount: Int {
        Int(truncating: adReward.amount)
    }
}

/// Centralized, production-grade Google Mobile Ads (AdMob) interstitial and rewarded coordinator.
/// Encapsulates JIT preloading, 50-minute cache TTL hygiene, AdPacingEngine debouncing,
/// timed-pass rewards, UXFlowOrchestrator integration, top view controller presentation,
/// automated UI test mock presentation, and full-screen delegate events.
@MainActor
public final class UniversalAdCoordinator: NSObject, FullScreenContentDelegate, ObservableObject {
    public static let shared = UniversalAdCoordinator()

    #if DEBUG
    /// Allows enabling mock presentation programmatically in unit tests.
    public static var isMockPresentationEnabled: Bool = false

    /// Allows simulating missing ad inventory (`-MockAdUnavailable`) in unit and UI tests.
    public static var isMockUnavailableEnabled: Bool = false
    #endif

    // MARK: - Published State

    /// Mapping of trigger identifiers (e.g. "fast_completed", "after_quiz", "default") to AdMob ad unit IDs.
    @Published public var adUnitMap: [String: String] = [:]

    /// Whether an ad is currently being presented to the user.
    @Published public private(set) var isShowingAd: Bool = false

    /// Whether an interstitial ad is actively being preloaded over the network.
    @Published public private(set) var isInterstitialLoading: Bool = false

    /// Read-only snapshot of cached interstitial ads by trigger.
    @Published public internal(set) var cachedAds: [String: UniversalPresentableAd] = [:]

    /// Mapping of rewarded ad trigger identifiers to AdMob ad unit IDs.
    @Published public private(set) var rewardedAdUnitMap: [String: String] = [:]

    /// Mapping of rewarded ad trigger identifiers to `FreeLimit` keys that receive earned credits.
    public private(set) var rewardedCreditTargets: [String: String] = [:]

    /// Mapping of rewarded ad trigger identifiers to timed pass durations (in seconds).
    public private(set) var rewardedPassDurations: [String: TimeInterval] = [:]

    /// Whether at least one rewarded ad is currently loaded and ready to present.
    @Published public private(set) var isRewardedAdReady: Bool = false

    /// Whether a rewarded ad is currently loading while the user waits to unlock a placement.
    @Published public private(set) var isRewardedAdLoading: Bool = false

    /// Trigger raw value set when no rewarded ad inventory could be loaded or presented, clearing via UI alert bindings.
    @Published public var unavailableRewardedTrigger: String? = nil

    internal var cachedRewardedAds: [String: UniversalPresentableRewardedAd] = [:]
    internal var rewardedAdLoadDates: [String: Date] = [:]
    internal var registeredRewardedTriggers: Set<String> = []
    internal var activeRewardedLoadingTriggers: Set<String> = []
    internal var activeRewardedAd: UniversalPresentableRewardedAd?
    internal var activeRewardedPresentingTrigger: String?
    internal var activeRewardedDidEarnReward: Bool = false
    internal var activeRewardedOnReward: (@MainActor (Int) -> Void)?
    internal var activeRewardedCompletion: (@MainActor (_ presented: Bool, _ earnedReward: Bool) -> Void)?
    internal var rewardedAdLoader: ((String) async throws -> UniversalPresentableRewardedAd)?
    internal var timedPassStore: TimedPassStore = .shared
    internal var bonusStore: FreeLimitBonusStore = .shared

    // MARK: - Internal State

    internal var adLoadDates: [String: Date] = [:]
    internal var activeLoadingTriggers: Set<String> = []
    internal var registeredTriggers: Set<String> = []
    internal var isSDKInitialized: Bool = false
    internal var activeDismissalCallback: (@MainActor (Bool) -> Void)?
    internal var activePresentingTrigger: String?
    internal var adLoader: ((String) async throws -> UniversalPresentableAd)?
    internal var topViewControllerResolver: (() -> UIViewController?)?
    private var foregroundObserver: NSObjectProtocol?

    public let pacing = AdPacingEngine.shared

    /// Formatted Google Mobile Ads SDK version string (e.g. "12.14.0" or "13.12.0").
    public var sdkVersion: String {
        let v = MobileAds.shared.versionNumber
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    public override init() {
        super.init()
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.cleanExpiredAds()
            }
        }
    }

    deinit {
        if let observer = foregroundObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Configuration & Setup

    /// Configures the ad unit mapping and optional Pro entitlement check in one line.
    /// - Parameters:
    ///   - adUnits: Dictionary mapping trigger names to AdMob Ad Unit IDs.
    ///   - defaultUnitID: Optional fallback ad unit ID registered under "default".
    ///   - isPro: Optional closure returning true if the user has an active Pro / Ad-Free entitlement.
    public func configure(
        adUnits: [String: String] = [:],
        defaultUnitID: String? = nil,
        isPro: (() -> Bool)? = nil
    ) {
        self.adUnitMap = adUnits
        for trigger in adUnits.keys where !trigger.isEmpty {
            self.registeredTriggers.insert(trigger)
        }
        if let defaultUnitID = defaultUnitID {
            self.adUnitMap["default"] = defaultUnitID
        }
        if let isPro = isPro {
            self.pacing.isProUser = isPro
        }
        GraceLogger.ads("Configured UniversalAdCoordinator with \(adUnits.count) ad units.", level: .info)
    }

    /// Initializes Google Mobile Ads SDK asynchronously.
    public func initialize(completion: ((InitializationStatus) -> Void)? = nil) {
        MobileAds.shared.start { [weak self] status in
            GraceLogger.ads("Google Mobile Ads initialized successfully.", level: .info)
            completion?(status)
            Task { @MainActor in
                guard let self = self else { return }
                self.isSDKInitialized = true
            }
        }
    }

    /// Registers an AdMob ad unit ID for a specific trigger.
    public func register(adUnitID: String, for trigger: String) {
        adUnitMap[trigger] = adUnitID
        if !trigger.isEmpty {
            registeredTriggers.insert(trigger)
        }
    }

    /// Registers the default AdMob ad unit ID used when a trigger has no explicit mapping.
    public func registerDefault(adUnitID: String) {
        adUnitMap["default"] = adUnitID
    }

    /// Resolves the ad unit ID for a trigger, falling back to "default" if unmapped.
    public func resolveAdUnitID(for trigger: String) -> String? {
        adUnitMap[trigger] ?? adUnitMap["default"]
    }

    /// Evaluates whether ads can be shown (user is not Pro and flow is not paywall-suppressed).
    public var canShowAds: Bool {
        !pacing.isProUser() && !pacing.isFlowPaywallSuppressed
    }

    /// Queries `AdPacingEngine` to determine if presentation is permitted for the given trigger.
    public func shouldShowAd(for trigger: String = "default") -> Bool {
        pacing.canPresentAd(for: trigger)
    }

    // MARK: - 50-Minute Cache TTL Hygiene

    /// Discards expired cached ad inventory (default: 50 minutes TTL) to prevent stale AdMob impressions.
    public func cleanExpiredAds() {
        let now = Date()
        let ttl = pacing.config.cacheTTL
        var expiredTriggers: [String] = []

        for (trigger, date) in adLoadDates {
            if now.timeIntervalSince(date) >= ttl {
                expiredTriggers.append(trigger)
            }
        }

        for trigger in expiredTriggers {
            cachedAds.removeValue(forKey: trigger)
            adLoadDates.removeValue(forKey: trigger)
            GraceLogger.ads("Discarded expired interstitial ad cache for trigger '\(trigger)' (TTL exceeded).", level: .info)
        }

        var expiredRewardedTriggers: [String] = []
        for (trigger, date) in rewardedAdLoadDates {
            if now.timeIntervalSince(date) >= ttl {
                expiredRewardedTriggers.append(trigger)
            }
        }

        for trigger in expiredRewardedTriggers {
            cachedRewardedAds.removeValue(forKey: trigger)
            rewardedAdLoadDates.removeValue(forKey: trigger)
            GraceLogger.ads("Discarded expired rewarded ad cache for trigger '\(trigger)' (TTL exceeded).", level: .info)
        }
        if !expiredRewardedTriggers.isEmpty {
            isRewardedAdReady = !cachedRewardedAds.isEmpty
        }
    }

    /// Checks whether an ad is cached, unexpired, and ready to present for the given trigger.
    public func isAdReady(for trigger: String = "default") -> Bool {
        cleanExpiredAds()
        return cachedAds[trigger] != nil || (trigger != "default" && cachedAds["default"] != nil)
    }

    /// Clears all preloaded ads from cache (e.g. when user purchases Pro or resets session).
    public func clearAllAds() {
        cachedAds.removeAll()
        adLoadDates.removeAll()
        activeLoadingTriggers.removeAll()
        cachedRewardedAds.removeAll()
        rewardedAdLoadDates.removeAll()
        activeRewardedLoadingTriggers.removeAll()
        activeRewardedAd = nil
        activeRewardedPresentingTrigger = nil
        activeRewardedDidEarnReward = false
        activeRewardedOnReward = nil
        activeRewardedCompletion = nil
        isShowingAd = false
        isInterstitialLoading = false
        isRewardedAdReady = false
        isRewardedAdLoading = false
        unavailableRewardedTrigger = nil
        GraceLogger.ads("Cleared all cached ads in UniversalAdCoordinator.", level: .info)
    }

    /// Resets per-session tracking in AdPacingEngine and clears cached ads.
    public func resetSession() {
        pacing.resetSession()
        clearAllAds()
        GraceLogger.ads("UniversalAdCoordinator: Session reset.", level: .info)
    }

    // MARK: - JIT Preloading (Zero Wasted Requests)

    /// Evaluates `AdPacingEngine` gatekeepers and preloads an ad JIT only if eligible. Internal to GAL.
    internal func preloadJIT(for trigger: String = "default", respectFirstRunExemption: Bool = false) async {
        if !trigger.isEmpty {
            registeredTriggers.insert(trigger)
        }
        cleanExpiredAds()

        let fresh = isAdReady(for: trigger)
        guard pacing.canPreloadAd(
            for: trigger,
            isCacheValid: fresh,
            respectFirstRunExemption: respectFirstRunExemption
        ) else {
            return
        }

        guard let unitID = resolveAdUnitID(for: trigger) else {
            GraceLogger.ads("Preload skipped for '\(trigger)': No ad unit ID configured in adUnitMap.", level: .warning)
            return
        }

        guard !activeLoadingTriggers.contains(trigger) else {
            GraceLogger.ads("Preload skipped for '\(trigger)': Load already in-flight.", level: .info)
            return
        }

        activeLoadingTriggers.insert(trigger)
        isInterstitialLoading = true
        defer {
            activeLoadingTriggers.remove(trigger)
            isInterstitialLoading = !activeLoadingTriggers.isEmpty
        }

        do {
            let ad: UniversalPresentableAd
            if let loader = adLoader {
                ad = try await loader(unitID)
            } else {
                ad = try await InterstitialAd.load(with: unitID, request: Request())
            }
            ad.fullScreenContentDelegate = self
            self.cachedAds[trigger] = ad
            self.adLoadDates[trigger] = Date()
            GraceLogger.ads("Successfully preloaded interstitial ad for '\(trigger)'.", level: .success)
        } catch {
            GraceLogger.ads("Failed to preload interstitial ad for '\(trigger)': \(error.localizedDescription)", level: .error)
        }
    }

    /// Registers all declared triggers of an enum conforming to `CaseIterable & RawRepresentable` for JIT preloading. Internal to GAL.
    internal func preloadAll<T: CaseIterable & RawRepresentable>(triggers: T.Type) where T.RawValue == String {
        for trigger in triggers.allCases {
            if !trigger.rawValue.isEmpty {
                registeredTriggers.insert(trigger.rawValue)
            }
        }
        GraceLogger.ads("Registered \(triggers.allCases.count) triggers for JIT preloading.", level: .info)
    }

    /// Evicts any expired ads (older than 50-minute TTL) and preloads all registered interstitial triggers that are missing or expired. Internal to GAL.
    internal func refreshAllRegisteredTriggers() async {
        cleanExpiredAds()
        let triggersToRefresh: Set<String>
        if !registeredTriggers.isEmpty {
            triggersToRefresh = registeredTriggers
        } else if adUnitMap["default"] != nil {
            triggersToRefresh = ["default"]
        } else {
            triggersToRefresh = []
        }

        for trigger in triggersToRefresh {
            await preloadJIT(for: trigger)
        }
    }

    /// Legacy load method for backwards compatibility. Internal to GAL.
    internal func loadAd() {
        Task {
            await preloadJIT(for: "default")
        }
    }

    // MARK: - Presentation

    /// Presents a cached interstitial ad for the specified trigger if approved by `AdPacingEngine`.
    /// - Note: Internal to GraceAppsLibraryAdMob. Client views should invoke ads via `UXFlowOrchestrator.shared.requestActions([UXAction.universalAd(trigger:)])`.
    @discardableResult
    internal func present(
        for trigger: String = "default",
        from viewController: UIViewController? = nil,
        completion: ((Bool) -> Void)? = nil
    ) -> Bool {
        if !trigger.isEmpty {
            registeredTriggers.insert(trigger)
        }
        cleanExpiredAds()

        #if DEBUG
        // Support automated UI test mock presentation flag
        if ProcessInfo.processInfo.arguments.contains("-MockAdPresentation") || UniversalAdCoordinator.isMockPresentationEnabled {
            guard pacing.canPresentAd(for: trigger) else {
                completion?(false)
                return false
            }
            guard let hostVC = viewController ?? UIApplication.getTopViewController() else {
                completion?(false)
                return false
            }

            self.isShowingAd = true
            pacing.recordAdPresented(for: trigger)

            let mockAdVC = MockInterstitialAdViewController { [weak self] in
                guard let self = self else { return }
                self.isShowingAd = false
                completion?(true)
            }

            if hostVC.isBeingDismissed || hostVC.presentedViewController?.isBeingDismissed == true {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    guard let freshTop = self?.resolveTopViewController() else {
                        self?.isShowingAd = false
                        completion?(false)
                        return
                    }
                    freshTop.present(mockAdVC, animated: true)
                }
                return true
            }

            hostVC.present(mockAdVC, animated: true)
            return true
        }
        #endif

        guard pacing.canPresentAd(for: trigger) else {
            completion?(false)
            return false
        }

        let ad: UniversalPresentableAd?
        if let triggerAd = cachedAds.removeValue(forKey: trigger) {
            ad = triggerAd
            adLoadDates.removeValue(forKey: trigger)
        } else {
            ad = cachedAds.removeValue(forKey: "default")
            adLoadDates.removeValue(forKey: "default")
        }

        guard let ad = ad else {
            GraceLogger.ads("Presentation skipped for '\(trigger)': Ad was not ready in cache. Triggering background replenishment...", level: .warning)
            completion?(false)
            Task { @MainActor [weak self] in
                await self?.preloadJIT(for: trigger)
            }
            return false
        }

        guard let rootVC = viewController ?? resolveTopViewController() else {
            GraceLogger.ads("Presentation failed for '\(trigger)': Could not resolve top view controller.", level: .error)
            completion?(false)
            return false
        }

        self.activeDismissalCallback = completion
        self.activePresentingTrigger = trigger
        self.isShowingAd = true

        pacing.recordAdPresented(for: trigger)

        // Modal transition safety buffer: if currently dismissing a sheet, settle before presenting
        if rootVC.isBeingDismissed || rootVC.presentedViewController?.isBeingDismissed == true {
            GraceLogger.ads("Active view controller in transition. Settling before ad presentation...", level: .info)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self = self else { return }
                guard let freshTop = self.resolveTopViewController() else {
                    GraceLogger.ads("Failed to resolve settled top view controller for '\(trigger)'.", level: .error)
                    self.isShowingAd = false
                    let cb = self.activeDismissalCallback
                    self.activeDismissalCallback = nil
                    self.activePresentingTrigger = nil
                    cb?(false)
                    return
                }
                ad.present(from: freshTop)
            }
            return true
        }

        ad.present(from: rootVC)
        return true
    }

    /// Convenience presentation method with optional completion handler. Internal to GAL.
    internal func showAd(
        for trigger: String = "default",
        from viewController: UIViewController? = nil,
        completion: ((Bool) -> Void)? = nil
    ) {
        present(for: trigger, from: viewController, completion: completion)
    }

    /// Convenience overload supporting `showAd(trigger:)` parameter label. Internal to GAL.
    internal func showAd(
        trigger: String,
        from viewController: UIViewController? = nil,
        completion: ((Bool) -> Void)? = nil
    ) {
        present(for: trigger, from: viewController, completion: completion)
    }

    /// Convenience overload supporting `present(trigger:)` parameter label. Internal to GAL.
    @discardableResult
    internal func present(
        trigger: String,
        from viewController: UIViewController? = nil,
        completion: ((Bool) -> Void)? = nil
    ) -> Bool {
        present(for: trigger, from: viewController, completion: completion)
    }

    /// Legacy present with automatic preload on non-presentation. Internal to GAL.
    internal func presentAdAndLoadNextAd(shouldPresent: Bool) {
        guard shouldPresent else { return }
        present(for: "default") { [weak self] presented in
            if !presented {
                self?.loadAd()
            }
        }
    }

    private func resolveTopViewController() -> UIViewController? {
        topViewControllerResolver?() ?? UIApplication.getTopViewController()
    }

    // MARK: - GADFullScreenContentDelegate

    public nonisolated func adDidRecordImpression(_ ad: FullScreenPresentingAd) {
        Task { @MainActor in
            GraceLogger.ads("AdMob interstitial recorded impression.", level: .info)
        }
    }

    public nonisolated func adDidRecordClick(_ ad: FullScreenPresentingAd) {
        Task { @MainActor in
            GraceLogger.ads("AdMob interstitial recorded click.", level: .info)
        }
    }

    public nonisolated func ad(
        _ ad: FullScreenPresentingAd,
        didFailToPresentFullScreenContentWithError error: Error
    ) {
        Task { @MainActor in
            if let rewardedAd = self.activeRewardedAd, ad === rewardedAd {
                GraceLogger.ads("AdMob rewarded ad failed to present: \(error.localizedDescription)", level: .error)
                let trigger = self.activeRewardedPresentingTrigger ?? "default"
                let callback = self.activeRewardedCompletion
                self.isShowingAd = false
                self.activeRewardedAd = nil
                self.activeRewardedPresentingTrigger = nil
                self.activeRewardedDidEarnReward = false
                self.activeRewardedOnReward = nil
                self.activeRewardedCompletion = nil
                callback?(false, false)

                await self.loadRewardedAd(forKey: trigger)
                return
            }

            GraceLogger.ads("AdMob interstitial failed to present: \(error.localizedDescription)", level: .error)
            self.isShowingAd = false
            let callback = self.activeDismissalCallback
            self.activeDismissalCallback = nil
            self.activePresentingTrigger = nil
            callback?(false)

            // Attempt replenishment
            await self.preloadJIT()
        }
    }

    public nonisolated func adWillPresentFullScreenContent(_ ad: FullScreenPresentingAd) {
        Task { @MainActor in
            GraceLogger.ads("AdMob full screen ad will present content.", level: .info)
            self.isShowingAd = true
        }
    }

    public nonisolated func adWillDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        Task { @MainActor in
            GraceLogger.ads("AdMob full screen ad will dismiss content.", level: .info)
        }
    }

    public nonisolated func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        Task { @MainActor in
            if let rewardedAd = self.activeRewardedAd, ad === rewardedAd {
                GraceLogger.ads("AdMob rewarded ad dismissed cleanly (earned=\(self.activeRewardedDidEarnReward)).", level: .info)
                let earned = self.activeRewardedDidEarnReward
                let callback = self.activeRewardedCompletion
                self.isShowingAd = false
                self.activeRewardedAd = nil
                self.activeRewardedPresentingTrigger = nil
                self.activeRewardedDidEarnReward = false
                self.activeRewardedOnReward = nil
                self.activeRewardedCompletion = nil
                callback?(true, earned)
                return
            }

            GraceLogger.ads("AdMob interstitial dismissed cleanly.", level: .info)
            self.isShowingAd = false
            let callback = self.activeDismissalCallback
            self.activeDismissalCallback = nil
            self.activePresentingTrigger = nil
            callback?(true)
        }
    }
}

// MARK: - Generic RawRepresentable (Enum) Overloads

extension UniversalAdCoordinator {
    /// Marks the latest optimal point in a flow to preload an interstitial ad.
    /// All pacing, Pro, paywall, first-run, cooldown, session cap, and cache TTL checks are handled by GAL.
    public func preloadPoint<T: RawRepresentable>(
        _ trigger: T,
        when condition: Bool = true
    ) where T.RawValue == String {
        guard condition else { return }
        Task {
            await preloadJIT(for: trigger.rawValue, respectFirstRunExemption: true)
        }
    }

    /// Preloads an interstitial ad Just-In-Time using any String-backed enum trigger. Internal to GAL.
    internal func preloadJIT<T: RawRepresentable>(for trigger: T) async where T.RawValue == String {
        await preloadJIT(for: trigger.rawValue)
    }

    /// Fire-and-forget convenience overload for preloading an interstitial ad Just-In-Time using any String-backed enum trigger. Internal to GAL.
    internal func preloadJIT<T: RawRepresentable>(trigger: T) where T.RawValue == String {
        Task {
            await preloadJIT(for: trigger.rawValue)
        }
    }

    /// Evaluates policy and presents an interstitial ad using any String-backed enum trigger. Internal to GAL.
    @discardableResult
    internal func present<T: RawRepresentable>(
        for trigger: T,
        from viewController: UIViewController? = nil,
        completion: ((Bool) -> Void)? = nil
    ) -> Bool where T.RawValue == String {
        present(for: trigger.rawValue, from: viewController, completion: completion)
    }

    /// Evaluates policy and presents an interstitial ad using any String-backed enum trigger. Internal to GAL.
    @discardableResult
    internal func present<T: RawRepresentable>(
        trigger: T,
        from viewController: UIViewController? = nil,
        completion: ((Bool) -> Void)? = nil
    ) -> Bool where T.RawValue == String {
        present(for: trigger.rawValue, from: viewController, completion: completion)
    }

    /// Convenience presentation method using any String-backed enum trigger. Internal to GAL.
    internal func showAd<T: RawRepresentable>(
        for trigger: T,
        from viewController: UIViewController? = nil,
        completion: ((Bool) -> Void)? = nil
    ) where T.RawValue == String {
        showAd(for: trigger.rawValue, from: viewController, completion: completion)
    }

    /// Convenience presentation method using any String-backed enum trigger with `trigger:` label. Internal to GAL.
    internal func showAd<T: RawRepresentable>(
        trigger: T,
        from viewController: UIViewController? = nil,
        completion: ((Bool) -> Void)? = nil
    ) where T.RawValue == String {
        showAd(for: trigger.rawValue, from: viewController, completion: completion)
    }

    /// Evaluates whether an ad can be presented using any String-backed enum trigger.
    public func shouldShowAd<T: RawRepresentable>(for trigger: T) -> Bool where T.RawValue == String {
        shouldShowAd(for: trigger.rawValue)
    }

    /// Checks whether a cached ad is ready using any String-backed enum trigger.
    public func isAdReady<T: RawRepresentable>(for trigger: T) -> Bool where T.RawValue == String {
        isAdReady(for: trigger.rawValue)
    }

    // MARK: - Rewarded Ads

    /// Configures rewarded ad unit IDs using a String-backed enum trigger.
    public func configureRewarded<T: Hashable & RawRepresentable>(
        adUnits: [T: String],
        isPro: (() -> Bool)? = nil
    ) where T.RawValue == String {
        var mapped: [String: String] = [:]
        var triggers: Set<String> = []
        for (key, value) in adUnits {
            mapped[key.rawValue] = value
            if !key.rawValue.isEmpty {
                triggers.insert(key.rawValue)
            }
        }
        self.rewardedAdUnitMap = mapped
        self.rewardedCreditTargets = [:]
        self.rewardedPassDurations = [:]
        self.registeredRewardedTriggers = triggers
        if let isPro = isPro {
            self.pacing.isProUser = isPro
        }
        GraceLogger.ads("Configured UniversalAdCoordinator with \(mapped.count) rewarded ad units.", level: .info)
    }

    /// Configures rewarded ad unit IDs and maps triggers to `FreeLimit` keys that automatically receive earned credits.
    public func configureRewarded<T: Hashable & RawRepresentable, L: RawRepresentable>(
        adUnits: [T: String],
        grantsCreditsFor: [T: L],
        isPro: (() -> Bool)? = nil
    ) where T.RawValue == String, L.RawValue == String {
        configureRewarded(adUnits: adUnits, isPro: isPro)
        var targets: [String: String] = [:]
        for (trigger, limitKey) in grantsCreditsFor {
            targets[trigger.rawValue] = limitKey.rawValue
        }
        self.rewardedCreditTargets = targets
    }

    /// Configures rewarded ad unit IDs with per-trigger timed pass durations (recorded in `TimedPassStore`).
    public func configureRewarded<T: Hashable & RawRepresentable>(
        adUnits: [T: String],
        grantsPassDuration: [T: TimeInterval],
        isPro: (() -> Bool)? = nil
    ) where T.RawValue == String {
        configureRewarded(adUnits: adUnits, isPro: isPro)
        var durations: [String: TimeInterval] = [:]
        for (trigger, duration) in grantsPassDuration where duration > 0 {
            durations[trigger.rawValue] = duration
        }
        self.rewardedPassDurations = durations
    }

    /// Configures rewarded ad unit IDs with a uniform timed pass duration (default: 24 hours) for every trigger.
    public func configureRewarded<T: Hashable & RawRepresentable>(
        adUnits: [T: String],
        defaultPassDuration: TimeInterval = TimedPassStore.defaultPassDuration,
        isPro: (() -> Bool)? = nil
    ) where T.RawValue == String {
        var durations: [T: TimeInterval] = [:]
        for key in adUnits.keys {
            durations[key] = defaultPassDuration
        }
        configureRewarded(adUnits: adUnits, grantsPassDuration: durations, isPro: isPro)
    }

    /// Returns the configured pass duration in seconds for `key`, defaulting to `TimedPassStore.defaultPassDuration`.
    public func passDuration(forKey key: String) -> TimeInterval {
        rewardedPassDurations[key] ?? TimedPassStore.defaultPassDuration
    }

    /// Returns the configured pass duration in seconds for `trigger`, defaulting to `TimedPassStore.defaultPassDuration`.
    public func passDuration<T: RawRepresentable>(for trigger: T) -> TimeInterval where T.RawValue == String {
        passDuration(forKey: trigger.rawValue)
    }

    /// Returns whether an unexpired rewarded ad is loaded and ready for `key`.
    public func isRewardedAdReady(forKey key: String) -> Bool {
        cleanExpiredAds()
        return cachedRewardedAds[key] != nil
    }

    /// Returns whether an unexpired rewarded ad is loaded and ready for the given enum trigger.
    public func isRewardedAdReady<T: RawRepresentable>(for trigger: T) -> Bool where T.RawValue == String {
        isRewardedAdReady(forKey: trigger.rawValue)
    }

    /// No-op retained for backwards compatibility. Internal to GAL.
    /// Rewarded ads now load on-demand via `watchRewardedAd`.
    internal func preloadAllRewardedIfNeeded() {
        GraceLogger.ads("preloadAllRewardedIfNeeded skipped: rewarded ads load on-demand to preserve show rate.", level: .info)
    }

    /// Preloads a rewarded ad for the given enum trigger if the user is not Pro. Internal to GAL.
    internal func loadRewardedAd<T: RawRepresentable>(for trigger: T) async where T.RawValue == String {
        await loadRewardedAd(forKey: trigger.rawValue)
    }

    /// Preloads a rewarded ad for the given string key if eligible and not already cached or in-flight. Internal to GAL.
    internal func loadRewardedAd(forKey key: String) async {
        cleanExpiredAds()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-MockAdUnavailable")
            || UniversalAdCoordinator.isMockUnavailableEnabled {
            return
        }
        #endif
        guard canShowAds else { return }
        guard cachedRewardedAds[key] == nil, !activeRewardedLoadingTriggers.contains(key) else { return }
        guard let unitID = rewardedAdUnitMap[key], !unitID.isEmpty else {
            GraceLogger.ads("No rewarded ad unit ID registered for trigger '\(key)'.", level: .warning)
            return
        }

        if !key.isEmpty {
            registeredRewardedTriggers.insert(key)
        }
        activeRewardedLoadingTriggers.insert(key)
        defer { activeRewardedLoadingTriggers.remove(key) }

        do {
            let ad: UniversalPresentableRewardedAd
            if let loader = rewardedAdLoader {
                ad = try await loader(unitID)
            } else {
                ad = try await RewardedAd.load(with: unitID, request: Request())
            }
            ad.fullScreenContentDelegate = self
            cachedRewardedAds[key] = ad
            rewardedAdLoadDates[key] = Date()
            isRewardedAdReady = !cachedRewardedAds.isEmpty
            GraceLogger.ads("Loaded rewarded ad for trigger '\(key)'.", level: .info)
        } catch {
            GraceLogger.ads("Failed to load rewarded ad for '\(key)': \(error.localizedDescription)", level: .error)
        }
    }

    /// Attempts to load a rewarded ad within `timeoutSeconds`, returning `true` if cached before timeout.
    internal func loadRewardedAdWithTimeout(forKey key: String, timeoutSeconds: TimeInterval = 8.0) async -> Bool {
        if isRewardedAdReady(forKey: key) {
            return true
        }
        let clampedTimeout = max(0.05, timeoutSeconds)

        return await withCheckedContinuation { continuation in
            var didResume = false
            var timeoutTask: Task<Void, Never>?

            let loadTask = Task { @MainActor [weak self] in
                guard let self else {
                    if !didResume {
                        didResume = true
                        continuation.resume(returning: false)
                    }
                    return
                }
                await self.loadRewardedAd(forKey: key)
                timeoutTask?.cancel()
                if !didResume {
                    didResume = true
                    continuation.resume(returning: self.isRewardedAdReady(forKey: key))
                }
            }

            timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(clampedTimeout * 1_000_000_000))
                guard !Task.isCancelled else { return }
                loadTask.cancel()
                self?.activeRewardedLoadingTriggers.remove(key)
                if !didResume {
                    didResume = true
                    continuation.resume(returning: false)
                }
            }
        }
    }

    /// Presents a cached rewarded ad for the given enum trigger, granting configured credits or timed passes and invoking `onReward`.
    @discardableResult
    public func presentRewardedAd<T: RawRepresentable>(
        for trigger: T,
        from viewController: UIViewController? = nil,
        onReward: ((Int) -> Void)? = nil
    ) -> Bool where T.RawValue == String {
        presentRewardedAd(forKey: trigger.rawValue, from: viewController, onReward: onReward)
    }

    /// Presents a cached rewarded ad and invokes `onDismiss(presented, earnedReward)` after the full-screen ad closes.
    @discardableResult
    internal func presentRewardedAd(
        forKey key: String,
        from viewController: UIViewController? = nil,
        onReward: ((Int) -> Void)? = nil,
        onDismiss: (@MainActor (_ presented: Bool, _ earnedReward: Bool) -> Void)? = nil
    ) -> Bool {
        cleanExpiredAds()
        guard canShowAds else {
            onDismiss?(false, false)
            return false
        }

        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-MockAdPresentation") || UniversalAdCoordinator.isMockPresentationEnabled {
            guard let hostVC = viewController ?? resolveTopViewController() else {
                onDismiss?(false, false)
                return false
            }

            isShowingAd = true
            let mockVC = MockRewardedAdViewController(placementTitle: key) { [weak self] earnedReward in
                guard let self else {
                    onDismiss?(true, earnedReward)
                    return
                }
                self.isShowingAd = false
                if earnedReward {
                    self.grantReward(amount: 1, forKey: key, callback: onReward)
                }
                onDismiss?(true, earnedReward)
            }

            if hostVC.isBeingDismissed || hostVC.presentedViewController?.isBeingDismissed == true {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    guard let freshTop = self?.resolveTopViewController() else {
                        self?.isShowingAd = false
                        onDismiss?(false, false)
                        return
                    }
                    freshTop.present(mockVC, animated: true)
                }
                return true
            }

            hostVC.present(mockVC, animated: true)
            return true
        }
        #endif

        guard let ad = cachedRewardedAds.removeValue(forKey: key) else {
            rewardedAdLoadDates.removeValue(forKey: key)
            isRewardedAdReady = !cachedRewardedAds.isEmpty
            GraceLogger.ads("Rewarded ad not ready for trigger '\(key)'. Triggering replenishment...", level: .warning)
            onDismiss?(false, false)
            Task { @MainActor [weak self] in
                await self?.loadRewardedAd(forKey: key)
            }
            return false
        }
        rewardedAdLoadDates.removeValue(forKey: key)
        isRewardedAdReady = !cachedRewardedAds.isEmpty

        guard let hostVC = viewController ?? resolveTopViewController() else {
            GraceLogger.ads("Could not find host view controller for rewarded ad '\(key)'.", level: .error)
            onDismiss?(false, false)
            Task { @MainActor [weak self] in
                await self?.loadRewardedAd(forKey: key)
            }
            return false
        }

        activeRewardedAd = ad
        activeRewardedPresentingTrigger = key
        activeRewardedDidEarnReward = false
        activeRewardedOnReward = onReward
        activeRewardedCompletion = onDismiss
        isShowingAd = true

        let presentAd: (UIViewController) -> Void = { vc in
            ad.present(from: vc) { [weak self] in
                guard let self else { return }
                self.activeRewardedDidEarnReward = true
                let amount = ad.rewardAmount
                self.grantReward(amount: amount, forKey: key, callback: onReward)
            }
        }

        if hostVC.isBeingDismissed || hostVC.presentedViewController?.isBeingDismissed == true {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self else { return }
                guard let freshTop = self.resolveTopViewController() else {
                    self.isShowingAd = false
                    let cb = self.activeRewardedCompletion
                    self.activeRewardedAd = nil
                    self.activeRewardedPresentingTrigger = nil
                    self.activeRewardedDidEarnReward = false
                    self.activeRewardedOnReward = nil
                    self.activeRewardedCompletion = nil
                    cb?(false, false)
                    return
                }
                presentAd(freshTop)
            }
            return true
        }

        presentAd(hostVC)
        return true
    }

    private func grantReward(amount: Int, forKey key: String, callback: ((Int) -> Void)?) {
        GraceLogger.ads("Rewarded ad granted reward (\(amount)) for '\(key)'.", level: .info)
        if let limitKey = rewardedCreditTargets[key] {
            bonusStore.addCredits(amount, for: limitKey)
        }
        if rewardedPassDurations[key] != nil || rewardedCreditTargets[key] == nil {
            timedPassStore.grantPass(duration: passDuration(forKey: key), for: key)
        }
        callback?(amount)
    }

    /// Orchestrates user-requested rewarded ad unlock via `UXFlowOrchestrator`:
    /// records demand tap, loads JIT with timeout if uncached, presents cleanly via `UXAction.rewardedAd`,
    /// grants the per-trigger timed pass on earned reward, and runs `onUnlocked` after dismissal settles.
    public func watchRewardedAd<T: RawRepresentable>(
        for trigger: T,
        timeoutSeconds: TimeInterval = 8.0,
        onUnlocked: @escaping @MainActor () -> Void
    ) async where T.RawValue == String {
        guard !isShowingAd, !isRewardedAdLoading else { return }

        let key = trigger.rawValue
        timedPassStore.recordDemandTap(for: key)

        if pacing.isProUser() || timedPassStore.hasActivePass(for: key) {
            timedPassStore.recordDemandUnlocked(for: key)
            onUnlocked()
            return
        }

        // Explicit rewarded ad requests must override any stale paywall suppression left by prior interstitial flows.
        pacing.setFlowPaywallSuppressed(false)

        #if DEBUG
        let isMockUnavailable = ProcessInfo.processInfo.arguments.contains("-MockAdUnavailable")
            || UniversalAdCoordinator.isMockUnavailableEnabled
        if isMockUnavailable {
            timedPassStore.recordDemandUnavailable(for: key)
            unavailableRewardedTrigger = key
            return
        }
        let isMockMode = ProcessInfo.processInfo.arguments.contains("-MockAdPresentation")
            || UniversalAdCoordinator.isMockPresentationEnabled
        #else
        let isMockMode = false
        #endif

        if !isMockMode && !isRewardedAdReady(forKey: key) {
            isRewardedAdLoading = true
            let loaded = await loadRewardedAdWithTimeout(forKey: key, timeoutSeconds: timeoutSeconds)
            isRewardedAdLoading = false

            guard loaded && isRewardedAdReady(forKey: key) else {
                timedPassStore.recordDemandUnavailable(for: key)
                unavailableRewardedTrigger = key
                return
            }
        }

        var wasPresented = false
        var earnedReward = false

        let action = UXAction.rewardedAd(
            trigger: trigger,
            coordinator: self
        ) { presented, didEarn in
            wasPresented = presented
            earnedReward = didEarn
        }

        UXFlowOrchestrator.shared.requestAction(action) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if earnedReward {
                    self.timedPassStore.recordDemandUnlocked(for: key)
                    onUnlocked()
                } else if !wasPresented {
                    self.timedPassStore.recordDemandUnavailable(for: key)
                    self.unavailableRewardedTrigger = key
                }
            }
        }
    }
}

// MARK: - UXAction Integration

extension UXAction {
    /// Labels a display point for an interstitial ad using any String-backed enum trigger.
    /// Automatically wires JIT preloading for `requestCompletionFlow` and `requestActions(_:after:)`.
    @MainActor
    public static func adPoint<T: RawRepresentable>(
        _ trigger: T,
        id: UXActionID = .interstitialAd,
        tags: Set<UXTag> = [.ad],
        coordinator: UniversalAdCoordinator = .shared
    ) -> UXAction where T.RawValue == String {
        UXAction.ad(
            id: id,
            tags: tags,
            onPreload: {
                coordinator.preloadPoint(trigger)
            }
        ) { completion in
            coordinator.present(for: trigger.rawValue) { wasPresented in
                completion(wasPresented)
            }
        }
    }

    /// Creates a UXAction configured to present an interstitial ad through `UniversalAdCoordinator`.
    @MainActor
    public static func universalAd(
        id: UXActionID = .interstitialAd,
        trigger: String = "default",
        tags: Set<UXTag> = [.ad],
        coordinator: UniversalAdCoordinator = .shared
    ) -> UXAction {
        UXAction.ad(
            id: id,
            tags: tags,
            onPreload: {
                Task {
                    await coordinator.preloadJIT(for: trigger, respectFirstRunExemption: true)
                }
            }
        ) { completion in
            coordinator.present(for: trigger) { wasPresented in
                completion(wasPresented)
            }
        }
    }

    /// Creates a UXAction configured to present an interstitial ad using any String-backed enum trigger.
    @MainActor
    public static func universalAd<T: RawRepresentable>(
        id: UXActionID = .interstitialAd,
        trigger: T,
        tags: Set<UXTag> = [.ad],
        coordinator: UniversalAdCoordinator = .shared
    ) -> UXAction where T.RawValue == String {
        universalAd(id: id, trigger: trigger.rawValue, tags: tags, coordinator: coordinator)
    }

    /// Creates a `.critical`-priority rewarded ad action integrated with `UXFlowOrchestrator`,
    /// waiting for full-screen dismissal before completing the orchestrator slot.
    @MainActor
    public static func rewardedAd(
        id: UXActionID = .rewardedAd,
        trigger: String,
        tags: Set<UXTag> = [.rewardedAd],
        coordinator: UniversalAdCoordinator = .shared,
        onDismissed: (@MainActor (_ presented: Bool, _ earnedReward: Bool) -> Void)? = nil
    ) -> UXAction {
        UXAction(
            id: id,
            priority: .critical,
            kind: .customAsync,
            tags: tags
        ) { completion in
            coordinator.presentRewardedAd(forKey: trigger) { presented, earnedReward in
                onDismissed?(presented, earnedReward)
                completion(presented ? .completed : .skipped)
            }
        }
    }

    /// Type-safe enum overload for `UXAction.rewardedAd`.
    @MainActor
    public static func rewardedAd<T: RawRepresentable>(
        id: UXActionID = .rewardedAd,
        trigger: T,
        tags: Set<UXTag> = [.rewardedAd],
        coordinator: UniversalAdCoordinator = .shared,
        onDismissed: (@MainActor (_ presented: Bool, _ earnedReward: Bool) -> Void)? = nil
    ) -> UXAction where T.RawValue == String {
        rewardedAd(
            id: id,
            trigger: trigger.rawValue,
            tags: tags,
            coordinator: coordinator,
            onDismissed: onDismissed
        )
    }
}

/// Backwards compatibility typealias for legacy `AdCoordinator`.
public typealias AdCoordinator = UniversalAdCoordinator
#endif
