#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import UIKit

/// A single format export action rendered as a button inside `GraceExportCard`.
public struct GraceExportAction: Identifiable {
    public let id: String
    public let format: GraceExportFormat
    public let title: String
    public let systemImage: String
    public let tintColor: Color
    public let accessibilityIdentifier: String?
    public let generate: @MainActor () async throws -> URL

    public init(
        id: String? = nil,
        format: GraceExportFormat,
        title: String? = nil,
        systemImage: String? = nil,
        tintColor: Color? = nil,
        accessibilityIdentifier: String? = nil,
        generate: @escaping @MainActor () async throws -> URL
    ) {
        self.id = id ?? format.rawValue
        self.format = format
        self.title = title ?? format.localizedTitle
        self.systemImage = systemImage ?? format.defaultSystemImage
        self.tintColor = tintColor ?? (format == .csv ? .blue : .green)
        self.accessibilityIdentifier = accessibilityIdentifier
        self.generate = generate
    }

    public static func csv(
        tintColor: Color = .blue,
        accessibilityIdentifier: String? = nil,
        generate: @escaping @MainActor () async throws -> URL
    ) -> GraceExportAction {
        GraceExportAction(
            format: .csv,
            tintColor: tintColor,
            accessibilityIdentifier: accessibilityIdentifier,
            generate: generate
        )
    }

    public static func pdf(
        tintColor: Color = .green,
        accessibilityIdentifier: String? = nil,
        generate: @escaping @MainActor () async throws -> URL
    ) -> GraceExportAction {
        GraceExportAction(
            format: .pdf,
            tintColor: tintColor,
            accessibilityIdentifier: accessibilityIdentifier,
            generate: generate
        )
    }
}

/// Configuration model for one exportable dataset card in `GraceExportView`.
public struct GraceExportItem: Identifiable {
    public let id: String
    public let title: String
    public let description: String
    public let actions: [GraceExportAction]

    public init(
        id: String? = nil,
        title: String,
        description: String,
        actions: [GraceExportAction]
    ) {
        self.id = id ?? title
        self.title = title
        self.description = description
        self.actions = actions
    }

    /// Convenience initializer for the standard CSV + PDF pair.
    public init(
        id: String? = nil,
        title: String,
        description: String,
        csvColor: Color = .blue,
        pdfColor: Color = .green,
        csvAction: @escaping @MainActor () async throws -> URL,
        pdfAction: @escaping @MainActor () async throws -> URL
    ) {
        self.init(
            id: id,
            title: title,
            description: description,
            actions: [
                .csv(tintColor: csvColor, generate: csvAction),
                .pdf(tintColor: pdfColor, generate: pdfAction)
            ]
        )
    }
}

/// Reusable, localized export screen presenting `GraceExportCard` rows and an iPad-safe share sheet.
///
/// Designed to be pushed inside a host `NavigationStack` (do not wrap its body in another `NavigationStack`).
public struct GraceExportView: View {
    public let items: [GraceExportItem]
    public let navigationTitle: String
    public let isLocked: Bool
    public let showsLockIndicatorWhenLocked: Bool
    public let onLockedAction: (() -> Void)?

    @State private var exportedFile: GraceExportedFile?
    @State private var isGenerating = false
    @State private var errorMessage: String?

    public init(
        items: [GraceExportItem],
        navigationTitle: String? = nil,
        isLocked: Bool = false,
        showsLockIndicatorWhenLocked: Bool = false,
        onLockedAction: (() -> Void)? = nil
    ) {
        self.items = items
        self.navigationTitle = navigationTitle
            ?? NSLocalizedString(Constants.StringKeys.exportNavigationTitle, bundle: .module, comment: "")
        self.isLocked = isLocked
        self.showsLockIndicatorWhenLocked = showsLockIndicatorWhenLocked
        self.onLockedAction = onLockedAction
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                ForEach(items) { item in
                    GraceExportCard(
                        item: item,
                        isLocked: isLocked && showsLockIndicatorWhenLocked,
                        isDisabled: isGenerating,
                        onSelectAction: { action in
                            handleAction(action)
                        }
                    )
                }
                Spacer(minLength: 20)
            }
            .padding(.horizontal)
            .padding(.top, 12)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .scrollContentBackground(.hidden)
        .background(Color(UIColor.systemBackground))
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isGenerating {
                ZStack {
                    Color.black.opacity(0.18).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(NSLocalizedString(Constants.StringKeys.exportGenerating, bundle: .module, comment: ""))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .sheet(item: $exportedFile) { file in
            GraceActivityView(activityItems: [file.url])
        }
        .alert(
            NSLocalizedString(Constants.StringKeys.exportErrorTitle, bundle: .module, comment: ""),
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button(NSLocalizedString(Constants.StringKeys.exportErrorOK, bundle: .module, comment: ""), role: .cancel) {
                errorMessage = nil
            }
        } message: {
            Text(errorMessage ?? NSLocalizedString(Constants.StringKeys.exportErrorMessage, bundle: .module, comment: ""))
        }
    }

    private func handleAction(_ action: GraceExportAction) {
        if isLocked {
            onLockedAction?()
            return
        }
        guard !isGenerating else { return }

        isGenerating = true
        Task { @MainActor in
            defer { isGenerating = false }
            do {
                let url = try await action.generate()
                exportedFile = GraceExportedFile(url: url, format: action.format)
            } catch {
                GraceLogger.error("Export failed for \(action.format.rawValue): \(error.localizedDescription)")
                errorMessage = NSLocalizedString(Constants.StringKeys.exportErrorMessage, bundle: .module, comment: "")
            }
        }
    }
}

/// Card view displaying a dataset title, description, and horizontal export format buttons.
public struct GraceExportCard: View {
    public let item: GraceExportItem
    public let isLocked: Bool
    public let isDisabled: Bool
    public let onSelectAction: (GraceExportAction) -> Void

    @Environment(\.colorScheme) private var colorScheme

    public init(
        item: GraceExportItem,
        isLocked: Bool = false,
        isDisabled: Bool = false,
        onSelectAction: @escaping (GraceExportAction) -> Void
    ) {
        self.item = item
        self.isLocked = isLocked
        self.isDisabled = isDisabled
        self.onSelectAction = onSelectAction
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(item.title)
                .font(.headline)
                .foregroundColor(.primary)

            Text(item.description)
                .font(.subheadline)
                .foregroundColor(.secondary)

            HStack(spacing: 15) {
                ForEach(item.actions) { action in
                    ExportButton(
                        action: action,
                        isLocked: isLocked,
                        onTap: { onSelectAction(action) }
                    )
                    .disabled(isDisabled)
                }
            }
        }
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(15)
        .shadow(color: shadowColor, radius: 5, x: 0, y: 3)
    }

    private var shadowColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.05)
    }

    private struct ExportButton: View {
        let action: GraceExportAction
        let isLocked: Bool
        let onTap: () -> Void

        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            Button(action: onTap) {
                HStack(spacing: 6) {
                    Label(action.title, systemImage: action.systemImage)
                    if isLocked {
                        Image(systemName: "lock.fill")
                            .font(.caption2.weight(.bold))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(buttonBackground)
                .foregroundColor(buttonForeground)
                .cornerRadius(10)
            }
            .accessibilityIdentifier(action.accessibilityIdentifier ?? "export_button_\(action.id)")
        }

        private var buttonBackground: Color {
            colorScheme == .dark ? action.tintColor.opacity(0.3) : action.tintColor.opacity(0.15)
        }

        private var buttonForeground: Color {
            colorScheme == .dark ? .white : action.tintColor
        }
    }
}

/// Reusable Settings `NavigationLink` row for navigating to an app's Export Data screen.
public struct GraceExportSettingsLink<Destination: View>: View {
    private let title: String
    private let systemImage: String
    private let iconBackgroundColor: Color?
    private let showsProBadge: Bool
    private let proBadgeColor: Color
    private let destination: () -> Destination

    public init(
        title: String? = nil,
        systemImage: String = "square.and.arrow.up",
        iconBackgroundColor: Color? = nil,
        showsProBadge: Bool = false,
        proBadgeColor: Color = .orange,
        @ViewBuilder destination: @escaping () -> Destination
    ) {
        self.title = title
            ?? NSLocalizedString(Constants.StringKeys.exportNavigationTitle, bundle: .module, comment: "")
        self.systemImage = systemImage
        self.iconBackgroundColor = iconBackgroundColor
        self.showsProBadge = showsProBadge
        self.proBadgeColor = proBadgeColor
        self.destination = destination
    }

    public var body: some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                if let iconBackgroundColor {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(iconBackgroundColor)
                            .frame(width: 30, height: 30)

                        Image(systemName: systemImage)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    Text(title)
                } else {
                    Label(title, systemImage: systemImage)
                }

                if showsProBadge {
                    Spacer()
                    HStack(spacing: 3) {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(NSLocalizedString("subscription.pro_badge", bundle: .module, comment: ""))
                            .font(.system(size: 9, weight: .heavy, design: .rounded))
                    }
                    .foregroundColor(proBadgeColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(proBadgeColor.opacity(0.14)))
                }
            }
        }
    }
}

/// Wraps modal sheet content in a `NavigationStack` with a localized top-right `"Done"` button.
/// Useful inside enum-driven `.sheet(item:)` switches where `.graceExportSheet` cannot wrap the outer modifier.
public struct GraceNavigationSheetContainer<Content: View>: View {
    @Environment(\.dismiss) private var dismiss

    private let onDismiss: (() -> Void)?
    private let content: Content

    public init(
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.onDismiss = onDismiss
        self.content = content()
    }

    public var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(NSLocalizedString(Constants.StringKeys.shareDone, bundle: .module, comment: "")) {
                            if let onDismiss {
                                onDismiss()
                            } else {
                                dismiss()
                            }
                        }
                    }
                }
        }
    }
}

public extension View {
    /// Presents an export screen inside a modal `NavigationStack` with a localized `"Done"` button.
    func graceExportSheet<Destination: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Destination
    ) -> some View {
        sheet(isPresented: isPresented) {
            GraceNavigationSheetContainer(onDismiss: { isPresented.wrappedValue = false }) {
                content()
            }
        }
    }

    /// Presents an item-driven export screen inside a modal `NavigationStack` with a localized `"Done"` button.
    func graceExportSheet<Item: Identifiable, Destination: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Destination
    ) -> some View {
        sheet(item: item) { activeItem in
            GraceNavigationSheetContainer(onDismiss: { item.wrappedValue = nil }) {
                content(activeItem)
            }
        }
    }
}
#endif
