import SwiftUI

/// Output format and tuning controls shared by the convert screen.
struct OutputConfigForm: View {
    @Bindable var viewModel: OutputConfigViewModel
    let isMenuInteractionDisabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            formatCard

            if viewModel.shouldShowTargetSize {
                targetSizeCard
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if viewModel.shouldShowWebPQuality {
                webPQualityCard
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if hasAdjustments {
                adjustmentsCard
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.snappy(duration: 0.28), value: viewModel.selectedFormat)
    }

    private var hasAdjustments: Bool {
        viewModel.shouldShowResolution || viewModel.shouldShowFPS || viewModel.shouldShowVideoOutputAudio
    }

    // MARK: - Format

    private var formatCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Format")
            FormatPicker(
                formats: viewModel.formats,
                inputCategory: viewModel.input.category,
                isInteractionDisabled: isMenuInteractionDisabled,
                selection: $viewModel.selectedFormat
            )
        }
        .card()
    }

    // MARK: - Size

    private var targetSizeCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: viewModel.targetControlTitle) {
                if viewModel.shouldShowSinglePassVideoTargetToggle {
                    singlePassVideoTargetToggle
                }
            }

            TargetSizeSlider(
                sourceSizeBytes: viewModel.targetSizeSliderReferenceBytes,
                minimumSizeBytes: viewModel.targetMinimumSizeBytes,
                valueLabel: viewModel.targetControlValueLabel,
                minimumLabel: viewModel.targetControlMinimumLabel,
                estimatedLabel: viewModel.shouldShowTargetSizeEstimate && !viewModel.shouldShowRemuxBadgeOnTargetSize
                    ? viewModel.estimatedLabel : nil,
                showsRemuxBadge: viewModel.shouldShowRemuxBadgeOnTargetSize,
                accessibilityLabel: viewModel.targetControlAccessibilityLabel,
                targetFraction: $viewModel.targetFraction
            )
        }
        .card()
    }

    private var singlePassVideoTargetToggle: some View {
        let isOn = viewModel.usesSinglePassVideoTargetEncode
        return Button {
            Haptics.impact(.light)
            withAnimation(.snappy(duration: 0.2)) {
                viewModel.usesSinglePassVideoTargetEncode.toggle()
            }
        } label: {
            Label("Fast", systemImage: isOn ? "bolt.fill" : "bolt")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(isOn ? Theme.onPrimary : Theme.primary)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .contentShape(Capsule())
                .glassSurface(Capsule(), tint: isOn ? Theme.primary : nil, interactive: true, fallback: Theme.primarySoft)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Fast single-pass encode")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityHint("Skips the analysis pass. Faster, but the final size is less precise.")
    }

    private var webPQualityCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Quality")

            HStack(alignment: .lastTextBaseline) {
                Text("\(Int((viewModel.webpQuality * 100).rounded()))%")
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .foregroundStyle(Theme.primary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.2), value: viewModel.webpQuality)
                Spacer()
            }

            Slider(
                value: $viewModel.webpQuality,
                in: 0...1,
                step: 0.01,
                label: { Text("WebP quality") },
                minimumValueLabel: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .foregroundStyle(Theme.textMuted)
                },
                maximumValueLabel: {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Theme.textMuted)
                },
                onEditingChanged: { isEditing in
                    if !isEditing {
                        Haptics.selection()
                    }
                }
            )
            .tint(Theme.primary)
        }
        .card()
    }

    // MARK: - Adjustments

    private var adjustmentsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Adjustments")
                .padding(.bottom, 8)

            if viewModel.shouldShowResolution {
                optionRow("Resolution", symbol: "aspectratio") {
                    Menu {
                        Picker("Resolution", selection: resolutionSelection) {
                            ForEach(viewModel.resolutionOptions) { option in
                                Text(resolutionMenuLabel(option)).tag(option.id)
                            }
                        }
                    } label: {
                        menuValue(selectedResolutionLabel)
                    }
                    .disabled(isMenuInteractionDisabled)
                } lock: {
                    if viewModel.isAutoTargetMode {
                        lockButton(isLocked: $viewModel.isResolutionLocked, label: "Lock resolution")
                    }
                }

                if viewModel.selectedResolutionID == "custom" {
                    customResolutionFields
                        .padding(.bottom, 10)
                }
            }

            if viewModel.shouldShowFPS {
                if viewModel.shouldShowResolution { Divider() }
                optionRow("Frame Rate", symbol: "speedometer") {
                    Menu {
                        Picker("Frame Rate", selection: fpsSelection) {
                            ForEach(viewModel.fpsOptions) { option in
                                Text(fpsLabel(option)).tag(option.id)
                            }
                        }
                    } label: {
                        menuValue(selectedFPSLabel)
                    }
                    .disabled(isMenuInteractionDisabled)
                } lock: {
                    if viewModel.isAutoTargetMode {
                        lockButton(isLocked: $viewModel.isFPSLocked, label: "Lock frame rate")
                    }
                }
            }

            if viewModel.shouldShowVideoOutputAudio {
                if viewModel.shouldShowResolution || viewModel.shouldShowFPS { Divider() }
                optionRow("Audio", symbol: "speaker.wave.2") {
                    Menu {
                        Picker("Audio Quality", selection: audioQualitySelection) {
                            ForEach(viewModel.videoAudioQualityOptions) { preset in
                                Text(preset == .auto ? viewModel.videoAudioSourceLabel : preset.label).tag(preset)
                            }
                        }
                    } label: {
                        menuValue(viewModel.videoAudioQualitySelectionLabel)
                    }
                    .disabled(isMenuInteractionDisabled)
                } lock: {
                    if viewModel.isAutoTargetMode {
                        lockButton(isLocked: $viewModel.isAudioQualityLocked, label: "Lock audio quality")
                    }
                }
            }
        }
        .card()
    }

    private var audioQualitySelection: Binding<VideoOutputAudioQualityPreset> {
        Binding(
            get: { viewModel.videoOutputAudioQuality },
            set: { preset in
                Haptics.selection()
                viewModel.videoOutputAudioQuality = preset
            }
        )
    }

    private var customResolutionFields: some View {
        HStack(spacing: 10) {
            dimensionField("Width", text: Binding(
                get: { viewModel.customWidthText },
                set: { viewModel.updateCustomWidth($0) }
            ))
            Image(systemName: "xmark")
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.textTertiary)
            dimensionField("Height", text: Binding(
                get: { viewModel.customHeightText },
                set: { viewModel.updateCustomHeight($0) }
            ))
        }
    }

    private func dimensionField(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text)
            .keyboardType(.numberPad)
            .font(.body.monospacedDigit())
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .glassSurface(Capsule(), fallback: Theme.well)
            .accessibilityLabel("Custom \(title.lowercased())")
    }

    private var resolutionSelection: Binding<String> {
        Binding(
            get: { viewModel.selectedResolutionID },
            set: { id in
                guard let option = viewModel.resolutionOptions.first(where: { $0.id == id }) else { return }
                Haptics.selection()
                viewModel.selectResolution(option)
            }
        )
    }

    private var fpsSelection: Binding<String> {
        Binding(
            get: {
                viewModel.fpsOptions.first(where: { $0.value == viewModel.selectedFPS })?.id ?? "original"
            },
            set: { id in
                guard let option = viewModel.fpsOptions.first(where: { $0.id == id }) else { return }
                Haptics.selection()
                viewModel.selectedFPS = option.value
            }
        )
    }

    private var selectedResolutionLabel: String {
        viewModel.resolutionOptions.first(where: { $0.id == viewModel.selectedResolutionID })?.label ?? "Original"
    }

    private var selectedFPSLabel: String {
        guard let option = viewModel.fpsOptions.first(where: { $0.value == viewModel.selectedFPS }) else {
            return "Original"
        }
        return fpsLabel(option)
    }

    private func fpsLabel(_ option: FPSOption) -> String {
        option.value == nil ? option.label : "\(option.label) fps"
    }

    private func resolutionMenuLabel(_ option: ResolutionOption) -> String {
        let size = option.id == "original" ? viewModel.input.dimensions : option.dimensions
        guard option.id != "custom", let size else { return option.label }
        return "\(option.label) · \(Int(size.width.rounded()))×\(Int(size.height.rounded()))"
    }

    private func optionRow<Control: View, Lock: View>(
        _ title: String,
        symbol: String,
        @ViewBuilder control: () -> Control,
        @ViewBuilder lock: () -> Lock
    ) -> some View {
        HStack(spacing: 12) {
            Label(title, systemImage: symbol)
                .font(.body)
                .foregroundStyle(Theme.text)
                .labelStyle(AdjustmentLabelStyle())
            Spacer(minLength: 8)
            control()
            lock()
        }
        .frame(minHeight: 50)
    }

    private func menuValue(_ text: String) -> some View {
        HStack(spacing: 5) {
            Text(text)
                .lineLimit(1)
                .truncationMode(.tail)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2.weight(.semibold))
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Theme.primary)
        .padding(.horizontal, 14)
        .frame(minHeight: 34)
        .contentShape(Capsule())
        .glassSurface(Capsule(), interactive: true, fallback: Theme.well)
    }

    private func lockButton(isLocked: Binding<Bool>, label: String) -> some View {
        Button {
            Haptics.impact(.light)
            withAnimation(.snappy(duration: 0.2)) {
                isLocked.wrappedValue.toggle()
            }
        } label: {
            Image(systemName: isLocked.wrappedValue ? "lock.fill" : "lock.open")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(isLocked.wrappedValue ? Theme.onPrimary : Theme.textMuted)
                .frame(width: 34, height: 34)
                .contentTransition(.symbolEffect(.replace))
                .contentShape(Circle())
                .glassSurface(
                    Circle(),
                    tint: isLocked.wrappedValue ? Theme.primary : nil,
                    interactive: true,
                    fallback: Theme.fill
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isLocked.wrappedValue ? "Locked" : "Automatic")
    }
}

private struct AdjustmentLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.icon
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.textMuted)
                .frame(width: 22)
            configuration.title
        }
    }
}

#Preview {
    NavigationStack {
        ScrollView {
            OutputConfigForm(
                viewModel: OutputConfigViewModel(
                    input: MediaFile(
                        url: URL(fileURLWithPath: "/tmp/video.mp4"),
                        originalFilename: "video.mp4",
                        category: .video,
                        sizeOnDisk: 100_000_000,
                        dimensions: CGSize(width: 1920, height: 1080),
                        duration: 60,
                        fps: 30,
                        bitrate: 13_000_000,
                        audioBitrate: 128_000,
                        videoCodec: "avc1",
                        audioCodec: "mp4a",
                        containerFormat: "mp4"
                    )
                ),
                isMenuInteractionDisabled: false
            )
            .padding(20)
        }
        .background(AmbientBackground())
    }
}
