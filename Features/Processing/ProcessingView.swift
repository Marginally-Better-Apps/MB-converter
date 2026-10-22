import SwiftUI

struct ProcessingView: View {
    let input: MediaFile
    let config: ConversionConfig
    @Binding var path: [AppRoute]

    @State private var viewModel = ProcessingViewModel()
    @State private var processingBeganAt = Date()

    private let minimumVisibleProcessingDuration: TimeInterval = 0.45

    private var showsPercent: Bool { config.outputFormat != .webpImage }
    private var tint: Color { config.outputFormat.category.tint }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                routeHeader
                    .padding(.top, 12)

                ProgressRing(
                    progress: viewModel.displayProgress,
                    isDeterminate: showsPercent && viewModel.displayProgressText != nil,
                    tint: tint
                ) {
                    VStack(spacing: 4) {
                        if showsPercent, viewModel.displayProgressText != nil {
                            HStack(alignment: .firstTextBaseline, spacing: 1) {
                                Text("\(Int(viewModel.displayProgress * 100))")
                                    .font(.system(size: 64, weight: .bold, design: .rounded))
                                    .foregroundStyle(Theme.text)
                                    .monospacedDigit()
                                    .contentTransition(.numericText(value: viewModel.displayProgress))
                                    .animation(.snappy(duration: 0.3), value: Int(viewModel.displayProgress * 100))
                                Text("%")
                                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textMuted)
                            }
                        } else {
                            Image(systemName: config.outputFormat.category.symbol)
                                .font(.system(size: 40, weight: .semibold))
                                .foregroundStyle(tint)
                                .symbolEffect(.pulse, options: .repeating)
                        }
                        Text(viewModel.passLabel.replacingOccurrences(of: "...", with: "…"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textMuted)
                            .contentTransition(.opacity)
                    }
                }
                .frame(width: 240, height: 240)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(viewModel.passLabel)
                .accessibilityValue(viewModel.displayProgressText ?? "In progress")

                if viewModel.showTwoPassProgress {
                    passSteps
                }

                Label {
                    Text(MetadataFormatter.durationText(viewModel.elapsedSeconds))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                } icon: {
                    Image(systemName: "timer")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.textMuted)
                .accessibilityLabel("Elapsed \(MetadataFormatter.durationText(viewModel.elapsedSeconds))")

                if !viewModel.liveStatItems.isEmpty {
                    FactGrid(items: viewModel.liveStatItems, columns: 3)
                        .monospacedDigit()
                        .card()
                        .frame(maxWidth: 480)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.Spacing.screen)
            .padding(.bottom, 24)
            .animation(.snappy, value: viewModel.liveStatItems.isEmpty)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(AmbientBackground(tint: tint))
        .bottomBar {
            Button(role: .cancel) {
                Haptics.warning()
                viewModel.cancel()
                if !path.isEmpty {
                    path.removeLast()
                }
            } label: {
                Text("Cancel")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .secondaryActionStyle()
            .disabled(!viewModel.isRunning)
            .frame(maxWidth: 560)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .modifier(BottomBarBackground())
        }
        .navigationTitle("Converting")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .task {
            processingBeganAt = Date()
            viewModel.start(input: input, config: config) { result in
                Task {
                    await showResult(result)
                }
            }
        }
        .alert("Conversion Failed", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("Back to Settings") {
                Haptics.impact(.light)
                viewModel.errorMessage = nil
                if !path.isEmpty {
                    path.removeLast()
                }
            }
            Button("Retry") {
                Haptics.impact(.medium)
                viewModel.errorMessage = nil
                viewModel.retry(input: input, config: config) { result in
                    Task {
                        await showResult(result)
                    }
                }
            }
        } message: {
            Text(viewModel.errorMessage ?? "Please try again.")
        }
    }

    private var routeHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                CapsuleTag(
                    text: input.containerFormat.uppercased(),
                    symbol: input.category.symbol,
                    tint: input.category.tint
                )
                Image(systemName: "arrow.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.textTertiary)
                CapsuleTag(
                    text: config.outputFormat.displayName,
                    symbol: config.outputFormat.category.symbol,
                    tint: tint,
                    prominent: true
                )
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var passSteps: some View {
        let isEncoding = viewModel.progress >= 0.45
        return HStack(spacing: 8) {
            stepPill(number: 1, title: "Analyze", isActive: !isEncoding, isDone: isEncoding)
            Rectangle()
                .fill(isEncoding ? tint : Theme.separator)
                .frame(width: 24, height: 2)
                .clipShape(Capsule())
            stepPill(number: 2, title: "Encode", isActive: isEncoding, isDone: false)
        }
        .animation(.snappy, value: isEncoding)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isEncoding ? "Pass 2 of 2, encoding" : "Pass 1 of 2, analyzing")
    }

    private func stepPill(number: Int, title: String, isActive: Bool, isDone: Bool) -> some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(isActive || isDone ? tint : Theme.fill)
                if isDone {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(.white)
                } else {
                    Text("\(number)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(isActive ? .white : Theme.textMuted)
                }
            }
            .frame(width: 20, height: 20)
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(isActive ? Theme.text : Theme.textMuted)
        }
        .padding(.leading, 5)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
        .glassSurface(Capsule())
    }

    @MainActor
    private func showResult(_ result: ConversionResult) async {
        let elapsed = Date().timeIntervalSince(processingBeganAt)
        let remaining = minimumVisibleProcessingDuration - elapsed
        if remaining > 0 {
            try? await Task.sleep(for: .seconds(remaining))
        }

        guard let last = path.last, case .processing = last else { return }
        Haptics.success()

        // A push (append) is what gets the system navigation transition. Replacing the last
        // route in place usually does not. Push Result on top, then drop Processing underneath
        // in a follow-up update so the stack is […, inputDetail, result] (not […, result] in place).
        withAnimation {
            path.append(.result(input, config, result, fromHistory: false))
        }
        ConversionHistoryStore.shared.record(input: input, config: config, result: result)

        await Task.yield()

        guard path.count >= 2 else { return }
        guard case .processing = path[path.count - 2] else { return }

        var transaction = Transaction()
        transaction.disablesAnimations = true
        _ = withTransaction(transaction) {
            path.remove(at: path.count - 2)
        }
    }
}

/// Circular progress with a gradient stroke; spins when progress is unknown.
private struct ProgressRing<Center: View>: View {
    let progress: Double
    let isDeterminate: Bool
    let tint: Color
    @ViewBuilder var center: Center

    @State private var spin = false
    private let lineWidth: CGFloat = 16

    var body: some View {
        ZStack {
            Color.clear
                .glassSurface(Circle(), fallback: .clear)
                .padding(lineWidth * 1.5)

            Circle()
                .stroke(Theme.fill, lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: isDeterminate ? max(0.005, progress) : 0.28)
                .stroke(
                    AngularGradient(
                        colors: [tint.opacity(0.55), tint, Theme.primary],
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(360 * max(0.1, isDeterminate ? progress : 0.28))
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .rotationEffect(.degrees(isDeterminate ? 0 : (spin ? 360 : 0)))
                .animation(.easeOut(duration: 0.35), value: progress)
                .animation(
                    isDeterminate ? .default : .linear(duration: 1.1).repeatForever(autoreverses: false),
                    value: spin
                )
                .shadow(color: tint.opacity(0.35), radius: 10)

            center
        }
        .padding(lineWidth / 2)
        .onAppear { spin = true }
    }
}

#Preview {
    NavigationStack {
        ProcessingView(
            input: MediaFile(
                url: URL(fileURLWithPath: "/tmp/video.mp4"),
                originalFilename: "video.mp4",
                category: .video,
                sizeOnDisk: 50_000_000,
                duration: 30,
                containerFormat: "mp4"
            ),
            config: ConversionConfig(outputFormat: .mp4_h264),
            path: .constant([])
        )
    }
}
