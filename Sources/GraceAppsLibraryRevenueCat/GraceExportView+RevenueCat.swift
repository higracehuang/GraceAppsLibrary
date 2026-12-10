#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import GraceAppsLibrary

/// RevenueCat-backed wrapper around `GraceExportView` that automatically gates export actions
/// on `UniversalPurchaseCoordinator.shared.isPro` and presents the paywall via `UniversalPaywallPresenter`.
public struct GraceProExportView<Trigger: RawRepresentable>: View where Trigger.RawValue == String {
    @ObservedObject private var purchaseCoordinator = UniversalPurchaseCoordinator.shared

    private let items: [GraceExportItem]
    private let navigationTitle: String?
    private let paywallTrigger: Trigger
    private let showsLockIndicatorWhenLocked: Bool

    public init(
        items: [GraceExportItem],
        navigationTitle: String? = nil,
        paywallTrigger: Trigger,
        showsLockIndicatorWhenLocked: Bool = false
    ) {
        self.items = items
        self.navigationTitle = navigationTitle
        self.paywallTrigger = paywallTrigger
        self.showsLockIndicatorWhenLocked = showsLockIndicatorWhenLocked
    }

    public var body: some View {
        GraceExportView(
            items: items,
            navigationTitle: navigationTitle,
            isLocked: !purchaseCoordinator.isPro,
            showsLockIndicatorWhenLocked: showsLockIndicatorWhenLocked,
            onLockedAction: {
                UniversalPaywallPresenter.present(trigger: paywallTrigger)
            }
        )
    }
}
#endif
