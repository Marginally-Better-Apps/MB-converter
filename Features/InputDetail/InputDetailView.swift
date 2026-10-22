import SwiftUI
import UIKit

struct InputDetailView: View {
    @Binding var path: [AppRoute]
    @State private var viewModel: InputDetailViewModel
    @State private var outputConfigViewModel: OutputConfigViewModel
    @State private var isScrollInteracting = false
    @State private var isShowingCropEditor = false
    @State private var cachedRun: CachedRun?

    private struct CachedRun {
        let config: ConversionConfig
        let result: ConversionResult
    }

    init(media: MediaFile, path: Binding<[AppRoute]>) {
        self._path = path
        self._viewModel = State(initialValue: InputDetailViewModel(media: media))
        self._outputConfigViewModel = State(initialValue: OutputConfigViewModel(input: media))
    }

    var body: some View {
        @Bindable var outputConfigViewModel = outputConfigViewModel

        GeometryReader { proxy in
            let isWide = proxy.size.width >= 760

            ScrollView {
                Group {
                    if isWide {
                        HStack(alignment: .top, spacing: 20) {
                            VStack(spacing: 16) {
                                sourceCard(viewModel: outputConfigViewModel, factColumns: 2)
                                metadataEditor(viewModel: outputConfigViewModel)
                            }
                            .frame(width: min(440, proxy.size.width * 0.42))

                            OutputConfigForm(
                                viewModel: outputConfigViewModel,
                                isMenuInteractionDisabled: isScrollInteracting
                            )
                        }
                    } else {
                        VStack(spacing: 16) {
                            sourceCard(viewModel: outputConfigViewModel, factColumns: 2)
                            OutputConfigForm(
                                viewModel: outputConfigViewModel,
                                isMenuInteractionDisabled: isScrollInteracting
                            )
                            metadataEditor(viewModel: outputConfigViewModel)
                        }
                    }
                }
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .simultaneousGesture(
                TapGesture().onEnded {
                    dismissKeyboard()
                }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { _ in
                        if !isScrollInteracting {
                            isScrollInteracting = true
                        }
                    }
                    .onEnded { _ in
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            isScrollInteracting = false
                        }
                    }
            )
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            .bottomBar {
                convertBar(viewModel: outputConfigViewModel)
            }
        }
        .background(AmbientBackground(tint: viewModel.media.category.tint))
        .task {
            await outputConfigViewModel.loadDiscoveredMetadataIfNeeded()
        }
        .onChange(of: path) { _, newPath in
            guard let last = newPath.last else { return }
            guard case .result(let media, let config, let result, let fromHistory) = last,
                  !fromHistory,
                  media == viewModel.media else { return }

            // Keep only the newest run output for this input flow.
            if let previous = cachedRun, previous.result.url != result.url {
                try? FileManager.default.removeItem(at: previous.result.url)
            }
            cachedRun = CachedRun(config: config, result: result)
        }
        .onChange(of: outputConfigViewModel.makeConfig()) { oldConfig, newConfig in
            guard oldConfig != newConfig else { return }
            invalidateCachedRun()
        }
        .onChange(of: isShowingCropEditor) { _, isOpen in
            if !isOpen {
                outputConfigViewModel.refreshAfterCropChange()
            }
        }
        .sheet(isPresented: $isShowingCropEditor) {
            if let dimensions = viewModel.media.dimensions {
                CropEditorView(
                    url: viewModel.media.url,
                    category: viewModel.media.category,
                    sourceDimensions: dimensions,
                    cropRegion: $outputConfigViewModel.cropRegion
                )
                .presentationDetents([.large])
            }
        }
        .onDisappear {
            // If this convert screen is no longer in the stack, the user left this run
            // (for example, back to Home). Drop the cached output.
            guard !path.contains(where: Self.isInputDetailRoute(for: viewModel.media)) else { return }
            invalidateCachedRun()
        }
        .navigationTitle("Convert")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Source

    private func sourceCard(viewModel: OutputConfigViewModel, factColumns: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MediaPreview(
                url: viewModel.input.url,
                category: viewModel.input.category,
                compact: false,
                showsChrome: false,
                sourceDimensions: viewModel.input.dimensions,
                displayCropRect: viewModel.cropRectForDisplay
            )
            .frame(maxWidth: .infinity)
            .background(previewBackdrop(for: viewModel.input.category))
            .overlay(alignment: .bottomTrailing) {
                if viewModel.shouldShowCrop {
                    cropButton(isCropped: viewModel.cropRectForDisplay != nil)
                        .padding(12)
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                Text(self.viewModel.media.originalFilename)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .truncationMode(.middle)

                FactGrid(items: MetadataFormatter.summaryRows(for: self.viewModel.media).factItems, columns: factColumns)
            }
            .padding(Theme.Spacing.card)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .glassSurface(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    @ViewBuilder
    private func previewBackdrop(for category: MediaCategory) -> some View {
        switch category {
        case .video, .audio:
            Color.black
        case .image, .animatedImage:
            Theme.well
        }
    }

    private func cropButton(isCropped: Bool) -> some View {
        Button {
            Haptics.impact(.light)
            isShowingCropEditor = true
        } label: {
            Label(isCropped ? "Cropped" : "Crop", systemImage: "crop")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 4)
        }
        .modifier(OverlayGlassButton(isActive: isCropped))
        .accessibilityLabel("Edit crop")
    }

    private func metadataEditor(viewModel: OutputConfigViewModel) -> some View {
        InputMetadataEditor(
            viewModel: viewModel,
            isMenuInteractionDisabled: isScrollInteracting
        )
    }

    // MARK: - Convert bar

    private func convertBar(viewModel: OutputConfigViewModel) -> some View {
        VStack(spacing: 0) {
            Button {
                Haptics.impact(.medium)
                dismissKeyboard()
                handleConvertTap(viewModel: viewModel)
            } label: {
                Label("Convert to \(viewModel.selectedFormat.shortName)", systemImage: "arrow.triangle.2.circlepath")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .primaryActionStyle()
            .shadow(color: Theme.primary.opacity(0.3), radius: 16, y: 6)
            .accessibilityLabel("Convert to \(viewModel.selectedFormat.displayName)")
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .modifier(BottomBarBackground())
    }

    private func handleConvertTap(viewModel: OutputConfigViewModel) {
        let config = viewModel.makeConfig()
        if let cachedRun,
           cachedRun.config == config,
           FileManager.default.fileExists(atPath: cachedRun.result.url.path) {
            path.append(.result(viewModel.input, config, cachedRun.result, fromHistory: false))
        } else {
            path.append(.processing(viewModel.input, config))
        }
    }

    private func invalidateCachedRun() {
        if let cachedRun {
            try? FileManager.default.removeItem(at: cachedRun.result.url)
        }
        self.cachedRun = nil
    }

    private static func isInputDetailRoute(for media: MediaFile) -> (AppRoute) -> Bool {
        { route in
            if case .inputDetail(let routeMedia) = route {
                return routeMedia == media
            }
            return false
        }
    }
}

/// Glass capsule for controls floating over media.
struct OverlayGlassButton: ViewModifier {
    var isActive = false

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if isActive {
                content.buttonStyle(.glassProminent).tint(Theme.primary)
            } else {
                content.buttonStyle(.glass)
            }
        } else {
            content
                .buttonStyle(.plain)
                .foregroundStyle(isActive ? Theme.onPrimary : Theme.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background {
                    if isActive {
                        Capsule().fill(Theme.primary)
                    } else {
                        Capsule().fill(.regularMaterial)
                    }
                }
        }
    }
}

/// Backing for bars pinned to the bottom safe area. iOS 26 relies on the scroll edge effect.
struct BottomBarBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
        } else {
            content.background(.bar)
        }
    }
}

private func dismissKeyboard() {
    UIApplication.shared.sendAction(
        #selector(UIResponder.resignFirstResponder),
        to: nil,
        from: nil,
        for: nil
    )
}

#Preview {
    NavigationStack {
        InputDetailView(
            media: MediaFile(
                url: URL(fileURLWithPath: "/tmp/example.jpg"),
                originalFilename: "example.jpg",
                category: .image,
                sizeOnDisk: 1_200_000,
                dimensions: CGSize(width: 1920, height: 1080),
                containerFormat: "jpg"
            ),
            path: .constant([])
        )
    }
}
