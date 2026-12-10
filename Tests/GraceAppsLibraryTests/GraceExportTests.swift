import XCTest
@testable import GraceAppsLibrary

#if canImport(UIKit) && !os(watchOS)
import UIKit
import PDFKit
#endif

final class GraceExportTests: XCTestCase {

    // MARK: - Filename Naming & Sanitization

    func testMakeFilenameSanitizesUnsafeCharacters() {
        let fixedDate = Date(timeIntervalSince1970: 1_765_324_800) // 2025-12-10 UTC
        let filename = GraceExportFileNaming.makeFilename(
            appName: "Dial In Espresso",
            title: "Espresso Shots Export",
            context: "Kenya / AA: Washed?",
            format: .csv,
            date: fixedDate
        )

        XCTAssertFalse(filename.contains("/"))
        XCTAssertFalse(filename.contains(":"))
        XCTAssertFalse(filename.contains("?"))
        XCTAssertTrue(filename.hasPrefix("Dial In Espresso - Espresso Shots Export - Kenya AA Washed - "))
        XCTAssertTrue(filename.hasSuffix(".csv"))
    }

    // MARK: - CSV Escaping & Building

    func testCSVEscapingHandlesCommasQuotesNewlinesAndFormulaInjection() {
        XCTAssertEqual(GraceCSVExporter.escape(""), "")
        XCTAssertEqual(GraceCSVExporter.escape("Simple"), "Simple")
        XCTAssertEqual(GraceCSVExporter.escape("Berries, Chocolate"), "\"Berries, Chocolate\"")
        XCTAssertEqual(GraceCSVExporter.escape("Say \"Hi\""), "\"Say \"\"Hi\"\"\"")
        XCTAssertEqual(GraceCSVExporter.escape("Line1\nLine2"), "\"Line1\nLine2\"")
        XCTAssertEqual(GraceCSVExporter.escape("Line1\rLine2"), "\"Line1\rLine2\"")

        // Formula injection neutralization vs. valid negative numbers
        XCTAssertEqual(GraceCSVExporter.escape("=SUM(A1:A2)"), "'=SUM(A1:A2)")
        XCTAssertEqual(GraceCSVExporter.escape("+1+1"), "'+1+1")
        XCTAssertEqual(GraceCSVExporter.escape("@cmd"), "'@cmd")
        XCTAssertEqual(GraceCSVExporter.escape("-cmd"), "'-cmd")
        XCTAssertEqual(GraceCSVExporter.escape("-12.5"), "-12.5")
    }

    func testBuildCSVStringDefaultsToRow1HeadersWithUTF8BOM() throws {
        struct SampleRow: Sendable {
            let date: String
            let note: String
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GALExportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let url = try GraceCSVExporter.export(
            items: [SampleRow(date: "2026-12-10", note: "阅读记录, \"Quotes\"")],
            columns: [
                GraceCSVColumn("Date") { $0.date },
                GraceCSVColumn("Notes") { $0.note }
            ],
            fileName: "Reading Sessions.csv",
            directory: tempDir
        )

        let data = try Data(contentsOf: url)
        XCTAssertEqual(Array(data.prefix(3)), [0xEF, 0xBB, 0xBF], "CSV file should begin with UTF-8 BOM")

        let raw = try String(contentsOf: url, encoding: .utf8)
        let withoutBOM = raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
        XCTAssertTrue(withoutBOM.hasPrefix("Date,Notes\n"), "Got: \(raw.prefix(40))")
        XCTAssertTrue(raw.contains("2026-12-10,\"阅读记录, \"\"Quotes\"\"\""))
    }

    func testBuildCSVStringSupportsOptionalMetadataHeaderAndFooter() {
        let csv = GraceCSVExporter.buildCSVString(
            headers: ["Name", "Value"],
            rows: [["Item", "10"]],
            options: GraceCSVOptions(
                includeUTF8BOM: false,
                includeMetadataHeader: true,
                includeMetadataFooter: true,
                appName: "TestApp",
                exportTitle: "Beans Export"
            )
        )

        let lines = csv.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "TestApp")
        XCTAssertTrue(lines[1].contains("Exported on "), "Got: \(lines[1])")
        XCTAssertEqual(lines[2], "Beans Export")
        XCTAssertEqual(lines[3], "")
        XCTAssertEqual(lines[4], "Name,Value")
        XCTAssertEqual(lines[5], "Item,10")
        XCTAssertEqual(lines[6], "")
        XCTAssertEqual(lines[7], "Exported with TestApp")
    }

    #if canImport(UIKit) && !os(watchOS)
    func testPDFRendererGeneratesPaginatedTablePDF() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GALPDFTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let rows = (1...60).map { index in
            [
                "2026-12-\(String(format: "%02d", (index % 28) + 1))",
                "\(index * 5)m",
                "Session \(index) notes with enough words to wrap across multiple lines in narrow columns."
            ]
        }

        let url = try GracePDFDocumentRenderer.render(
            fileName: "Sessions Report.pdf",
            directory: tempDir,
            configuration: GracePDFConfiguration(appName: "ReadingClock")
        ) { pdf in
            pdf.drawText("Reading Sessions Export", font: .boldSystemFont(ofSize: 20), spacing: 18)
            pdf.drawTable(
                columns: [
                    GracePDFTableColumn(title: "Date", weight: 1.0),
                    GracePDFTableColumn(title: "Duration", weight: 0.8, alignment: .right),
                    GracePDFTableColumn(title: "Notes", weight: 2.5)
                ],
                rows: rows
            )
        }

        let data = try Data(contentsOf: url)
        XCTAssertTrue(String(decoding: data.prefix(5), as: UTF8.self) == "%PDF-")

        let document = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertGreaterThan(document.pageCount, 1, "60 wrapped rows should paginate across multiple PDF pages")
    }

    func testPDFRenderTableReportHandlesPopulatedAndEmptyStates() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GALTableReportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let emptyURL = try GracePDFDocumentRenderer.renderTableReport(
            fileName: "Empty Report.pdf",
            title: "Daily Summary",
            subtitle: "0 days",
            columns: [GracePDFTableColumn(title: "Date", weight: 1)],
            rows: [],
            emptyMessage: "No sessions yet.",
            directory: tempDir,
            configuration: GracePDFConfiguration(appName: "ReadingClock")
        )
        let emptyDoc = try XCTUnwrap(PDFDocument(url: emptyURL))
        XCTAssertEqual(emptyDoc.pageCount, 1)
        XCTAssertTrue(emptyDoc.page(at: 0)?.string?.contains("No sessions yet.") == true)

        let populatedURL = try GracePDFDocumentRenderer.renderTableReport(
            fileName: "Populated Report.pdf",
            title: "Daily Summary",
            subtitle: "1 day • 20m",
            columns: [
                GracePDFTableColumn(title: "Date", weight: 1),
                GracePDFTableColumn(title: "Total", weight: 1, alignment: .right)
            ],
            rows: [["Dec 10, 2026", "20m"]],
            directory: tempDir,
            configuration: GracePDFConfiguration(appName: "ReadingClock")
        )
        let populatedDoc = try XCTUnwrap(PDFDocument(url: populatedURL))
        XCTAssertEqual(populatedDoc.pageCount, 1)
        XCTAssertTrue(populatedDoc.page(at: 0)?.string?.contains("Dec 10, 2026") == true)
    }
    #endif
}
