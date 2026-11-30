import Foundation
import GraceAppsLibraryCore

extension Bundle {
    /// The bundle containing GraceAppsLibrary resources.
    public static var graceAppsLibrary: Bundle {
        Bundle.module
    }

    /// Returns the app's localized display name (`CFBundleDisplayName` -> `CFBundleName` -> `"App"`).
    public var appName: String {
        (localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (localizedInfoDictionary?["CFBundleName"] as? String)
            ?? (object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "App"
    }

    /// Returns the app's base (unlocalized / development) display name from the raw `infoDictionary`.
    public var canonicalAppName: String {
        (infoDictionary?["CFBundleDisplayName"] as? String)
            ?? (infoDictionary?["CFBundleName"] as? String)
            ?? appName
    }

    /// Replaces occurrences of `{{APP_NAME}}` or the app's `canonicalAppName` (e.g. `"ReadingClock"`)
    /// with the localized `appName` (e.g. `"读书计时器"` in Chinese) when they differ.
    public func replacingAppName(
        in text: String,
        canonicalName: String? = nil,
        localizedName: String? = nil
    ) -> String {
        let targetName = localizedName ?? appName
        let baseName = canonicalName ?? canonicalAppName
        var result = text.replacingOccurrences(of: "{{APP_NAME}}", with: targetName)
        if !baseName.isEmpty, baseName != targetName, baseName != "App" {
            result = result.replacingOccurrences(of: baseName, with: targetName)
        }
        return result
    }

    /// Returns the release version number string (e.g. "1.0.0").
    public var releaseVersionNumber: String {
        infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    /// Returns the build version number string (e.g. "42").
    public var buildVersionNumber: String {
        infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    /// Returns `"Debug"` in debug builds unless screenshot capture is active; returns `""` during screenshots or in release builds.
    public var buildType: String {
        resolvedBuildType()
    }

    /// Returns `"Debug"` in debug builds unless `arguments`/`environment` indicate an active screenshot capture run.
    public func resolvedBuildType(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        #if DEBUG
        return GraceLaunchFlags.isScreenshotCaptureActive(arguments: arguments, environment: environment) ? "" : "Debug"
        #else
        return ""
        #endif
    }

    /// Returns a formatted display version string for settings/about screens.
    public var displayVersionString: String {
        resolvedDisplayVersionString()
    }

    /// Returns a formatted display version string, omitting `"Debug - "` during screenshots or in release builds.
    public func resolvedDisplayVersionString(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        let version = "\(releaseVersionNumber) (\(buildVersionNumber))"
        let label = resolvedBuildType(arguments: arguments, environment: environment)
        return label.isEmpty ? version : "\(label) - \(version)"
    }
}
