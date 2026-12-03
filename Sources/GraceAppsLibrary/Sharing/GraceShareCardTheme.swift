#if canImport(UIKit) && !os(watchOS)
import SwiftUI

/// Color palette and surface styling for a rendered share card.
public struct GraceShareCardPalette: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let colorScheme: ColorScheme
    public let backgroundColors: [Color]
    public let tileBackground: Color
    public let primaryText: Color
    public let secondaryText: Color
    public let accentColor: Color
    public let borderColor: Color

    public init(
        id: String,
        displayName: String,
        colorScheme: ColorScheme,
        backgroundColors: [Color],
        tileBackground: Color,
        primaryText: Color,
        secondaryText: Color,
        accentColor: Color,
        borderColor: Color
    ) {
        self.id = id
        self.displayName = displayName
        self.colorScheme = colorScheme
        self.backgroundColors = backgroundColors.isEmpty ? [.black] : backgroundColors
        self.tileBackground = tileBackground
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.accentColor = accentColor
        self.borderColor = borderColor
    }

    public var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: backgroundColors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// Standard sleek dark slate card palette.
    public static func dark(
        accentColor: Color = Color(red: 0.96, green: 0.65, blue: 0.22),
        displayName: String? = nil
    ) -> GraceShareCardPalette {
        GraceShareCardPalette(
            id: "dark",
            displayName: displayName ?? NSLocalizedString(Constants.StringKeys.shareThemeDark, bundle: .module, comment: ""),
            colorScheme: .dark,
            backgroundColors: [
                Color(red: 0.10, green: 0.10, blue: 0.12),
                Color(red: 0.08, green: 0.08, blue: 0.10)
            ],
            tileBackground: Color.white.opacity(0.07),
            primaryText: Color(red: 0.96, green: 0.95, blue: 0.93),
            secondaryText: Color.white.opacity(0.62),
            accentColor: accentColor,
            borderColor: Color.white.opacity(0.12)
        )
    }

    /// Standard warm cream-white light card palette.
    public static func light(
        accentColor: Color = Color(red: 0.05, green: 0.45, blue: 0.72),
        displayName: String? = nil
    ) -> GraceShareCardPalette {
        GraceShareCardPalette(
            id: "light",
            displayName: displayName ?? NSLocalizedString(Constants.StringKeys.shareThemeLight, bundle: .module, comment: ""),
            colorScheme: .light,
            backgroundColors: [
                Color(red: 0.98, green: 0.97, blue: 0.95),
                Color(red: 0.95, green: 0.93, blue: 0.90)
            ],
            tileBackground: .white,
            primaryText: Color(red: 0.11, green: 0.10, blue: 0.09),
            secondaryText: Color(red: 0.42, green: 0.40, blue: 0.37),
            accentColor: accentColor,
            borderColor: Color.black.opacity(0.08)
        )
    }

    /// Custom branded card palette with sensible light/dark defaults for surface, text, and border tokens.
    public static func tinted(
        id: String,
        displayName: String,
        backgroundColors: [Color],
        accentColor: Color,
        colorScheme: ColorScheme = .dark,
        tileBackground: Color? = nil,
        primaryText: Color? = nil,
        secondaryText: Color? = nil,
        borderColor: Color? = nil
    ) -> GraceShareCardPalette {
        let isLight = (colorScheme == .light)
        return GraceShareCardPalette(
            id: id,
            displayName: displayName,
            colorScheme: colorScheme,
            backgroundColors: backgroundColors,
            tileBackground: tileBackground ?? (isLight ? .white : Color.white.opacity(0.08)),
            primaryText: primaryText ?? (isLight ? Color(red: 0.11, green: 0.10, blue: 0.09) : Color(red: 0.96, green: 0.95, blue: 0.93)),
            secondaryText: secondaryText ?? (isLight ? Color(red: 0.42, green: 0.40, blue: 0.37) : Color.white.opacity(0.62)),
            accentColor: accentColor,
            borderColor: borderColor ?? (isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.12))
        )
    }
}

private struct GraceShareCardPaletteKey: EnvironmentKey {
    static let defaultValue: GraceShareCardPalette = .dark()
}

public extension EnvironmentValues {
    var graceShareCardPalette: GraceShareCardPalette {
        get { self[GraceShareCardPaletteKey.self] }
        set { self[GraceShareCardPaletteKey.self] = newValue }
    }
}

public extension View {
    /// Injects a `GraceShareCardPalette` into the view hierarchy for share card primitives.
    func graceShareCardPalette(_ palette: GraceShareCardPalette) -> some View {
        environment(\.graceShareCardPalette, palette)
    }
}
#endif
