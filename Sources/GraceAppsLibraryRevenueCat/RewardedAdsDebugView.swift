import SwiftUI
import GraceAppsLibrary

/// Descriptor for a single rewarded placement displayed in `RewardedAdsDebugView`.
public struct RewardedPlacementItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let unitID: String?
    public let passDuration: TimeInterval

    public init(
        id: String,
        title: String,
        unitID: String? = nil,
        passDuration: TimeInterval = TimedPassStore.defaultPassDuration
    ) {
        self.id = id
        self.title = title
        self.unitID = unitID
        self.passDuration = passDuration
    }

    public init<T: RawRepresentable>(
        _ trigger: T,
        title: String? = nil,
        unitID: String? = nil,
        passDuration: TimeInterval = TimedPassStore.defaultPassDuration
    ) where T.RawValue == String {
        self.init(
            id: trigger.rawValue,
            title: title ?? trigger.rawValue,
            unitID: unitID,
            passDuration: passDuration
        )
    }
}

/// Reusable developer screen for inspecting timed passes, cached ad readiness,
/// and per-placement demand telemetry across Grace Apps.
public struct RewardedAdsDebugView: View {
    @ObservedObject private var purchaseCoordinator: UniversalPurchaseCoordinator = .shared

    public let placements: [RewardedPlacementItem]
    public let isAdReady: (String) -> Bool
    public let onPreloadAll: (() -> Void)?

    public init(
        placements: [RewardedPlacementItem],
        isAdReady: @escaping (String) -> Bool,
        onPreloadAll: (() -> Void)? = nil
    ) {
        self.placements = placements
        self.isAdReady = isAdReady
        self.onPreloadAll = onPreloadAll
    }

    public var body: some View {
        Form {
            Section(header: Text(verbatim: "Placements & Timed Passes")) {
                ForEach(placements) { placement in
                    placementRow(for: placement)
                }
            }

            Section(header: Text(verbatim: "Bulk Actions")) {
                if let onPreloadAll {
                    Button {
                        onPreloadAll()
                    } label: {
                        Label("Preload Missing Rewarded Ads", systemImage: "arrow.down.circle")
                    }
                }

                Button {
                    for placement in placements {
                        TimedPassStore.shared.grantPass(duration: placement.passDuration, for: placement.id)
                    }
                } label: {
                    Label("Grant All Passes", systemImage: "checkmark.seal")
                }

                Button(role: .destructive) {
                    TimedPassStore.shared.expireAllPasses(for: placements.map(\.id))
                } label: {
                    Label("Expire All Passes", systemImage: "clock.arrow.circlepath")
                }

                Button(role: .destructive) {
                    TimedPassStore.shared.resetAllDemandMetrics(for: placements.map(\.id))
                } label: {
                    Label("Reset All Demand Telemetry", systemImage: "chart.bar.xaxis")
                }
            }
        }
        .navigationTitle("Rewarded Ads Debug")
    }

    @ViewBuilder
    private func placementRow(for placement: RewardedPlacementItem) -> some View {
        let hasPass = TimedPassStore.shared.hasActivePass(for: placement.id)
        let remaining = TimedPassStore.shared.remainingTimeFormatted(for: placement.id)
        let cached = isAdReady(placement.id)
        let demand = TimedPassStore.shared.demandMetrics(for: placement.id)

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: placement.title)
                    .font(.headline)
                Spacer()
                Text(verbatim: hasPass ? (remaining ?? "Active") : "Locked")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(hasPass ? .teal : .secondary)
            }

            if let unitID = placement.unitID {
                Text(verbatim: "Unit: \(unitID)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            HStack(spacing: 12) {
                Text(verbatim: "Cache: \(cached ? "Ready" : "Empty")")
                    .font(.caption)
                    .foregroundStyle(cached ? .green : .orange)
                Text(verbatim: "Taps: \(demand.taps)")
                    .font(.caption)
                Text(verbatim: "Unlocked: \(demand.unlocked)")
                    .font(.caption)
                Text(verbatim: "No Fill: \(demand.unavailable)")
                    .font(.caption)
            }
            .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button(hasPass ? "Refresh Pass" : "Grant Pass") {
                    TimedPassStore.shared.grantPass(duration: placement.passDuration, for: placement.id)
                }
                .buttonStyle(.bordered)
                .font(.caption)

                if hasPass {
                    Button("Expire", role: .destructive) {
                        TimedPassStore.shared.expirePass(for: placement.id)
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)
                }
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }
}
