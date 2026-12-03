#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit

/// Format mode for `GraceSharePreviewSheet` when both visual cards and plain-text summaries are offered.
public enum GraceShareFormatMode: String, CaseIterable, Identifiable, Sendable {
    case image
    case text

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .image:
            return NSLocalizedString(Constants.StringKeys.shareModeImage, bundle: .module, comment: "")
        case .text:
            return NSLocalizedString(Constants.StringKeys.shareModeText, bundle: .module, comment: "")
        }
    }
}

/// Turnkey customizable share preview sheet supporting live card preview, theme switching,
/// optional `Image Card` vs `Plain Text` mode toggle, optional detail toggles, and a sticky
/// Share + Copy action bar.
public struct GraceSharePreviewSheet<CardContent: View, OptionsContent: View>: View {
    @Environment(\.dismiss) private var dismiss

    @AppStorage private var storedFormatMode: String
    @AppStorage private var storedThemeId: String

    @State private var sharePayload: GraceSharePayload?
    @State private var didCopy = false

    private let navigationTitle: String
    private let palettes: [GraceShareCardPalette]
    private let plainText: String?
    private let shareTitle: String?
    private let suggestedFilename: String?
    private let companionMessage: String?
    private let appStoreId: String?
    private let includeAppStoreLink: Bool
    private let exportWidth: CGFloat
    private let exportScale: CGFloat
    private let isOpaqueExport: Bool
    private let showsCopyButton: Bool
    private let caption: String?
    private let hasOptionsSection: Bool
    private let cardContent: @MainActor (GraceShareCardPalette) -> CardContent
    private let optionsContent: @MainActor () -> OptionsContent

    public init(
        navigationTitle: String? = nil,
        palettes: [GraceShareCardPalette] = [.dark(), .light()],
        plainText: String? = nil,
        shareTitle: String? = nil,
        suggestedFilename: String? = nil,
        companionMessage: String? = nil,
        appStoreId: String? = nil,
        includeAppStoreLink: Bool = false,
        exportWidth: CGFloat = GraceShareRenderer.defaultExportWidth,
        exportScale: CGFloat = GraceShareRenderer.defaultScale,
        isOpaqueExport: Bool = false,
        showsCopyButton: Bool = true,
        caption: String? = nil,
        formatStorageKey: String = "grace.share.formatMode",
        themeStorageKey: String = "grace.share.themeId",
        @ViewBuilder cardContent: @escaping @MainActor (GraceShareCardPalette) -> CardContent,
        @ViewBuilder optionsContent: @escaping @MainActor () -> OptionsContent
    ) {
        let resolvedPalettes = palettes.isEmpty ? [GraceShareCardPalette.dark()] : palettes
        self.navigationTitle = navigationTitle
            ?? NSLocalizedString(Constants.StringKeys.shareDefaultTitle, bundle: .module, comment: "")
        self.palettes = resolvedPalettes
        self.plainText = plainText
        self.shareTitle = shareTitle
        self.suggestedFilename = suggestedFilename
        self.companionMessage = companionMessage
        self.appStoreId = appStoreId
        self.includeAppStoreLink = includeAppStoreLink
        self.exportWidth = exportWidth
        self.exportScale = exportScale
        self.isOpaqueExport = isOpaqueExport
        self.showsCopyButton = showsCopyButton
        self.caption = caption
        self.hasOptionsSection = true
        self.cardContent = cardContent
        self.optionsContent = optionsContent
        self._storedFormatMode = AppStorage(wrappedValue: GraceShareFormatMode.image.rawValue, formatStorageKey)
        self._storedThemeId = AppStorage(wrappedValue: resolvedPalettes[0].id, themeStorageKey)
    }

    internal var activeFormatMode: GraceShareFormatMode {
        guard plainText != nil else { return .image }
        return GraceShareFormatMode(rawValue: storedFormatMode) ?? .image
    }

    internal var activePalette: GraceShareCardPalette {
        palettes.first(where: { $0.id == storedThemeId }) ?? palettes[0]
    }

    private var shareURL: URL? {
        guard includeAppStoreLink, let appStoreId else { return nil }
        return ReviewPromptManager.getShareURL(appStoreId: appStoreId)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // 1. Optional Format Mode Picker (Image Card vs Plain Text)
                    if plainText != nil {
                        Picker(
                            NSLocalizedString(Constants.StringKeys.shareFormatPicker, bundle: .module, comment: ""),
                            selection: $storedFormatMode
                        ) {
                            ForEach(GraceShareFormatMode.allCases) { mode in
                                Text(mode.localizedTitle).tag(mode.rawValue)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    // 2. Live Preview Area
                    if activeFormatMode == .image {
                        cardContent(activePalette)
                            .frame(maxWidth: .infinity)
                            .shadow(color: .black.opacity(0.15), radius: 10, x: 0, y: 4)

                        if let caption = caption?.trimmingCharacters(in: .whitespacesAndNewlines), !caption.isEmpty {
                            Text(caption)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                        }

                        // Theme Picker (shown when 2+ palettes are supplied)
                        if palettes.count > 1 {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(NSLocalizedString(Constants.StringKeys.shareThemeTitle, bundle: .module, comment: ""))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)

                                Picker(
                                    NSLocalizedString(Constants.StringKeys.shareThemeTitle, bundle: .module, comment: ""),
                                    selection: $storedThemeId
                                ) {
                                    ForEach(palettes) { palette in
                                        Text(palette.displayName).tag(palette.id)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }
                        }
                    } else if let plainText {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(NSLocalizedString(Constants.StringKeys.shareTextPreviewTitle, bundle: .module, comment: ""))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)

                            Text(plainText)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(Color(UIColor.secondarySystemBackground))
                                )
                        }
                    }

                    // 3. Optional Included Details Toggles
                    if hasOptionsSection {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(NSLocalizedString(Constants.StringKeys.shareIncludedDetailsTitle, bundle: .module, comment: ""))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)

                            VStack(spacing: 0) {
                                optionsContent()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(UIColor.secondarySystemBackground))
                            )
                        }
                    }
                }
                .padding()
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString(Constants.StringKeys.shareDone, bundle: .module, comment: "")) {
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                actionFooter
            }
            .graceShareSheet(payload: $sharePayload)
        }
    }

    private var actionFooter: some View {
        HStack(spacing: 12) {
            Button {
                handlePrimaryShare()
            } label: {
                let titleKey = activeFormatMode == .image
                    ? Constants.StringKeys.shareActionShareImage
                    : Constants.StringKeys.shareActionShareText

                Label(
                    NSLocalizedString(titleKey, bundle: .module, comment: ""),
                    systemImage: "square.and.arrow.up"
                )
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.accentColor)
                )
                .foregroundStyle(.white)
            }

            if showsCopyButton {
                Button {
                    handleCopy()
                } label: {
                    let copyKey: String = {
                        if didCopy {
                            return Constants.StringKeys.shareActionCopied
                        }
                        return activeFormatMode == .image
                            ? Constants.StringKeys.shareActionCopyImage
                            : Constants.StringKeys.shareActionCopyText
                    }()

                    Label(
                        NSLocalizedString(copyKey, bundle: .module, comment: ""),
                        systemImage: didCopy ? "checkmark" : "doc.on.doc"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(UIColor.secondarySystemBackground))
                    )
                    .foregroundStyle(.primary)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    @MainActor
    internal func renderActiveCard() -> GraceShareImage? {
        let palette = activePalette
        return GraceShareRenderer.render(
            width: exportWidth,
            scale: exportScale,
            isOpaque: isOpaqueExport,
            colorScheme: palette.colorScheme,
            title: shareTitle ?? navigationTitle,
            filename: suggestedFilename
        ) {
            cardContent(palette)
        }
    }

    @MainActor
    private func handlePrimaryShare() {
        if activeFormatMode == .image {
            if let rendered = renderActiveCard() {
                sharePayload = .image(rendered, message: companionMessage, url: shareURL)
            }
        } else if let plainText {
            sharePayload = .text(plainText, url: shareURL)
        }
    }

    @MainActor
    private func handleCopy() {
        if activeFormatMode == .image {
            if let rendered = renderActiveCard() {
                GraceSharePresenter.copyImage(rendered)
            }
        } else if let plainText {
            GraceSharePresenter.copyText(plainText)
        }

        withAnimation {
            didCopy = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation {
                didCopy = false
            }
        }
    }
}

public extension GraceSharePreviewSheet where OptionsContent == EmptyView {
    /// Creates a share preview sheet without an `"Included Details"` options section.
    init(
        navigationTitle: String? = nil,
        palettes: [GraceShareCardPalette] = [.dark(), .light()],
        plainText: String? = nil,
        shareTitle: String? = nil,
        suggestedFilename: String? = nil,
        companionMessage: String? = nil,
        appStoreId: String? = nil,
        includeAppStoreLink: Bool = false,
        exportWidth: CGFloat = GraceShareRenderer.defaultExportWidth,
        exportScale: CGFloat = GraceShareRenderer.defaultScale,
        isOpaqueExport: Bool = false,
        showsCopyButton: Bool = true,
        caption: String? = nil,
        formatStorageKey: String = "grace.share.formatMode",
        themeStorageKey: String = "grace.share.themeId",
        @ViewBuilder cardContent: @escaping @MainActor (GraceShareCardPalette) -> CardContent
    ) {
        let resolvedPalettes = palettes.isEmpty ? [GraceShareCardPalette.dark()] : palettes
        self.navigationTitle = navigationTitle
            ?? NSLocalizedString(Constants.StringKeys.shareDefaultTitle, bundle: .module, comment: "")
        self.palettes = resolvedPalettes
        self.plainText = plainText
        self.shareTitle = shareTitle
        self.suggestedFilename = suggestedFilename
        self.companionMessage = companionMessage
        self.appStoreId = appStoreId
        self.includeAppStoreLink = includeAppStoreLink
        self.exportWidth = exportWidth
        self.exportScale = exportScale
        self.isOpaqueExport = isOpaqueExport
        self.showsCopyButton = showsCopyButton
        self.caption = caption
        self.hasOptionsSection = false
        self.cardContent = cardContent
        self.optionsContent = { EmptyView() }
        self._storedFormatMode = AppStorage(wrappedValue: GraceShareFormatMode.image.rawValue, formatStorageKey)
        self._storedThemeId = AppStorage(wrappedValue: resolvedPalettes[0].id, themeStorageKey)
    }
}

#Preview("Customizable Share Sheet") {
    GraceSharePreviewSheet(
        navigationTitle: "Share Quiz Score",
        palettes: [
            .dark(),
            .light(),
            .tinted(
                id: "roast",
                displayName: "Roast",
                backgroundColors: [Color(red: 0.16, green: 0.10, blue: 0.07), Color(red: 0.09, green: 0.06, blue: 0.04)],
                accentColor: .orange
            )
        ],
        plainText: "Stem Cards Quiz\nScore: 19/20 (95%)\nLogged with Stem Cards",
        appStoreId: "id6478243260",
        includeAppStoreLink: true
    ) { palette in
        GraceShareCardContainer(palette: palette) {
            GraceShareCardHeader.brand(appStoreId: "id6478243260") {
                GraceShareScoreBadge(valueText: "95%", unitText: "Accuracy", color: .green)
            }
            GraceShareBentoGrid {
                GraceShareBentoTile(label: "Correct", value: "19", subtitle: "Mastered")
                GraceShareBentoTile(label: "Missed", value: "1", subtitle: "Review Next")
            }
            GraceShareCardFooter.wordOfMouth(tagline: "Practice word roots & build vocabulary! ✨")
        }
    } optionsContent: {
        Toggle("Include Accuracy Badge", isOn: .constant(true))
            .padding(.vertical, 6)
    }
}
#endif
