import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct ResultView: View {
    @Binding var path: [AppRoute]
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var viewModel: ResultViewModel
    @State private var isRenamePromptPresented = false
    @State private var renameDraft = ""
    @State private var shareItem: ExportItem?
    @State private var filesItem: ExportItem?
    @State private var isFinishing = false
    @State private var finishedImports: Set<URL> = []
    @State private var hasAppeared = false
    @State private var previewWidth: CGFloat = 0
    private let fromHistory: Bool
    private let onConvertAnother: (() -> Void)?

    init(
        input: MediaFile,
        config: ConversionConfig,
        result: ConversionResult,
        fromHistory: Bool,
        path: Binding<[AppRoute]>,
        onConvertAnother: (() -> Void)? = nil
    ) {
        self._path = path
        self.fromHistory = fromHistory
        self.onConvertAnother = onConvertAnother
        self._viewModel = State(initialValue: ResultViewModel(
            input: input, config: config, result: result,
            baseName: ConversionHistoryStore.shared.outputBaseName(forResult: result.id)
        ))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                successHeader

                if usesWideOutputLayout {
                    HStack(alignment: .top, spacing: 24) {
                        previewCard
                            .frame(minWidth: 300, maxWidth: 440)
                        VStack(spacing: 24) {
                            sizeCard
                            fileCard
                        }
                    }
                } else {
                    sizeCard
                    previewCard
                    fileCard
                }
            }
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background { AmbientBackground() }
        .overlay {
            if viewModel.isBusy {
                ZStack {
                    Color.black.opacity(0.18)
                        .ignoresSafeArea()

                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                            .tint(Theme.tint)
                        Text(viewModel.isSavingToPhotos ? "Saving…" : "Copying…")
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                    }
                    .frame(width: 150, height: 130)
                    .glassSurface(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(viewModel.isSavingToPhotos ? "Saving converted file" : "Copying converted file")
                }
                .transition(.opacity)
            }
        }
        .floatingBottomBar {
            actionBar
        }
        .onDisappear {
            guard isFinishing, !fromHistory else { return }
            // Keep the preview's files available while Done animates this
            // screen away. Another import may already be underway.
            for url in finishedImports { ImportStorage.remove(url) }
            try? FileManager.default.removeItem(at: viewModel.result.url)
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: goBack) {
                    Image(systemName: "chevron.left")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(Theme.tint)
                }
                .disabled(isFinishing || viewModel.isBusy)
                .accessibilityLabel(fromHistory ? "Back to History" : "Back to conversion settings")
            }

            ToolbarItem(placement: .confirmationAction) {
                Button(action: finish) {
                    Text("Done")
                        .fontWeight(.semibold)
                }
                .disabled(isFinishing || viewModel.isBusy)
                .accessibilityLabel("Done")
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onEnded { gesture in
                    guard gesture.startLocation.x <= 24,
                          gesture.translation.width >= 80,
                          gesture.translation.width > abs(gesture.translation.height) * 1.5 else { return }
                    // The settings screen owns its back navigation too. Avoid
                    // starting a UIKit interactive pop that it would interrupt.
                    goBack()
                }
        )
#if canImport(UIKit)
        .background(ConvertBackNavigationGuard(isActive: true).frame(width: 0, height: 0))
#endif
        .alert("Action Failed", isPresented: Binding(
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
        .onChange(of: viewModel.didCopyToPasteboard) { _, didCopy in
            if didCopy { AccessibilityNotification.Announcement("Copied to clipboard").post() }
        }
        .onChange(of: viewModel.savedDestination) { _, destination in
            if let destination { AccessibilityNotification.Announcement(destination.confirmation).post() }
        }
        .alert("Rename File", isPresented: $isRenamePromptPresented) {
            TextField("Filename", text: $renameDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {
                Haptics.impact(.light)
            }
            Button("Apply") {
                Haptics.impact(.light)
                viewModel.applyFilenameEdit(renameDraft)
                ConversionHistoryStore.shared.rename(resultID: viewModel.result.id, to: viewModel.editableBaseName)
            }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
        }
        .sheet(item: $filesItem) { item in
            FilesExporter(url: item.url) { viewModel.confirmSave(to: .files) }
                .ignoresSafeArea()
        }
    }

    private var successHeader: some View {
        let largeText = dynamicTypeSize.isAccessibilitySize
        let layout = largeText
            ? AnyLayout(HStackLayout(spacing: 10))
            : AnyLayout(VStackLayout(spacing: 10))
        return layout {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: largeText ? 36 : 56, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, fromHistory ? Theme.tint : Theme.success)
                .symbolEffect(.bounce, value: hasAppeared)
                .accessibilityHidden(true)

            Text(fromHistory ? "Saved Conversion" : "Conversion Complete")
                .font(largeText ? .headline : .title2.bold())
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(largeText ? .leading : .center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .onAppear { hasAppeared = true }
        .accessibilityElement(children: .combine)
    }

    private var previewCard: some View {
        MediaPreview(
            url: viewModel.result.url,
            category: viewModel.result.outputFormat.category,
            compact: true,
            showsChrome: false,
            preferredHeight: previewHeight
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.media, style: .continuous))
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { previewWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in previewWidth = width }
            }
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityLabel("Preview converted file")
    }

    /// Before and after, with the change as a colored badge.
    private var sizeCard: some View {
        let comparison = viewModel.sizeComparison

        return VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    CardHeader(title: "File Size")
                    Spacer(minLength: 8)
                    changeBadge(comparison)
                }
                VStack(alignment: .leading, spacing: 8) {
                    CardHeader(title: "File Size")
                    changeBadge(comparison)
                }
            }

            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 12) {
                        accessibleSizeRow("Before", value: comparison.before)
                        accessibleSizeRow("After", value: comparison.after)
                    }
                } else {
                    HStack(alignment: .center, spacing: 12) {
                        sizeColumn("Before", value: comparison.before)
                        Image(systemName: "arrow.right")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.textTertiary)
                            .accessibilityHidden(true)
                        sizeColumn("After", value: comparison.after, alignment: .trailing)
                    }
                }
            }

            if let note = viewModel.missedTargetNote {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(Theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .surfaceCard(padding: 18)
        .accessibilityElement(children: .combine)
    }

    private func accessibleSizeRow(_ title: String, value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.footnote).foregroundStyle(Theme.textMuted)
                Spacer(minLength: 0)
                Text(value).font(.headline).monospacedDigit().foregroundStyle(Theme.text)
            }
            sizeColumn(title, value: value)
        }
    }

    private func changeBadge(_ comparison: ResultSizeComparison) -> some View {
        let color = changeColor(comparison.direction)
        return HStack(spacing: 4) {
            switch comparison.direction {
            case .smaller:
                Image(systemName: "arrow.down")
            case .larger:
                Image(systemName: "arrow.up")
            case .unchanged, .unavailable:
                EmptyView()
            }
            Text(comparison.change)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.14), in: Capsule())
    }

    private func sizeColumn(_ title: String, value: String, alignment: HorizontalAlignment = .leading) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(Theme.textMuted)
            Text(value)
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }

    private func changeColor(_ direction: ResultSizeComparison.Direction) -> Color {
        switch direction {
        case .smaller: Theme.success
        case .larger: .orange
        case .unchanged, .unavailable: Theme.textMuted
        }
    }

    private var fileCard: some View {
        // Beside the button, large text leaves the name too narrow to read.
        let headerLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))

        return VStack(alignment: .leading, spacing: 0) {
            headerLayout {
                VStack(alignment: .leading, spacing: 2) {
                    CardHeader(title: "Output")
                    Text(viewModel.exportFilename)
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    Haptics.impact(.light)
                    renameDraft = viewModel.editableBaseName
                    isRenamePromptPresented = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .foregroundStyle(Theme.tint)
                        .background(Theme.secondaryFill, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel("Rename output file")
            }
            .padding(.bottom, 10)

            outputDetails
        }
        .surfaceCard(padding: 18)
    }

    private var outputDetails: some View {
        let rows = MetadataFormatter.summaryRows(for: viewModel.result)
        let isLargeText = dynamicTypeSize.isAccessibilitySize
        let rowLayout = isLargeText
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))

        return VStack(spacing: 0) {
            ForEach(rows) { row in
                Divider()
                rowLayout {
                    Text(row.label)
                    Text(row.value)
                        .font(.body.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(isLargeText ? .leading : .trailing)
                        .frame(maxWidth: .infinity, alignment: isLargeText ? .leading : .trailing)
                }
                .font(.body)
                .foregroundStyle(Theme.textMuted)
                .padding(.vertical, 11)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var actionBar: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        return GlassGroup(spacing: 10) {
            layout {
                saveAction
                secondaryActions
            }
        }
        .disabled(isFinishing || viewModel.isBusy)
        .frame(maxWidth: 560)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var secondaryActions: some View {
        HStack(spacing: 10) {
            Button {
                shareResult()
            } label: {
                secondaryActionLabel("Share", systemImage: "square.and.arrow.up")
            }
            .glassButtonStyle()
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(Theme.tint)
            .accessibilityLabel("Share converted file")

            if viewModel.canCopyToPasteboard {
                copyAction
            }
        }
    }

    /// Photos and videos offer both places; audio and WebM can only go to Files.
    private var saveAction: some View {
        Group {
            if viewModel.canSaveToPhotos {
                Menu {
                    Button {
                        Haptics.impact(.light)
                        Task { await viewModel.saveToPhotos() }
                    } label: {
                        Label("Save to Photos", systemImage: "photo.on.rectangle")
                    }
                    Button(action: saveToFiles) {
                        Label("Save to Files", systemImage: "folder")
                    }
                } label: {
                    saveLabel("Save")
                }
            } else {
                Button(action: saveToFiles) {
                    saveLabel(dynamicTypeSize.isAccessibilitySize ? "Save" : "Save to Files")
                }
                .accessibilityLabel(viewModel.savedDestination == nil ? "Save to Files" : "Saved")
            }
        }
        .glassButtonStyle(prominent: true)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(Theme.tint)
    }

    private func saveLabel(_ title: String) -> some View {
        PrimaryActionLabel(
            title: viewModel.savedDestination == nil ? title : "Saved",
            systemImage: viewModel.savedDestination == nil ? "square.and.arrow.down" : "checkmark"
        )
        .contentTransition(.symbolEffect(.replace))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func secondaryActionLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .contentTransition(.symbolEffect(.replace))
            .font(.headline)
            .labelStyle(.iconOnly)
            .frame(minWidth: 30, minHeight: 30)
    }

    private var copyAction: some View {
        Button {
            Haptics.impact(.light)
            Task {
                await viewModel.copyToPasteboard()
            }
        } label: {
            secondaryActionLabel(viewModel.didCopyToPasteboard ? "Copied" : "Copy",
                                 systemImage: viewModel.didCopyToPasteboard ? "checkmark" : "doc.on.doc")
        }
        .glassButtonStyle()
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(Theme.tint)
        .accessibilityLabel("Copy file to clipboard")
    }

    /// Fits the output's shape so wide media doesn't sit in a tall letterbox.
    private var previewHeight: CGFloat {
        let maximum: CGFloat = usesWideOutputLayout ? 380 : 320
        guard viewModel.result.outputFormat.category != .audio else { return 200 }
        guard let dimensions = viewModel.result.dimensions,
              dimensions.width > 0, dimensions.height > 0, previewWidth > 0 else { return 260 }
        let fitted = (previewWidth - 4) * dimensions.height / dimensions.width + 4
        return min(maximum, max(180, fitted.rounded()))
    }

    private var usesWideOutputLayout: Bool {
        horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
    }

    private func goBack() {
        guard !isFinishing, !viewModel.isBusy,
              let last = path.last,
              case .result(_, _, let result, _) = last,
              result.id == viewModel.result.id else { return }
        Haptics.impact(.light)
        withAnimation {
            _ = path.removeLast()
        }
    }

    private func finish() {
        guard !isFinishing else { return }
        if !fromHistory {
            // The result can use a trimmed copy or a Live Photo component.
            finishedImports.insert(viewModel.input.url)
            for case .inputDetail(let original) in path {
                finishedImports.insert(original.url)
                if let movie = original.livePhoto?.movieURL { finishedImports.insert(movie) }
            }
        }
        isFinishing = true
        Haptics.impact(.medium)
        withAnimation {
            if let onConvertAnother {
                onConvertAnother()
            } else {
                path.removeAll()
            }
        }
    }

    private func shareResult() {
        Haptics.impact(.light)
        shareItem = stageExport(purpose: "sharing")
    }

    private func saveToFiles() {
        Haptics.impact(.light)
        filesItem = stageExport(purpose: "saving")
    }

    /// A copy under the name the user chose, for the system sheets to read.
    private func stageExport(purpose: String) -> ExportItem? {
        do {
            return ExportItem(url: try viewModel.prepareShareFileURL())
        } catch {
            viewModel.errorMessage = "Couldn't prepare the file for \(purpose)."
            DiagnosticsLog.shared.record(
                error: error,
                context: "Stage converted file for \(purpose)",
                metadata: [
                    "Export filename": viewModel.exportFilename,
                    "Output format": viewModel.result.outputFormat.displayName,
                    "Output bytes": String(viewModel.result.sizeOnDisk)
                ]
            )
            Haptics.error()
            return nil
        }
    }

}

private struct ExportItem: Identifiable {
    let id = UUID()
    let url: URL
}

#if canImport(UIKit)
private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// The system "Save to Files" browser.
private struct FilesExporter: UIViewControllerRepresentable {
    let url: URL
    let onSave: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onSave: onSave) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onSave: () -> Void

        init(onSave: @escaping () -> Void) { self.onSave = onSave }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onSave()
        }
    }
}
#endif

#Preview("Result · Compact · Light", traits: .fixedLayout(width: 390, height: 844)) {
    NavigationStack {
        ResultView(
            input: MediaFile(
                url: URL(fileURLWithPath: "/tmp/input.mp4"),
                originalFilename: "input.mp4",
                category: .video,
                sizeOnDisk: 5_400_000,
                containerFormat: "mp4"
            ),
            config: ConversionConfig(outputFormat: .mp4_h264),
            result: ConversionResult(
                url: URL(fileURLWithPath: "/tmp/output.mp4"),
                outputFormat: .mp4_h264,
                sizeOnDisk: 1_800_000
            ),
            fromHistory: false,
            path: .constant([])
        )
    }
    .environment(\.horizontalSizeClass, .compact)
    .preferredColorScheme(.light)
}

#Preview("Result · Regular · Dark", traits: .fixedLayout(width: 1_024, height: 768)) {
    NavigationStack {
        ResultView(
            input: MediaFile(
                url: URL(fileURLWithPath: "/tmp/input.mp4"),
                originalFilename: "input.mp4",
                category: .video,
                sizeOnDisk: 5_400_000,
                dimensions: CGSize(width: 1_920, height: 1_080),
                duration: 42,
                fps: 30,
                bitrate: 8_000_000,
                audioBitrate: 192_000,
                videoCodec: "h264",
                audioCodec: "aac",
                containerFormat: "mp4"
            ),
            config: ConversionConfig(outputFormat: .mp4_h264),
            result: ConversionResult(
                url: URL(fileURLWithPath: "/tmp/output.mp4"),
                outputFormat: .mp4_h264,
                sizeOnDisk: 1_800_000,
                dimensions: CGSize(width: 1_280, height: 720),
                duration: 42,
                fps: 30,
                bitrate: 2_500_000,
                audioBitrate: 128_000,
                videoCodec: "h264",
                audioCodec: "aac"
            ),
            fromHistory: false,
            path: .constant([])
        )
    }
    .environment(\.horizontalSizeClass, .regular)
    .preferredColorScheme(.dark)
}

#Preview("Result · Long Filename", traits: .fixedLayout(width: 390, height: 844)) {
    NavigationStack {
        ResultView(
            input: MediaFile(
                url: URL(fileURLWithPath: "/tmp/input.mp4"),
                originalFilename: "Family Vacation — Lake Michigan Sunset — Final Edited Version With Captions.mp4",
                category: .video,
                sizeOnDisk: 92_400_000,
                dimensions: CGSize(width: 3_840, height: 2_160),
                duration: 184,
                fps: 60,
                bitrate: 18_000_000,
                audioBitrate: 256_000,
                videoCodec: "hevc",
                audioCodec: "aac",
                containerFormat: "mp4"
            ),
            config: ConversionConfig(outputFormat: .mp4_h264),
            result: ConversionResult(
                url: URL(fileURLWithPath: "/tmp/long-output.mp4"),
                outputFormat: .mp4_h264,
                sizeOnDisk: 24_800_000,
                dimensions: CGSize(width: 1_920, height: 1_080),
                duration: 184,
                fps: 30,
                bitrate: 5_000_000,
                audioBitrate: 128_000,
                videoCodec: "h264",
                audioCodec: "aac"
            ),
            fromHistory: false,
            path: .constant([])
        )
    }
    .environment(\.horizontalSizeClass, .compact)
    .environment(\.dynamicTypeSize, .accessibility2)
    .preferredColorScheme(.light)
}
