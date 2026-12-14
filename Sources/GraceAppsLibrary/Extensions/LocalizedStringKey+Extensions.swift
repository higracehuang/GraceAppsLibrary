import SwiftUI

public extension LocalizedStringKey {
    /// Resolves this key to a localized `String` via the main bundle.
    /// Use this when a `LocalizedStringKey` constant needs to appear inside a
    /// plain-`String` interpolation (e.g. Stepper labels, FAQ answers).
    var localized: String {
        // LocalizedStringKey stores its raw key and format arguments in Mirror children.
        // Mirror is the standard workaround — there is no public API on LocalizedStringKey.
        let mirror = Mirror(reflecting: self)
        guard let key = mirror.children
            .first(where: { $0.label == "key" })?
            .value as? String
        else { return "" }

        let localizedTemplate = NSLocalizedString(key, comment: "")
        let hasFormatting = (mirror.children.first(where: { $0.label == "hasFormatting" })?.value as? Bool) ?? false
        guard hasFormatting,
              let rawArguments = mirror.children.first(where: { $0.label == "arguments" })?.value as? [Any],
              !rawArguments.isEmpty
        else {
            return localizedTemplate
        }

        let formatArgs = Self.extractFormatArguments(from: rawArguments)
        guard !formatArgs.isEmpty else {
            return localizedTemplate
        }
        return String(format: localizedTemplate, locale: .current, arguments: formatArgs)
    }

    private static func extractFormatArguments(from rawArguments: [Any]) -> [CVarArg] {
        rawArguments.compactMap { argument in
            guard let storage = Mirror(reflecting: argument).children
                .first(where: { $0.label == "storage" })?.value,
                let payload = Mirror(reflecting: storage).children.first
            else { return nil }

            if payload.label == "value",
               let (value, formatter) = payload.value as? (CVarArg, Formatter?) {
                if let formatter, let formatted = formatter.string(for: value) {
                    return formatted as NSString
                }
                return value
            }
            if payload.label == "localizedStringKey",
               let nestedKey = payload.value as? LocalizedStringKey {
                return nestedKey.localized as NSString
            }
            return nil
        }
    }

    /// Resolves this key to a localized `String` and automatically substitutes
    /// the app's localized `CFBundleDisplayName` for `{{APP_NAME}}` or `canonicalAppName`.
    var localizedWithAppName: String {
        Bundle.main.replacingAppName(in: localized)
    }
}
