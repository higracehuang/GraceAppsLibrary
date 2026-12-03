#if canImport(UIKit) && !os(watchOS)
import CoreTransferable
import LinkPresentation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A rendered shareable card image backed by PNG data, a sanitized filename for
/// `Transferable` / `ShareLink`, and rich `LPLinkMetadata` support for `UIActivityViewController`.
public struct GraceShareImage: Identifiable, @unchecked Sendable {
    public let id: UUID
    public let uiImage: UIImage
    public let pngData: Data
    public let suggestedFilename: String
    public let title: String

    public init(
        id: UUID = UUID(),
        uiImage: UIImage,
        pngData: Data,
        suggestedFilename: String,
        title: String
    ) {
        self.id = id
        self.uiImage = uiImage
        self.pngData = pngData
        self.suggestedFilename = suggestedFilename
        self.title = title
    }

    /// SwiftUI `SharePreview` for ergonomic pairing with `ShareLink`.
    public var sharePreview: SharePreview<Image, Never> {
        SharePreview(title, image: Image(uiImage: uiImage))
    }

    /// Creates a `UIActivityItemSource` that vends `uiImage` for image targets
    /// (Save Image, Copy, Messages, Instagram) while populating `LPLinkMetadata`
    /// in the iOS Share Sheet header.
    public func activityItemSource() -> GraceShareActivityItemSource {
        GraceShareActivityItemSource(shareImage: self)
    }
}

extension GraceShareImage: Transferable {
    public static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .png) { item in
            let exportDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("GraceShareExports", isDirectory: true)
            try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
            let fileURL = exportDir.appendingPathComponent(item.suggestedFilename)
            try item.pngData.write(to: fileURL, options: .atomic)
            return SentTransferredFile(fileURL)
        }
        DataRepresentation(exportedContentType: .png) { item in
            item.pngData
        }
    }
}

/// `UIActivityItemSource` wrapper providing both a `UIImage` payload and rich `LPLinkMetadata`
/// for the iOS Share Sheet header.
public final class GraceShareActivityItemSource: NSObject, UIActivityItemSource {
    public let shareImage: GraceShareImage

    public init(shareImage: GraceShareImage) {
        self.shareImage = shareImage
        super.init()
    }

    public func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        shareImage.uiImage
    }

    public func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        shareImage.uiImage
    }

    public func activityViewController(
        _ activityViewController: UIActivityViewController,
        subjectForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        shareImage.title
    }

    public func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = shareImage.title
        let provider = NSItemProvider(object: shareImage.uiImage)
        metadata.imageProvider = provider
        metadata.iconProvider = provider
        return metadata
    }
}
#endif
