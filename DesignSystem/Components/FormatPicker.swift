import SwiftUI

/// Every available output at a glance, one tap to choose.
struct FormatPicker: View {
    let formats: [OutputFormat]
    let inputCategory: MediaCategory
    let isInteractionDisabled: Bool
    @Binding var selection: OutputFormat

    private let columns = [GridItem(.adaptive(minimum: 96, maximum: 180), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if inputCategory == .video, !audioFormats.isEmpty {
                group("Video", formats: videoFormats)
                group("Extract Audio", formats: audioFormats)
            } else {
                grid(formats)
            }
        }
        .disabled(isInteractionDisabled)
    }

    private var videoFormats: [OutputFormat] {
        formats.filter { $0.category == .video }
    }

    private var audioFormats: [OutputFormat] {
        formats.filter { $0.category == .audio }
    }

    @ViewBuilder
    private func group(_ title: String, formats: [OutputFormat]) -> some View {
        if !formats.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title.uppercased())
                    .font(.caption2.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(Theme.textMuted)
                grid(formats)
            }
        }
    }

    private func grid(_ formats: [OutputFormat]) -> some View {
        GlassGroup(spacing: 8) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(formats) { format in
                    chip(format)
                }
            }
        }
    }

    private func chip(_ format: OutputFormat) -> some View {
        let isSelected = format == selection
        let tint = format.category.tint
        return Button {
            guard !isSelected else { return }
            Haptics.selection()
            withAnimation(.snappy(duration: 0.22)) {
                selection = format
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(format.shortName)
                        .font(.headline)
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.subheadline)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                Text(format.detail)
                    .font(.caption)
                    .opacity(isSelected ? 0.9 : 1)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(Theme.textMuted))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? .white : Theme.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .glassSurface(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous),
                tint: isSelected ? tint : nil,
                interactive: true,
                fallback: Theme.well
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(format.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
