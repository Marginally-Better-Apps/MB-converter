import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @Binding var path: [AppRoute]
    var constrainedWidth = true

    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel = HomeViewModel()
    @State private var history = ConversionHistoryStore.shared
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isFileImporterPresented = false
    @State private var isLinkImportPresented = false
    @State private var linkURLText = ""
    @State private var isSettingsPresented = false
    @State private var isDropTargeted = false
    @State private var pasteboardRefreshTimer = Timer.publish(every: 0.6, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                sourceGrid

                if !history.entries.isEmpty {
                    recentSection
                }

                VStack(alignment: .leading, spacing: 14) {
                    SectionHeader(title: "Formats")
                    formatCatalog
                }
            }
            .frame(maxWidth: constrainedWidth ? 560 : .infinity)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(AmbientBackground())
        .overlay {
            if isDropTargeted {
                dropOverlay
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if viewModel.isImporting {
                importStatusView
                    .padding(.horizontal, Theme.Spacing.screen)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: viewModel.isImporting)
        .animation(.easeInOut(duration: 0.18), value: isDropTargeted)
        .navigationTitle("MB Converter")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Haptics.impact(.light)
                    isSettingsPresented = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    openHistory()
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                }
                .accessibilityLabel("Conversion history")
            }
        }
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: Self.allowedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            handleFileImporter(result)
        }
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task {
                await importPhoto(item)
                selectedPhotoItem = nil
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                viewModel.refreshPasteboard()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
            viewModel.refreshPasteboard()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.removedNotification)) { _ in
            viewModel.refreshPasteboard()
        }
        .onReceive(pasteboardRefreshTimer) { _ in
            guard scenePhase == .active else { return }
            viewModel.refreshPasteboardIfNeeded()
        }
        .onAppear {
            viewModel.refreshPasteboard()
            history.refreshForCurrentSettings()
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            Haptics.impact(.medium)
            Task { await importFile(url) }
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .alert("Import Failed", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                Haptics.impact(.light)
                viewModel.errorMessage = nil
            }
        } message: {
            Text(viewModel.errorMessage ?? "Please try again.")
        }
        .alert("Import from Link", isPresented: $isLinkImportPresented) {
            TextField("https://example.com/video.mp4", text: $linkURLText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .textContentType(.URL)
            Button("Cancel", role: .cancel) {
                Haptics.impact(.light)
                linkURLText = ""
            }
            Button("Download") {
                Haptics.impact(.medium)
                let text = linkURLText
                linkURLText = ""
                Task { await importFromRemoteLink(text) }
            }
        }
        .sheet(isPresented: $isSettingsPresented) {
            SettingsView()
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Sources

    private var sourceGrid: some View {
        GlassGroup(spacing: 12) {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
            spacing: 12
        ) {
            PhotosPicker(
                selection: $selectedPhotoItem,
                matching: .any(of: [.images, .videos]),
                preferredItemEncoding: .current
            ) {
                SourceTile(title: "Photos", symbol: "photo.on.rectangle.angled", tint: .blue)
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded { Haptics.impact(.light) })
            .accessibilityLabel("Import from Photos")

            Button {
                Haptics.impact(.light)
                isFileImporterPresented = true
            } label: {
                SourceTile(title: "Files", symbol: "folder.fill", tint: .cyan)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Import from Files")

            Button {
                Haptics.impact(.light)
                linkURLText = ""
                isLinkImportPresented = true
            } label: {
                SourceTile(title: "Link", symbol: "link", tint: .green)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Import file from web link")
            .accessibilityHint("Downloads a supported media file up to 150 megabytes.")

            Button {
                Haptics.impact(.light)
                Task { await importPasteboard() }
            } label: {
                SourceTile(
                    title: viewModel.pasteboardImportLabel.map { "Paste \($0)" } ?? "Paste",
                    symbol: "doc.on.clipboard.fill",
                    tint: .orange,
                    isAvailable: viewModel.pasteboardImportLabel != nil
                )
            }
            .buttonStyle(.plain)
            .disabled(viewModel.pasteboardImportLabel == nil)
            .accessibilityLabel(
                viewModel.pasteboardImportLabel.map { "Paste \($0) from clipboard" } ?? "Paste from clipboard"
            )
        }
        }
        .disabled(viewModel.isImporting)
    }

    // MARK: - Recent

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Recent") {
                Button("See All") { openHistory() }
                    .font(.subheadline.weight(.semibold))
                    .glassButtonStyle()
                    .controlSize(.small)
                    .tint(Theme.primary)
            }

            VStack(spacing: 0) {
                let recent = Array(history.entries.prefix(3))
                ForEach(recent) { entry in
                    Button {
                        Haptics.impact(.light)
                        path.append(.result(entry.input, entry.config, entry.result, fromHistory: true))
                    } label: {
                        HistoryRowContent(entry: entry, thumbnailSize: 46)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)

                    if entry.id != recent.last?.id {
                        Divider().padding(.leading, 74)
                    }
                }
            }
            .glassSurface(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
    }

    // MARK: - Formats

    private var formatCatalog: some View {
        VStack(alignment: .leading, spacing: 0) {
            let groups = FormatCatalogGroup.all
            ForEach(groups) { group in
                HStack(alignment: .top, spacing: 14) {
                    IconBadge(symbol: group.category.symbol, tint: group.category.tint, size: 32)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group.category.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.text)
                        FlowLayout(spacing: 6, lineSpacing: 6) {
                            ForEach(group.formats) { format in
                                CapsuleTag(text: format.shortName + (format == .mp4_hevc ? " HEVC" : ""), tint: group.category.tint)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
                .accessibilityElement(children: .combine)

                if group.id != groups.last?.id {
                    Divider().padding(.leading, 60)
                }
            }
        }
        .glassSurface(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    // MARK: - Overlays

    private var dropOverlay: some View {
        ZStack {
            Theme.primary.opacity(0.08).ignoresSafeArea()
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Theme.primary, style: StrokeStyle(lineWidth: 2.5, dash: [10, 8]))
                .padding(16)
            VStack(spacing: 12) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(Theme.primary)
                Text("Drop to Import")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.text)
            }
            .padding(28)
            .floatingGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var importStatusView: some View {
        if let progress = viewModel.remoteDownloadProgress {
            DownloadProgressPrompt(progress: progress)
        } else {
            HStack(spacing: 12) {
                ProgressView()
                    .tint(Theme.primary)
                Text("Preparing your file…")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .floatingGlass(in: Capsule())
        }
    }

    private struct DownloadProgressPrompt: View {
        let progress: RemoteDownloadProgress

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label("Downloading", systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.text)

                    Spacer()

                    if let fraction = progress.fractionCompleted {
                        Text(percentText(for: fraction))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.primary)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }

                ProgressView(value: progress.displayFraction, total: 1)
                    .progressViewStyle(.linear)
                    .tint(Theme.primary)
                    .accessibilityLabel("Download progress")
                    .accessibilityValue(
                        progress.fractionCompleted.map { percentText(for: $0) } ?? byteText
                    )

                Text(byteText)
                    .font(.caption)
                    .foregroundStyle(Theme.textMuted)
                    .monospacedDigit()
            }
            .padding(16)
            .frame(maxWidth: 480)
            .floatingGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }

        private var byteText: String {
            let received = Self.byteFormatter.string(fromByteCount: progress.bytesReceived)
            if let totalBytes = progress.totalBytes {
                let total = Self.byteFormatter.string(fromByteCount: totalBytes)
                return "\(received) of \(total)"
            }
            return "\(received) downloaded"
        }

        private func percentText(for fraction: Double) -> String {
            "\(Int((fraction * 100).rounded()))%"
        }

        private static let byteFormatter: ByteCountFormatter = {
            let formatter = ByteCountFormatter()
            formatter.allowedUnits = [.useKB, .useMB, .useGB]
            formatter.countStyle = .file
            return formatter
        }()
    }

    // MARK: - Actions

    private func openHistory() {
        Haptics.impact(.light)
        ConversionHistoryStore.shared.refreshForCurrentSettings()
        path.append(.history)
    }

    private func handleFileImporter(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            Task { await importFile(url) }
        case .failure(let error):
            viewModel.errorMessage = error.localizedDescription
            Haptics.error()
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        if let media = await viewModel.importFromPhotos(item) {
            path.append(.inputDetail(media))
        }
    }

    private func importFile(_ url: URL) async {
        if let media = await viewModel.importFromFiles(url) {
            path.append(.inputDetail(media))
        }
    }

    private func importPasteboard() async {
        if let media = await viewModel.importFromPasteboard() {
            path.append(.inputDetail(media))
        }
    }

    private func importFromRemoteLink(_ raw: String) async {
        if let media = await viewModel.importFromRemoteLink(raw) {
            path.append(.inputDetail(media))
        }
    }

    private static var allowedContentTypes: [UTType] {
        [
            .image,
            .movie,
            .audio,
            UTType(filenameExtension: "webm") ?? .data,
            UTType(filenameExtension: "mkv") ?? .data,
            UTType(filenameExtension: "flac") ?? .data,
            UTType(filenameExtension: "opus") ?? .data,
            UTType(filenameExtension: "ogg") ?? .data
        ]
    }
}

// MARK: - Source tile

private struct SourceTile: View {
    let title: String
    let symbol: String
    let tint: Color
    var isAvailable = true

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: symbol, tint: isAvailable ? tint : .gray, size: 36)
            Text(title)
                .font(.headline)
                .foregroundStyle(isAvailable ? Theme.text : Theme.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .glassSurface(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous),
            interactive: isAvailable
        )
    }
}

// MARK: - Format catalog

private struct FormatCatalogGroup: Identifiable {
    let category: MediaCategory
    let formats: [OutputFormat]
    var id: MediaCategory { category }

    /// Registry-driven so the list only shows formats the bundled encoders can produce.
    static var all: [FormatCatalogGroup] {
        let exposed = Set(
            [MediaCategory.video, .audio, .image, .animatedImage]
                .flatMap { FormatMatrix.allowedOutputs(for: $0) }
                .filter { CodecCapability.canEncode($0) }
        )
        let order: [OutputFormat] = [
            .mp4_h264, .mp4_hevc, .mov, .webm,
            .m4a, .aac, .mp3, .wav, .flac, .ogg, .opus,
            .jpg, .png, .heic, .webpImage, .tiff,
            .gif
        ]
        return [MediaCategory.video, .audio, .image, .animatedImage].compactMap { category in
            let formats = order.filter { exposed.contains($0) && $0.category == category }
            return formats.isEmpty ? nil : FormatCatalogGroup(category: category, formats: formats)
        }
    }
}

// MARK: - Shared history row

/// Thumbnail + filename + output summary. Shared by Home's Recent list and History.
struct HistoryRowContent: View {
    let entry: ConversionHistoryEntry
    var thumbnailSize: CGFloat = 56

    var body: some View {
        HStack(spacing: 14) {
            MediaThumbnail(url: entry.result.url, category: entry.result.outputFormat.category)
                .frame(width: thumbnailSize, height: thumbnailSize)
                .clipShape(RoundedRectangle(cornerRadius: thumbnailSize * 0.24, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.input.originalFilename)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    Text(entry.result.outputFormat.displayName)
                    Text("·")
                    Text(MetadataFormatter.bytes(entry.result.sizeOnDisk))
                    if let saved = savingsText {
                        Text(saved)
                            .foregroundStyle(Theme.success)
                            .fontWeight(.semibold)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.textMuted)
                .lineLimit(1)
                Text(entry.createdAt, format: .relative(presentation: .named))
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }

    private var savingsText: String? {
        guard entry.input.sizeOnDisk > 0 else { return nil }
        let change = 1 - Double(entry.result.sizeOnDisk) / Double(entry.input.sizeOnDisk)
        let percent = Int(change * 100)
        return percent > 0 ? "−\(percent)%" : nil
    }
}

#Preview {
    NavigationStack {
        HomeView(path: .constant([]))
    }
}
