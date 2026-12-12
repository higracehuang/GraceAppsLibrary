//
//  UXAction.swift
//  GraceAppsLibrary
//
//  Created by Grace Huang on 11/11/26.
//

import SwiftUI

/// Defines the visual or execution format of an action in the presentation pipeline.
public enum UXPresentationKind: Sendable {
    /// Native SwiftUI modal sheet
    case sheet
    /// Native SwiftUI full-screen modal cover
    case fullScreenCover
    /// System dialogs that require an unoccluded foreground window (e.g., StoreKit Review, Notification Permission)
    case systemDialog
    /// Custom asynchronous workflows (e.g., AdMob Interstitials, custom view controller presentations)
    case customAsync
}

/// Priority tier determining presentation order when multiple actions trigger simultaneously.
public struct UXActionPriority: Comparable, Sendable, Hashable {
    public let rawValue: Int
    
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }
    
    /// User explicitly requested an action (e.g. tapped "Go Pro" or "Settings Upgrade")
    public static let critical     = UXActionPriority(rawValue: 1000)
    /// Peak milestone / celebration / completion results sheet
    public static let milestone    = UXActionPriority(rawValue: 750)
    /// App update release notes / "What's New" sheet
    public static let releaseNotes = UXActionPriority(rawValue: 600)
    /// Commercial conversion / upsell paywall
    public static let paywall      = UXActionPriority(rawValue: 500)
    /// StoreKit App Store rating / review prompt
    public static let review       = UXActionPriority(rawValue: 250)
    /// Monetization interstitial ad
    public static let ad           = UXActionPriority(rawValue: 100)

    public static func < (lhs: UXActionPriority, rhs: UXActionPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// The result returned by an action upon completion.
public enum UXActionOutcome: Sendable, Equatable {
    case completed
    case dismissed
    case cancelled
    case skipped
}

/// An action-agnostic presentation unit managed by UXFlowOrchestrator.
public struct UXAction: Identifiable {
    public let id: UXActionID
    public let priority: UXActionPriority
    public let kind: UXPresentationKind
    public let tags: Set<UXTag>
    
    let viewBuilder: (() -> AnyView)?
    let executionBlock: (@MainActor (_ completion: @escaping (UXActionOutcome) -> Void) -> Void)?
    internal var precondition: (() -> Bool)? = nil
    internal var onRequest: (@MainActor () -> Void)? = nil
    internal var onPresent: (@MainActor () -> Void)? = nil
    internal var onDismiss: (@MainActor () -> Void)? = nil
    
    /// Initializer for visual SwiftUI views (.sheet / .fullScreenCover)
    public init(
        id: UXActionID,
        priority: UXActionPriority = .milestone,
        kind: UXPresentationKind = .sheet,
        tags: Set<UXTag> = [],
        precondition: (() -> Bool)? = nil,
        @ViewBuilder content: @escaping () -> some View
    ) {
        self.id = id
        self.priority = priority
        self.kind = kind
        self.tags = tags
        self.precondition = precondition
        self.viewBuilder = { AnyView(content()) }
        self.executionBlock = nil
    }

    /// Backward-compatible initializer for visual SwiftUI views with String id
    public init(
        id: String,
        priority: UXActionPriority = .milestone,
        kind: UXPresentationKind = .sheet,
        tags: Set<UXTag> = [],
        precondition: (() -> Bool)? = nil,
        @ViewBuilder content: @escaping () -> some View
    ) {
        self.init(id: UXActionID(id), priority: priority, kind: kind, tags: tags, precondition: precondition, content: content)
    }

    /// Backward-compatible initializer for visual SwiftUI views with Set<String> tags
    public init(
        id: String,
        priority: UXActionPriority = .milestone,
        kind: UXPresentationKind = .sheet,
        tags: Set<String>,
        precondition: (() -> Bool)? = nil,
        @ViewBuilder content: @escaping () -> some View
    ) {
        self.id = UXActionID(id)
        self.priority = priority
        self.kind = kind
        self.tags = Set(tags.map { UXTag($0) })
        self.precondition = precondition
        self.viewBuilder = { AnyView(content()) }
        self.executionBlock = nil
    }
    
    /// Initializer for system prompts (.systemDialog) and custom vendor actions (.customAsync)
    public init(
        id: UXActionID,
        priority: UXActionPriority,
        kind: UXPresentationKind,
        tags: Set<UXTag> = [],
        execute: @escaping @MainActor (_ completion: @escaping (UXActionOutcome) -> Void) -> Void
    ) {
        self.id = id
        self.priority = priority
        self.kind = kind
        self.tags = tags
        self.viewBuilder = nil
        self.executionBlock = execute
    }

    /// Backward-compatible initializer for system prompts and custom vendor actions with String id
    public init(
        id: String,
        priority: UXActionPriority,
        kind: UXPresentationKind,
        tags: Set<UXTag> = [],
        execute: @escaping @MainActor (_ completion: @escaping (UXActionOutcome) -> Void) -> Void
    ) {
        self.init(id: UXActionID(id), priority: priority, kind: kind, tags: tags, execute: execute)
    }

    /// Backward-compatible initializer for system prompts and custom vendor actions with Set<String> tags
    public init(
        id: String,
        priority: UXActionPriority,
        kind: UXPresentationKind,
        tags: Set<String>,
        execute: @escaping @MainActor (_ completion: @escaping (UXActionOutcome) -> Void) -> Void
    ) {
        self.id = UXActionID(id)
        self.priority = priority
        self.kind = kind
        self.tags = Set(tags.map { UXTag($0) })
        self.viewBuilder = nil
        self.executionBlock = execute
    }

    /// Executes the action's execution block directly, returning its outcome via completion.
    @MainActor
    public func execute(completion: @escaping (UXActionOutcome) -> Void) {
        if let executionBlock = executionBlock {
            executionBlock(completion)
        } else {
            completion(.completed)
        }
    }
}

private final class MilestoneRecorder {
    let name: String
    private var hasRecorded = false

    init(name: String) {
        self.name = name
    }

    @MainActor
    func recordOnce() {
        guard !hasRecorded else { return }
        hasRecorded = true
        ReviewPromptManager.shared.recordMilestoneEvent(name)
    }
}

/// Identifiable wrapper for binding an active UXAction to SwiftUI presentation modifiers.
public struct UXActionItem: Identifiable {
    public var id: UXActionID { action.id }
    public let action: UXAction
    
    internal init(action: UXAction) {
        self.action = action
    }
}

// MARK: - Standard Action Factories

extension UXAction {
    /// Creates a standard milestone or celebration results sheet action with priority `.milestone` (750).
    @MainActor
    public static func milestone(
        id: UXActionID = .milestoneSheet,
        tags: Set<UXTag> = [.celebration],
        @ViewBuilder content: @escaping () -> some View
    ) -> UXAction {
        UXAction(
            id: id,
            priority: .milestone,
            kind: .sheet,
            tags: tags,
            content: content
        )
    }

    /// Creates a standard version release notes ("What's New") sheet action with priority `.releaseNotes` (600).
    ///
    /// Automatically evaluates eligibility via `ReleaseNotesManager` (suppressing on fresh install by default),
    /// marks `ReleaseNotesManager.hasShownReleaseNotesThisSession = true` upon presentation,
    /// and records the version as viewed upon dismissal.
    ///
    /// - Parameters:
    ///   - id: Action identifier (default: `.releaseNotes`).
    ///   - releaseNotes: The list of available release notes.
    ///   - isPaidUser: Whether the user is on a paid tier.
    ///   - tierName: The display name of the premium tier (default: `"Premium"`).
    ///   - suppressOnFirstInstall: Whether to suppress release notes on fresh installs (default: `true`).
    ///   - currentVersion: Optional explicit app version override (defaults to `manager.currentVersion`).
    ///   - manager: The `ReleaseNotesManager` instance (default: `.shared`).
    ///   - tags: Action tags (default: `[.releaseNotes]`).
    ///   - paywallAction: Optional closure invoked when the user taps the paywall upgrade CTA inside release notes.
    ///   - onDismiss: Optional closure invoked after the release notes sheet is dismissed.
    /// - Note: Internal to GraceAppsLibrary. Client apps should call `ReleaseNotesManager.shared.configure(releaseNotes:...)` at launch and mount `.scopedUXFlow()`.
    @MainActor
    internal static func releaseNotes(
        id: UXActionID = .releaseNotes,
        releaseNotes: [ReleaseNote],
        isPaidUser: Bool = false,
        tierName: LocalizedStringKey = "Premium",
        suppressOnFirstInstall: Bool = true,
        currentVersion: String? = nil,
        manager: ReleaseNotesManager = .shared,
        tags: Set<UXTag> = [.releaseNotes],
        paywallAction: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> UXAction {
        var action = UXAction(
            id: id,
            priority: .releaseNotes,
            kind: .sheet,
            tags: tags
        ) {
            ReleaseNotesView(
                releaseNotes: releaseNotes,
                isPaidUser: isPaidUser,
                tierName: tierName,
                paywallAction: paywallAction.map { upgradeAction in
                    {
                        UXFlowOrchestrator.shared.cancelFlowAndDismiss(onSettled: upgradeAction)
                    }
                },
                onDismiss: {
                    UXFlowOrchestrator.shared.dismissCurrentAction()
                }
            )
        }
        action.precondition = {
            guard !manager.hasEvaluatedLaunchReleaseNotes else {
                return false
            }
            manager.hasEvaluatedLaunchReleaseNotes = true
            let targetVersion = currentVersion ?? manager.currentVersion
            return manager.shouldShowReleaseNotes(
                currentVersion: targetVersion,
                releaseNotes: releaseNotes,
                suppressOnFirstInstall: suppressOnFirstInstall
            )
        }
        action.onPresent = {
            ReleaseNotesManager.hasShownReleaseNotesThisSession = true
        }
        action.onDismiss = {
            let targetVersion = currentVersion ?? manager.currentVersion
            manager.markAsViewed(version: targetVersion)
            onDismiss?()
        }
        return action
    }

    /// Creates a standard StoreKit native review prompt action with priority `.review` (250).
    ///
    /// - Parameters:
    ///   - id: Action identifier (default: `.ratingPrompt`).
    ///   - milestone: Optional milestone event name to record (e.g. `"coins_awarded"`, `"reward_redeemed"`).
    ///   - tags: Action tags (default: `[.review]`).
    ///   - onPrompt: Optional closure invoked to execute review prompt evaluation. If nil, invokes `ReviewPromptManager.shared.requestReviewIfEligible()`.
    @MainActor
    public static func ratingPrompt(
        id: UXActionID = .ratingPrompt,
        milestone: String? = nil,
        tags: Set<UXTag> = [.review],
        onPrompt: (@MainActor () -> Bool)? = nil
    ) -> UXAction {
        let milestoneState = milestone.map { MilestoneRecorder(name: $0) }
        var action = UXAction(
            id: id,
            priority: .review,
            kind: .customAsync,
            tags: tags
        ) { completion in
            milestoneState?.recordOnce()
            if let milestone, !ReviewPromptManager.shared.isRegisteredMilestone(milestone) {
                completion(.skipped)
                return
            }
            if let onPrompt = onPrompt {
                let approved = onPrompt()
                completion(approved ? .completed : .skipped)
            } else {
                let prompted = ReviewPromptManager.shared.requestReviewIfEligible()
                completion(prompted ? .completed : .skipped)
            }
        }
        if let milestoneState {
            action.onRequest = {
                milestoneState.recordOnce()
            }
        }
        return action
    }

    /// Type-safe overload for `UXAction.ratingPrompt` using a `RawRepresentable` milestone enum.
    @MainActor
    public static func ratingPrompt<T: RawRepresentable>(
        id: UXActionID = .ratingPrompt,
        milestone: T,
        tags: Set<UXTag> = [.review],
        onPrompt: (@MainActor () -> Bool)? = nil
    ) -> UXAction where T.RawValue == String {
        ratingPrompt(id: id, milestone: milestone.rawValue, tags: tags, onPrompt: onPrompt)
    }

    /// Convenience static property for standard rating prompt without parameters.
    @MainActor
    public static var ratingPrompt: UXAction {
        ratingPrompt()
    }

    /// Creates a standard interstitial ad action with priority `.ad` (100).
    ///
    /// - Parameters:
    ///   - id: Action identifier (default: `.interstitialAd`).
    ///   - tags: Action tags (default: `[.ad]`).
    ///   - present: Async closure to trigger the vendor ad presentation. Invokes `completion(true)` if presented, or `completion(false)` if skipped/throttled.
    @MainActor
    public static func ad(
        id: UXActionID = .interstitialAd,
        tags: Set<UXTag> = [.ad],
        onPreload: (@MainActor () -> Void)? = nil,
        present: @MainActor @escaping (@MainActor @escaping (_ wasPresented: Bool) -> Void) -> Void
    ) -> UXAction {
        var action = UXAction(
            id: id,
            priority: .ad,
            kind: .customAsync,
            tags: tags
        ) { completion in
            present { wasPresented in
                completion(wasPresented ? .completed : .skipped)
            }
        }
        action.onRequest = onPreload
        return action
    }

    /// Convenience overload supporting `actionId:` label.
    @MainActor
    public static func ad(
        actionId: UXActionID,
        tags: Set<UXTag> = [.ad],
        onPreload: (@MainActor () -> Void)? = nil,
        present: @MainActor @escaping (@MainActor @escaping (_ wasPresented: Bool) -> Void) -> Void
    ) -> UXAction {
        ad(id: actionId, tags: tags, onPreload: onPreload, present: present)
    }
}
