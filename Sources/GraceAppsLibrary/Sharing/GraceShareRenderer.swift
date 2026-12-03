#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit

/// Offscreen SwiftUI card renderer producing `@3x` PNG-backed `GraceShareImage` values
/// with deterministic environment settings and optional alpha-channel stripping.
@MainActor
public enum GraceShareRenderer {
    /// Standard card export width in points (`360pt` -> `1080px` at `@3x`).
    public static let defaultExportWidth: CGFloat = 360

    /// Default export scale factor (`3.0`).
    public static let defaultScale: CGFloat = 3.0

    /// Renders a SwiftUI view builder into a `GraceShareImage`.
    ///
    /// - Parameters:
    ///   - width: Fixed point width applied to the content before rendering (`nil` uses intrinsic size).
    ///   - scale: Export scale factor (defaults to `3.0`).
    ///   - isOpaque: When `true`, flattens the rendered `CGImage` onto an opaque RGB bitmap so the
    ///     resulting `UIImage` and PNG contain no alpha channel (avoiding `AlphaPremulLast` overhead).
    ///     Use `false` when the card has rounded outer corners with a transparent exterior.
    ///   - colorScheme: Optional explicit `ColorScheme` injected during rendering.
    ///   - title: Share Sheet preview title (defaults to `Bundle.main.appName`).
    ///   - filename: Suggested `.png` filename (defaults to a sanitized slug of `title`).
    ///   - content: View builder producing the share card content.
    public static func render<Content: View>(
        width: CGFloat? = defaultExportWidth,
        scale: CGFloat = defaultScale,
        isOpaque: Bool = false,
        colorScheme: ColorScheme? = nil,
        title: String? = nil,
        filename: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> GraceShareImage? {
        render(
            content(),
            width: width,
            scale: scale,
            isOpaque: isOpaque,
            colorScheme: colorScheme,
            title: title,
            filename: filename
        )
    }

    /// Renders an existing SwiftUI `View` into a `GraceShareImage`.
    public static func render<Content: View>(
        _ content: Content,
        width: CGFloat? = defaultExportWidth,
        scale: CGFloat = defaultScale,
        isOpaque: Bool = false,
        colorScheme: ColorScheme? = nil,
        title: String? = nil,
        filename: String? = nil
    ) -> GraceShareImage? {
        let resolvedScale = scale > 0 ? scale : defaultScale

        let framedView = OffscreenRenderContainer(
            content: content,
            width: width,
            scale: resolvedScale,
            colorScheme: colorScheme
        )

        let renderer = ImageRenderer(content: framedView)
        renderer.scale = resolvedScale
        renderer.isOpaque = isOpaque

        let uiImage: UIImage
        if isOpaque {
            guard let cgImage = renderer.cgImage else { return nil }
            let pixelSize = CGSize(width: cgImage.width, height: cgImage.height)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            format.preferredRange = .standard

            let flattened = UIGraphicsImageRenderer(size: pixelSize, format: format).image { ctx in
                // CoreGraphics uses a bottom-left origin; flip vertically before drawing cgImage.
                let cgCtx = ctx.cgContext
                cgCtx.translateBy(x: 0, y: pixelSize.height)
                cgCtx.scaleBy(x: 1, y: -1)
                cgCtx.draw(cgImage, in: CGRect(origin: .zero, size: pixelSize))
            }

            if let opaqueCG = flattened.cgImage {
                uiImage = UIImage(cgImage: opaqueCG, scale: resolvedScale, orientation: .up)
            } else {
                uiImage = flattened
            }
        } else {
            guard let renderedImage = renderer.uiImage else { return nil }
            uiImage = renderedImage
        }

        guard let pngData = uiImage.pngData() else { return nil }

        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTitle = trimmedTitle.isEmpty ? Bundle.main.appName : trimmedTitle
        let resolvedFilename = sanitizedFilename(from: filename ?? resolvedTitle)

        return GraceShareImage(
            uiImage: uiImage,
            pngData: pngData,
            suggestedFilename: resolvedFilename,
            title: resolvedTitle
        )
    }

    /// Produces a clean, filesystem-safe `.png` filename from an arbitrary title or filename string.
    public nonisolated static func sanitizedFilename(
        from raw: String,
        fallback: String = "Share-Card"
    ) -> String {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.lowercased().hasSuffix(".png") {
            base = String(base.dropLast(4))
        }

        let alphanumerics = CharacterSet.alphanumerics
        var slug = ""
        var previousWasHyphen = false

        for scalar in base.unicodeScalars {
            if alphanumerics.contains(scalar) {
                slug.unicodeScalars.append(scalar)
                previousWasHyphen = false
            } else if !previousWasHyphen && !slug.isEmpty {
                slug.append("-")
                previousWasHyphen = true
            }
        }

        let cleanSlug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if cleanSlug.isEmpty {
            let fallbackBase = fallback.lowercased().hasSuffix(".png")
                ? String(fallback.dropLast(4))
                : fallback
            let safeFallback = fallbackBase.trimmingCharacters(in: CharacterSet(charactersIn: "-. "))
            return "\(safeFallback.isEmpty ? "Share-Card" : safeFallback).png"
        }
        return "\(cleanSlug).png"
    }
}

private struct GraceIsRenderingShareImageKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

public extension EnvironmentValues {
    /// `true` while `GraceShareRenderer` is rendering a view offscreen to an image,
    /// allowing card views to adapt outer corner geometry between live preview and PNG export.
    var graceIsRenderingShareImage: Bool {
        get { self[GraceIsRenderingShareImageKey.self] }
        set { self[GraceIsRenderingShareImageKey.self] = newValue }
    }
}

private struct OffscreenRenderContainer<Content: View>: View {
    let content: Content
    let width: CGFloat?
    let scale: CGFloat
    let colorScheme: ColorScheme?

    var body: some View {
        let base = Group {
            if let width {
                content.frame(width: width)
            } else {
                content
            }
        }
        .environment(\.displayScale, scale)
        .environment(\.scenePhase, .inactive)
        .environment(\.graceIsRenderingShareImage, true)

        if let colorScheme {
            base.environment(\.colorScheme, colorScheme)
        } else {
            base
        }
    }
}
#endif
