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

/// RevenueCat-aware Settings `NavigationLink` row that displays a `"PRO"` badge whenever the user is not Pro.
public struct GraceProExportSettingsLink<Destination: View>: View {
    @ObservedObject private var purchaseCoordinator = UniversalPurchaseCoordinator.shared

    private let title: String?
    private let systemImage: String
    private let iconBackgroundColor: Color?
    private let proBadgeColor: Color
    private let destination: () -> Destination

    public init(
        title: String? = nil,
        systemImage: String = "square.and.arrow.up",
        iconBackgroundColor: Color? = nil,
        proBadgeColor: Color = .orange,
        @ViewBuilder destination: @escaping () -> Destination
    ) {
        self.title = title
        self.systemImage = systemImage
        self.iconBackgroundColor = iconBackgroundColor
        self.proBadgeColor = proBadgeColor
        self.destination = destination
    }

    public var body: some View {
        GraceExportSettingsLink(
            title: title,
            systemImage: systemImage,
            iconBackgroundColor: iconBackgroundColor,
            showsProBadge: !purchaseCoordinator.isPro,
            proBadgeColor: proBadgeColor,
            destination: destination
        )
    }
}
#endif
