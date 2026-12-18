//
//  UXFlowOrchestrator.swift
//  GraceAppsLibrary
//
//  Created by Grace Huang on 11/11/26.
//

import SwiftUI
import Combine

/// Action-agnostic presentation orchestrator that sequences sheets, covers, alerts, and ads.
/// Enforces single-slot presentation and inter-presentation settling delays to eliminate modal collisions and cancellations.
@MainActor
public final class UXFlowOrchestrator: ObservableObject {
    public static let shared = UXFlowOrchestrator()
    
    // MARK: - Published State
    
    /// The active sheet item bound to SwiftUI's `.sheet(item:)` modifier.
    @Published public private(set) var activeSheetItem: UXActionItem?
    
    /// The active fullScreenCover item bound to SwiftUI's `.fullScreenCover(item:)` modifier.
    @Published public private(set) var activeCoverItem: UXActionItem?
    
    /// Indicates whether a modal is currently presenting or transitioning.
    @Published public private(set) var isBusy: Bool = false
    
    /// The identifier of the action currently active on screen.
    @Published public private(set) var currentActionId: UXActionID?
    
    /// Indicates whether a view modifier host (`scopedUXFlow`) is actively mounted.
    @Published public internal(set) var isHostMounted: Bool = false

    /// Identifier of the topmost mounted `.scopedUXFlow()` host so background hosts behind covers do not collide.
    @Published public internal(set) var activeHostId: UUID?
    
    // MARK: - Configuration
    
    /// Declarative policy rules governing priorities, cooldowns, and exclusions.
    public var policy: UXPolicy = .standard
    
    /// Delay between consecutive presentations allowing UIKit dismiss animations to complete (default: 0.45s).
    public var interPresentationDelay: TimeInterval = 0.45 {
        didSet {
            if interPresentationDelay < 0.01 {
                interPresentationDelay = 0.01
            }
        }
    }
    
    // MARK: - Internal State
    
    private var actionQueue: [UXAction] = []
    private var sessionActionCounts: [UXActionID: Int] = [:]
    private var lastPresentedTimes: [UXTag: Date] = [:]
    private var executedTagsThisFlow: Set<UXTag> = []
    private var flowCompletionCallback: (() -> Void)?
    private var settlingWorkItem: DispatchWorkItem?
    private var activeHostStack: [UUID] = []
    
    internal init() {}
    
    // MARK: - Flow Execution
    
    /// Evaluates candidate actions, sorts them by priority, and begins serial execution.
    /// - Parameters:
    ///   - actions: Array of candidate actions eligible at this trigger point.
    ///   - onFlowComplete: Optional callback executed when all actions in this flow have finished.
    public func triggerFlow(actions: [UXAction], onFlowComplete: (() -> Void)? = nil) {
        #if DEBUG
        if !isHostMounted && actions.contains(where: { $0.kind == .sheet || $0.kind == .fullScreenCover }) {
            GraceLogger.orchestrator("⚠️ Warning: Triggered modal actions without an active host. Ensure .scopedUXFlow() or .withUXFlowOrchestrator() is attached to your view hierarchy.", level: .warning)
        }
        #endif
        
        GraceLogger.orchestrator("Triggering flow with \(actions.count) candidate actions: \(actions.map { $0.id })", level: .info)

        // If the pipeline is idle, reset flow-scoped executed tags from previous completed flows
        if !isBusy && actionQueue.isEmpty {
            executedTagsThisFlow.removeAll()
        }

        // Record pre-eligibility side effects (e.g. rating milestones) once per unique action ID
        // so milestones achieved while prompts are suppressed (release notes, cooldown) are preserved.
        var seenRequestIDs = Set<UXActionID>()
        for action in actions where seenRequestIDs.insert(action.id).inserted {
            action.onRequest?()
        }

        var seenIDs = Set<UXActionID>()
        let eligible = actions
            .filter { evaluateEligibility(for: $0) }
            .sorted(by: { $0.priority > $1.priority })
            .filter { seenIDs.insert($0.id).inserted }
        
        guard !eligible.isEmpty else {
            GraceLogger.orchestrator("No candidate actions passed policy eligibility check.", level: .info)
            if !isBusy && actionQueue.isEmpty {
                let callback = flowCompletionCallback
                self.flowCompletionCallback = nil
                callback?()
                onFlowComplete?()
            } else {
                onFlowComplete?()
            }
            return
        }

        if let onFlowComplete = onFlowComplete {
            if let existingCallback = self.flowCompletionCallback {
                self.flowCompletionCallback = {
                    existingCallback()
                    onFlowComplete()
                }
            } else {
                self.flowCompletionCallback = onFlowComplete
            }
        }
        
        GraceLogger.orchestrator("Enqueued \(eligible.count) approved actions in priority order: \(eligible.map { "\($0.id)(\($0.priority.rawValue))" })", level: .success)
        let incomingIDs = Set(eligible.map { $0.id })
        actionQueue.removeAll(where: { incomingIDs.contains($0.id) })
        actionQueue.append(contentsOf: eligible)
        actionQueue.sort(by: { $0.priority > $1.priority })
        processNextInQueue()
    }
    
    /// Convenience alias for triggerFlow.
    public func requestActions(_ actions: [UXAction], onFlowComplete: (() -> Void)? = nil) {
        triggerFlow(actions: actions, onFlowComplete: onFlowComplete)
    }
    
    /// Convenience method to request a single action.
    public func requestAction(_ action: UXAction, onFlowComplete: (() -> Void)? = nil) {
        triggerFlow(actions: [action], onFlowComplete: onFlowComplete)
    }
    
    /// Programmatically dismisses the active visual modal (sheet or cover) and transitions to the next queued action.
    /// - Parameter onSettled: Optional callback invoked once the modal's dismissal settling window completes.
    public func dismissCurrentAction(onSettled: (() -> Void)? = nil) {
        if let sheet = activeSheetItem {
            onModalDismissed(actionId: sheet.id, onSettled: onSettled)
        } else if let cover = activeCoverItem {
            onModalDismissed(actionId: cover.id, onSettled: onSettled)
        } else {
            onSettled?()
        }
    }
    
    /// Atomically cancels all pending actions in the current flow and dismisses the currently active modal.
    /// Use this when the user chooses an action that terminates the sequence (e.g. "Practice Again", "Review Mistakes", or "Upgrade").
    /// - Parameter onSettled: Optional callback invoked once the active modal's dismissal settling window completes.
    public func cancelFlowAndDismiss(onSettled: (() -> Void)? = nil) {
        actionQueue.removeAll()
        executedTagsThisFlow.removeAll()
        flowCompletionCallback = nil
        dismissCurrentAction(onSettled: onSettled)
    }
    
    /// Cancels any remaining queued actions in this flow without dismissing the currently active modal.
    public func cancelRemainingActions() {
        actionQueue.removeAll()
        executedTagsThisFlow.removeAll()
        flowCompletionCallback = nil
    }
    
    /// Processes the next item in the prioritized queue.
    private func processNextInQueue() {
        guard !isBusy else {
            GraceLogger.orchestrator("Pipeline busy (action: '\(currentActionId ?? "none")'). Next action will wait in queue.", level: .info)
            return
        }
        
        guard !actionQueue.isEmpty else {
            isBusy = false
            currentActionId = nil
            executedTagsThisFlow.removeAll()
            GraceLogger.orchestrator("Presentation queue completed. Pipeline idle.", level: .info)
            let callback = flowCompletionCallback
            flowCompletionCallback = nil
            callback?()
            return
        }
        
        let nextAction = actionQueue.removeFirst()
        
        // Check mutual exclusion against tags already displayed in this flow
        guard evaluateFlowMutualExclusion(for: nextAction) else {
            GraceLogger.orchestrator("Action '\(nextAction.id)' dropped due to flow mutual exclusion with executed tags: \(executedTagsThisFlow)", level: .warning)
            processNextInQueue()
            return
        }
        
        isBusy = true
        currentActionId = nextAction.id

        switch nextAction.kind {
        case .sheet:
            recordActionExecution(nextAction)
            nextAction.onPresent?()
            GraceLogger.orchestrator("Presenting '\(nextAction.id)' (kind: \(nextAction.kind), priority: \(nextAction.priority.rawValue))...", level: .success)
            activeSheetItem = UXActionItem(action: nextAction)
            
        case .fullScreenCover:
            recordActionExecution(nextAction)
            nextAction.onPresent?()
            GraceLogger.orchestrator("Presenting '\(nextAction.id)' (kind: \(nextAction.kind), priority: \(nextAction.priority.rawValue))...", level: .success)
            activeCoverItem = UXActionItem(action: nextAction)
            
        case .systemDialog, .customAsync:
            GraceLogger.orchestrator("Presenting '\(nextAction.id)' (kind: \(nextAction.kind), priority: \(nextAction.priority.rawValue))...", level: .success)
            nextAction.executionBlock? { [weak self] outcome in
                guard let self = self else { return }
                GraceLogger.orchestrator("Custom/System action '\(nextAction.id)' completed with outcome: \(outcome)", level: .info)
                if outcome == .completed {
                    self.recordActionExecution(nextAction)
                }
                self.completeAction(nextAction, outcome: outcome)
            }
        }
    }
    
    /// Handles dismissal of visual sheets and full-screen covers.
    /// Intercepted by `UXFlowViewModifier` to guarantee clean transitions.
    internal func onModalDismissed(actionId: UXActionID, onSettled: (() -> Void)? = nil) {
        guard let current = (activeSheetItem?.action ?? activeCoverItem?.action), current.id == actionId else {
            GraceLogger.orchestrator("Received onModalDismissed for '\(actionId)' but active item was different.", level: .warning)
            onSettled?()
            return
        }
        
        activeSheetItem = nil
        activeCoverItem = nil
        current.onDismiss?()
        GraceLogger.orchestrator("Visual modal '\(actionId)' dismissed. Entering \(interPresentationDelay)s settling window...", level: .info)
        completeAction(current, outcome: .completed, onSettled: onSettled)
    }

    /// Backward-compatible overload for string action IDs.
    internal func onModalDismissed(actionId: String) {
        onModalDismissed(actionId: UXActionID(actionId))
    }
    
    private func completeAction(_ action: UXAction, outcome: UXActionOutcome = .completed, onSettled: (() -> Void)? = nil) {
        settlingWorkItem?.cancel()
        // Enforce settling window so the UIKit transition completes cleanly before next modal mounts
        let delay = (outcome == .skipped) ? 0.0 : interPresentationDelay
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.settlingWorkItem = nil
            self.isBusy = false
            self.currentActionId = nil
            onSettled?()
            self.processNextInQueue()
        }
        settlingWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }
    
    /// Resets tags executed in the current flow. Call when starting a new activity or screen.
    public func resetFlowState() {
        if isBusy {
            GraceLogger.orchestrator("⚠️ Warning: resetFlowState() called while a presentation is active. Automatically invoking cancelFlowAndDismiss().", level: .warning)
            cancelFlowAndDismiss()
            return
        }
        executedTagsThisFlow.removeAll()
        actionQueue.removeAll()
        flowCompletionCallback = nil
        GraceLogger.orchestrator("Flow state reset.", level: .info)
    }
    
    // MARK: - Policy Filtering
    
    private func evaluateEligibility(for action: UXAction) -> Bool {
        // 0. Active duplicate check
        if currentActionId == action.id {
            GraceLogger.orchestrator("Action '\(action.id)' rejected: Already active on screen.", level: .info)
            return false
        }

        // 1. App-level precondition
        if let precondition = policy.preconditions[action.id], !precondition() {
            GraceLogger.orchestrator("Action '\(action.id)' rejected: Precondition returned false.", level: .info)
            return false
        }
        
        // 2. Session cap
        if let cap = policy.sessionCaps[action.id] {
            let count = sessionActionCounts[action.id] ?? 0
            if count >= cap {
                GraceLogger.orchestrator("Action '\(action.id)' rejected: Session cap reached (\(count)/\(cap)).", level: .info)
                return false
            }
        }
        
        // 3. Tag cooldowns
        for tag in action.tags {
            if let cooldown = policy.tagCooldowns[tag],
               let lastTime = lastPresentedTimes[tag] {
                let elapsed = Date().timeIntervalSince(lastTime)
                if elapsed < cooldown {
                    GraceLogger.orchestrator("Action '\(action.id)' rejected: Tag '\(tag)' cooldown active (\(Int(elapsed))s < \(Int(cooldown))s).", level: .info)
                    return false
                }
            }
        }
        
        // 4. Intrinsic action precondition (e.g., ReleaseNotesManager eligibility)
        if let actionPrecondition = action.precondition, !actionPrecondition() {
            GraceLogger.orchestrator("Action '\(action.id)' rejected: Intrinsic precondition returned false.", level: .info)
            return false
        }
        
        return true
    }
    
    private func evaluateFlowMutualExclusion(for action: UXAction) -> Bool {
        for executedTag in executedTagsThisFlow {
            if let excluded = policy.mutualExclusions[executedTag], !action.tags.isDisjoint(with: excluded) {
                return false
            }
        }
        return true
    }
    
    private func recordActionExecution(_ action: UXAction) {
        sessionActionCounts[action.id, default: 0] += 1
        let now = Date()
        for tag in action.tags {
            lastPresentedTimes[tag] = now
            executedTagsThisFlow.insert(tag)
        }
    }
    
    // MARK: - Testing & Debug Helpers
    
    /// Resets the session execution counter for a specific action ID (used when resetting state from debug tools).
    public func resetSessionCount(for actionId: UXActionID) {
        sessionActionCounts.removeValue(forKey: actionId)
    }
    
    internal func mountHost(_ hostId: UUID) {
        activeHostStack.removeAll(where: { $0 == hostId })
        activeHostStack.append(hostId)
        activeHostId = hostId
        isHostMounted = true
    }

    internal func unmountHost(_ hostId: UUID) {
        activeHostStack.removeAll(where: { $0 == hostId })
        activeHostId = activeHostStack.last
        isHostMounted = !activeHostStack.isEmpty
    }

    public func resetForTesting() {
        settlingWorkItem?.cancel()
        settlingWorkItem = nil
        activeSheetItem = nil
        activeCoverItem = nil
        isBusy = false
        currentActionId = nil
        activeHostStack.removeAll()
        activeHostId = nil
        isHostMounted = false
        actionQueue.removeAll()
        sessionActionCounts.removeAll()
        lastPresentedTimes.removeAll()
        executedTagsThisFlow.removeAll()
        flowCompletionCallback = nil
        policy = UXPolicy()
        interPresentationDelay = 0.35
    }
}

// MARK: - Completion Flow Orchestration

extension UXFlowOrchestrator {
    /// Requests actions after a settling delay (e.g. celebration toast/confetti),
    /// immediately invoking any `onRequest` preload hooks (such as `.adPoint` JIT preloading) before waiting.
    public func requestActions(
        _ actions: [UXAction],
        after delay: TimeInterval,
        onFlowComplete: (() -> Void)? = nil
    ) {
        var seenRequestIDs = Set<UXActionID>()
        for action in actions where seenRequestIDs.insert(action.id).inserted {
            action.onRequest?()
        }
        let delayedActions = actions.map { action -> UXAction in
            var copy = action
            copy.onRequest = nil
            return copy
        }
        let clampedDelay = max(0.0, delay)
        DispatchQueue.main.asyncAfter(deadline: .now() + clampedDelay) { [weak self] in
            self?.triggerFlow(actions: delayedActions, onFlowComplete: onFlowComplete)
        }
    }

    /// Requests a structured activity completion flow combining celebration/milestone,
    /// review prompt, and ad actions in accordance with priority policy.
    public func requestCompletionFlow(
        milestoneSheet: UXAction,
        reviewAction: UXAction? = nil,
        adAction: UXAction? = nil,
        onFlowComplete: (() -> Void)? = nil
    ) {
        var actions: [UXAction] = [milestoneSheet]
        let reviewEligible = reviewAction.map { evaluateEligibility(for: $0) } ?? false
        if let reviewAction = reviewAction {
            actions.append(reviewAction)
        }
        if var adAction = adAction {
            if reviewEligible {
                adAction.onRequest = nil
            }
            actions.append(adAction)
        }
        requestActions(actions, onFlowComplete: onFlowComplete)
    }
}
