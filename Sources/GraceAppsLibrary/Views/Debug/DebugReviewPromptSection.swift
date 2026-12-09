import SwiftUI

/// A reusable debug section for testing, diagnosing, and resetting ReviewPromptManager states.
public struct DebugReviewPromptSection: View {
    @ObservedObject private var reviewManager = ReviewPromptManager.shared
    @State private var alertMessage: String?
    @State private var showingAlert = false
    @State private var isMilestoneHistoryExpanded = true
    @State private var isTriggersExpanded = true
    @State private var refreshNonce = 0
    
    public init() {}
    
    @ViewBuilder
    public var body: some View {
        #if DEBUG
        let _ = (reviewManager.stateRevision, refreshNonce)
        Section(
            header: Text("App Reviews & Prompts"),
            footer: Text("Direct StoreKit is recommended for production. Quota protection requires \(ReviewPromptManager.shared.config.minDaysBetweenPrompts) days between prompts.")
        ) {
            // MARK: - Diagnostics
            HStack {
                Text("Configured Style")
                Spacer()
                Text(ReviewPromptManager.shared.config.style == .directNative ? "Direct Native" : "Intermediate Alert")
                    .foregroundColor(.secondary)
            }

            HStack {
                Text("Prompted This Version")
                Spacer()
                Text(ReviewPromptManager.shared.hasPromptedForCurrentVersion ? "Yes" : "No")
                    .foregroundColor(ReviewPromptManager.shared.hasPromptedForCurrentVersion ? .orange : .green)
            }

            HStack {
                Text("Cooldown Passed (\(ReviewPromptManager.shared.config.minDaysBetweenPrompts)d)")
                Spacer()
                Text(ReviewPromptManager.shared.hasPassedCooldown() ? "Yes" : "No")
                    .foregroundColor(ReviewPromptManager.shared.hasPassedCooldown() ? .green : .orange)
            }

            let activeDays = ReviewPromptManager.shared.activeDaysCount
            let minActiveDays = ReviewPromptManager.shared.config.minActiveDays
            HStack {
                Text("Active Days")
                Spacer()
                Text("\(activeDays) / \(minActiveDays)")
                    .foregroundColor(activeDays >= minActiveDays ? .green : .secondary)
            }

            let milestones = ReviewPromptManager.shared.milestoneCount
            let minMilestones = ReviewPromptManager.shared.config.minMilestoneEvents
            HStack {
                Text("Milestones")
                Spacer()
                Text("\(milestones) / \(minMilestones)")
                    .foregroundColor(milestones >= minMilestones ? .green : .secondary)
            }

            let thresholdMet = ReviewPromptManager.shared.hasMetValueThreshold()
            HStack {
                Text("Value Threshold Met")
                Spacer()
                Text(thresholdMet ? "Yes" : "No")
                    .foregroundColor(thresholdMet ? .green : .orange)
            }

            HStack {
                Text("Last Milestone")
                Spacer()
                if let name = ReviewPromptManager.shared.lastMilestoneName {
                    if let date = ReviewPromptManager.shared.lastMilestoneDate {
                        Text("\(name) (\(date.formatted(date: .omitted, time: .shortened)))")
                            .foregroundColor(.secondary)
                    } else {
                        Text(name)
                            .foregroundColor(.secondary)
                    }
                } else {
                    Text("None")
                        .foregroundColor(.secondary)
                }
            }

            let rawHistory = ReviewPromptManager.shared.milestoneHistory
            let historyCounts = Dictionary(rawHistory.map { ($0.name, 1) }, uniquingKeysWith: +)
            let configuredTriggers = ReviewPromptManager.shared.config.milestoneTriggers
            let extraTriggers = rawHistory.map(\.name).filter { !configuredTriggers.contains($0) }
            var seenTrigger = Set<String>()
            let allTriggers = (configuredTriggers + extraTriggers).filter { seenTrigger.insert($0).inserted }

            if allTriggers.isEmpty {
                HStack {
                    Text("Review Triggers")
                    Spacer()
                    Text("None configured")
                        .foregroundColor(.secondary)
                }
            } else {
                DisclosureGroup(
                    "Review Triggers (\(allTriggers.count))",
                    isExpanded: $isTriggersExpanded
                ) {
                    ForEach(allTriggers, id: \.self) { trigger in
                        let hitCount = historyCounts[trigger] ?? 0
                        let isUnregistered = !configuredTriggers.isEmpty &&
                            !configuredTriggers.contains(trigger) &&
                            trigger != "debug_simulation"
                        HStack {
                            Text(trigger)
                                .font(.caption)
                                .foregroundColor(.primary)
                            Spacer()
                            if isUnregistered {
                                Label("Unregistered ×\(hitCount)", systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption2)
                                    .foregroundColor(.orange)
                            } else if hitCount > 0 {
                                Label("×\(hitCount)", systemImage: "checkmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundColor(.green)
                            } else {
                                Text("Pending")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }

            let history = Array(rawHistory.reversed().enumerated())
            if history.isEmpty {
                HStack {
                    Text("Recorded Milestones")
                    Spacer()
                    Text("None")
                        .foregroundColor(.secondary)
                }
            } else {
                DisclosureGroup(
                    "Recorded Milestones (\(history.count))",
                    isExpanded: $isMilestoneHistoryExpanded
                ) {
                    ForEach(history, id: \.offset) { _, record in
                        HStack {
                            Text(record.name)
                                .font(.caption)
                                .foregroundColor(.primary)
                            Spacer()
                            Text(record.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }

            // MARK: - Actions
            Button {
                let shown = ReviewPromptManager.shared.requestReviewIfEligible()
                alertMessage = shown
                    ? "Review prompt was eligible and triggered!"
                    : "Review prompt suppressed: conditions not met (check cooldown or version status)."
                showingAlert = true
            } label: {
                Label("Evaluate & Trigger If Eligible", systemImage: "sparkles")
            }

            Button {
                ReviewPromptManager.shared.recordMilestoneEvent("debug_simulation")
                alertMessage = "Recorded milestone event (total: \(ReviewPromptManager.shared.milestoneCount))."
                showingAlert = true
            } label: {
                Label("Simulate Milestone Event (+1)", systemImage: "flag.checkered")
            }

            Button {
                ReviewPromptManager.shared.requestDirectNativeReview()
            } label: {
                Label("Force Native StoreKit Prompt", systemImage: "star.bubble")
            }

            Button {
                ReviewPromptManager.shared.debugPresentReviewPrompt()
            } label: {
                Label("Trigger GAL 2-Step Review Prompt", systemImage: "heart.text.square")
            }

            Button {
                ReviewPromptManager.debugResetReviewState()
                alertMessage = "Review prompt counter, active days, and version history have been reset."
                showingAlert = true
            } label: {
                Label("Reset Review State & Cooldown", systemImage: "star.slash")
            }
        }
        .onAppear {
            refreshNonce &+= 1
        }
        .alert(isPresented: $showingAlert) {
            Alert(
                title: Text("Debug"),
                message: Text(alertMessage ?? ""),
                dismissButton: .default(Text("OK"))
            )
        }
        #else
        EmptyView()
        #endif
    }
}
