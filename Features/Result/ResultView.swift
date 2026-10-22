import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct ResultView: View {
    @Binding var path: [AppRoute]
    @State private var viewModel: ResultViewModel
    @State private var isRenamePromptPresented = false
    @State private var renameDraft = ""
    @State private var shareItem: ShareSheetItem?
    private let fromHistory: Bool

    init(
        input: MediaFile,
        config: ConversionConfig,
        result: ConversionResult,
        fromHistory: Bool,
        path: Binding<[AppRoute]>
    ) {
        self._path = path
        self.fromHistory = fromHistory
        self._viewModel = State(initialValue: ResultViewModel(input: input, config: config, result: result))
    }

    @State private var toastMessage: String?
    @State private var didAppear = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                successHeader
                    .padding(.top, 4)

                savingsCard

                fileCard
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(AmbientBackground(tint: viewModel.result.outputFormat.category.tint))
        .bottomBar {
            actionBar
        }
        .overlay {
            if viewModel.isCopyingToPasteboard {
                HStack(spacing: 12) {
                    ProgressView()
                        .tint(Theme.primary)
                    Text("Copying…")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .floatingGlass(in: Capsule())
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.snappy, value: viewModel.isCopyingToPasteboard)
        .toast($toastMessage)
        .navigationTitle(fromHistory ? "Conversion" : "Done")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Haptics.impact(.light)
                    goBackToSettings()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline.weight(.semibold))
                }
                .accessibilityLabel(fromHistory ? "Back to history" : "Back to settings")
            }
        }
#if canImport(UIKit)
        .background(ResultInteractivePopGestureEnabler().frame(width: 0, height: 0))
#endif
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.8).delay(0.1)) {
                didAppear = true
            }
        }
        .onChange(of: viewModel.didCopyToPasteboard) { _, didCopy in
            if didCopy {
                toastMessage = "Copied to Clipboard"
                viewModel.didCopyToPasteboard = false
            }
        }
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
        .alert("Rename File", isPresented: $isRenamePromptPresented) {
            TextField("Filename", text: $renameDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {
                Haptics.impact(.light)
            }
            Button("Rename") {
                Haptics.impact(.light)
                viewModel.applyFilenameEdit(renameDraft)
            }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Header

    private var successHeader: some View {
        VStack(spacing: 10) {
            Image(systemName: fromHistory ? "clock.badge.checkmark.fill" : "checkmark.circle.fill")
                .font(.system(size: 56, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, Theme.success.gradient)
                .symbolEffect(.bounce, value: didAppear)
                .shadow(color: Theme.success.opacity(0.3), radius: 12, y: 4)
            Text(fromHistory ? "From Your History" : "Conversion Complete")
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.text)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Savings

    private var beforeBytes: Int64 { viewModel.input.sizeOnDisk }
    private var afterBytes: Int64 { viewModel.result.sizeOnDisk }

    private var changePercent: Int? {
        guard beforeBytes > 0 else { return nil }
        // Truncate toward zero so we never overstate compression (e.g. 99.9% -> 99%, not 100%).
        return Int((1 - Double(afterBytes) / Double(beforeBytes)) * 100)
    }

    private var savingsCard: some View {
        let maxBytes = max(beforeBytes, afterBytes, 1)
        let isUnchanged = (changePercent ?? 0) == 0
        let isSmaller = afterBytes < beforeBytes
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isUnchanged ? "About the same size" : (isSmaller ? "You saved" : "Size increase"))
                        .font(.subheadline)
                        .foregroundStyle(Theme.textMuted)
                    Text(isUnchanged
                         ? MetadataFormatter.bytes(afterBytes)
                         : (isSmaller
                            ? MetadataFormatter.bytes(beforeBytes - afterBytes)
                            : "+\(MetadataFormatter.bytes(afterBytes - beforeBytes))"))
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        .foregroundStyle(isSmaller && !isUnchanged ? Theme.success : Theme.text)
                        .monospacedDigit()
                }
                Spacer()
                if let percent = changePercent, percent != 0 {
                    CapsuleTag(
                        text: percent >= 0 ? "−\(percent)%" : "+\(abs(percent))%",
                        symbol: percent >= 0 ? "arrow.down" : "arrow.up",
                        tint: percent >= 0 ? Theme.success : Theme.warning,
                        prominent: true
                    )
                }
            }

            VStack(spacing: 10) {
                sizeBar(
                    label: "Original",
                    bytes: beforeBytes,
                    fraction: Double(beforeBytes) / Double(maxBytes),
                    fill: AnyShapeStyle(Theme.textTertiary)
                )
                sizeBar(
                    label: viewModel.result.outputFormat.shortName,
                    bytes: afterBytes,
                    fraction: Double(afterBytes) / Double(maxBytes),
                    fill: AnyShapeStyle(viewModel.result.outputFormat.category.tint.gradient)
                )
            }
        }
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(viewModel.comparisonText.replacingOccurrences(of: "->", with: "to"))
    }

    private func sizeBar(label: String, bytes: Int64, fraction: Double, fill: AnyShapeStyle) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textMuted)
                Spacer()
                Text(MetadataFormatter.bytes(bytes))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .monospacedDigit()
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.fill)
                    Capsule()
                        .fill(fill)
                        .frame(width: max(8, proxy.size.width * (didAppear ? fraction : 0)))
                }
            }
            .frame(height: 10)
        }
    }

    // MARK: - File

    private var fileCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            MediaPreview(
                url: viewModel.result.url,
                category: viewModel.result.outputFormat.category,
                compact: false,
                showsChrome: false
            )
            .frame(maxWidth: .infinity)
            .background(
                viewModel.result.outputFormat.category == .video || viewModel.result.outputFormat.category == .audio
                ? Color.black : Theme.well
            )

            VStack(alignment: .leading, spacing: 14) {
                Button {
                    Haptics.impact(.light)
                    renameDraft = viewModel.editableBaseName
                    isRenamePromptPresented = true
                } label: {
                    HStack(spacing: 8) {
                        Text(viewModel.exportFilename)
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                        Image(systemName: "pencil")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.primary)
                            .frame(width: 34, height: 34)
                            .glassSurface(Circle(), interactive: true, fallback: Theme.primarySoft)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Rename output file, currently \(viewModel.exportFilename)")

                FactGrid(items: MetadataFormatter.summaryRows(for: viewModel.result).factItems, columns: 2)
            }
            .padding(Theme.Spacing.card)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .glassSurface(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    // MARK: - Actions

    private var actionBar: some View {
        GlassGroup(spacing: 10) {
        VStack(spacing: 10) {
            Button {
                Haptics.impact(.light)
                do {
                    let url = try viewModel.prepareShareFileURL()
                    shareItem = ShareSheetItem(url: url)
                } catch {
                    viewModel.errorMessage = "Couldn't prepare the file for sharing."
                    Haptics.error()
                }
            } label: {
                Label("Save or Share", systemImage: "square.and.arrow.up")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .primaryActionStyle()
            .shadow(color: Theme.primary.opacity(0.3), radius: 16, y: 6)
            .accessibilityLabel("Share converted file")

            HStack(spacing: 10) {
                if viewModel.canCopyToPasteboard {
                    Button {
                        Haptics.impact(.light)
                        Task {
                            await viewModel.copyToPasteboard()
                        }
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 24)
                    }
                    .secondaryActionStyle()
                    .accessibilityLabel("Copy file to clipboard")
                    .disabled(viewModel.isCopyingToPasteboard)
                }

                Button {
                    Haptics.impact(.medium)
                    TempStorage.cleanAll()
                    ImportStorage.cleanAll()
                    path.removeAll()
                } label: {
                    Label("New File", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .secondaryActionStyle()
                .accessibilityLabel("Convert another file")
            }
        }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .modifier(BottomBarBackground())
    }

    private func goBackToSettings() {
        if !fromHistory {
            try? FileManager.default.removeItem(at: viewModel.result.url)
        }
        if !path.isEmpty {
            path.removeLast()
        }
    }
}

private struct ShareSheetItem: Identifiable {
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
#endif

#if canImport(UIKit)
private struct ResultInteractivePopGestureEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> ResultInteractivePopGestureViewController {
        ResultInteractivePopGestureViewController()
    }

    func updateUIViewController(_ uiViewController: ResultInteractivePopGestureViewController, context: Context) {}
}

private final class ResultInteractivePopGestureViewController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        navigationController?.interactivePopGestureRecognizer?.delegate = nil
    }
}
#endif

#Preview {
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
}
