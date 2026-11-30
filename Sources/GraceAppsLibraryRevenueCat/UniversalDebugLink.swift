import SwiftUI
import GraceAppsLibrary

/// A turnkey NavigationLink row that navigates to the standard `UniversalDebugMenu`.
/// Places an icon and title ("Grace Developer Tools") with zero configuration.
public struct UniversalDebugLink<CustomContent: View, OnboardingContent: View>: View {
    public let title: String
    public let systemImage: String
    public let onboardingStorageKey: String
    public let onboardingView: (() -> OnboardingContent)?
    public let onReset: (() -> Void)?
    public let customContent: CustomContent

    public init(
        title: String = "Debug Menu",
        systemImage: String = "ladybug",
        onboardingStorageKey: String = OnboardingManager.defaultStorageKey,
        onboardingView: (() -> OnboardingContent)? = nil,
        onReset: (() -> Void)? = nil,
        @ViewBuilder customContent: () -> CustomContent
    ) {
        self.title = title
        self.systemImage = systemImage
        self.onboardingStorageKey = onboardingStorageKey
        self.onboardingView = onboardingView
        self.onReset = onReset
        self.customContent = customContent()
    }

    @ViewBuilder
    public var body: some View {
        #if DEBUG
        NavigationLink {
            UniversalDebugMenu(
                onboardingStorageKey: onboardingStorageKey,
                onboardingView: onboardingView,
                onReset: onReset,
                customContent: { customContent }
            )
        } label: {
            Label(title, systemImage: systemImage)
        }
        #else
        EmptyView()
        #endif
    }
}

extension UniversalDebugLink where CustomContent == EmptyView {
    public init(
        title: String = "Debug Menu",
        systemImage: String = "ladybug",
        onboardingStorageKey: String = OnboardingManager.defaultStorageKey,
        onboardingView: (() -> OnboardingContent)? = nil,
        onReset: (() -> Void)? = nil
    ) {
        self.init(
            title: title,
            systemImage: systemImage,
            onboardingStorageKey: onboardingStorageKey,
            onboardingView: onboardingView,
            onReset: onReset,
            customContent: { EmptyView() }
        )
    }
}

extension UniversalDebugLink where CustomContent == EmptyView, OnboardingContent == EmptyView {
    public init(
        title: String = "Debug Menu",
        systemImage: String = "ladybug",
        onReset: (() -> Void)? = nil
    ) {
        self.init(
            title: title,
            systemImage: systemImage,
            onboardingStorageKey: OnboardingManager.defaultStorageKey,
            onboardingView: nil,
            onReset: onReset,
            customContent: { EmptyView() }
        )
    }
}
