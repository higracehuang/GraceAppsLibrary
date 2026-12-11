import XCTest
@testable import GraceAppsLibrary

final class TimedPassStoreTests: XCTestCase {
    private enum SampleTrigger: String {
        case exportPass = "export_unlock"
        case statsPass = "dashboard_pass"
        case notesPass = "session_note"
    }

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var store: TimedPassStore!

    override func setUp() {
        super.setUp()
        suiteName = "TimedPassStoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        store = TimedPassStore(userDefaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        store = nil
        suiteName = nil
        super.tearDown()
    }

    func testGrantAndExpirationLifecycle() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertFalse(store.hasActivePass(for: SampleTrigger.exportPass, at: now))
        XCTAssertNil(store.remainingTimeFormatted(for: SampleTrigger.exportPass, at: now))

        store.grantPass(duration: 24 * 60 * 60, for: SampleTrigger.exportPass, from: now)

        XCTAssertTrue(store.hasActivePass(for: SampleTrigger.exportPass, at: now))
        XCTAssertTrue(store.hasActivePass(for: SampleTrigger.exportPass, at: now.addingTimeInterval(23 * 60 * 60)))
        XCTAssertFalse(store.hasActivePass(for: SampleTrigger.exportPass, at: now.addingTimeInterval(24 * 60 * 60)))
        XCTAssertFalse(store.hasActivePass(for: SampleTrigger.statsPass, at: now))

        XCTAssertEqual(store.remainingTimeFormatted(for: SampleTrigger.exportPass, at: now), "24h left")
        XCTAssertEqual(
            store.remainingTimeFormatted(for: SampleTrigger.exportPass, at: now.addingTimeInterval(23 * 60 * 60 + 15 * 60)),
            "45m left"
        )
    }

    func testPruneAndExpirePasses() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        store.grantPass(duration: 60, for: SampleTrigger.notesPass, from: now)
        store.grantPass(duration: 3600, for: SampleTrigger.statsPass, from: now)

        let later = now.addingTimeInterval(120)
        store.pruneExpiredPasses(for: [SampleTrigger.notesPass, .statsPass], at: later)

        XCTAssertNil(store.expirationDate(for: SampleTrigger.notesPass))
        XCTAssertNotNil(store.expirationDate(for: SampleTrigger.statsPass))

        store.expireAllPasses(for: [SampleTrigger.notesPass, .statsPass])
        XCTAssertNil(store.expirationDate(for: SampleTrigger.statsPass))
    }

    func testDemandMetricsAccumulationAndReset() {
        store.recordDemandTap(for: SampleTrigger.exportPass)
        store.recordDemandTap(for: SampleTrigger.exportPass)
        store.recordDemandUnlocked(for: SampleTrigger.exportPass)
        store.recordDemandUnavailable(for: SampleTrigger.exportPass)

        let metrics = store.demandMetrics(for: SampleTrigger.exportPass)
        XCTAssertEqual(metrics.taps, 2)
        XCTAssertEqual(metrics.unlocked, 1)
        XCTAssertEqual(metrics.unavailable, 1)
        XCTAssertEqual(metrics.fillRate, 0.5, accuracy: 0.001)

        store.resetDemandMetrics(for: SampleTrigger.exportPass.rawValue)
        let resetMetrics = store.demandMetrics(for: SampleTrigger.exportPass)
        XCTAssertEqual(resetMetrics, RewardedDemandMetrics())
        XCTAssertEqual(resetMetrics.fillRate, 0)
    }

    func testUXTokensDistinctFromInterstitialAd() {
        XCTAssertEqual(UXActionID.rewardedAd, UXActionID("rewarded_ad"))
        XCTAssertNotEqual(UXActionID.rewardedAd, UXActionID.interstitialAd)
        XCTAssertEqual(UXTag.rewardedAd, UXTag("rewarded_ad"))
        XCTAssertNotEqual(UXTag.rewardedAd, UXTag.ad)
    }
}
