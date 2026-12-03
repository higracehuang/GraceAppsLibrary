#if canImport(UIKit) && !os(watchOS)
import SwiftUI

/// Multi-column Bento metrics grid for share cards (defaults to 2 columns).
public struct GraceShareBentoGrid<Content: View>: View {
    private let columns: [GridItem]
    private let spacing: CGFloat
    private let content: Content

    public init(
        columns columnCount: Int = 2,
        spacing: CGFloat = 10,
        @ViewBuilder content: () -> Content
    ) {
        let count = max(1, columnCount)
        self.columns = Array(repeating: GridItem(.flexible(), spacing: spacing), count: count)
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        LazyVGrid(columns: columns, spacing: spacing) {
            content
        }
    }
}

/// Single metric tile inside a `GraceShareBentoGrid`, automatically styled by `graceShareCardPalette`.
public struct GraceShareBentoTile: View {
    @Environment(\.graceShareCardPalette) private var palette

    public let label: String
    public let value: String
    public let subtitle: String?

    public init(
        label: String,
        value: String,
        subtitle: String? = nil
    ) {
        self.label = label
        self.value = value
        self.subtitle = subtitle
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)

            Text(value)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            if let subtitle = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.accentColor)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            shape
                .fill(palette.tileBackground)
                .overlay(
                    shape.strokeBorder(palette.borderColor, lineWidth: 0.5)
                )
        )
    }
}

/// Compact key-value pill row for secondary metadata (e.g., equipment, deck, or category).
public struct GraceSharePillRow: View {
    @Environment(\.graceShareCardPalette) private var palette

    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        HStack(spacing: 6) {
            Text("\(label):")
                .font(.caption)
                .foregroundStyle(palette.secondaryText)

            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            shape
                .fill(palette.tileBackground)
                .overlay(
                    shape.strokeBorder(palette.borderColor, lineWidth: 0.5)
                )
        )
    }
}

/// Callout box for highlighted quotes, tasting notes, or session comments on a share card.
/// Automatically collapses to zero height if both `quote` and `note` are nil or empty.
public struct GraceShareQuoteBox: View {
    @Environment(\.graceShareCardPalette) private var palette

    public let quote: String?
    public let note: String?

    public init(quote: String? = nil, note: String? = nil) {
        self.quote = quote
        self.note = note
    }

    private var cleanQuote: String {
        quote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var cleanNote: String {
        note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    public var body: some View {
        if !cleanQuote.isEmpty || !cleanNote.isEmpty {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

            VStack(alignment: .leading, spacing: 4) {
                if !cleanQuote.isEmpty {
                    Text("“\(cleanQuote)”")
                        .font(.caption.weight(.semibold))
                        .italic()
                        .foregroundStyle(palette.accentColor)
                }

                if !cleanNote.isEmpty {
                    Text(cleanNote)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(
                shape
                    .fill(palette.tileBackground)
                    .overlay(
                        shape.strokeBorder(palette.borderColor, lineWidth: 0.5)
                    )
            )
        }
    }
}

/// Circular score or rating indicator suitable for the trailing slot of `GraceShareCardHeader`.
public struct GraceShareScoreBadge: View {
    @Environment(\.graceShareCardPalette) private var palette

    public let valueText: String
    public let unitText: String?
    public let color: Color?

    public init(
        valueText: String,
        unitText: String? = nil,
        color: Color? = nil
    ) {
        self.valueText = valueText
        self.unitText = unitText
        self.color = color
    }

    public var body: some View {
        let resolvedColor = color ?? palette.accentColor

        VStack(spacing: 2) {
            ZStack {
                Circle()
                    .fill(resolvedColor.opacity(0.22))
                    .frame(width: 40, height: 40)

                Text(valueText)
                    .font(.headline.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(resolvedColor)
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
            }

            if let unitText = unitText?.trimmingCharacters(in: .whitespacesAndNewlines), !unitText.isEmpty {
                Text(unitText)
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
            }
        }
    }
}

#Preview("Share Card Primitives") {
    ScrollView {
        VStack(spacing: 20) {
            GraceShareCardContainer(palette: .dark()) {
                GraceShareCardHeader.item(
                    eyebrow: "Onyx Coffee Lab",
                    title: "Geometry Espresso",
                    subtitle: "Colombia & Ethiopia • Washed",
                    fallbackSystemImage: "cup.and.saucer.fill"
                ) {
                    GraceShareScoreBadge(valueText: "9", unitText: "/10", color: .green)
                }

                GraceShareBentoGrid {
                    GraceShareBentoTile(label: "Dose", value: "18.0g", subtitle: "WDT")
                    GraceShareBentoTile(label: "Yield", value: "36.5g", subtitle: "Ratio 1:2.0")
                    GraceShareBentoTile(label: "Time", value: "29s", subtitle: "Extraction")
                    GraceShareBentoTile(label: "Temp", value: "93°C", subtitle: "Grind: 2.4")
                }

                GraceSharePillRow(label: "Machine", value: "Decent DE1")
                GraceShareQuoteBox(quote: "Bergamot, candied lemon, silky finish", note: "Dialed in on second pull.")
                GraceShareCardFooter.attribution(
                    appStoreId: "id6752831404",
                    prefixLoggedWith: true,
                    trailingText: "Dec 3, 2026"
                )
            }

            GraceShareCardContainer(palette: .light()) {
                GraceShareCardHeader.brand(appStoreId: "id6473550400")
                GraceShareBentoGrid {
                    GraceShareBentoTile(label: "Streak", value: "30 Days", subtitle: "Personal Best")
                    GraceShareBentoTile(label: "Total Read", value: "24h 15m", subtitle: "This Month")
                }
                GraceShareCardFooter.wordOfMouth(tagline: "Keep reading, keep growing! 📚✨")
            }
        }
        .padding()
    }
}
#endif
