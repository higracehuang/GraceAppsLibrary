#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit

/// Resolved app branding metadata (display name, tagline, icon, and App Store URL)
/// used by `GraceShareCardHeader` and `GraceShareCardFooter`.
public struct GraceAppBrandInfo {
    public let appName: String
    public let tagline: String?
    public let icon: UIImage?
    public let appStoreURL: URL?

    public init(
        appName: String,
        tagline: String? = nil,
        icon: UIImage? = nil,
        appStoreURL: URL? = nil
    ) {
        self.appName = appName
        self.tagline = tagline
        self.icon = icon
        self.appStoreURL = appStoreURL
    }

    /// Resolves app branding from explicit overrides, `GraceAppsManager` catalog metadata (via `appStoreId`),
    /// and the host `Bundle`.
    public static func resolve(
        appStoreId: String? = nil,
        appName: String? = nil,
        tagline: String? = nil,
        icon: UIImage? = nil,
        bundle: Bundle = .main
    ) -> GraceAppBrandInfo {
        let catalogApp = appStoreId.flatMap { GraceAppsManager.getApp(for: $0) }

        let resolvedName: String = {
            if let custom = appName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return custom
            }
            let bundleName = bundle.appName
            if bundleName != "App" && !bundleName.isEmpty {
                return bundleName
            }
            return catalogApp?.localizedName ?? bundleName
        }()

        let resolvedTagline: String? = {
            if let custom = tagline?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return custom
            }
            return catalogApp?.localizedDescription
        }()

        let resolvedIcon: UIImage? = icon
            ?? catalogApp.flatMap { UIImage(named: $0.iconName, in: .module, compatibleWith: nil) }
            ?? Self.resolveBundleIcon(from: bundle)

        let resolvedURL = appStoreId.flatMap { ReviewPromptManager.getShareURL(appStoreId: $0) }
            ?? catalogApp?.appStoreUrl

        return GraceAppBrandInfo(
            appName: resolvedName,
            tagline: resolvedTagline,
            icon: resolvedIcon,
            appStoreURL: resolvedURL
        )
    }

    private static func resolveBundleIcon(from bundle: Bundle) -> UIImage? {
        if let icons = bundle.infoDictionary?["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String],
           let lastIcon = files.last,
           let image = UIImage(named: lastIcon, in: bundle, compatibleWith: nil) ?? UIImage(named: lastIcon) {
            return image
        }

        let commonAssetNames = ["AppIconSmall", "AppIconTransparent", "AppIconSVG", "Icon", "AppIcon"]
        for name in commonAssetNames {
            if let image = UIImage(named: name, in: bundle, compatibleWith: nil) ?? UIImage(named: name) {
                return image
            }
        }
        return nil
    }
}

/// Controls outer geometry and alpha-channel behavior of `GraceShareCardContainer`.
public enum GraceShareCardCornerStyle: Equatable, Sendable {
    /// Rounded card floating on a transparent exterior (`isOpaque == false`).
    case roundedCard(cornerRadius: CGFloat = 24)
    /// Inner rounded card framed inside an opaque rectangular backdrop (`isOpaque == true`).
    case framedCanvas(outerColors: [Color], outerPadding: CGFloat = 16, innerCornerRadius: CGFloat = 24)
    /// Edge-to-edge rectangular card (`isOpaque == true`).
    case fullBleed

    /// Whether `GraceShareRenderer` can safely flatten the alpha channel (`isOpaque = true`)
    /// without introducing dark corner triangles.
    public var prefersOpaqueRender: Bool {
        switch self {
        case .roundedCard:
            return false
        case .framedCanvas, .fullBleed:
            return true
        }
    }
}

/// Styled container for shareable cards that applies `GraceShareCardPalette` backgrounds, borders,
/// color scheme, and environment propagation.
public struct GraceShareCardContainer<Content: View>: View {
    public let palette: GraceShareCardPalette
    public let cornerStyle: GraceShareCardCornerStyle
    public let contentPadding: CGFloat
    public let spacing: CGFloat
    private let content: Content

    public init(
        palette: GraceShareCardPalette = .dark(),
        cornerStyle: GraceShareCardCornerStyle = .roundedCard(),
        contentPadding: CGFloat = 18,
        spacing: CGFloat = 14,
        @ViewBuilder content: () -> Content
    ) {
        self.palette = palette
        self.cornerStyle = cornerStyle
        self.contentPadding = contentPadding
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        Group {
            switch cornerStyle {
            case .roundedCard(let cornerRadius):
                cardInner(cornerRadius: cornerRadius)

            case .framedCanvas(let outerColors, let outerPadding, let innerCornerRadius):
                cardInner(cornerRadius: innerCornerRadius)
                    .padding(outerPadding)
                    .background(
                        LinearGradient(
                            colors: outerColors.isEmpty ? palette.backgroundColors : outerColors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

            case .fullBleed:
                VStack(alignment: .leading, spacing: spacing) {
                    content
                }
                .padding(contentPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.backgroundGradient)
            }
        }
        .graceShareCardPalette(palette)
        .environment(\.colorScheme, palette.colorScheme)
    }

    private func cardInner(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: spacing) {
            content
        }
        .padding(contentPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            shape
                .fill(palette.backgroundGradient)
                .overlay(
                    shape.strokeBorder(palette.borderColor, lineWidth: 1)
                )
        )
    }
}

/// Reusable header component for share cards supporting both App-Brand headers
/// and Item/Entry headers with optional trailing score badges.
public struct GraceShareCardHeader<Trailing: View>: View {
    private enum Mode {
        case brand(info: GraceAppBrandInfo, fallbackSystemImage: String)
        case item(
            eyebrow: String?,
            title: String,
            subtitle: String?,
            thumbnail: UIImage?,
            fallbackSystemImage: String
        )
    }

    @Environment(\.graceShareCardPalette) private var palette
    private let mode: Mode
    private let trailing: Trailing

    private init(mode: Mode, @ViewBuilder trailing: () -> Trailing) {
        self.mode = mode
        self.trailing = trailing()
    }

    /// Creates an app-branded header (app icon + app name + optional tagline) with custom trailing content.
    public static func brand(
        appStoreId: String? = nil,
        appName: String? = nil,
        tagline: String? = nil,
        icon: UIImage? = nil,
        fallbackSystemImage: String = "sparkles",
        @ViewBuilder trailing: () -> Trailing
    ) -> GraceShareCardHeader<Trailing> {
        let info = GraceAppBrandInfo.resolve(
            appStoreId: appStoreId,
            appName: appName,
            tagline: tagline,
            icon: icon
        )
        return GraceShareCardHeader(
            mode: .brand(info: info, fallbackSystemImage: fallbackSystemImage),
            trailing: trailing
        )
    }

    /// Creates an item-focused header (thumbnail/icon + eyebrow + title + subtitle) with custom trailing content.
    public static func item(
        eyebrow: String? = nil,
        title: String,
        subtitle: String? = nil,
        thumbnail: UIImage? = nil,
        fallbackSystemImage: String = "star.fill",
        @ViewBuilder trailing: () -> Trailing
    ) -> GraceShareCardHeader<Trailing> {
        GraceShareCardHeader(
            mode: .item(
                eyebrow: eyebrow,
                title: title,
                subtitle: subtitle,
                thumbnail: thumbnail,
                fallbackSystemImage: fallbackSystemImage
            ),
            trailing: trailing
        )
    }

    public var body: some View {
        switch mode {
        case .brand(let info, let fallbackSystemImage):
            HStack(alignment: .center, spacing: 12) {
                iconBox(image: info.icon, systemImage: fallbackSystemImage, size: 40, cornerRadius: 10)

                VStack(alignment: .leading, spacing: 2) {
                    Text(info.appName)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)

                    if let tagline = info.tagline, !tagline.isEmpty {
                        Text(tagline)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)
                trailing
            }

        case .item(let eyebrow, let title, let subtitle, let thumbnail, let fallbackSystemImage):
            HStack(alignment: .top, spacing: 12) {
                iconBox(image: thumbnail, systemImage: fallbackSystemImage, size: 48, cornerRadius: 12)

                VStack(alignment: .leading, spacing: 2) {
                    if let eyebrow = eyebrow?.trimmingCharacters(in: .whitespacesAndNewlines), !eyebrow.isEmpty {
                        Text(eyebrow.uppercased())
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.accentColor)
                            .lineLimit(1)
                    }

                    Text(title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(2)

                    if let subtitle = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)
                trailing
            }
        }
    }

    @ViewBuilder
    private func iconBox(
        image: UIImage?,
        systemImage: String,
        size: CGFloat,
        cornerRadius: CGFloat
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(shape)
        } else {
            shape
                .fill(palette.accentColor.opacity(0.18))
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: systemImage)
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(palette.accentColor)
                )
        }
    }
}

public extension GraceShareCardHeader where Trailing == EmptyView {
    /// Creates an app-branded header without trailing content.
    static func brand(
        appStoreId: String? = nil,
        appName: String? = nil,
        tagline: String? = nil,
        icon: UIImage? = nil,
        fallbackSystemImage: String = "sparkles"
    ) -> GraceShareCardHeader<EmptyView> {
        brand(
            appStoreId: appStoreId,
            appName: appName,
            tagline: tagline,
            icon: icon,
            fallbackSystemImage: fallbackSystemImage
        ) {
            EmptyView()
        }
    }

    /// Creates an item-focused header without trailing content.
    static func item(
        eyebrow: String? = nil,
        title: String,
        subtitle: String? = nil,
        thumbnail: UIImage? = nil,
        fallbackSystemImage: String = "star.fill"
    ) -> GraceShareCardHeader<EmptyView> {
        item(
            eyebrow: eyebrow,
            title: title,
            subtitle: subtitle,
            thumbnail: thumbnail,
            fallbackSystemImage: fallbackSystemImage
        ) {
            EmptyView()
        }
    }
}

/// Reusable footer component for share cards supporting compact app attribution
/// and word-of-mouth `"App Store"` marketing footers.
public struct GraceShareCardFooter: View {
    private enum Style {
        case attribution(
            info: GraceAppBrandInfo,
            prefixLoggedWith: Bool,
            trailingText: String?,
            fallbackSystemImage: String
        )
        case wordOfMouth(
            tagline: String,
            showsAppStoreBadge: Bool,
            showsDivider: Bool
        )
    }

    @Environment(\.graceShareCardPalette) private var palette
    private let style: Style

    private init(style: Style) {
        self.style = style
    }

    /// Compact attribution footer showing mini app icon + app name (or `"Logged with <App>"`) and optional trailing date/metadata.
    public static func attribution(
        appStoreId: String? = nil,
        appName: String? = nil,
        prefixLoggedWith: Bool = false,
        trailingText: String? = nil,
        icon: UIImage? = nil,
        fallbackSystemImage: String = "app.fill"
    ) -> GraceShareCardFooter {
        let info = GraceAppBrandInfo.resolve(
            appStoreId: appStoreId,
            appName: appName,
            icon: icon
        )
        return GraceShareCardFooter(
            style: .attribution(
                info: info,
                prefixLoggedWith: prefixLoggedWith,
                trailingText: trailingText,
                fallbackSystemImage: fallbackSystemImage
            )
        )
    }

    /// Word-of-mouth footer showing an optional divider, motivating tagline, and an Apple-logo `"App Store"` capsule pill.
    public static func wordOfMouth(
        tagline: String,
        showsAppStoreBadge: Bool = true,
        showsDivider: Bool = true
    ) -> GraceShareCardFooter {
        GraceShareCardFooter(
            style: .wordOfMouth(
                tagline: tagline,
                showsAppStoreBadge: showsAppStoreBadge,
                showsDivider: showsDivider
            )
        )
    }

    public var body: some View {
        switch style {
        case .attribution(let info, let prefixLoggedWith, let trailingText, let fallbackSystemImage):
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    if let icon = info.icon {
                        Image(uiImage: icon)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 18, height: 18)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    } else {
                        Image(systemName: fallbackSystemImage)
                            .font(.caption2)
                            .foregroundStyle(palette.accentColor)
                    }

                    let labelText = prefixLoggedWith
                        ? String(
                            format: NSLocalizedString(Constants.StringKeys.shareFooterLoggedWithFormat, bundle: .module, comment: ""),
                            info.appName
                        )
                        : info.appName

                    Text(labelText)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if let trailingText = trailingText?.trimmingCharacters(in: .whitespacesAndNewlines), !trailingText.isEmpty {
                    Text(trailingText)
                        .font(.caption2)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
            }
            .padding(.top, 2)

        case .wordOfMouth(let tagline, let showsAppStoreBadge, let showsDivider):
            VStack(spacing: 10) {
                if showsDivider {
                    Rectangle()
                        .fill(palette.borderColor)
                        .frame(height: 1)
                }

                HStack(alignment: .center, spacing: 8) {
                    Text(tagline)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.accentColor)
                        .lineLimit(2)

                    Spacer(minLength: 4)

                    if showsAppStoreBadge {
                        HStack(spacing: 4) {
                            Image(systemName: "apple.logo")
                                .font(.system(size: 10, weight: .semibold))
                            Text(NSLocalizedString(Constants.StringKeys.shareFooterAppStore, bundle: .module, comment: ""))
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(palette.tileBackground)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(palette.borderColor, lineWidth: 0.5)
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            .padding(.top, 2)
        }
    }
}
#endif
