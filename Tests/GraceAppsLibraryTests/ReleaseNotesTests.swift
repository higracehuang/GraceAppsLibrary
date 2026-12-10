import XCTest
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
@testable import GraceAppsLibrary

final class ReleaseNotesTests: XCTestCase {
    var userDefaults: UserDefaults!
    var manager: ReleaseNotesManager!
    let suiteName = "ReleaseNotesTests"
    
    override func setUp() {
        super.setUp()
        userDefaults = UserDefaults(suiteName: suiteName)
        userDefaults.removePersistentDomain(forName: suiteName)
        manager = ReleaseNotesManager(userDefaults: userDefaults)
    }
    
    override func tearDown() {
        userDefaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }
    
    // MARK: - Fresh Install & Upgrade Lifecycle Tests
    
    func testFreshInstallSuppressesReleaseNotesByDefault() {
        let releaseNotes = [
            ReleaseNote(version: "1.0.0", notes: ["Initial release"]),
            ReleaseNote(version: "2.0.0", notes: ["Big update"])
        ]
        
        // Given a fresh install (no prior version viewed)
        XCTAssertTrue(manager.isFirstInstall)
        XCTAssertNil(manager.lastViewedVersion)
        
        // When checking for version 1.0.0 on a fresh install
        let shouldShow = manager.shouldShowReleaseNotes(currentVersion: "1.0.0", releaseNotes: releaseNotes)
        
        // Then it should SUPPRESS release notes (return false)
        XCTAssertFalse(shouldShow, "Fresh install should suppress release notes to not disrupt onboarding")
        
        // And it should have automatically recorded current version as viewed
        XCTAssertFalse(manager.isFirstInstall)
        XCTAssertEqual(manager.lastViewedVersion, "1.0.0")
        
        // Subsequent checks on the same version 1.0.0 should also return false
        XCTAssertFalse(manager.shouldShowReleaseNotes(currentVersion: "1.0.0", releaseNotes: releaseNotes))
    }
    
    func testAppUpgradeShowsReleaseNotes() {
        let releaseNotes = [
            ReleaseNote(version: "1.0.0", notes: ["Initial release"]),
            ReleaseNote(version: "2.0.0", notes: ["Big update"]),
            ReleaseNote(version: "3.0.0", notes: ["Even bigger update"])
        ]
        
        // Given an existing user who previously had version 1.0.0 installed
        manager.markAsViewed(version: "1.0.0")
        XCTAssertFalse(manager.isFirstInstall)
        XCTAssertEqual(manager.lastViewedVersion, "1.0.0")
        
        // When the user updates to version 2.0.0
        let shouldShow = manager.shouldShowReleaseNotes(currentVersion: "2.0.0", releaseNotes: releaseNotes)
        
        // Then it should SHOW release notes for the upgrade
        XCTAssertTrue(shouldShow, "Existing user upgrading to a new version should see release notes")
        
        // After user views / dismisses the release notes
        manager.markAsViewed(version: "2.0.0")
        XCTAssertEqual(manager.lastViewedVersion, "2.0.0")
        
        // Checking again on version 2.0.0 should return false
        XCTAssertFalse(manager.shouldShowReleaseNotes(currentVersion: "2.0.0", releaseNotes: releaseNotes))
        
        // When updating again to version 3.0.0
        XCTAssertTrue(manager.shouldShowReleaseNotes(currentVersion: "3.0.0", releaseNotes: releaseNotes))
    }
    
    func testAppUpgradeWithoutReleaseNoteForCurrentVersion() {
        let releaseNotes = [
            ReleaseNote(version: "1.0.0", notes: ["Initial release"]),
            ReleaseNote(version: "2.0.0", notes: ["Big update"])
        ]
        
        // Given an existing user on version 1.0.0
        manager.markAsViewed(version: "1.0.0")
        
        // When upgrading to version 1.5.0 which has no release note entry
        let shouldShow = manager.shouldShowReleaseNotes(currentVersion: "1.5.0", releaseNotes: releaseNotes)
        
        // Then it should return false
        XCTAssertFalse(shouldShow, "Should not show release notes if current version is not listed in notes")
    }
    
    func testFreshInstallWithSuppressionDisabled() {
        let releaseNotes = [
            ReleaseNote(version: "1.0.0", notes: ["Initial release"])
        ]
        
        // When suppressOnFirstInstall is explicitly false on fresh install
        let shouldShow = manager.shouldShowReleaseNotes(
            currentVersion: "1.0.0",
            releaseNotes: releaseNotes,
            suppressOnFirstInstall: false
        )
        
        // Then it should show release notes
        XCTAssertTrue(shouldShow, "When suppression is disabled, fresh install should show release notes")
    }
    
    func testEmptyReleaseNotesListNeverShows() {
        // Fresh install with empty notes
        XCTAssertFalse(manager.shouldShowReleaseNotes(currentVersion: "1.0.0", releaseNotes: []))
        
        // Upgraded user with empty notes
        manager.markAsViewed(version: "1.0.0")
        XCTAssertFalse(manager.shouldShowReleaseNotes(currentVersion: "2.0.0", releaseNotes: []))
    }
    
    @MainActor
    func testResetReleaseNotesState() {
        manager.markAsViewed(version: "1.0.0")
        XCTAssertFalse(manager.isFirstInstall)
        XCTAssertEqual(manager.lastViewedVersion, "1.0.0")
        
        manager.resetReleaseNotesState()
        XCTAssertTrue(manager.isFirstInstall)
        XCTAssertNil(manager.lastViewedVersion)
    }
    
    func testPersistence() {
        let version = "2.1.0"
        manager.markAsViewed(version: version)
        
        // Create a new manager with same user defaults to test persistence
        let newManager = ReleaseNotesManager(userDefaults: userDefaults)
        XCTAssertFalse(newManager.isFirstInstall)
        XCTAssertEqual(newManager.lastViewedVersion, version)
        XCTAssertFalse(newManager.shouldShowReleaseNotes(currentVersion: version, releaseNotes: [
            ReleaseNote(version: version, notes: ["Test"])
        ]))
    }
    
    // MARK: - CTA & Link Support Tests
    
    func testReleaseNoteWebsiteURLCTA() {
        let webURL = URL(string: "https://ujiapps.com/guide")!
        let note = ReleaseNote(
            version: "1.2.0",
            notes: ["New brewing guide published."],
            ctaTitle: "Read Guide",
            ctaURL: webURL,
            ctaSystemImage: "safari"
        )
        
        XCTAssertTrue(note.hasCustomCTA)
        XCTAssertFalse(note.hasPaidFeature)
        XCTAssertFalse(note.effectiveRequiresUnpaidUser, "Website links should default to being shown to all users (both free and paid)")
        XCTAssertEqual(note.ctaURL, webURL)
        XCTAssertEqual(note.ctaSystemImage, "safari")
    }
    
    func testReleaseNoteCrossAppPromotionCTA() {
        let appStoreURL = URL(string: "https://apps.apple.com/app/id123456789")!
        let note = ReleaseNote(
            version: "1.19.0",
            items: [
                ReleaseNoteItem(text: "Sync with Dial In Pourovers!"),
                ReleaseNoteItem(text: "Beans automatically share across apps.")
            ],
            heroImageName: "ReleaseNotes/DIPOBanner",
            ctaTitle: "Get Dial In Pourovers",
            ctaURL: appStoreURL,
            ctaSystemImage: "arrow.down.app"
        )
        
        XCTAssertTrue(note.hasCustomCTA)
        XCTAssertFalse(note.hasPaidFeature)
        XCTAssertFalse(note.effectiveRequiresUnpaidUser, "Cross-app promotion links should default to being shown to all users")
        XCTAssertEqual(note.ctaURL, appStoreURL)
        XCTAssertEqual(note.ctaSystemImage, "arrow.down.app")
        XCTAssertEqual(note.heroImageName, "ReleaseNotes/DIPOBanner")
        XCTAssertEqual(note.effectiveHeroImageURL, appStoreURL)
    }
    
    func testReleaseNoteExplicitHeroImageURL() {
        let heroURL = URL(string: "https://example.com/hero")!
        let note = ReleaseNote(
            version: "1.20.0",
            notes: ["Test note"],
            heroImageName: "ReleaseNotes/Hero",
            heroImageURL: heroURL
        )
        
        XCTAssertEqual(note.heroImageURL, heroURL)
        XCTAssertEqual(note.effectiveHeroImageURL, heroURL)
    }
    
    func testReleaseNotePaywallActionDefaults() {
        // When note has a paid feature and custom action (without URL), it represents a paywall CTA
        var actionInvoked = false
        let paidNote = ReleaseNote(
            version: "2.0.0",
            items: [
                ReleaseNoteItem(text: "Basic improvement"),
                ReleaseNoteItem(text: "AI Feature", isPaidFeature: true)
            ],
            ctaTitle: "Upgrade to Pro",
            ctaAction: { actionInvoked = true }
        )
        
        XCTAssertTrue(paidNote.hasCustomCTA)
        XCTAssertTrue(paidNote.hasPaidFeature)
        XCTAssertTrue(paidNote.effectiveRequiresUnpaidUser, "Action on a note with paid features should default to requiring an unpaid user (hidden for paid users)")
        paidNote.ctaAction?()
        XCTAssertTrue(actionInvoked)
        
        // When note does NOT have a paid feature, custom action is treated as a general action shown to all users
        let freeNote = ReleaseNote(
            version: "2.0.1",
            items: [
                ReleaseNoteItem(text: "Free feature")
            ],
            ctaTitle: "Share Feedback",
            ctaAction: {}
        )
        XCTAssertTrue(freeNote.hasCustomCTA)
        XCTAssertFalse(freeNote.hasPaidFeature)
        XCTAssertFalse(freeNote.effectiveRequiresUnpaidUser, "Action on a note without paid features should be visible to all users")
    }
    
    func testReleaseNoteExplicitRequiresUnpaidOverride() {
        let webURL = URL(string: "https://example.com")!
        // Explicitly set ctaRequiresUnpaidUser to true even with a URL
        let noteRequiringUnpaid = ReleaseNote(
            version: "1.0.0",
            notes: ["Special promo for free tier only"],
            ctaTitle: "Claim Discount",
            ctaURL: webURL,
            ctaRequiresUnpaidUser: true
        )
        XCTAssertTrue(noteRequiringUnpaid.effectiveRequiresUnpaidUser)
        
        // Explicitly set ctaRequiresUnpaidUser to false even with a paid feature
        let noteAllowedForAll = ReleaseNote(
            version: "1.0.0",
            items: [
                ReleaseNoteItem(text: "Pro feature", isPaidFeature: true)
            ],
            ctaTitle: "Watch Tutorial",
            ctaURL: webURL,
            ctaRequiresUnpaidUser: false
        )
        XCTAssertFalse(noteAllowedForAll.effectiveRequiresUnpaidUser)
    }
    
    func testReleaseNoteBackwardCompatibility() {
        // Legacy initializer with notes array only
        let note1 = ReleaseNote(version: "1.0.0", notes: ["Note 1", "Note 2"])
        XCTAssertEqual(note1.items.count, 2)
        XCTAssertFalse(note1.hasCustomCTA)
        XCTAssertFalse(note1.hasPaidFeature)
        XCTAssertNil(note1.ctaURL)
        XCTAssertNil(note1.ctaAction)
        
        // Legacy initializer with items and hero image
        let note2 = ReleaseNote(
            version: "1.1.0",
            items: [ReleaseNoteItem(text: "Item 1", isPaidFeature: true)],
            heroImageName: "Hero"
        )
        XCTAssertEqual(note2.items.count, 1)
        XCTAssertTrue(note2.hasPaidFeature)
        XCTAssertFalse(note2.hasCustomCTA)
        XCTAssertEqual(note2.heroImageName, "Hero")
    }
    
    func testReleaseNoteIncompleteCTAConfiguration() {
        // Title only without URL or action -> not a valid custom CTA
        let titleOnlyNote = ReleaseNote(
            version: "1.0.0",
            notes: ["Note"],
            ctaTitle: "Click Me"
        )
        XCTAssertFalse(titleOnlyNote.hasCustomCTA)
        
        // URL only without title -> not a valid custom CTA
        let urlOnlyNote = ReleaseNote(
            version: "1.0.0",
            notes: ["Note"],
            ctaURL: URL(string: "https://example.com")
        )
        XCTAssertFalse(urlOnlyNote.hasCustomCTA)
        
        // Action only without title -> not a valid custom CTA
        let actionOnlyNote = ReleaseNote(
            version: "1.0.0",
            notes: ["Note"],
            ctaAction: {}
        )
        XCTAssertFalse(actionOnlyNote.hasCustomCTA)
    }
    
    func testFirstPaidNoteResolutionInMixedList() {
        let note1CrossPromo = ReleaseNote(
            version: "1.3.0",
            notes: ["Try our companion app Dial In Pourovers!"],
            ctaTitle: "Get DIPO",
            ctaURL: URL(string: "https://apps.apple.com"),
            ctaSystemImage: "arrow.down.app"
        )
        
        let note2PaidWithCustomCTA = ReleaseNote(
            version: "1.2.0",
            items: [
                ReleaseNoteItem(text: "AI Feature", isPaidFeature: true)
            ],
            ctaTitle: "Special Discount",
            ctaURL: URL(string: "https://example.com")
        )
        
        let note3FirstDefaultPaid = ReleaseNote(
            version: "1.1.0",
            items: [
                ReleaseNoteItem(text: "Cloud Sync", isPaidFeature: true)
            ]
        )
        
        let note4SecondDefaultPaid = ReleaseNote(
            version: "1.0.0",
            items: [
                ReleaseNoteItem(text: "Unlimited Exports", isPaidFeature: true)
            ]
        )
        
        let notes = [note1CrossPromo, note2PaidWithCustomCTA, note3FirstDefaultPaid, note4SecondDefaultPaid]
        
        // Verify individual note properties
        XCTAssertTrue(note1CrossPromo.hasCustomCTA)
        XCTAssertFalse(note1CrossPromo.hasPaidFeature)
        
        XCTAssertTrue(note2PaidWithCustomCTA.hasCustomCTA)
        XCTAssertTrue(note2PaidWithCustomCTA.hasPaidFeature)
        
        XCTAssertFalse(note3FirstDefaultPaid.hasCustomCTA)
        XCTAssertTrue(note3FirstDefaultPaid.hasPaidFeature)
        
        XCTAssertFalse(note4SecondDefaultPaid.hasCustomCTA)
        XCTAssertTrue(note4SecondDefaultPaid.hasPaidFeature)
        
        // Verify resolution of the default paywall note (first note with paid features and NO custom CTA)
        let resolvedFirstPaidNote = notes.first(where: { $0.hasPaidFeature && !$0.hasCustomCTA })
        XCTAssertEqual(resolvedFirstPaidNote?.id, note3FirstDefaultPaid.id, "Note 3 should be selected as the target for the paywall upgrade CTA")
    }
    
    func testReleaseNoteEqualityAndHashing() {
        let noteA = ReleaseNote(version: "1.0.0", notes: ["A"])
        let noteB = ReleaseNote(version: "1.0.0", notes: ["A"])
        
        // Different instances have different UUIDs
        XCTAssertNotEqual(noteA, noteB)
        
        var set: Set<ReleaseNote> = []
        set.insert(noteA)
        set.insert(noteB)
        XCTAssertEqual(set.count, 2)
        XCTAssertTrue(set.contains(noteA))
        XCTAssertTrue(set.contains(noteB))
    }
    
    func testReleaseNotesViewBodyRendering() {
        let notes = [
            ReleaseNote(
                version: "2.1.0",
                notes: ["Cross-promotion note"],
                ctaTitle: "Get DIPO",
                ctaURL: URL(string: "https://apps.apple.com"),
                ctaSystemImage: "arrow.down.app"
            ),
            ReleaseNote(
                version: "2.0.0",
                notes: ["Website link note"],
                ctaTitle: "Visit Site",
                ctaURL: URL(string: "https://example.com"),
                ctaSystemImage: "safari"
            ),
            ReleaseNote(
                version: "1.9.0",
                items: [
                    ReleaseNoteItem(text: "Paid Pro Feature", isPaidFeature: true)
                ]
            )
        ]
        
        // Free user view instantiation & body evaluation
        let freeUserView = ReleaseNotesView(
            releaseNotes: notes,
            isPaidUser: false,
            tierName: "Pro Tier",
            paywallAction: {},
            onDismiss: {}
        )
        XCTAssertNotNil(freeUserView.body)
        
        // Paid user view instantiation & body evaluation
        let paidUserView = ReleaseNotesView(
            releaseNotes: notes,
            isPaidUser: true,
            tierName: "Pro Tier",
            paywallAction: {},
            onDismiss: {}
        )
        XCTAssertNotNil(paidUserView.body)
    }

    @MainActor
    func testReleaseNoteCustomHeroViewRenderingAndURL() {
        let heroURL = URL(string: "https://example.com/feature")!
        let noteWithView = ReleaseNote(
            version: "2.2.0",
            items: [
                ReleaseNoteItem(text: "Live SwiftUI preview", isPaidFeature: true)
            ],
            heroImageURL: heroURL
        ) {
            Text("Mock Localized Hero")
                .padding()
        }

        XCTAssertNil(noteWithView.heroImageName)
        XCTAssertNotNil(noteWithView.heroView)
        XCTAssertEqual(noteWithView.effectiveHeroImageURL, heroURL)

        let notesNoteWithView = ReleaseNote(
            version: "2.3.0",
            notes: ["Another live preview"]
        ) {
            Color.pink.frame(height: 80)
        }
        XCTAssertNotNil(notesNoteWithView.heroView)

        let view = ReleaseNotesView(
            releaseNotes: [noteWithView, notesNoteWithView],
            isPaidUser: false,
            tierName: "Pro Tier",
            paywallAction: {},
            onDismiss: {}
        )
        let hostingController = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.setNeedsLayout()
        hostingController.view.layoutIfNeeded()
        XCTAssertNotNil(hostingController.rootView)
    }
    
    @MainActor
    func testDebugReleaseNotesSectionBodyRendering() {
        let section = DebugReleaseNotesSection(releaseNotes: [])
        let hostingController = UIHostingController(rootView: section)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.setNeedsLayout()
        hostingController.view.layoutIfNeeded()
        XCTAssertNotNil(hostingController.rootView)
        
        let sectionWithNotes = DebugReleaseNotesSection(
            releaseNotes: [ReleaseNote(version: "1.0.0", notes: ["New"])],
            isPaidUser: true,
            tierName: "Pro Tier",
            paywallAction: {}
        )
        let hostingControllerWithNotes = UIHostingController(rootView: sectionWithNotes)
        window.rootViewController = hostingControllerWithNotes
        hostingControllerWithNotes.view.setNeedsLayout()
        hostingControllerWithNotes.view.layoutIfNeeded()
        XCTAssertNotNil(hostingControllerWithNotes.rootView)
    }

    // MARK: - UXFlowOrchestrator Release Notes Action Tests

    @MainActor
    func testOrchestratedReleaseNotes_SuppressedOnFreshInstall() {
        let orchestrator = UXFlowOrchestrator.shared
        orchestrator.resetForTesting()
        orchestrator.policy = UXPolicy.standard
        ReleaseNotesManager.hasShownReleaseNotesThisSession = false

        let notes = [
            ReleaseNote(version: "1.0.0", notes: ["Initial release"]),
            ReleaseNote(version: "2.0.0", notes: ["Major update"])
        ]

        // Fresh install: lastViewedVersion is nil
        XCTAssertTrue(manager.isFirstInstall)
        XCTAssertNil(manager.lastViewedVersion)

        var flowCompleted = false
        let action = UXAction.releaseNotes(
            releaseNotes: notes,
            currentVersion: "2.0.0",
            manager: manager
        )
        orchestrator.requestAction(action) {
            flowCompleted = true
        }

        // Must be rejected on fresh install, recording 2.0.0 as baseline
        XCTAssertNil(orchestrator.activeSheetItem)
        XCTAssertFalse(orchestrator.isBusy)
        XCTAssertTrue(flowCompleted)
        XCTAssertFalse(ReleaseNotesManager.hasShownReleaseNotesThisSession)
        XCTAssertEqual(manager.lastViewedVersion, "2.0.0")
    }

    @MainActor
    func testOrchestratedReleaseNotes_PresentedOnUpgradeAndMarksViewedOnDismiss() {
        let orchestrator = UXFlowOrchestrator.shared
        orchestrator.resetForTesting()
        orchestrator.policy = UXPolicy.standard
        orchestrator.interPresentationDelay = 0.01
        ReleaseNotesManager.hasShownReleaseNotesThisSession = false

        let notes = [
            ReleaseNote(version: "2.0.0", notes: ["Major update"]),
            ReleaseNote(version: "1.0.0", notes: ["Initial release"])
        ]

        // Simulate existing user who previously viewed 1.0.0
        manager.seedLastViewedVersionForTesting("1.0.0")
        XCTAssertEqual(manager.lastViewedVersion, "1.0.0")

        var dismissCallbackFired = false
        var adExecuted = false
        var reviewExecuted = false

        let releaseNotesAction = UXAction.releaseNotes(
            releaseNotes: notes,
            isPaidUser: false,
            tierName: "Unlimited",
            currentVersion: "2.0.0",
            manager: manager,
            onDismiss: {
                dismissCallbackFired = true
            }
        )
        let reviewAction = UXAction.ratingPrompt {
            reviewExecuted = true
            return true
        }
        let adAction = UXAction.ad { completion in
            adExecuted = true
            completion(true)
        }

        // Trigger all three together: Release notes (600) must present and suppress review (250) & ad (100)
        orchestrator.requestActions([adAction, reviewAction, releaseNotesAction])

        XCTAssertNotNil(orchestrator.activeSheetItem)
        XCTAssertEqual(orchestrator.activeSheetItem?.id, .releaseNotes)
        XCTAssertEqual(orchestrator.currentActionId, .releaseNotes)
        XCTAssertTrue(ReleaseNotesManager.hasShownReleaseNotesThisSession)
        XCTAssertNotNil(orchestrator.activeSheetItem?.action.viewBuilder?())

        // Dismiss the release notes sheet
        orchestrator.dismissCurrentAction()
        XCTAssertNil(orchestrator.activeSheetItem)
        XCTAssertTrue(dismissCallbackFired)
        XCTAssertEqual(manager.lastViewedVersion, "2.0.0", "Dismissing release notes must record current version as viewed")

        let exp = expectation(description: "Wait for flow settling window")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            XCTAssertFalse(orchestrator.isBusy)
            XCTAssertFalse(reviewExecuted, "Review prompt must be suppressed by release notes mutual exclusion")
            XCTAssertFalse(adExecuted, "Ad must be suppressed by release notes mutual exclusion")
            exp.fulfill()
        }
        wait(for: [exp], timeout: 1.0)

        // Subsequent request in the same version/session must be rejected
        orchestrator.requestAction(releaseNotesAction)
        XCTAssertNil(orchestrator.activeSheetItem)
    }

    @MainActor
    func testOrchestratedReleaseNotes_SessionCapPreventsDuplicatePresentation() {
        let orchestrator = UXFlowOrchestrator.shared
        orchestrator.resetForTesting()
        orchestrator.policy = UXPolicy.standard
        orchestrator.interPresentationDelay = 0.01

        let notes = [
            ReleaseNote(version: "2.0.0", notes: ["Update 2"]),
            ReleaseNote(version: "3.0.0", notes: ["Update 3"])
        ]

        manager.seedLastViewedVersionForTesting("1.0.0")
        let action1 = UXAction.releaseNotes(
            releaseNotes: notes,
            currentVersion: "2.0.0",
            manager: manager
        )
        orchestrator.requestAction(action1)
        XCTAssertEqual(orchestrator.activeSheetItem?.id, .releaseNotes)
        orchestrator.dismissCurrentAction()

        let exp = expectation(description: "Settling window")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 1.0)

        // Even if version is changed again in the same session, sessionCap (1) blocks a second presentation
        let action2 = UXAction.releaseNotes(
            releaseNotes: notes,
            currentVersion: "3.0.0",
            manager: manager
        )
        orchestrator.requestAction(action2)
        XCTAssertNil(orchestrator.activeSheetItem, "Session cap of 1 must prevent a second release notes sheet in the same session")
    }

    @MainActor
    func testHasEvaluatedLaunchReleaseNotes_ShortCircuitsTabSwitchReevaluationsAndResetsOnDebugReset() {
        let orchestrator = UXFlowOrchestrator.shared
        orchestrator.resetForTesting()
        orchestrator.policy = UXPolicy() // No sessionCap so we test hasEvaluatedLaunchReleaseNotes directly

        let notes = [
            ReleaseNote(version: "2.0.0", notes: ["Update 2"])
        ]

        XCTAssertFalse(manager.hasEvaluatedLaunchReleaseNotes)

        // 1. First evaluation on fresh install sets hasEvaluatedLaunchReleaseNotes = true
        let action = UXAction.releaseNotes(
            releaseNotes: notes,
            currentVersion: "2.0.0",
            manager: manager
        )
        orchestrator.requestAction(action)
        XCTAssertTrue(manager.hasEvaluatedLaunchReleaseNotes, "First evaluation must set hasEvaluatedLaunchReleaseNotes to true")
        XCTAssertNil(orchestrator.activeSheetItem)

        // 2. Even if UserDefaults is mutated without resetting manager state, tab-switch re-appear is short-circuited
        userDefaults.set("1.0.0", forKey: "GraceAppsLibrary_LastViewedReleaseNotesVersion")
        orchestrator.requestAction(action)
        XCTAssertNil(orchestrator.activeSheetItem, "hasEvaluatedLaunchReleaseNotes must short-circuit subsequent tab-switch evaluations")

        // 3. Calling resetReleaseNotesState() resets hasEvaluatedLaunchReleaseNotes to false and clears session cap
        manager.resetReleaseNotesState()
        XCTAssertFalse(manager.hasEvaluatedLaunchReleaseNotes)
    }

    @MainActor
    func testResetReleaseNotesState_ClearsSessionCapSoReleaseNotesCanPresentAgain() {
        let orchestrator = UXFlowOrchestrator.shared
        orchestrator.resetForTesting()
        orchestrator.policy = UXPolicy.standard
        orchestrator.interPresentationDelay = 0.01

        let notes = [
            ReleaseNote(version: "2.0.0", notes: ["Update 2"])
        ]

        manager.seedLastViewedVersionForTesting("1.0.0")
        let action = UXAction.releaseNotes(
            releaseNotes: notes,
            currentVersion: "2.0.0",
            manager: manager
        )

        // 1st presentation reaches sessionCap (1/1)
        orchestrator.requestAction(action)
        XCTAssertEqual(orchestrator.activeSheetItem?.id, .releaseNotes)
        orchestrator.dismissCurrentAction()

        let exp = expectation(description: "Settling window")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 1.0)

        // Debug menu reset must clear sessionCap for .releaseNotes so re-testing in the same session works
        manager.resetReleaseNotesState()
        manager.seedLastViewedVersionForTesting("1.0.0")

        orchestrator.requestAction(action)
        XCTAssertEqual(orchestrator.activeSheetItem?.id, .releaseNotes, "Resetting release notes state must also reset orchestrator session count for .releaseNotes")
        orchestrator.dismissCurrentAction()
    }

    func testGALDocValidatorReleaseNotesLimit() throws {
        XCTAssertThrowsError(try GALDocValidator.validateReleaseNotes([])) { error in
            XCTAssertEqual(error as? GALDocValidationError, .emptyReleaseNotes)
        }

        let fiveNotes = (1...5).map { ReleaseNote(version: "1.\($0).0", notes: ["Note \($0)"]) }
        XCTAssertTrue(try GALDocValidator.validateReleaseNotes(fiveNotes))

        let sixNotes = (1...6).map { ReleaseNote(version: "1.\($0).0", notes: ["Note \($0)"]) }
        XCTAssertThrowsError(try GALDocValidator.validateReleaseNotes(sixNotes)) { error in
            XCTAssertEqual(error as? GALDocValidationError, .tooManyReleaseNotes(count: 6, maxCount: 5))
        }
    }
}
