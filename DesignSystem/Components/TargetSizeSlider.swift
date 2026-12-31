import SwiftUI

struct TargetSizeHeader: View {
    let title: String
    let suggestedMegabytes: [Int]
    let destinations: [SizeDestination]
    let targetSizeBytes: Int64
    var titleFont: Font = .headline
    let onSelect: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: 12) {
                    heading
                    Spacer(minLength: 0)
                    suggestions
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                heading
                suggestions
            }
        }
    }

    private var heading: some View {
        Text(title)
            .font(titleFont)
            .foregroundStyle(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var suggestions: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            ForEach(suggestedMegabytes, id: \.self) { megabytes in
                Button {
                    Haptics.selection()
                    onSelect(megabytes)
                } label: {
                    chip("\(megabytes) MB", isSelected: isSelected(megabytes))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(megabytes == 1 ? "Set target size to 1 megabyte" : "Set target size to \(megabytes) megabytes")
                .accessibilityAddTraits(isSelected(megabytes) ? .isSelected : [])
            }

            if !destinations.isEmpty {
                let selected = destinations.first { isSelected($0.megabytes) }
                Menu {
                    Section("Make It Fit") {
                        ForEach(destinations) { destination in
                            Button {
                                Haptics.selection()
                                onSelect(destination.megabytes)
                            } label: {
                                Text(destination.label)
                                Text("Up to \(destination.megabytes) MB")
                            }
                        }
                    }
                } label: {
                    chip(selected?.label ?? "Fit for…", isSelected: selected != nil)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Fit for a destination")
                .accessibilityValue(selected?.label ?? "None")
            }
        }
    }

    private func isSelected(_ megabytes: Int) -> Bool {
        targetSizeBytes == Int64(megabytes) * 1_000_000
    }

    private func chip(_ title: String, isSelected: Bool) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .fixedSize()
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(isSelected ? Color.white : Theme.tint)
            .background(isSelected ? Theme.tint : Theme.secondaryFill, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

struct TargetSizeSlider: View {
    let sourceSizeBytes: Int64
    let minimumSizeBytes: Int64
    var valueLabel: String? = nil
    var minimumLabel: String? = nil
    let estimatedLabel: String?
    let showsRemuxBadge: Bool
    var accessibilityLabel: String = "Target size"
    @Binding var targetFraction: Double
    @State private var isRemuxInfoPresented = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(valueLabel ?? MetadataFormatter.bytes(targetBytes))
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.tint)

                Spacer(minLength: 0)

                Text(minimumLabel ?? "Min: \(MetadataFormatter.bytes(minimumSizeBytes))")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)
                    .multilineTextAlignment(.trailing)
            }

            Slider(
                value: $targetFraction,
                in: minimumFraction < 1 ? minimumFraction...1.0 : 0...1,
                onEditingChanged: { isEditing in
                    if !isEditing {
                        Haptics.selection()
                    }
                }
            )
            .disabled(minimumFraction >= 1)
            .tint(Theme.tint)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(valueLabel ?? MetadataFormatter.bytes(targetBytes))

            if showsRemuxBadge {
                Button {
                    Haptics.impact(.light)
                    isRemuxInfoPresented = true
                } label: {
                    HStack(spacing: 6) {
                        Text("Stream copy when possible")
                        Image(systemName: "info.circle")
                            .accessibilityHidden(true)
                    }
                    .font(.footnote)
                    .foregroundStyle(Theme.textMuted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Explains how this conversion works.")
            } else if let estimatedLabel, !estimatedLabel.isEmpty {
                Text(estimatedLabel)
                    .font(.footnote)
                    .foregroundStyle(Theme.textMuted)
            }
        }
        .alert("Stream Copy", isPresented: $isRemuxInfoPresented) {
            Button("OK", role: .cancel) {
                Haptics.impact(.light)
            }
        } message: {
            Text("MB Converter tries to copy compatible tracks without changing their quality. If the new file can’t use the original tracks, the app re-encodes them, which can reduce quality.")
        }
    }

    private var targetBytes: Int64 {
        max(minimumSizeBytes, Int64((Double(sourceSizeBytes) * targetFraction).rounded(.toNearestOrEven)))
    }

    private var minimumFraction: Double {
        guard sourceSizeBytes > 0 else { return 1 }
        return min(1, max(0, Double(minimumSizeBytes) / Double(sourceSizeBytes)))
    }
}

/// PNG changes only dimensions. The byte estimate never drives encoding.
struct PNGDimensionsSlider: View {
    @Bindable var viewModel: OutputConfigViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dimensions")
                .font(.headline)
                .foregroundStyle(Theme.text)
            Text(viewModel.pngDimensionsLabel)
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Theme.tint)
            Slider(value: $viewModel.pngDimensionScale,
                   in: viewModel.pngMinimumScale < 1 ? viewModel.pngMinimumScale...1 : 0...1,
                   onEditingChanged: { editing in if !editing { Haptics.selection() } })
                .disabled(viewModel.pngMinimumScale >= 1)
                .tint(Theme.tint)
                .accessibilityLabel("PNG dimensions")
                .accessibilityValue(viewModel.pngDimensionsLabel)
            Text(viewModel.pngSizeEstimateLabel)
                .font(.footnote)
                .foregroundStyle(Theme.textMuted)
        }
    }
}
