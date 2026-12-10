import Foundation

/// Shared date formatters for consistent CSV and PDF export output across Grace Apps.
public enum GraceExportFormatters {
    /// Gregorian `yyyy-MM-dd` formatter suitable for sortable CSV date columns and filenames.
    public static let isoDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// Locale-aware medium date formatter (e.g. `Dec 10, 2026`) for human-readable PDFs.
    public static let mediumDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    /// Locale-aware short time formatter (e.g. `3:45 PM`) for session timestamps.
    public static let shortTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()
}

/// Supported file export formats in `GraceAppsLibrary`.
public enum GraceExportFormat: String, CaseIterable, Identifiable, Sendable {
    case csv
    case pdf

    public var id: String { rawValue }

    /// Standard lowercase file extension without a leading dot.
    public var fileExtension: String {
        switch self {
        case .csv: return "csv"
        case .pdf: return "pdf"
        }
    }

    /// Default SF Symbol representing this export format.
    public var defaultSystemImage: String {
        switch self {
        case .csv: return "doc.plaintext"
        case .pdf: return "doc.richtext"
        }
    }

    /// Localized short button title for this format (`CSV` / `PDF`).
    public var localizedTitle: String {
        switch self {
        case .csv:
            return NSLocalizedString(Constants.StringKeys.exportFormatCSV, bundle: .module, comment: "")
        case .pdf:
            return NSLocalizedString(Constants.StringKeys.exportFormatPDF, bundle: .module, comment: "")
        }
    }
}

/// An identifiable reference to a generated temporary export file ready for sharing.
public struct GraceExportedFile: Identifiable, Sendable {
    public let id: UUID
    public let url: URL
    public let format: GraceExportFormat

    public init(id: UUID = UUID(), url: URL, format: GraceExportFormat) {
        self.id = id
        self.url = url
        self.format = format
    }
}

/// Errors that can occur during export generation or file writing.
public enum GraceExportError: LocalizedError, Equatable, Sendable {
    case emptyContent
    case pdfRenderingFailed
    case fileWriteFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyContent:
            return "There is no data available to export."
        case .pdfRenderingFailed:
            return "Failed to render PDF document."
        case .fileWriteFailed(let reason):
            return "Failed to write export file: \(reason)"
        }
    }
}

/// Builds filesystem-safe, human-readable filenames for exported CSV and PDF files.
public enum GraceExportFileNaming {

    /// Produces a filename in the form `<AppName> - <Title>[ - <Context>] - yyyy-MM-dd.<ext>`.
    ///
    /// When `appName` is omitted, resolves the name via `GraceAppBrandInfo` (when available) or `Bundle.main.appName`.
    public static func makeFilename(
        appStoreId: String? = nil,
        appName: String? = nil,
        title: String,
        context: String? = nil,
        format: GraceExportFormat,
        date: Date = Date()
    ) -> String {
        let resolvedAppName: String = {
            if let explicit = appName?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
                return explicit
            }
            #if canImport(UIKit) && !os(watchOS)
            return GraceAppBrandInfo.resolve(appStoreId: appStoreId).appName
            #else
            return Bundle.main.appName
            #endif
        }()

        let safeAppName = sanitizedComponent(resolvedAppName, fallback: "App")
        let safeTitle = sanitizedComponent(title, fallback: "Export")
        let dateText = GraceExportFormatters.isoDate.string(from: date)

        var base = "\(safeAppName) - \(safeTitle)"
        if let context, !context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let safeContext = sanitizedComponent(context, fallback: "")
            if !safeContext.isEmpty {
                base += " - \(safeContext)"
            }
        }
        base += " - \(dateText)"
        return "\(base).\(format.fileExtension)"
    }

    /// Sanitizes an arbitrary string so it is safe as a single filename component across Apple & Windows filesystems.
    public static func sanitizedComponent(_ raw: String, fallback: String = "Export") -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|\r\n\t")
            .union(.controlCharacters)
        var cleanedScalars: [UnicodeScalar] = []
        var previousWasSpace = false

        for scalar in raw.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars {
            if illegal.contains(scalar) {
                if !previousWasSpace && !cleanedScalars.isEmpty {
                    cleanedScalars.append(" ")
                    previousWasSpace = true
                }
            } else if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !previousWasSpace && !cleanedScalars.isEmpty {
                    cleanedScalars.append(" ")
                    previousWasSpace = true
                }
            } else {
                cleanedScalars.append(scalar)
                previousWasSpace = false
            }
        }

        let result = String(String.UnicodeScalarView(cleanedScalars))
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return result.isEmpty ? fallback : result
    }
}
