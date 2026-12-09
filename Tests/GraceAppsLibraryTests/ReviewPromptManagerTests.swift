import XCTest
@testable import GraceAppsLibrary

@MainActor
final class ReviewPromptManagerTests: XCTestCase {
    
    private let lastVersionKey = "GraceApps_Review_LastVersionPromptedForReview"
    private let appVersionKey = "GraceApps_Review_AppVersionForStorage"
    private let lastDailyCheckKey = "GraceApps_Review_LastDailyCheckDate"
    
    override func setUp() {
        super.setUp()
        ReviewPromptManager.resetForTesting()
        ReviewPromptManager.shared.config = ReviewPromptConfig()
        UserDefaults.standard.removeObject(forKey: lastVersionKey)
        UserDefaults.standard.removeObject(forKey: appVersionKey)
        UserDefaults.standard.removeObject(forKey: lastDailyCheckKey)
        UserDefaults.standard.removeObject(forKey: "GraceApps_Review_LastPromptDate")
        UserDefaults.standard.removeObject(forKey: "GraceApps_Review_MilestoneCount")
        UserDefaults.standard.removeObject(forKey: "GraceApps_Review_ActiveDaysCount")
        ReleaseNotesManager.hasShownReleaseNotesThisSession = false
    }
    
    override func tearDown() {
        ReviewPromptManager.resetForTesting()
        ReviewPromptManager.shared.config = ReviewPromptConfig()
        UserDefaults.standard.removeObject(forKey: lastVersionKey)
        UserDefaults.standard.removeObject(forKey: appVersionKey)
        UserDefaults.standard.removeObject(forKey: lastDailyCheckKey)
        UserDefaults.standard.removeObject(forKey: "GraceApps_Review_LastPromptDate")
        UserDefaults.standard.removeObject(forKey: "GraceApps_Review_MilestoneCount")
        UserDefaults.standard.removeObject(forKey: "GraceApps_Review_ActiveDaysCount")
        ReleaseNotesManager.hasShownReleaseNotesThisSession = false
        super.tearDown()
    }
    
    func testReviewAndShareURLs() {
        let appId = "id1633932632"
        let reviewURL = ReviewPromptManager.getReviewURL(appStoreId: appId)
        let shareURL = ReviewPromptManager.getShareURL(appStoreId: appId)
        
        XCTAssertNotNil(reviewURL)
        XCTAssertEqual(reviewURL?.absoluteString, "https://apps.apple.com/app/id1633932632?action=write-review")
        
        XCTAssertNotNil(shareURL)
        XCTAssertEqual(shareURL?.absoluteString, "https://apps.apple.com/app/id1633932632")
    }
    
    func testReviewURLWithRawDigits() {
        let rawId = "1633932632"
        let reviewURL = ReviewPromptManager.getReviewURL(appStoreId: rawId)
        XCTAssertEqual(reviewURL?.absoluteString, "https://apps.apple.com/app/id1633932632?action=write-review")
    }
    
    func testGetFeedbackMailURL() {
        let feedbackURL = ReviewPromptManager.getFeedbackMailURL()
        XCTAssertNotNil(feedbackURL)
        XCTAssertTrue(feedbackURL?.absoluteString.contains("mailto:\(Constants.feedbackEmail)") == true)
        XCTAssertTrue(feedbackURL?.absoluteString.contains("Feedback:") == true)
    }
    
    func testDebugResetReviewState() {
        ReviewPromptManager.shared.recordMilestoneEvent("test")
        UserDefaults.standard.set(5, forKey: "GraceApps_Review_ActiveDaysCount")
        ReviewPromptManager.debugResetReviewState()
        XCTAssertEqual(ReviewPromptManager.shared.milestoneCount, 0)
        XCTAssertEqual(ReviewPromptManager.shared.activeDaysCount, 0)
    }
    
    func testAppInitResetsCounterOnNewVersion() {
        ReviewPromptManager.shared.recordMilestoneEvent("test")
        UserDefaults.standard.set("0.9.0", forKey: appVersionKey)
        
        ReviewPromptManager.appInit()
        
        let storedVersion = UserDefaults.standard.string(forKey: appVersionKey)
        let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        XCTAssertEqual(storedVersion, currentVersion)
        XCTAssertEqual(ReviewPromptManager.shared.milestoneCount, 0)
        XCTAssertTrue(ReviewPromptManager.shared.milestoneHistory.isEmpty)
    }
    
    func testHasPromptYet() {
        let manager = ReviewPromptManager.shared
        XCTAssertFalse(manager.hasPromptYet())
        
        let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        UserDefaults.standard.set(currentVersion, forKey: lastVersionKey)
        
        XCTAssertTrue(manager.hasPromptYet())
    }
    
    func testMilestoneThresholdLogic() {
        let manager = ReviewPromptManager.shared
        manager.config = ReviewPromptConfig(minDaysBetweenPrompts: 0, minActiveDays: 999, minMilestoneEvents: 3)
        
        // 1st milestone -> count = 1 -> should not prompt
        manager.recordMilestoneEvent("m1")
        XCTAssertFalse(manager.requestReviewIfEligible())
        XCTAssertEqual(manager.milestoneCount, 1)
        
        // 2nd milestone -> count = 2 -> should not prompt
        manager.recordMilestoneEvent("m2")
        XCTAssertFalse(manager.requestReviewIfEligible())
        XCTAssertEqual(manager.milestoneCount, 2)
        
        // 3rd milestone -> count = 3 -> meets threshold, should prompt
        manager.recordMilestoneEvent("m3")
        XCTAssertTrue(manager.requestReviewIfEligible())
        
        // Version marked as prompted, milestoneCount reset, should not prompt again
        XCTAssertFalse(manager.requestReviewIfEligible())
    }
    
    func testRequestReviewDailyThrottling() {
        let manager = ReviewPromptManager.shared
        manager.config = ReviewPromptConfig(minDaysBetweenPrompts: 0, minActiveDays: 0, minMilestoneEvents: 0)
        
        // Yesterday date -> triggers prompt
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        UserDefaults.standard.set(yesterday, forKey: lastDailyCheckKey)
        
        XCTAssertTrue(manager.requestReviewIfEligible())
        manager.requestReviewDaily()
        
        let lastDate = UserDefaults.standard.object(forKey: lastDailyCheckKey) as? Date
        XCTAssertNotNil(lastDate)
        XCTAssertTrue(Calendar.current.isDateInToday(lastDate!))
    }

    func testPositiveValueMomentsAndMilestones() {
        let manager = ReviewPromptManager.shared

        // Test milestone below threshold -> should not prompt
        let milestoneBelow = manager.recordMilestone(count: 1, threshold: 2, name: "test_milestone")
        XCTAssertFalse(milestoneBelow)

        // 1st moment achieving milestone -> should prompt since version not yet prompted
        let promptedFirst = manager.recordMilestone(count: 2, threshold: 2, name: "test_milestone")
        XCTAssertTrue(promptedFirst)

        let count = UserDefaults.standard.integer(forKey: "GraceApps_Review_EventCount_test_milestone")
        XCTAssertEqual(count, 1)

        // Subsequent positive moment on same version -> should NOT prompt again
        let promptedSecond = manager.recordPositiveValueMoment("custom_event")
        XCTAssertFalse(promptedSecond)

        let customCount = UserDefaults.standard.integer(forKey: "GraceApps_Review_EventCount_custom_event")
        XCTAssertEqual(customCount, 1)
    }
    
    func testReviewPromptSuppressedIfReleaseNotesShownThisSession() {
        let manager = ReviewPromptManager.shared
        manager.config = ReviewPromptConfig(minDaysBetweenPrompts: 0, minActiveDays: 0, minMilestoneEvents: 0)
        
        // When release notes have been presented in this session
        ReleaseNotesManager.hasShownReleaseNotesThisSession = true
        
        // 1. requestReviewIfEligible should be suppressed
        XCTAssertFalse(manager.requestReviewIfEligible(), "Review prompt should be suppressed if release notes were already shown this session")
        
        // 2. recordPositiveValueMoment should also be suppressed
        let momentPrompted = manager.recordPositiveValueMoment("milestone_event")
        XCTAssertFalse(momentPrompted, "Positive value moment prompt should be suppressed if release notes were shown this session")
        
        // When session resets (e.g. new session)
        ReleaseNotesManager.hasShownReleaseNotesThisSession = false
        
        // Then review prompt can be evaluated normally
        XCTAssertTrue(manager.recordPositiveValueMoment("milestone_event_new_session"), "Positive value moment should prompt once new session has no release notes")
    }
    
    func testAllLanguagesHaveReviewPromptKeys() {
        let locales = ["en", "de", "ja", "zh-Hans", "es", "fr"]
        let reviewKeys = [
            Constants.StringKeys.reviewPromptTitleFormat,
            Constants.StringKeys.reviewPromptMessage,
            Constants.StringKeys.reviewPromptPositive,
            Constants.StringKeys.reviewPromptNegative,
            Constants.StringKeys.reviewPromptRateThisApp
        ]
        
        for localeId in locales {
            guard let bundlePath = Bundle.module.path(forResource: localeId, ofType: "lproj"),
                  let langBundle = Bundle(path: bundlePath) else {
                XCTFail("Missing localization bundle for \(localeId)")
                continue
            }
            
            for key in reviewKeys {
                let localized = langBundle.localizedString(forKey: key, value: nil, table: nil)
                XCTAssertFalse(localized.isEmpty, "Empty localized string for key '\(key)' in \(localeId)")
                if localeId != "en" {
                    XCTAssertNotEqual(localized, key, "Missing localized string translation for key '\(key)' in \(localeId)")
                }
            }
        }
    }

    func testRequestDirectReviewIfEligible() {
        let manager = ReviewPromptManager.shared

        // 1. Below threshold -> false
        let belowThreshold = manager.requestDirectReviewIfEligible(currentCount: 1, threshold: 2, delay: 0)
        XCTAssertFalse(belowThreshold)

        // 2. Modal is presented -> false
        let modalPresented = manager.requestDirectReviewIfEligible(currentCount: 2, threshold: 2, isModalPresented: true, delay: 0)
        XCTAssertFalse(modalPresented)

        // 3. Release notes presented -> false
        ReleaseNotesManager.hasShownReleaseNotesThisSession = true
        let releaseNotesShown = manager.requestDirectReviewIfEligible(currentCount: 2, threshold: 2, delay: 0)
        XCTAssertFalse(releaseNotesShown)
        ReleaseNotesManager.hasShownReleaseNotesThisSession = false

        // 4. Eligible -> true
        let eligible = manager.requestDirectReviewIfEligible(currentCount: 2, threshold: 2, delay: 0)
        XCTAssertTrue(eligible)

        // 5. Once version is prompted -> false
        let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        UserDefaults.standard.set(currentVersion, forKey: lastVersionKey)
        let alreadyPrompted = manager.requestDirectReviewIfEligible(currentCount: 5, threshold: 2, delay: 0)
        XCTAssertFalse(alreadyPrompted)
    }

    func testHasPromptedForCurrentVersion() {
        let manager = ReviewPromptManager.shared
        XCTAssertFalse(manager.hasPromptedForCurrentVersion)

        let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        UserDefaults.standard.set(currentVersion, forKey: lastVersionKey)
        XCTAssertTrue(manager.hasPromptedForCurrentVersion)
    }

    func testOpenAppStoreReviewPageReturnsFalseForInvalidId() {
        let opened = ReviewPromptManager.openAppStoreReviewPage(appStoreId: "")
        XCTAssertFalse(opened)
    }

    func testMajorMinorVersionParser() {
        XCTAssertEqual(ReviewPromptManager.majorMinorVersion(from: "2.1.0"), "2.1")
        XCTAssertEqual(ReviewPromptManager.majorMinorVersion(from: "2.1.3"), "2.1")
        XCTAssertEqual(ReviewPromptManager.majorMinorVersion(from: "2.0"), "2.0")
        XCTAssertEqual(ReviewPromptManager.majorMinorVersion(from: "3"), "3")
        XCTAssertEqual(ReviewPromptManager.majorMinorVersion(from: ""), "")
    }

    func testPatchVersionIgnoredForPromptEligibility() {
        let manager = ReviewPromptManager.shared
        manager.config = ReviewPromptConfig(ignorePatchVersions: true)

        let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let parts = currentVersion.split(separator: ".")
        let patchVersion: String
        if parts.count >= 2 {
            patchVersion = "\(parts[0]).\(parts[1]).999"
        } else {
            patchVersion = "\(currentVersion).999"
        }

        UserDefaults.standard.set(patchVersion, forKey: lastVersionKey)
        XCTAssertTrue(manager.hasPromptedForCurrentVersion, "When ignorePatchVersions=true, a patch difference should still count as already prompted")

        manager.config.ignorePatchVersions = false
        XCTAssertFalse(manager.hasPromptedForCurrentVersion, "When ignorePatchVersions=false, exact version string must match")
    }

    func testCooldownSuppressionAndElapsed() {
        let manager = ReviewPromptManager.shared
        manager.config = ReviewPromptConfig(minDaysBetweenPrompts: 90)

        // 1. No prompt recorded yet -> cooldown passed
        UserDefaults.standard.removeObject(forKey: "GraceApps_Review_LastPromptDate")
        XCTAssertTrue(manager.hasPassedCooldown())

        // 2. Prompt recorded 10 days ago -> cooldown NOT passed
        let tenDaysAgo = Calendar.current.date(byAdding: .day, value: -10, to: Date())!
        UserDefaults.standard.set(tenDaysAgo, forKey: "GraceApps_Review_LastPromptDate")
        XCTAssertFalse(manager.hasPassedCooldown())

        // 3. Prompt recorded 91 days ago -> cooldown passed
        let ninetyOneDaysAgo = Calendar.current.date(byAdding: .day, value: -91, to: Date())!
        UserDefaults.standard.set(ninetyOneDaysAgo, forKey: "GraceApps_Review_LastPromptDate")
        XCTAssertTrue(manager.hasPassedCooldown())
    }

    func testActiveDaysAndMilestonesGating() {
        let manager = ReviewPromptManager.shared
        manager.config = ReviewPromptConfig(minDaysBetweenPrompts: 0, minActiveDays: 3, minMilestoneEvents: 5)

        // 1. Initial state -> not met
        XCTAssertFalse(manager.hasMetValueThreshold())

        // 2. Record 2 days -> not yet met
        UserDefaults.standard.set(2, forKey: "GraceApps_Review_ActiveDaysCount")
        XCTAssertFalse(manager.hasMetValueThreshold())

        // 3. Record 3rd day -> met
        UserDefaults.standard.set(3, forKey: "GraceApps_Review_ActiveDaysCount")
        XCTAssertTrue(manager.hasMetValueThreshold())

        // 4. Reset active days and test milestones
        UserDefaults.standard.set(0, forKey: "GraceApps_Review_ActiveDaysCount")
        XCTAssertFalse(manager.hasMetValueThreshold())

        UserDefaults.standard.set(5, forKey: "GraceApps_Review_MilestoneCount")
        XCTAssertTrue(manager.hasMetValueThreshold())
    }

    func testReviewPromptStyleDirectVsIntermediateAlert() {
        let manager = ReviewPromptManager.shared
        manager.config = ReviewPromptConfig(
            style: .directNative,
            minDaysBetweenPrompts: 0,
            minActiveDays: 1,
            minMilestoneEvents: 1,
            ignorePatchVersions: true
        )
        UserDefaults.standard.set(1, forKey: "GraceApps_Review_ActiveDaysCount")

        // 1. Direct native style
        var negativeFeedbackInvoked = false
        let shownDirect = manager.requestReviewIfEligible(style: .directNative) {
            negativeFeedbackInvoked = true
        }
        XCTAssertTrue(shownDirect)
        XCTAssertFalse(negativeFeedbackInvoked)

        // Reset prompted state for next test
        UserDefaults.standard.removeObject(forKey: lastVersionKey)
        UserDefaults.standard.removeObject(forKey: "GraceApps_Review_LastPromptDate")

        // 2. Intermediate alert style
        let shownAlert = manager.requestReviewIfEligible(style: .intermediateAlert) {
            negativeFeedbackInvoked = true
        }
        XCTAssertTrue(shownAlert)
    }

    func testMilestoneCountResetsWhenPromptedForVersion() {
        let manager = ReviewPromptManager.shared
        manager.config = ReviewPromptConfig(
            minDaysBetweenPrompts: 0,
            minActiveDays: 0,
            minMilestoneEvents: 1,
            ignorePatchVersions: true
        )

        // Set milestone count to 5
        manager.recordMilestoneEvent("milestone_1")
        manager.recordMilestoneEvent("milestone_2")
        XCTAssertEqual(manager.milestoneCount, 2)

        // Trigger prompt
        let prompted = manager.requestReviewIfEligible()
        XCTAssertTrue(prompted)

        // In test mode, markPromptedForCurrentVersion() runs and resets milestoneCount to 0
        XCTAssertEqual(manager.milestoneCount, 0, "Milestone count should reset to 0 after prompt is presented")
        XCTAssertTrue(manager.milestoneHistory.isEmpty, "Milestone history should reset alongside milestoneCount after prompt is presented")
    }

    @MainActor
    func testUXActionRatingPromptWithMilestoneRecordsEvent() async {
        let manager = ReviewPromptManager.shared
        manager.config = ReviewPromptConfig(minDaysBetweenPrompts: 0, minActiveDays: 999, minMilestoneEvents: 5)
        UserDefaults.standard.set(0, forKey: "GraceApps_Review_MilestoneCount")
        XCTAssertEqual(manager.milestoneCount, 0)

        // 1. Execute action with milestone: should record milestone (count: 1), but not prompt yet (threshold 5)
        let exp1 = expectation(description: "UXAction 1 completed")
        let action = UXAction.ratingPrompt(milestone: "chore_completed")
        action.execute { outcome in
            XCTAssertEqual(outcome, .skipped)
            exp1.fulfill()
        }

        await fulfillment(of: [exp1], timeout: 2.0)
        XCTAssertEqual(manager.milestoneCount, 1, "Milestone must be recorded when action executes")

        // 2. Execute second milestone
        let exp2 = expectation(description: "UXAction 2 completed")
        let action2 = UXAction.ratingPrompt(milestone: "another_chore")
        action2.execute { outcome in
            XCTAssertEqual(outcome, .skipped)
            exp2.fulfill()
        }

        await fulfillment(of: [exp2], timeout: 2.0)
        XCTAssertEqual(manager.milestoneCount, 2, "Second milestone must increment count to 2")
    }

    @MainActor
    func testStandardUXPolicyPreconditionForRatingPrompt() {
        ReviewPromptManager.shared.config = ReviewPromptConfig(minDaysBetweenPrompts: 90)
        let policy = UXPolicy.standard
        let precondition = policy.preconditions[.ratingPrompt]
        XCTAssertNotNil(precondition, "UXPolicy.standard must register precondition for .ratingPrompt")

        // When eligible -> true
        UserDefaults.standard.removeObject(forKey: lastVersionKey)
        UserDefaults.standard.removeObject(forKey: "GraceApps_Review_LastPromptDate")
        XCTAssertTrue(precondition?() ?? false)

        // When 90-day cooldown not elapsed -> false
        let tenDaysAgo = Calendar.current.date(byAdding: .day, value: -10, to: Date())!
        UserDefaults.standard.set(tenDaysAgo, forKey: "GraceApps_Review_LastPromptDate")
        XCTAssertFalse(precondition?() ?? true, "Precondition must fail when cooldown not passed")
    }

    @MainActor
    func testMilestoneTelemetryTracking() {
        let manager = ReviewPromptManager.shared
        XCTAssertNil(manager.lastMilestoneName)
        XCTAssertNil(manager.lastMilestoneDate)

        manager.recordMilestoneEvent("coins_awarded")
        XCTAssertEqual(manager.lastMilestoneName, "coins_awarded")
        XCTAssertNotNil(manager.lastMilestoneDate)
        XCTAssertTrue(Calendar.current.isDateInToday(manager.lastMilestoneDate!))
        XCTAssertEqual(manager.milestoneCount, 1)
        XCTAssertEqual(manager.milestoneHistory.map(\.name), ["coins_awarded"])

        manager.recordMilestoneEvent("reward_redeemed")
        XCTAssertEqual(manager.lastMilestoneName, "reward_redeemed")
        XCTAssertEqual(manager.milestoneCount, 2)
        XCTAssertEqual(manager.milestoneHistory.map(\.name), ["coins_awarded", "reward_redeemed"])
    }

    @MainActor
    func testResetForTesting() {
        let manager = ReviewPromptManager.shared
        manager.recordMilestoneEvent("test_milestone")
        UserDefaults.standard.set("1.0.0", forKey: lastVersionKey)
        UserDefaults.standard.set(Date(), forKey: "GraceApps_Review_LastPromptDate")

        ReviewPromptManager.resetForTesting()

        XCTAssertEqual(manager.milestoneCount, 0)
        XCTAssertNil(manager.lastMilestoneName)
        XCTAssertNil(manager.lastMilestoneDate)
        XCTAssertTrue(manager.milestoneHistory.isEmpty)
        XCTAssertNil(manager.lastPromptDate)
        XCTAssertNil(manager.lastVersionPrompted)
    }

    @MainActor
    func testMilestoneHistoryCapsAtTwentyRecords() {
        let manager = ReviewPromptManager.shared
        for index in 1...25 {
            manager.recordMilestoneEvent("m_\(index)")
        }
        XCTAssertEqual(manager.milestoneCount, 25)
        XCTAssertEqual(manager.milestoneHistory.count, 20)
        XCTAssertEqual(manager.milestoneHistory.first?.name, "m_6")
        XCTAssertEqual(manager.milestoneHistory.last?.name, "m_25")
    }

    @MainActor
    func testSuppressForTesting() {
        let manager = ReviewPromptManager.shared
        XCTAssertFalse(manager.hasPromptedForCurrentVersion)

        ReviewPromptManager.suppressForTesting()
        XCTAssertTrue(manager.hasPromptedForCurrentVersion)

        ReviewPromptManager.suppressForTesting(version: "9.9.9")
        XCTAssertEqual(manager.lastVersionPrompted, "9.9.9")
    }

    @MainActor
    func testDefaultReviewPromptConfigValues() {
        let config = ReviewPromptConfig()
        XCTAssertEqual(config.style, .directNative)
        XCTAssertEqual(config.minDaysBetweenPrompts, 30)
        XCTAssertEqual(config.minActiveDays, 2)
        XCTAssertEqual(config.minMilestoneEvents, 2)
        XCTAssertTrue(config.ignorePatchVersions)
        XCTAssertTrue(config.milestoneTriggers.isEmpty)

        enum TestTrigger: String, CaseIterable {
            case rowMilestone = "row_milestone"
            case targetCompleted = "target_completed"
        }

        let customConfig = ReviewPromptConfig(
            minDaysBetweenPrompts: 0,
            minActiveDays: 1,
            minMilestoneEvents: 1,
            milestoneTriggers: TestTrigger.self
        )
        XCTAssertEqual(customConfig.milestoneTriggers, ["row_milestone", "target_completed"])

        let manager = ReviewPromptManager.shared
        manager.config = ReviewPromptConfig()
        XCTAssertTrue(manager.isRegisteredMilestone("anything_when_empty"))

        manager.config = customConfig
        XCTAssertTrue(manager.isRegisteredMilestone("row_milestone"))
        XCTAssertTrue(manager.isRegisteredMilestone("debug_simulation"))
        XCTAssertFalse(manager.isRegisteredMilestone("typo_milestone"))

        // Recording an unregistered milestone still fails without bumping revision
        let revBeforeRejected = manager.stateRevision
        manager.recordMilestoneEvent("typo_milestone")
        XCTAssertEqual(manager.milestoneCount, 0)
        XCTAssertTrue(manager.milestoneHistory.isEmpty)
        XCTAssertEqual(manager.stateRevision, revBeforeRejected)

        // Registered enum milestone must succeed and publish stateRevision change
        manager.recordMilestoneEvent(TestTrigger.rowMilestone)
        XCTAssertEqual(manager.milestoneCount, 1)
        XCTAssertEqual(manager.milestoneHistory.map(\.name), ["row_milestone"])
        XCTAssertGreaterThan(manager.stateRevision, revBeforeRejected)
    }

    @MainActor
    func testUXActionRatingPromptRejectsUnregisteredMilestoneEvenWhenActiveDaysMet() {
        let manager = ReviewPromptManager.shared
        let orchestrator = UXFlowOrchestrator.shared
        orchestrator.resetForTesting()
        orchestrator.policy = .standard
        defer {
            orchestrator.resetForTesting()
            orchestrator.policy = .standard
        }

        manager.config = ReviewPromptConfig(
            minDaysBetweenPrompts: 0,
            minActiveDays: 1,
            minMilestoneEvents: 2,
            milestoneTriggers: ["allowed_trigger"]
        )
        manager.recordDailySession()
        XCTAssertTrue(manager.hasMetValueThreshold(), "Active days threshold is met")

        // Unregistered trigger must neither record a milestone nor trigger a review prompt
        let exp = expectation(description: "Unregistered trigger settles as skipped")
        orchestrator.requestAction(.ratingPrompt(milestone: "unregistered_trigger")) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)

        XCTAssertEqual(manager.milestoneCount, 0)
        XCTAssertTrue(manager.milestoneHistory.isEmpty)
        XCTAssertFalse(manager.hasPromptedForCurrentVersion)
    }

    @MainActor
    func testUXFlowOrchestratorRecordsMilestoneEvenWhenPromptSuppressedByReleaseNotes() {
        let manager = ReviewPromptManager.shared
        let orchestrator = UXFlowOrchestrator.shared
        orchestrator.resetForTesting()
        orchestrator.policy = .standard
        defer {
            orchestrator.resetForTesting()
            orchestrator.policy = .standard
        }

        manager.config = ReviewPromptConfig(minDaysBetweenPrompts: 0, minActiveDays: 999, minMilestoneEvents: 2)
        ReleaseNotesManager.hasShownReleaseNotesThisSession = true

        // Session with release notes shown: prompt must not fire, but milestone must still be recorded (without double-counting)
        orchestrator.requestAction(.ratingPrompt(milestone: "m1_during_release_notes"))
        XCTAssertEqual(manager.milestoneCount, 1)
        XCTAssertFalse(manager.hasPromptedForCurrentVersion)

        // Next session without release notes: second milestone reaches threshold (2) and triggers prompt
        ReleaseNotesManager.hasShownReleaseNotesThisSession = false
        let exp = expectation(description: "Second milestone triggers prompt")
        orchestrator.requestAction(.ratingPrompt(milestone: "m2_next_session")) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)

        XCTAssertTrue(manager.hasPromptedForCurrentVersion)
        XCTAssertEqual(manager.milestoneCount, 0, "Prompting resets milestoneCount to 0")
    }

    @MainActor
    func testUXFlowOrchestratorRecordsMilestoneOnceWhenEligibleAndNotDoubleCounted() {
        let manager = ReviewPromptManager.shared
        let orchestrator = UXFlowOrchestrator.shared
        orchestrator.resetForTesting()
        orchestrator.policy = .standard
        defer {
            orchestrator.resetForTesting()
            orchestrator.policy = .standard
        }

        manager.config = ReviewPromptConfig(minDaysBetweenPrompts: 0, minActiveDays: 999, minMilestoneEvents: 2)
        let exp = expectation(description: "Single milestone action completes")
        orchestrator.requestAction(.ratingPrompt(milestone: "single_milestone")) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)

        XCTAssertEqual(manager.milestoneCount, 1, "Milestone must be recorded once, not twice")
        XCTAssertFalse(manager.hasPromptedForCurrentVersion)
    }

    @MainActor
    func testRecordDailySessionIncrementsAcrossCalendarDays() {
        let manager = ReviewPromptManager.shared
        let today = Date()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today)!

        manager.recordDailySession(now: today)
        manager.recordDailySession(now: today)
        XCTAssertEqual(manager.activeDaysCount, 1)

        manager.recordDailySession(now: tomorrow)
        XCTAssertEqual(manager.activeDaysCount, 2)
    }
}

