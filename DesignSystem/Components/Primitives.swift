import QuickLook
import QuickLookThumbnailing
import SwiftUI
import UIKit

// MARK: - Surfaces

struct CardModifier: ViewModifier {
    var padding: CGFloat = Theme.Spacing.l
    var radius: CGFloat = Theme.Radius.large

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.separator, lineWidth: 0.75)
            }
    }
}

extension View {
    func card(padding: CGFloat = Theme.Spacing.l, radius: CGFloat = Theme.Radius.large) -> some View {
        modifier(CardModifier(padding: padding, radius: radius))
    }

    /// Standard page background used by every screen.
    func screenBackground() -> some View {
        background(Theme.background.ignoresSafeArea())
    }
}

/// Rounded-square symbol tile, like Settings icons but tinted softly.
struct IconTile: View {
    let symbol: String
    var tint: Color = Theme.tint
    var size: CGFloat = 36
    var filled = false

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(filled ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.12)))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(filled ? Theme.onPrimary : tint)
                    .symbolRenderingMode(.monochrome)
            }
            .accessibilityHidden(true)
    }
}

struct SectionHeader: View {
    let title: String
    var detail: String?
    var action: (title: String, run: () -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.text)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textMuted)
                }
            }
            Spacer()
            if let action {
                Button(action.title, action: action.run)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.tint)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Theme.onPrimary)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.primary.opacity(isEnabled ? 1 : 0.35), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(Theme.primary)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .strokeBorder(Theme.separator, lineWidth: 1)
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

/// Small rounded action used in rows of quick actions (Files, Photos, Paste…).
struct QuickActionLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Theme.tint)
                .frame(height: 22)
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 64)
        .background(Theme.surfaceSunken, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .contentShape(Rectangle())
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

// MARK: - Tool presentation

struct ToolRowLabel: View {
    let tool: ToolDefinition
    var showsChevron = true

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            IconTile(symbol: tool.symbol, tint: Theme.tint(for: tool.category), size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(tool.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.text)
                Text(tool.summary)
                    .font(.footnote)
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textFaint)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(tool.summary)
    }
}

struct ToolTile: View {
    let tool: ToolDefinition

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            IconTile(symbol: tool.symbol, tint: Theme.tint(for: tool.category), size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(tool.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(tool.summary)
                    .font(.caption)
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14, radius: Theme.Radius.large)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct CategoryRowLabel: View {
    let category: ToolCategory

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            IconTile(symbol: category.symbol, tint: Theme.tint(for: category), size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(category.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.text)
                Text(category.summary)
                    .font(.footnote)
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Text("\(ToolCatalog.tools(in: category).count)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.textFaint)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.textFaint)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A format badge like "PDF" or "DOCX".
struct FormatBadge: View {
    let text: String
    var tint: Color = Theme.tint

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .tracking(0.3)
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

// MARK: - Files

/// QuickLook-generated thumbnail with a symbol fallback.
struct FileThumbnail: View {
    let url: URL
    var size: CGSize = CGSize(width: 44, height: 44)
    var format: FileFormat?

    @State private var image: UIImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Theme.surfaceSunken)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(2)
            } else {
                Image(systemName: (format ?? FileFormat(url: url))?.symbolName ?? "doc")
                    .font(.system(size: size.width * 0.38))
                    .foregroundStyle(Theme.textFaint)
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: 0.5)
        }
        .task(id: url) {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: displayScale, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).uiImage
        }
        .accessibilityHidden(true)
    }
}

struct QuickLookPreview: UIViewControllerRepresentable {
    let urls: [URL]
    var initialIndex = 0

    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        controller.currentPreviewItemIndex = initialIndex
        return UINavigationController(rootViewController: controller)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(urls: urls) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let urls: [URL]
        init(urls: [URL]) { self.urls = urls }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { urls.count }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { urls[index] as NSURL }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Presents the system "Save to Files" exporter for one or more files.
struct DocumentExporter: UIViewControllerRepresentable {
    let urls: [URL]
    var onFinish: (Bool) -> Void = { _ in }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onFinish: (Bool) -> Void
        init(onFinish: @escaping (Bool) -> Void) { self.onFinish = onFinish }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onFinish(true) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onFinish(false) }
    }
}

struct IdentifiableURLs: Identifiable {
    let id = UUID()
    let urls: [URL]
    var index = 0
}

/// Footnote-style reassurance that processing never leaves the device.
struct PrivacyNote: View {
    var body: some View {
        Label {
            Text("Everything runs on your device. Files are never uploaded.")
        } icon: {
            Image(systemName: "lock.shield")
        }
        .font(.footnote)
        .foregroundStyle(Theme.textMuted)
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }
}
