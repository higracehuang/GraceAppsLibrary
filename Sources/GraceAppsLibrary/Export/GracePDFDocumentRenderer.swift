#if canImport(UIKit) && !os(watchOS)
import Foundation
import UIKit

/// Page geometry and branding configuration for `GracePDFDocumentRenderer`.
public struct GracePDFConfiguration {
    public let pageWidth: CGFloat
    public let pageHeight: CGFloat
    public let margin: CGFloat
    public let appName: String
    public let appIcon: UIImage?
    public let exportDate: Date

    public var contentWidth: CGFloat {
        pageWidth - (2 * margin)
    }

    public var bottomLimit: CGFloat {
        pageHeight - margin - 24
    }

    public init(
        pageWidth: CGFloat = 612,
        pageHeight: CGFloat = 792,
        margin: CGFloat = 40,
        appName: String = Bundle.main.appName,
        appIcon: UIImage? = nil,
        exportDate: Date = Date()
    ) {
        self.pageWidth = pageWidth
        self.pageHeight = pageHeight
        self.margin = margin
        self.appName = appName
        self.appIcon = appIcon
        self.exportDate = exportDate
    }

    /// Resolves app name and icon automatically via `GraceAppBrandInfo`.
    public static func resolved(
        appStoreId: String? = nil,
        appName: String? = nil,
        icon: UIImage? = nil,
        pageWidth: CGFloat = 612,
        pageHeight: CGFloat = 792,
        margin: CGFloat = 40,
        exportDate: Date = Date()
    ) -> GracePDFConfiguration {
        let brand = GraceAppBrandInfo.resolve(appStoreId: appStoreId, appName: appName, icon: icon)
        return GracePDFConfiguration(
            pageWidth: pageWidth,
            pageHeight: pageHeight,
            margin: margin,
            appName: brand.appName,
            appIcon: brand.icon,
            exportDate: exportDate
        )
    }
}

/// Column layout specification for `GracePDFDocumentContext.drawTable(...)`.
public struct GracePDFTableColumn {
    public let title: String
    public let weight: CGFloat
    public let alignment: NSTextAlignment

    public init(title: String, weight: CGFloat = 1, alignment: NSTextAlignment = .left) {
        self.title = title
        self.weight = max(0.1, weight)
        self.alignment = alignment
    }
}

/// Stateful drawing cursor and helper methods for building paginated, branded PDF documents.
public final class GracePDFDocumentContext {
    public let rendererContext: UIGraphicsPDFRendererContext
    public let config: GracePDFConfiguration
    public var y: CGFloat
    public private(set) var pageNumber: Int = 0

    private static let headerBrandFont = UIFont.boldSystemFont(ofSize: 10)
    private static let footerFont = UIFont.systemFont(ofSize: 10)

    public init(rendererContext: UIGraphicsPDFRendererContext, config: GracePDFConfiguration) {
        self.rendererContext = rendererContext
        self.config = config
        self.y = config.margin
    }

    /// Starts a new PDF page, advances `pageNumber`, resets `y`, and draws standard header/footer chrome.
    public func beginNewPage() {
        rendererContext.beginPage()
        pageNumber += 1
        y = config.margin + 16
        drawHeader()
        drawFooter()
    }

    /// Starts a new page if adding `requiredHeight` would exceed the printable bottom margin.
    @discardableResult
    public func ensureSpace(_ requiredHeight: CGFloat) -> Bool {
        if pageNumber == 0 {
            beginNewPage()
            return true
        }
        if y + requiredHeight > config.bottomLimit {
            beginNewPage()
            return true
        }
        return false
    }

    /// Measures wrapped text height within `width` for the supplied font.
    public func measureTextHeight(_ text: String, font: UIFont, width: CGFloat? = nil) -> CGFloat {
        let maxWidth = width ?? config.contentWidth
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        return ceil(
            (text as NSString).boundingRect(
                with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attributes,
                context: nil
            ).height
        )
    }

    /// Draws wrapped text at the current `y` position and advances `y` by the actual rendered height plus `spacing`.
    public func drawText(
        _ text: String,
        font: UIFont,
        color: UIColor = UIColor(white: 0.10, alpha: 1.0),
        spacing: CGFloat = 12,
        alignment: NSTextAlignment = .left
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
        let maxWidth = config.contentWidth
        let textHeight = ceil(
            (text as NSString).boundingRect(
                with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attributes,
                context: nil
            ).height
        )

        ensureSpace(min(textHeight, 80))

        let rect = CGRect(x: config.margin, y: y, width: maxWidth, height: textHeight)
        (text as NSString).draw(in: rect, withAttributes: attributes)
        y += textHeight + spacing
    }

    /// Draws a horizontal divider line and advances `y`.
    public func drawDivider(
        color: UIColor = UIColor(white: 0.82, alpha: 1.0),
        lineWidth: CGFloat = 0.5,
        spacingAfter: CGFloat = 16
    ) {
        ensureSpace(spacingAfter + 4)
        let cg = rendererContext.cgContext
        cg.saveGState()
        cg.setStrokeColor(color.cgColor)
        cg.setLineWidth(lineWidth)
        cg.move(to: CGPoint(x: config.margin, y: y))
        cg.addLine(to: CGPoint(x: config.pageWidth - config.margin, y: y))
        cg.strokePath()
        cg.restoreGState()
        y += spacingAfter
    }

    /// Draws a multi-page table with repeating headers, wrapped cells, and alternating row shading.
    public func drawTable(
        columns: [GracePDFTableColumn],
        rows: [[String]],
        headerFont: UIFont = .boldSystemFont(ofSize: 10),
        cellFont: UIFont = .systemFont(ofSize: 10),
        headerBackgroundColor: UIColor = UIColor(white: 0.92, alpha: 1.0),
        stripeBackgroundColor: UIColor = UIColor(white: 0.97, alpha: 1.0),
        borderColor: UIColor = UIColor(white: 0.84, alpha: 1.0),
        cellPadding: CGFloat = 6
    ) {
        guard !columns.isEmpty else { return }

        let totalWeight = columns.reduce(0) { $0 + $1.weight }
        let columnWidths = columns.map { ($0.weight / totalWeight) * config.contentWidth }

        func drawRow(
            _ values: [String],
            font: UIFont,
            textColor: UIColor,
            backgroundColor: UIColor?
        ) {
            let rowHeight = max(22, (0..<columns.count).map { idx -> CGFloat in
                let text = idx < values.count ? values[idx] : ""
                let availWidth = max(12, columnWidths[idx] - (2 * cellPadding))
                return measureTextHeight(text, font: font, width: availWidth) + (2 * cellPadding)
            }.max() ?? 22)

            let cg = rendererContext.cgContext
            if let backgroundColor {
                cg.saveGState()
                cg.setFillColor(backgroundColor.cgColor)
                cg.fill(CGRect(x: config.margin, y: y, width: config.contentWidth, height: rowHeight))
                cg.restoreGState()
            }

            var x = config.margin
            for idx in 0..<columns.count {
                let text = idx < values.count ? values[idx] : ""
                let colWidth = columnWidths[idx]
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = columns[idx].alignment
                paragraph.lineBreakMode = .byWordWrapping

                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: textColor,
                    .paragraphStyle: paragraph
                ]

                let textRect = CGRect(
                    x: x + cellPadding,
                    y: y + cellPadding,
                    width: max(12, colWidth - (2 * cellPadding)),
                    height: rowHeight - (2 * cellPadding)
                )
                (text as NSString).draw(in: textRect, withAttributes: attrs)
                x += colWidth
            }

            // Bottom border line
            cg.saveGState()
            cg.setStrokeColor(borderColor.cgColor)
            cg.setLineWidth(0.5)
            cg.move(to: CGPoint(x: config.margin, y: y + rowHeight))
            cg.addLine(to: CGPoint(x: config.margin + config.contentWidth, y: y + rowHeight))
            cg.strokePath()
            cg.restoreGState()

            y += rowHeight
        }

        func measureRowHeight(_ values: [String], font: UIFont) -> CGFloat {
            max(22, (0..<columns.count).map { idx -> CGFloat in
                let text = idx < values.count ? values[idx] : ""
                let availWidth = max(12, columnWidths[idx] - (2 * cellPadding))
                return measureTextHeight(text, font: font, width: availWidth) + (2 * cellPadding)
            }.max() ?? 22)
        }

        let headerTitles = columns.map(\.title)
        let headerHeight = measureRowHeight(headerTitles, font: headerFont)
        ensureSpace(headerHeight + 24)
        drawRow(
            headerTitles,
            font: headerFont,
            textColor: UIColor(white: 0.10, alpha: 1.0),
            backgroundColor: headerBackgroundColor
        )

        for (rowIndex, row) in rows.enumerated() {
            let rowHeight = measureRowHeight(row, font: cellFont)
            if y + rowHeight > config.bottomLimit {
                beginNewPage()
                drawRow(
                    headerTitles,
                    font: headerFont,
                    textColor: UIColor(white: 0.10, alpha: 1.0),
                    backgroundColor: headerBackgroundColor
                )
            }
            drawRow(
                row,
                font: cellFont,
                textColor: UIColor(white: 0.15, alpha: 1.0),
                backgroundColor: rowIndex.isMultiple(of: 2) ? nil : stripeBackgroundColor
            )
        }

        y += 12
    }

    private func drawHeader() {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Self.headerBrandFont,
            .foregroundColor: UIColor.darkGray
        ]
        let rect = CGRect(x: config.margin, y: 20, width: config.contentWidth - 36, height: 20)
        (config.appName as NSString).draw(in: rect, withAttributes: attributes)

        if let icon = config.appIcon {
            let iconRect = CGRect(x: config.pageWidth - config.margin - 24, y: 16, width: 24, height: 24)
            let cg = rendererContext.cgContext
            cg.saveGState()
            UIBezierPath(roundedRect: iconRect, cornerRadius: 5).addClip()
            icon.draw(in: iconRect)
            cg.restoreGState()
        }
    }

    private func drawFooter() {
        let dateText = GraceExportFormatters.mediumDate.string(from: config.exportDate)
        let format = NSLocalizedString(Constants.StringKeys.exportPDFFooterFormat, bundle: .module, comment: "")
        let footerText = String(format: format, pageNumber, config.appName, dateText)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Self.footerFont,
            .foregroundColor: UIColor.gray
        ]
        let rect = CGRect(x: config.margin, y: config.pageHeight - 36, width: config.contentWidth, height: 18)
        (footerText as NSString).draw(in: rect, withAttributes: attributes)
    }
}

/// Renders branded, multi-page PDF documents into temporary files using `UIGraphicsPDFRenderer`.
public enum GracePDFDocumentRenderer {

    /// Writes a PDF file at `directory ?? FileManager.default.temporaryDirectory` and returns its URL.
    public static func render(
        fileName: String,
        directory: URL? = nil,
        configuration: GracePDFConfiguration = .resolved(),
        draw: (GracePDFDocumentContext) -> Void
    ) throws -> URL {
        let targetDirectory = directory ?? FileManager.default.temporaryDirectory
        let safeFileName = sanitizedPDFFileName(fileName)
        let fileURL = targetDirectory.appendingPathComponent(safeFileName)

        let bounds = CGRect(x: 0, y: 0, width: configuration.pageWidth, height: configuration.pageHeight)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)

        do {
            try renderer.writePDF(to: fileURL) { rendererContext in
                let docContext = GracePDFDocumentContext(rendererContext: rendererContext, config: configuration)
                docContext.beginNewPage()
                draw(docContext)
            }
            return fileURL
        } catch {
            GraceLogger.error("Failed to write PDF file '\(safeFileName)': \(error.localizedDescription)")
            throw GraceExportError.fileWriteFailed(error.localizedDescription)
        }
    }

    /// Renders a standard titled tabular PDF report with an optional summary subtitle and empty-state fallback.
    public static func renderTableReport(
        fileName: String,
        title: String,
        subtitle: String? = nil,
        columns: [GracePDFTableColumn],
        rows: [[String]],
        emptyMessage: String? = nil,
        directory: URL? = nil,
        configuration: GracePDFConfiguration = .resolved()
    ) throws -> URL {
        try render(fileName: fileName, directory: directory, configuration: configuration) { pdf in
            let trimmedSubtitle = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasSubtitle = !(trimmedSubtitle ?? "").isEmpty

            pdf.drawText(
                title,
                font: .boldSystemFont(ofSize: 20),
                spacing: hasSubtitle ? 6 : 18
            )

            if let trimmedSubtitle, !trimmedSubtitle.isEmpty {
                pdf.drawText(
                    trimmedSubtitle,
                    font: .systemFont(ofSize: 12),
                    color: .darkGray,
                    spacing: 18
                )
            }

            if rows.isEmpty {
                if let emptyMessage, !emptyMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pdf.drawText(
                        emptyMessage,
                        font: .italicSystemFont(ofSize: 12),
                        color: .darkGray,
                        spacing: 12
                    )
                }
            } else {
                pdf.drawTable(columns: columns, rows: rows)
            }
        }
    }

    private static func sanitizedPDFFileName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.lowercased().hasSuffix(".pdf") ? String(trimmed.dropLast(4)) : trimmed
        let safeBase = GraceExportFileNaming.sanitizedComponent(base, fallback: "Export")
        return "\(safeBase).pdf"
    }
}
#endif
