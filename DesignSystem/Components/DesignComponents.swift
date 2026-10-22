import SwiftUI

// MARK: - Cards

private struct CardModifier: ViewModifier {
    var padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

extension View {
    /// Content card. A Liquid Glass panel on iOS 26, the grouped secondary surface before.
    func card(padding: CGFloat = Theme.Spacing.card) -> some View {
        modifier(CardModifier(padding: padding))
    }

    /// Liquid Glass behind this view in `shape`.
    /// - Parameters:
    ///   - tint: Colors the glass (selected / prominent states). Falls back to a solid fill.
    ///   - interactive: Adds the press, shimmer, and touch-follow response for controls.
    @ViewBuilder
    func glassSurface<S: Shape>(
        _ shape: S,
        tint: Color? = nil,
        interactive: Bool = false,
        fallback: Color = Theme.surface
    ) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(Self.glass(tint: tint, interactive: interactive), in: shape)
        } else {
            self.background(tint ?? fallback, in: shape)
        }
    }

    @available(iOS 26.0, *)
    private static func glass(tint: Color?, interactive: Bool) -> Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }

    /// Compact glass button (menus, chips, inline actions).
    @ViewBuilder
    func glassButtonStyle(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            } else {
                self.buttonStyle(.bordered).buttonBorderShape(.capsule)
            }
        }
    }

    /// Floating chrome (HUDs, toasts, overlays). Liquid Glass on iOS 26, material before.
    @ViewBuilder
    func floatingGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self
                .background(.regularMaterial, in: shape)
                .overlay(shape.stroke(Theme.separator.opacity(0.4), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
        }
    }

    /// Full-width primary call to action.
    @ViewBuilder
    func primaryActionStyle() -> some View {
        if #available(iOS 26.0, *) {
            self
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .tint(Theme.primary)
        } else {
            self
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .tint(Theme.primary)
        }
    }

    /// Secondary action paired with a primary one.
    @ViewBuilder
    func secondaryActionStyle() -> some View {
        if #available(iOS 26.0, *) {
            self
                .buttonStyle(.glass)
                .controlSize(.large)
                .tint(Theme.primary)
        } else {
            self
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .tint(Theme.primary)
        }
    }
}

// MARK: - Bottom bar

extension View {
    /// Pins `bar` to the bottom edge. On iOS 26 it's a safe-area bar, so scrolling content
    /// gets the system edge blur underneath the glass controls.
    @ViewBuilder
    func bottomBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            self.safeAreaBar(edge: .bottom, spacing: 0, content: bar)
        } else {
            self.safeAreaInset(edge: .bottom, spacing: 0, content: bar)
        }
    }
}

// MARK: - Glass grouping

/// Lets neighbouring glass shapes blend and morph together on iOS 26.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

// MARK: - Ambient background

/// Soft colour field behind each screen so Liquid Glass has something to refract.
struct AmbientBackground: View {
    var tint: Color = Theme.primary
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let strength = colorScheme == .dark ? 0.32 : 0.22
        ZStack {
            Theme.background
            GeometryReader { proxy in
                let w = proxy.size.width
                ZStack {
                    Circle()
                        .fill(Theme.brandTop.opacity(strength * 1.4))
                        .frame(width: w * 1.1)
                        .offset(x: -w * 0.35, y: -w * 0.55)
                    Circle()
                        .fill(tint.opacity(strength))
                        .frame(width: w * 0.9)
                        .offset(x: w * 0.45, y: -w * 0.1)
                    Circle()
                        .fill(Theme.brandBottom.opacity(strength * 0.8))
                        .frame(width: w * 1.2)
                        .offset(x: -w * 0.2, y: proxy.size.height * 0.55)
                }
                .frame(width: w, height: proxy.size.height)
                .blur(radius: 90)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - Buttons

/// Subtle press feedback for custom tiles and rows.
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}

// MARK: - Headers

struct SectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.text)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

// MARK: - Icons & badges

/// Settings-style glyph in a tinted squircle.
struct IconBadge: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(tint.gradient)
            )
            .accessibilityHidden(true)
    }
}

/// Compact capsule label (format names, category tags, deltas).
struct CapsuleTag: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = Theme.primary
    var prominent = false

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .imageScale(.small)
            }
            Text(text)
                .lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(prominent ? .white : tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(prominent ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.14)))
        )
    }
}

// MARK: - Facts

struct FactItem: Identifiable, Hashable {
    let label: String
    let value: String
    var id: String { label }
}

/// Label/value grid used for file specs on Convert and Result.
struct FactGrid: View {
    let items: [FactItem]
    var columns = 2

    var body: some View {
        let rows = stride(from: 0, to: items.count, by: columns).map {
            Array(items[$0..<min($0 + columns, items.count)])
        }
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
            ForEach(rows.indices, id: \.self) { rowIndex in
                GridRow {
                    ForEach(rows[rowIndex]) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.label)
                                .font(.caption)
                                .foregroundStyle(Theme.textMuted)
                            Text(item.value)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.text)
                                .lineLimit(2)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                    if rows[rowIndex].count < columns {
                        ForEach(0..<(columns - rows[rowIndex].count), id: \.self) { _ in
                            Color.clear.frame(height: 1)
                        }
                    }
                }
            }
        }
    }
}

extension Array where Element == MetadataRow {
    var factItems: [FactItem] { map { FactItem(label: $0.label, value: $0.value) } }
}

// MARK: - Toast

private struct ToastModifier: ViewModifier {
    @Binding var message: String?
    var symbol: String

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let message {
                Label(message, systemImage: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .symbolRenderingMode(.multicolor)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .floatingGlass(in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(1.8))
                        withAnimation(.snappy) { self.message = nil }
                    }
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(.snappy, value: message)
    }
}

extension View {
    /// Transient confirmation banner that dismisses itself.
    func toast(_ message: Binding<String?>, symbol: String = "checkmark.circle.fill") -> some View {
        modifier(ToastModifier(message: message, symbol: symbol))
    }
}

// MARK: - Flow layout

/// Wraps children onto new lines like text. Used for format chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let proposedWidth = rows[rows.count - 1].indices.isEmpty
                ? size.width
                : rows[rows.count - 1].width + spacing + size.width
            if proposedWidth > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

// MARK: - Format presentation

extension OutputFormat {
    /// Container name shown large on format chips.
    var shortName: String {
        switch self {
        case .mp4_h264, .mp4_hevc: "MP4"
        case .mov: "MOV"
        case .webm: "WebM"
        case .gif: "GIF"
        case .mp3: "MP3"
        case .m4a: "M4A"
        case .wav: "WAV"
        case .aac: "AAC"
        case .flac: "FLAC"
        case .ogg: "OGG"
        case .opus: "Opus"
        case .jpg: "JPEG"
        case .png: "PNG"
        case .heic: "HEIC"
        case .webpImage: "WebP"
        case .tiff: "TIFF"
        }
    }

    /// One-word hint about what the format is good at.
    var detail: String {
        switch self {
        case .mp4_h264: "H.264"
        case .mp4_hevc: "HEVC"
        case .mov: "QuickTime"
        case .webm: "Web video"
        case .gif: "Animated"
        case .mp3: "Universal"
        case .m4a: "AAC"
        case .wav: "Lossless"
        case .aac: "Raw AAC"
        case .flac: "Lossless"
        case .ogg: "Vorbis"
        case .opus: "Efficient"
        case .jpg: "Universal"
        case .png: "Lossless"
        case .heic: "Efficient"
        case .webpImage: "Web"
        case .tiff: "Archival"
        }
    }
}
