import SwiftUI
import GraceAppsLibrary

/// Presents a standardized inline confirmation dialog allowing non-Pro users to either watch a rewarded ad
/// for temporary access or upgrade to Pro via `UniversalPaywallPresenter`, paired with an unavailable-ad fallback alert
/// and loading overlay.
public struct RewardedUnlockPromptModifier: ViewModifier {
    @Binding var isPresented: Bool
    @Binding var isUnavailable: Bool

    public let isLoading: Bool
    public let title: String
    public let watchAdButtonTitle: String
    public let proButtonTitle: String
    public let cancelButtonTitle: String
    public let message: String
    public let paywallTrigger: String
    public let watchAdAccessibilityIdentifier: String
    public let proAccessibilityIdentifier: String
    public let unavailableOKAccessibilityIdentifier: String
    public let onWatchAd: () -> Void
    public let onProUnlocked: (() -> Void)?

    public init(
        isPresented: Binding<Bool>,
        isLoading: Bool,
        isUnavailable: Binding<Bool>,
        title: String? = nil,
        watchAdButtonTitle: String? = nil,
        proButtonTitle: String? = nil,
        cancelButtonTitle: String? = nil,
        message: String? = nil,
        paywallTrigger: String = "rewarded_unlock",
        watchAdAccessibilityIdentifier: String = "rewarded_unlock_watch_ad_button",
        proAccessibilityIdentifier: String = "rewarded_unlock_pro_button",
        unavailableOKAccessibilityIdentifier: String = "rewarded_ad_unavailable_ok",
        onWatchAd: @escaping () -> Void,
        onProUnlocked: (() -> Void)? = nil
    ) {
        self._isPresented = isPresented
        self.isLoading = isLoading
        self._isUnavailable = isUnavailable
        self.title = title ?? NSLocalizedString(Constants.StringKeys.rewardedUnlockDefaultTitle, bundle: .graceAppsLibrary, comment: "")
        self.watchAdButtonTitle = watchAdButtonTitle ?? NSLocalizedString(Constants.StringKeys.rewardedUnlockWatchAdButton, bundle: .graceAppsLibrary, comment: "")
        self.proButtonTitle = proButtonTitle ?? NSLocalizedString(Constants.StringKeys.rewardedUnlockProButton, bundle: .graceAppsLibrary, comment: "")
        self.cancelButtonTitle = cancelButtonTitle ?? NSLocalizedString(Constants.StringKeys.rewardedUnlockCancelButton, bundle: .graceAppsLibrary, comment: "")
        self.message = message ?? NSLocalizedString(Constants.StringKeys.rewardedUnlockDefaultMessage, bundle: .graceAppsLibrary, comment: "")
        self.paywallTrigger = paywallTrigger
        self.watchAdAccessibilityIdentifier = watchAdAccessibilityIdentifier
        self.proAccessibilityIdentifier = proAccessibilityIdentifier
        self.unavailableOKAccessibilityIdentifier = unavailableOKAccessibilityIdentifier
        self.onWatchAd = onWatchAd
        self.onProUnlocked = onProUnlocked
    }

    public func body(content: Content) -> some View {
        content
            .confirmationDialog(
                title,
                isPresented: $isPresented,
                titleVisibility: .visible
            ) {
                Button(watchAdButtonTitle) {
                    onWatchAd()
                }
                .accessibilityIdentifier(watchAdAccessibilityIdentifier)

                Button(proButtonTitle) {
                    UniversalPaywallPresenter.present(
                        trigger: paywallTrigger,
                        onPurchaseCompleted: { _ in
                            onProUnlocked?()
                        }
                    )
                }
                .accessibilityIdentifier(proAccessibilityIdentifier)

                Button(cancelButtonTitle, role: .cancel) {}
            } message: {
                Text(message)
            }
            .alert(
                NSLocalizedString(Constants.StringKeys.rewardedUnlockUnavailableTitle, bundle: .graceAppsLibrary, comment: ""),
                isPresented: $isUnavailable
            ) {
                Button(proButtonTitle) {
                    UniversalPaywallPresenter.present(
                        trigger: paywallTrigger,
                        onPurchaseCompleted: { _ in
                            onProUnlocked?()
                        }
                    )
                }

                Button(
                    NSLocalizedString(Constants.StringKeys.rewardedUnlockUnavailableOK, bundle: .graceAppsLibrary, comment: ""),
                    role: .cancel
                ) {}
                .accessibilityIdentifier(unavailableOKAccessibilityIdentifier)
            } message: {
                Text(LocalizedStringKey(Constants.StringKeys.rewardedUnlockUnavailableMessage), bundle: .graceAppsLibrary)
            }
            .overlay {
                if isLoading {
                    ZStack {
                        Color.black.opacity(0.3)
                            .ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                            Text(LocalizedStringKey(Constants.StringKeys.rewardedUnlockLoading), bundle: .graceAppsLibrary)
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .accessibilityIdentifier("rewarded_ad_loading_overlay")
                }
            }
    }
}

extension View {
    /// Attaches a rewarded-ad vs Pro unlock confirmation dialog, unavailable-ad alert, and loading overlay.
    public func rewardedUnlockPrompt(
        isPresented: Binding<Bool>,
        isLoading: Bool,
        isUnavailable: Binding<Bool>,
        title: String? = nil,
        watchAdButtonTitle: String? = nil,
        proButtonTitle: String? = nil,
        cancelButtonTitle: String? = nil,
        message: String? = nil,
        paywallTrigger: String = "rewarded_unlock",
        watchAdAccessibilityIdentifier: String = "rewarded_unlock_watch_ad_button",
        proAccessibilityIdentifier: String = "rewarded_unlock_pro_button",
        unavailableOKAccessibilityIdentifier: String = "rewarded_ad_unavailable_ok",
        onWatchAd: @escaping () -> Void,
        onProUnlocked: (() -> Void)? = nil
    ) -> some View {
        modifier(
            RewardedUnlockPromptModifier(
                isPresented: isPresented,
                isLoading: isLoading,
                isUnavailable: isUnavailable,
                title: title,
                watchAdButtonTitle: watchAdButtonTitle,
                proButtonTitle: proButtonTitle,
                cancelButtonTitle: cancelButtonTitle,
                message: message,
                paywallTrigger: paywallTrigger,
                watchAdAccessibilityIdentifier: watchAdAccessibilityIdentifier,
                proAccessibilityIdentifier: proAccessibilityIdentifier,
                unavailableOKAccessibilityIdentifier: unavailableOKAccessibilityIdentifier,
                onWatchAd: onWatchAd,
                onProUnlocked: onProUnlocked
            )
        )
    }

    /// Type-safe overload accepting a String-backed `RawRepresentable` paywall trigger enum.
    public func rewardedUnlockPrompt<P: RawRepresentable>(
        isPresented: Binding<Bool>,
        isLoading: Bool,
        isUnavailable: Binding<Bool>,
        title: String? = nil,
        watchAdButtonTitle: String? = nil,
        proButtonTitle: String? = nil,
        cancelButtonTitle: String? = nil,
        message: String? = nil,
        paywallTrigger: P,
        watchAdAccessibilityIdentifier: String = "rewarded_unlock_watch_ad_button",
        proAccessibilityIdentifier: String = "rewarded_unlock_pro_button",
        unavailableOKAccessibilityIdentifier: String = "rewarded_ad_unavailable_ok",
        onWatchAd: @escaping () -> Void,
        onProUnlocked: (() -> Void)? = nil
    ) -> some View where P.RawValue == String {
        rewardedUnlockPrompt(
            isPresented: isPresented,
            isLoading: isLoading,
            isUnavailable: isUnavailable,
            title: title,
            watchAdButtonTitle: watchAdButtonTitle,
            proButtonTitle: proButtonTitle,
            cancelButtonTitle: cancelButtonTitle,
            message: message,
            paywallTrigger: paywallTrigger.rawValue,
            watchAdAccessibilityIdentifier: watchAdAccessibilityIdentifier,
            proAccessibilityIdentifier: proAccessibilityIdentifier,
            unavailableOKAccessibilityIdentifier: unavailableOKAccessibilityIdentifier,
            onWatchAd: onWatchAd,
            onProUnlocked: onProUnlocked
        )
    }
}

/// Compact banner shown while a non-Pro user holds an active timed pass,
/// displaying remaining pass duration and a Pro upgrade shortcut.
public struct RewardedPassBannerView: View {
    @ObservedObject private var purchaseCoordinator: UniversalPurchaseCoordinator = .shared

    public let passKey: String
    public let paywallTrigger: String
    public let activeTitle: String
    public let upgradeTitle: String
    public let passAccentColor: Color
    public let proGradientColors: [Color]
    public let bannerAccessibilityIdentifier: String
    public let upgradeAccessibilityIdentifier: String

    public init(
        passKey: String,
        paywallTrigger: String = "rewarded_pass_banner",
        activeTitle: String? = nil,
        upgradeTitle: String? = nil,
        passAccentColor: Color = .teal,
        proGradientColors: [Color] = [.orange, .yellow],
        bannerAccessibilityIdentifier: String = "rewarded_pass_banner",
        upgradeAccessibilityIdentifier: String = "rewarded_pass_banner_upgrade"
    ) {
        self.passKey = passKey
        self.paywallTrigger = paywallTrigger
        self.activeTitle = activeTitle ?? NSLocalizedString(Constants.StringKeys.rewardedUnlockPassActive, bundle: .graceAppsLibrary, comment: "")
        self.upgradeTitle = upgradeTitle ?? NSLocalizedString(Constants.StringKeys.rewardedUnlockUpgradeShort, bundle: .graceAppsLibrary, comment: "")
        self.passAccentColor = passAccentColor
        self.proGradientColors = proGradientColors
        self.bannerAccessibilityIdentifier = bannerAccessibilityIdentifier
        self.upgradeAccessibilityIdentifier = upgradeAccessibilityIdentifier
    }

    public init<T: RawRepresentable, P: RawRepresentable>(
        pass: T,
        paywallTrigger: P,
        activeTitle: String? = nil,
        upgradeTitle: String? = nil,
        passAccentColor: Color = .teal,
        proGradientColors: [Color] = [.orange, .yellow],
        bannerAccessibilityIdentifier: String = "rewarded_pass_banner",
        upgradeAccessibilityIdentifier: String = "rewarded_pass_banner_upgrade"
    ) where T.RawValue == String, P.RawValue == String {
        self.init(
            passKey: pass.rawValue,
            paywallTrigger: paywallTrigger.rawValue,
            activeTitle: activeTitle,
            upgradeTitle: upgradeTitle,
            passAccentColor: passAccentColor,
            proGradientColors: proGradientColors,
            bannerAccessibilityIdentifier: bannerAccessibilityIdentifier,
            upgradeAccessibilityIdentifier: upgradeAccessibilityIdentifier
        )
    }

    public var body: some View {
        if !purchaseCoordinator.isPro, let remaining = purchaseCoordinator.remainingPassTime(forPassKey: passKey) {
            HStack(spacing: 10) {
                Image(systemName: "clock.badge.checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(passAccentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(activeTitle)
                        .font(.caption.weight(.semibold))
                    Text(remaining)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Button {
                    UniversalPaywallPresenter.present(trigger: paywallTrigger)
                } label: {
                    Text(upgradeTitle)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            LinearGradient(
                                colors: proGradientColors,
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(upgradeAccessibilityIdentifier)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(passAccentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(passAccentColor.opacity(0.25), lineWidth: 1)
            )
            .accessibilityIdentifier(bannerAccessibilityIdentifier)
        }
    }
}
