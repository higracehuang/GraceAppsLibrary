#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit

/// Identifiable payload for presenting an iOS Share Sheet via `.graceShareSheet(payload:)`
/// or `GraceSharePresenter.present(_:)`.
public struct GraceSharePayload: Identifiable {
    public let id: UUID
    public let items: [Any]
    public let excludedActivityTypes: [UIActivity.ActivityType]?

    public init(
        id: UUID = UUID(),
        items: [Any],
        excludedActivityTypes: [UIActivity.ActivityType]? = nil
    ) {
        self.id = id
        self.items = items
        self.excludedActivityTypes = excludedActivityTypes
    }

    /// Creates a share payload for a rendered `GraceShareImage` with optional companion text and URL.
    public static func image(
        _ shareImage: GraceShareImage,
        message: String? = nil,
        url: URL? = nil,
        includeRichMetadata: Bool = true,
        excludedActivityTypes: [UIActivity.ActivityType]? = nil
    ) -> GraceSharePayload {
        var activityItems: [Any] = [
            includeRichMetadata ? shareImage.activityItemSource() : shareImage.uiImage
        ]
        if let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            activityItems.append(trimmed)
        }
        if let url {
            activityItems.append(url)
        }
        return GraceSharePayload(items: activityItems, excludedActivityTypes: excludedActivityTypes)
    }

    /// Creates a share payload for a plain-text summary with an optional URL.
    public static func text(
        _ text: String,
        url: URL? = nil,
        excludedActivityTypes: [UIActivity.ActivityType]? = nil
    ) -> GraceSharePayload {
        var activityItems: [Any] = [text]
        if let url {
            activityItems.append(url)
        }
        return GraceSharePayload(items: activityItems, excludedActivityTypes: excludedActivityTypes)
    }
}

/// iPad-safe SwiftUI wrapper around `UIActivityViewController`.
public struct GraceActivityView: UIViewControllerRepresentable {
    public let activityItems: [Any]
    public var applicationActivities: [UIActivity]?
    public var excludedActivityTypes: [UIActivity.ActivityType]?
    public var onComplete: UIActivityViewController.CompletionWithItemsHandler?

    public init(
        activityItems: [Any],
        applicationActivities: [UIActivity]? = nil,
        excludedActivityTypes: [UIActivity.ActivityType]? = nil,
        onComplete: UIActivityViewController.CompletionWithItemsHandler? = nil
    ) {
        self.activityItems = activityItems
        self.applicationActivities = applicationActivities
        self.excludedActivityTypes = excludedActivityTypes
        self.onComplete = onComplete
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: activityItems,
            applicationActivities: applicationActivities
        )
        controller.excludedActivityTypes = excludedActivityTypes
        controller.completionWithItemsHandler = onComplete
        GraceSharePresenter.configurePopoverIfNeeded(for: controller)
        return controller
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

public extension View {
    /// Presents an iPad-safe `UIActivityViewController` sheet bound to an optional `GraceSharePayload`.
    func graceShareSheet(
        payload: Binding<GraceSharePayload?>,
        onComplete: UIActivityViewController.CompletionWithItemsHandler? = nil
    ) -> some View {
        sheet(item: payload) { activePayload in
            GraceActivityView(
                activityItems: activePayload.items,
                excludedActivityTypes: activePayload.excludedActivityTypes,
                onComplete: onComplete
            )
            .presentationDetents([.medium, .large])
        }
    }
}

/// Imperative presenter and pasteboard helper for sharing images and plain-text summaries.
@MainActor
public enum GraceSharePresenter {
    /// Presents a `GraceSharePayload` from the topmost visible view controller with iPad popover safety.
    public static func present(
        _ payload: GraceSharePayload,
        completion: UIActivityViewController.CompletionWithItemsHandler? = nil
    ) {
        present(
            items: payload.items,
            excludedActivityTypes: payload.excludedActivityTypes,
            completion: completion
        )
    }

    /// Presents a rendered `GraceShareImage` with an optional message and App Store link.
    public static func present(
        image: GraceShareImage,
        message: String? = nil,
        appStoreId: String? = nil,
        completion: UIActivityViewController.CompletionWithItemsHandler? = nil
    ) {
        let shareURL = appStoreId.flatMap { ReviewPromptManager.getShareURL(appStoreId: $0) }
        let payload = GraceSharePayload.image(image, message: message, url: shareURL)
        present(payload, completion: completion)
    }

    /// Presents arbitrary activity items from the topmost active `UIViewController`.
    public static func present(
        items: [Any],
        excludedActivityTypes: [UIActivity.ActivityType]? = nil,
        completion: UIActivityViewController.CompletionWithItemsHandler? = nil
    ) {
        guard !items.isEmpty,
              let topController = UIApplication.getTopViewController() else {
            return
        }

        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.excludedActivityTypes = excludedActivityTypes
        controller.completionWithItemsHandler = completion
        configurePopoverIfNeeded(for: controller, sourceView: topController.view)
        topController.present(controller, animated: true)
    }

    /// Copies a `GraceShareImage` to `UIPasteboard` (defaults to `.general`) and optionally plays a success haptic.
    public static func copyImage(
        _ shareImage: GraceShareImage,
        pasteboard: UIPasteboard = .general,
        haptic: Bool = true
    ) {
        copyImage(shareImage.uiImage, pasteboard: pasteboard, haptic: haptic)
    }

    /// Copies a `UIImage` to `UIPasteboard` (defaults to `.general`) and optionally plays a success haptic.
    public static func copyImage(
        _ image: UIImage,
        pasteboard: UIPasteboard = .general,
        haptic: Bool = true
    ) {
        pasteboard.image = image
        if haptic {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    /// Copies plain text to `UIPasteboard` (defaults to `.general`) and optionally plays a success haptic.
    public static func copyText(
        _ text: String,
        pasteboard: UIPasteboard = .general,
        haptic: Bool = true
    ) {
        pasteboard.string = text
        if haptic {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    internal static func configurePopoverIfNeeded(
        for controller: UIActivityViewController,
        sourceView: UIView? = nil
    ) {
        guard let popover = controller.popoverPresentationController else { return }
        popover.permittedArrowDirections = []

        let anchorView = sourceView ?? UIApplication.getTopViewController()?.view
        if let anchorView {
            popover.sourceView = anchorView
            popover.sourceRect = CGRect(
                x: anchorView.bounds.midX,
                y: anchorView.bounds.midY,
                width: 0,
                height: 0
            )
        }
    }
}
#endif
