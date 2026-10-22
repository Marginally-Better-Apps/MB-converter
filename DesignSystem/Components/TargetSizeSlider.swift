import SwiftUI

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
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline, spacing: 10) {
                if showsRemuxBadge {
                    HStack(alignment: .lastTextBaseline, spacing: 8) {
                        Text("Remux")
                            .font(.system(.largeTitle, design: .rounded).weight(.bold))
                            .foregroundStyle(Theme.primary)
                        Button {
                            Haptics.impact(.light)
                            isRemuxInfoPresented = true
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Theme.textMuted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("What is remux?")
                    }
                } else {
                    Text(valueLabel ?? MetadataFormatter.bytes(targetBytes))
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        .foregroundStyle(Theme.primary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.2), value: targetFraction)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }

                Spacer(minLength: 0)
            }

            Slider(
                value: $targetFraction,
                in: minimumFraction...1.0,
                onEditingChanged: { isEditing in
                    if !isEditing {
                        Haptics.selection()
                    }
                }
            )
            .tint(Theme.primary)
            .accessibilityLabel(accessibilityLabel)

            HStack(alignment: .firstTextBaseline) {
                Text(minimumLabel ?? "Min \(MetadataFormatter.bytes(minimumSizeBytes))")
                Spacer(minLength: 8)
                if valueLabel == nil, minimumLabel == nil {
                    Text("Max \(MetadataFormatter.bytes(sourceSizeBytes))")
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.textMuted)
            .monospacedDigit()

            if let estimatedLabel, !estimatedLabel.isEmpty {
                Text(estimatedLabel)
                    .font(.footnote)
                    .foregroundStyle(Theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .alert("What is remux?", isPresented: $isRemuxInfoPresented) {
            Button("OK", role: .cancel) {
                Haptics.impact(.light)
            }
        } message: {
            Text("Remux copies compatible streams into the new container without re-encoding (faster, no generation loss). For video, that’s usually the same H.264/HEVC and AAC. For audio output, it applies when the existing codec can live in the target container.")
        }
    }

    private var targetBytes: Int64 {
        max(minimumSizeBytes, Int64(Double(sourceSizeBytes) * targetFraction))
    }

    private var minimumFraction: Double {
        guard sourceSizeBytes > 0 else { return 1 }
        return min(1, max(0, Double(minimumSizeBytes) / Double(sourceSizeBytes)))
    }
}
