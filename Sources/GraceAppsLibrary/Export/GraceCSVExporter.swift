import Foundation

/// Strongly-typed column definition for exporting sequences of model values to CSV.
public struct GraceCSVColumn<Row>: Sendable {
    public let header: String
    public let value: @Sendable (Row) -> String

    public init(_ header: String, value: @escaping @Sendable (Row) -> String) {
        self.header = header
        self.value = value
    }
}

/// Formatting and compatibility options for `GraceCSVExporter`.
public struct GraceCSVOptions: Sendable {
    /// Prepends a UTF-8 Byte Order Mark (`\u{FEFF}`) so Excel on Windows/macOS detects UTF-8 (including CJK & emoji) automatically.
    public var includeUTF8BOM: Bool

    /// Prepends 3 metadata lines (`appName`, `Exported on <Date>`, `exportTitle`) and a blank line before column headers.
    /// Defaults to `false` so row 1 contains the column headers for spreadsheet filtering and data import.
    public var includeMetadataHeader: Bool

    /// Appends a trailing `"Exported with <appName>"` footer line. Defaults to `false`.
    public var includeMetadataFooter: Bool

    /// Neutralizes spreadsheet formula injection by prefixing risky leading characters (`=`, `+`, `@`, `\t`, or non-numeric `-`) with `'`.
    public var sanitizeFormulaInjection: Bool

    /// Optional app name override used when `includeMetadataHeader` or `includeMetadataFooter` is `true`.
    public var appName: String?

    /// Optional export title used when `includeMetadataHeader` is `true`.
    public var exportTitle: String?

    /// Export timestamp used in the optional metadata header.
    public var exportDate: Date

    public init(
        includeUTF8BOM: Bool = true,
        includeMetadataHeader: Bool = false,
        includeMetadataFooter: Bool = false,
        sanitizeFormulaInjection: Bool = true,
        appName: String? = nil,
        exportTitle: String? = nil,
        exportDate: Date = Date()
    ) {
        self.includeUTF8BOM = includeUTF8BOM
        self.includeMetadataHeader = includeMetadataHeader
        self.includeMetadataFooter = includeMetadataFooter
        self.sanitizeFormulaInjection = sanitizeFormulaInjection
        self.appName = appName
        self.exportTitle = exportTitle
        self.exportDate = exportDate
    }
}

/// Generic, CoreData-independent RFC-4180 CSV generator and temporary-file writer.
public enum GraceCSVExporter {

    private static let metadataDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return formatter
    }()

    /// Builds a CSV string from explicit headers and string rows.
    public static func buildCSVString(
        headers: [String],
        rows: [[String]],
        options: GraceCSVOptions = .init()
    ) -> String {
        if let mismatchIndex = rows.firstIndex(where: { $0.count != headers.count }) {
            GraceLogger.warning(
                "CSV column mismatch: row \(mismatchIndex) has \(rows[mismatchIndex].count) columns, expected \(headers.count)."
            )
        }

        var lines: [String] = []
        let resolvedAppName = (options.appName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? Bundle.main.appName

        if options.includeMetadataHeader {
            let dateText = metadataDateFormatter.string(from: options.exportDate)
            lines.append(escape(resolvedAppName, sanitizeFormulaInjection: options.sanitizeFormulaInjection))
            lines.append(escape("Exported on \(dateText)", sanitizeFormulaInjection: options.sanitizeFormulaInjection))
            if let title = options.exportTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                lines.append(escape(title, sanitizeFormulaInjection: options.sanitizeFormulaInjection))
            }
            lines.append("")
        }

        lines.append(
            headers
                .map { escape($0, sanitizeFormulaInjection: options.sanitizeFormulaInjection) }
                .joined(separator: ",")
        )

        for row in rows {
            lines.append(
                row
                    .map { escape($0, sanitizeFormulaInjection: options.sanitizeFormulaInjection) }
                    .joined(separator: ",")
            )
        }

        if options.includeMetadataFooter {
            lines.append("")
            lines.append(escape("Exported with \(resolvedAppName)", sanitizeFormulaInjection: options.sanitizeFormulaInjection))
        }

        let body = lines.joined(separator: "\n") + "\n"
        return options.includeUTF8BOM ? "\u{FEFF}\(body)" : body
    }

    /// Exports an array of model items using declarative `GraceCSVColumn` descriptors.
    public static func export<Row>(
        items: [Row],
        columns: [GraceCSVColumn<Row>],
        fileName: String,
        directory: URL? = nil,
        options: GraceCSVOptions = .init()
    ) throws -> URL {
        let headers = columns.map(\.header)
        let rows = items.map { item in
            columns.map { $0.value(item) }
        }
        return try export(
            headers: headers,
            rows: rows,
            fileName: fileName,
            directory: directory,
            options: options
        )
    }

    /// Exports prebuilt `headers` and `rows` to a UTF-8 `.csv` file.
    public static func export(
        headers: [String],
        rows: [[String]],
        fileName: String,
        directory: URL? = nil,
        options: GraceCSVOptions = .init()
    ) throws -> URL {
        let csvContent = buildCSVString(headers: headers, rows: rows, options: options)
        let targetDirectory = directory ?? FileManager.default.temporaryDirectory
        let safeFileName = sanitizedCSVFileName(fileName)
        let url = targetDirectory.appendingPathComponent(safeFileName)

        do {
            try csvContent.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            GraceLogger.error("Failed to write CSV file '\(safeFileName)': \(error.localizedDescription)")
            throw GraceExportError.fileWriteFailed(error.localizedDescription)
        }
    }

    /// Escapes a single CSV field per RFC-4180, optionally guarding against spreadsheet formula injection.
    public static func escape(_ value: String, sanitizeFormulaInjection: Bool = true) -> String {
        guard !value.isEmpty else { return "" }

        var candidate = value
        if sanitizeFormulaInjection, isRiskyFormulaPrefix(candidate) {
            candidate = "'\(candidate)"
        }

        let escapedQuotes = candidate.replacingOccurrences(of: "\"", with: "\"\"")
        if escapedQuotes.contains(",") || escapedQuotes.contains("\"") || escapedQuotes.contains("\n") || escapedQuotes.contains("\r") {
            return "\"\(escapedQuotes)\""
        }
        return escapedQuotes
    }

    private static func isRiskyFormulaPrefix(_ value: String) -> Bool {
        guard let first = value.first else { return false }
        if first == "=" || first == "+" || first == "@" || first == "\t" {
            return true
        }
        if first == "-" {
            // Allow plain negative numbers like "-12" or "-3.5", guard formula expressions like "-1+1" or "-CMD(...)".
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            return Double(trimmed) == nil
        }
        return false
    }

    private static func sanitizedCSVFileName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: String
        if trimmed.lowercased().hasSuffix(".csv") {
            base = String(trimmed.dropLast(4))
        } else {
            base = trimmed
        }
        let safeBase = GraceExportFileNaming.sanitizedComponent(base, fallback: "Export")
        return "\(safeBase).csv"
    }
}
