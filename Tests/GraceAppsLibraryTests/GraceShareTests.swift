#if canImport(UIKit) && !os(watchOS)
import XCTest
import SwiftUI
import UIKit
@testable import GraceAppsLibrary

final class GraceShareTests: XCTestCase {

    func testSanitizedFilename_handlesPunctuationUnicodeAndPngSuffix() {
        XCTAssertEqual(
            GraceShareRenderer.sanitizedFilename(from: "Geometry Espresso (Onyx)!"),
            "Geometry-Espresso-Onyx.png"
        )
        XCTAssertEqual(
            GraceShareRenderer.sanitizedFilename(from: "  My Card.PNG  "),
            "My-Card.png"
        )
        XCTAssertEqual(
            GraceShareRenderer.sanitizedFilename(from: "宇治茶 Day 30"),
            "宇治茶-Day-30.png"
        )
        XCTAssertEqual(
            GraceShareRenderer.sanitizedFilename(from: "🎉✨!!!", fallback: "Custom-Fallback"),
            "Custom-Fallback.png"
        )
    }

    @MainActor
    func testRenderTransparentCard_producesValidPNGAt3xWidth() throws {
        let rendered = GraceShareRenderer.render(
            width: 360,
            scale: 3.0,
            isOpaque: false,
            colorScheme: .dark,
            title: "Espresso Shot",
            filename: "Espresso Shot Card"
        ) {
            GraceShareCardContainer(palette: .dark(), cornerStyle: .roundedCard()) {
                GraceShareCardHeader.item(
                    eyebrow: "Onyx",
                    title: "Geometry",
                    subtitle: "Washed"
                ) {
                    GraceShareScoreBadge(valueText: "9", unitText: "/10", color: .green)
                }
                GraceShareBentoGrid {
                    GraceShareBentoTile(label: "Dose", value: "18g", subtitle: "Espresso")
                    GraceShareBentoTile(label: "Yield", value: "36g", subtitle: "1:2.0")
                }
                GraceSharePillRow(label: "Grinder", value: "Niche Zero")
                GraceShareQuoteBox(quote: "Sweet citrus", note: "Balanced extraction")
                GraceShareCardFooter.attribution(
                    appStoreId: "id6752831404",
                    prefixLoggedWith: true,
                    trailingText: "Dec 3"
                )
            }
        }

        let shareImage = try XCTUnwrap(rendered)
        XCTAssertEqual(shareImage.title, "Espresso Shot")
        XCTAssertEqual(shareImage.suggestedFilename, "Espresso-Shot-Card.png")
        XCTAssertEqual(shareImage.uiImage.scale, 3.0, accuracy: 0.01)

        let cgImage = try XCTUnwrap(shareImage.uiImage.cgImage)
        XCTAssertEqual(cgImage.width, 1080)
        XCTAssertGreaterThan(cgImage.height, 300)

        // Verify PNG magic signature: 89 50 4E 47
        let headerBytes = Array(shareImage.pngData.prefix(4))
        XCTAssertEqual(headerBytes, [0x89, 0x50, 0x4E, 0x47])

        // Non-opaque render preserves alpha channel
        let alpha = cgImage.alphaInfo
        XCTAssertTrue(
            alpha == .premultipliedLast || alpha == .premultipliedFirst || alpha == .last || alpha == .first,
            "Expected alpha channel on transparent card render, got \(alpha.rawValue)"
        )
    }

    @MainActor
    func testRenderOpaqueCard_stripsAlphaChannelAndPreservesTopToBottomOrientation() throws {
        // Top half pure red, bottom half pure blue to verify vertical CG coordinate orientation.
        let rendered = GraceShareRenderer.render(
            width: 100,
            scale: 2.0,
            isOpaque: true,
            colorScheme: .light,
            title: "Orientation Test"
        ) {
            VStack(spacing: 0) {
                Color(red: 1.0, green: 0.0, blue: 0.0)
                    .frame(width: 100, height: 50)
                Color(red: 0.0, green: 0.0, blue: 1.0)
                    .frame(width: 100, height: 50)
            }
        }

        let shareImage = try XCTUnwrap(rendered)
        XCTAssertEqual(shareImage.uiImage.scale, 2.0, accuracy: 0.01)

        let cgImage = try XCTUnwrap(shareImage.uiImage.cgImage)
        XCTAssertEqual(cgImage.width, 200)
        XCTAssertEqual(cgImage.height, 200)

        let alpha = cgImage.alphaInfo
        XCTAssertTrue(
            alpha == .none || alpha == .noneSkipLast || alpha == .noneSkipFirst,
            "Expected opaque RGB bitmap with stripped alpha channel, got \(alpha.rawValue)"
        )

        // Sample pixel at (100, 25) -> top half (should be red-dominant)
        // Sample pixel at (100, 175) -> bottom half (should be blue-dominant)
        let topRGB = try sampleRGB(in: cgImage, x: 100, y: 25)
        let bottomRGB = try sampleRGB(in: cgImage, x: 100, y: 175)

        XCTAssertGreaterThan(topRGB.r, 200)
        XCTAssertLessThan(topRGB.b, 50)
        XCTAssertGreaterThan(bottomRGB.b, 200)
        XCTAssertLessThan(bottomRGB.r, 50)
    }

    @MainActor
    func testActivityItemSource_providesUIImageAndLinkMetadata() throws {
        let rendered = try XCTUnwrap(
            GraceShareRenderer.render(width: 120, scale: 2.0, isOpaque: true, title: "Reading Milestone") {
                Color.orange.frame(width: 120, height: 80)
            }
        )

        let itemSource = rendered.activityItemSource()
        let dummyVC = UIActivityViewController(activityItems: ["test"], applicationActivities: nil)

        XCTAssertTrue(itemSource.activityViewControllerPlaceholderItem(dummyVC) is UIImage)
        XCTAssertTrue(itemSource.activityViewController(dummyVC, itemForActivityType: .saveToCameraRoll) is UIImage)
        XCTAssertEqual(itemSource.activityViewController(dummyVC, subjectForActivityType: .mail), "Reading Milestone")

        let metadata = try XCTUnwrap(itemSource.activityViewControllerLinkMetadata(dummyVC))
        XCTAssertEqual(metadata.title, "Reading Milestone")
        XCTAssertNotNil(metadata.imageProvider)
        XCTAssertNotNil(metadata.iconProvider)
    }

    @MainActor
    func testSharePayloadAndPasteboardHelpers() throws {
        let rendered = try XCTUnwrap(
            GraceShareRenderer.render(width: 80, scale: 1.0, isOpaque: true, title: "Test") {
                Color.green.frame(width: 80, height: 80)
            }
        )
        let url = try XCTUnwrap(URL(string: "https://apps.apple.com/app/id6752831404"))

        let imagePayload = GraceSharePayload.image(rendered, message: "Check this out", url: url)
        XCTAssertEqual(imagePayload.items.count, 3)
        XCTAssertTrue(imagePayload.items[0] is GraceShareActivityItemSource)
        XCTAssertEqual(imagePayload.items[1] as? String, "Check this out")
        XCTAssertEqual(imagePayload.items[2] as? URL, url)

        let rawImagePayload = GraceSharePayload.image(rendered, message: "   ", includeRichMetadata: false)
        XCTAssertEqual(rawImagePayload.items.count, 1)
        XCTAssertTrue(rawImagePayload.items[0] is UIImage)

        let textPayload = GraceSharePayload.text("Summary line", url: url)
        XCTAssertEqual(textPayload.items.count, 2)

        let testPasteboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: testPasteboard.name) }

        GraceSharePresenter.copyText("Copied summary text", pasteboard: testPasteboard, haptic: false)
        XCTAssertEqual(testPasteboard.string, "Copied summary text")

        GraceSharePresenter.copyImage(rendered, pasteboard: testPasteboard, haptic: false)
        XCTAssertNotNil(testPasteboard.image)
    }

    func testPalettesCornerStylesAndBrandResolution() {
        let dark = GraceShareCardPalette.dark()
        let light = GraceShareCardPalette.light()
        let roast = GraceShareCardPalette.tinted(
            id: "roast",
            displayName: "Roast",
            backgroundColors: [.brown, .black],
            accentColor: .orange,
            colorScheme: .dark
        )

        XCTAssertEqual(dark.colorScheme, .dark)
        XCTAssertEqual(light.colorScheme, .light)
        XCTAssertEqual(roast.id, "roast")
        XCTAssertNotEqual(dark, light)

        XCTAssertFalse(GraceShareCardCornerStyle.roundedCard().prefersOpaqueRender)
        XCTAssertTrue(GraceShareCardCornerStyle.framedCanvas(outerColors: [.pink]).prefersOpaqueRender)
        XCTAssertTrue(GraceShareCardCornerStyle.fullBleed.prefersOpaqueRender)

        // Brand resolution with and without "id" prefix
        let brandWithPrefix = GraceAppBrandInfo.resolve(appStoreId: "id6752831404")
        let brandWithoutPrefix = GraceAppBrandInfo.resolve(appStoreId: "6752831404")
        XCTAssertNotNil(brandWithPrefix.icon)
        XCTAssertEqual(brandWithPrefix.appStoreURL?.absoluteString, "https://apps.apple.com/app/id6752831404")
        XCTAssertEqual(brandWithoutPrefix.appStoreURL?.absoluteString, "https://apps.apple.com/app/id6752831404")
        XCTAssertNotNil(brandWithPrefix.tagline)
    }

    @MainActor
    func testPreviewSheetRendersActiveCardAndRespectsImageOnlyMode() throws {
        let testFormatKey = "grace.share.test.format.\(UUID().uuidString)"
        let testThemeKey = "grace.share.test.theme.\(UUID().uuidString)"
        defer {
            UserDefaults.standard.removeObject(forKey: testFormatKey)
            UserDefaults.standard.removeObject(forKey: testThemeKey)
        }

        // Pre-seed stored format to "text", but pass plainText: nil -> must force .image mode
        UserDefaults.standard.set(GraceShareFormatMode.text.rawValue, forKey: testFormatKey)
        UserDefaults.standard.set("light", forKey: testThemeKey)

        let imageOnlySheet = GraceSharePreviewSheet(
            navigationTitle: "Postcard",
            palettes: [.dark(), .light()],
            plainText: nil,
            formatStorageKey: testFormatKey,
            themeStorageKey: testThemeKey
        ) { palette in
            GraceShareCardContainer(palette: palette) {
                GraceShareCardHeader.brand(appStoreId: "id6478243260")
                GraceShareCardFooter.wordOfMouth(tagline: "Keep learning!")
            }
        }

        XCTAssertEqual(imageOnlySheet.activeFormatMode, .image)
        XCTAssertEqual(imageOnlySheet.activePalette.id, "light")

        let rendered = try XCTUnwrap(imageOnlySheet.renderActiveCard())
        XCTAssertEqual(rendered.uiImage.cgImage?.width, 1080)

        // Dual mode sheet respects stored "text" format when plainText is provided
        let dualModeSheet = GraceSharePreviewSheet(
            navigationTitle: "Share Shot",
            palettes: [.dark(), .light()],
            plainText: "Dose: 18g | Yield: 36g",
            formatStorageKey: testFormatKey,
            themeStorageKey: testThemeKey
        ) { palette in
            GraceShareCardContainer(palette: palette) {
                GraceShareBentoTile(label: "Dose", value: "18g")
            }
        }

        XCTAssertEqual(dualModeSheet.activeFormatMode, .text)
    }

    func testShareTranslationKeysExistInAllSupportedLocales() throws {
        let locales = ["en", "de", "es", "fr", "ja", "ko", "zh-Hans", "zh-Hant"]
        let keys = [
            Constants.StringKeys.shareDefaultTitle,
            Constants.StringKeys.shareDone,
            Constants.StringKeys.shareFormatPicker,
            Constants.StringKeys.shareModeImage,
            Constants.StringKeys.shareModeText,
            Constants.StringKeys.shareThemeTitle,
            Constants.StringKeys.shareThemeDark,
            Constants.StringKeys.shareThemeLight,
            Constants.StringKeys.shareTextPreviewTitle,
            Constants.StringKeys.shareIncludedDetailsTitle,
            Constants.StringKeys.shareActionShareImage,
            Constants.StringKeys.shareActionShareText,
            Constants.StringKeys.shareActionCopyImage,
            Constants.StringKeys.shareActionCopyText,
            Constants.StringKeys.shareActionCopied,
            Constants.StringKeys.shareFooterLoggedWithFormat,
            Constants.StringKeys.shareFooterAppStore
        ]

        for localeId in locales {
            let path = try XCTUnwrap(
                Bundle.module.path(forResource: localeId, ofType: "lproj"),
                "Missing lproj for \(localeId)"
            )
            let langBundle = try XCTUnwrap(Bundle(path: path))

            for key in keys {
                let value = langBundle.localizedString(forKey: key, value: "__MISSING__", table: "Localizable")
                XCTAssertNotEqual(value, "__MISSING__", "Missing translation for '\(key)' in \(localeId)")
                XCTAssertFalse(value.isEmpty, "Empty translation for '\(key)' in \(localeId)")
            }

            let formatValue = langBundle.localizedString(
                forKey: Constants.StringKeys.shareFooterLoggedWithFormat,
                value: "",
                table: "Localizable"
            )
            XCTAssertTrue(
                formatValue.contains("%@"),
                "Expected '%@' placeholder in share.footer.logged_with_format for \(localeId), got '\(formatValue)'"
            )
        }
    }

    // MARK: - Helpers

    private func sampleRGB(in cgImage: CGImage, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Could not allocate 1x1 pixel sampling context")
            return (0, 0, 0)
        }
        context.translateBy(x: CGFloat(-x), y: CGFloat(-(cgImage.height - 1 - y)))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        return (pixel[0], pixel[1], pixel[2])
    }
}
#endif
