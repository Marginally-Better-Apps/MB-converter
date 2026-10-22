import AVFoundation
import AVKit
import ImageIO
import SwiftUI
import UIKit

struct MediaPreview: View {
    let url: URL
    let category: MediaCategory
    /// Narrow column for side-by-side layouts with metadata.
    var compact: Bool = false
    /// Set false when preview is already inside another card container.
    var showsChrome: Bool = true
    var sourceDimensions: CGSize? = nil
    /// Shaded crop overlay on the inline preview. Pass `nil` to hide; full-frame is shown when the effective crop is uncropped.
    var displayCropRect: CropRegion? = nil

    @State private var isShowingFullImage = false
    @State private var isShowingFullVideo = false
    @State private var isShowingFullAudio = false
    @State private var videoPreviewState: VideoPreviewState = .loading

    var body: some View {
        Group {
            switch category {
            case .image, .animatedImage:
                imagePreview
            case .video:
                videoCardPreview
            case .audio:
                audioPlayerPreview
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: compact ? 140 : 220)
        // Hard cap so image/video/animated never exceed a predictable vertical budget (avoids layout pushing siblings).
        .frame(maxHeight: compact ? 220 : 400)
        .clipped()
        .modifier(PreviewChrome(enabled: showsChrome))
        .overlay {
            if let displayCropRect, let sourceDimensions {
                CropPreviewOverlay(
                    sourceDimensions: sourceDimensions,
                    displayCrop: displayCropRect,
                    imagePadding: compact ? 2 : 12
                )
                .allowsHitTesting(false)
            }
        }
    }

    private var imagePreview: some View {
        Group {
            if let image = UIImage.firstFrame(from: url) {
                Button {
                    Haptics.impact(.light)
                    isShowingFullImage = true
                } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(compact ? 2 : 12)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .fullScreenCover(isPresented: $isShowingFullImage) {
                    FullImagePreview(image: image)
                }
            } else {
                ContentUnavailableView("Preview Unavailable", systemImage: "photo")
                    .foregroundStyle(Theme.textMuted)
            }
        }
    }

    /// Poster + play affordance; non-playable containers fall back to a thumbnail-only card.
    private var videoCardPreview: some View {
        Group {
            switch videoPreviewState {
            case .loading:
                videoPosterBackground(nil)
                    .overlay {
                        ProgressView()
                            .tint(Theme.textMuted)
                    }
            case .playable(let poster):
                Button {
                    Haptics.impact(.light)
                    isShowingFullVideo = true
                } label: {
                    videoPosterBackground(poster)
                        .overlay {
                            Image(systemName: "play.fill")
                                .font(.system(size: compact ? 20 : 26, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: compact ? 54 : 68, height: compact ? 54 : 68)
                                .glassSurface(Circle(), tint: .black.opacity(0.15), interactive: true, fallback: .black.opacity(0.35))
                                .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                        }
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
            case .unavailable(let poster):
                videoPosterBackground(poster)
                    .overlay {
                        Color.black.opacity(poster == nil ? 0 : 0.38)
                    }
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "play.slash")
                                .font(.system(size: 34, weight: .semibold))
                            Text("Preview Not Available")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(12)
                        .multilineTextAlignment(.center)
                    }
            }
        }
        .task(id: url) {
            videoPreviewState = .loading
            let isPlayable = await VideoPreviewSupport.isPlayable(url)
            let poster = await UIImage.videoPosterFrame(from: url)
            videoPreviewState = isPlayable ? .playable(poster) : .unavailable(poster)
        }
        .fullScreenCover(isPresented: $isShowingFullVideo) {
            FullVideoPlayer(url: url)
        }
    }

    @ViewBuilder
    private func videoPosterBackground(_ poster: UIImage?) -> some View {
        ZStack {
            Color.black

            if let poster {
                Image(uiImage: poster)
                    .resizable()
                    .scaledToFit()
                    .padding(compact ? 2 : 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private enum VideoPreviewState {
        case loading
        case playable(UIImage?)
        case unavailable(UIImage?)
    }

    private var audioPlayerPreview: some View {
        Button {
            Haptics.impact(.light)
            isShowingFullAudio = true
        } label: {
            ZStack {
                LinearGradient(
                    colors: [MediaCategory.audio.tint, MediaCategory.audio.tint.opacity(0.55), Color.purple.opacity(0.7)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(spacing: 10) {
                    Image(systemName: "waveform")
                        .font(.system(size: compact ? 40 : 56, weight: .semibold))
                        .symbolEffect(.variableColor.iterative, options: .repeating)
                    Label("Play", systemImage: "play.fill")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassSurface(Capsule(), interactive: true, fallback: .white.opacity(0.22))
                }
                .foregroundStyle(.white)
                .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .fullScreenCover(isPresented: $isShowingFullAudio) {
            FullAudioPlayer(url: url)
        }
    }
}

private enum CropLayout {
    static func aspectFitRect(source: CGSize, in bounds: CGRect) -> CGRect {
        guard source.width > 0, source.height > 0, bounds.width > 0, bounds.height > 0 else {
            return .zero
        }

        let scale = min(bounds.width / source.width, bounds.height / source.height)
        let width = source.width * scale
        let height = source.height * scale
        return CGRect(
            x: bounds.midX - width / 2,
            y: bounds.midY - height / 2,
            width: width,
            height: height
        )
    }

    static func displayRect(for crop: CropRegion, source: CGSize, in contentRect: CGRect) -> CGRect {
        let x = contentRect.minX + (CGFloat(crop.x) / source.width) * contentRect.width
        let y = contentRect.minY + (CGFloat(crop.y) / source.height) * contentRect.height
        let width = (CGFloat(crop.width) / source.width) * contentRect.width
        let height = (CGFloat(crop.height) / source.height) * contentRect.height
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

private struct CropPreviewOverlay: View {
    let sourceDimensions: CGSize
    let displayCrop: CropRegion
    let imagePadding: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size).insetBy(dx: imagePadding, dy: imagePadding)
            let contentRect = CropLayout.aspectFitRect(source: sourceDimensions, in: bounds)
            if let crop = displayCrop.clamped(to: sourceDimensions) {
                let displayRect = CropLayout.displayRect(for: crop, source: sourceDimensions, in: contentRect)
                ZStack {
                    CropShadeBands(
                        contentRect: contentRect,
                        cropRect: displayRect,
                        shadeColor: Theme.primary,
                        opacity: 0.1
                    )
                    CropFrameChrome(displayRect: displayRect, crop: crop, showsHandles: false, usesThemeAccent: true)
                }
            }
        }
    }
}

/// Full-screen crop editor. Uses local `liveCrop` during drags so `@Observable` planning is not invoked every frame.
struct CropEditorView: View {
    let url: URL
    let category: MediaCategory
    let sourceDimensions: CGSize
    @Binding var cropRegion: CropRegion?

    @Environment(\.dismiss) private var dismiss
    @State private var liveCrop: CropRegion
    @State private var previewImage: UIImage?
    @State private var aspect: CropAspectPreset = .free
    @State private var xText = ""
    @State private var yText = ""
    @State private var widthText = ""
    @State private var heightText = ""

    init(url: URL, category: MediaCategory, sourceDimensions: CGSize, cropRegion: Binding<CropRegion?>) {
        self.url = url
        self.category = category
        self.sourceDimensions = sourceDimensions
        self._cropRegion = cropRegion
        let initial = cropRegion.wrappedValue?.clamped(to: sourceDimensions)
            ?? CropRegion.fullFrame(source: sourceDimensions)
            ?? CropRegion(x: 0, y: 0, width: 1, height: 1)
        _liveCrop = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                CropCanvasView(
                    sourceDimensions: sourceDimensions,
                    liveCrop: $liveCrop,
                    previewImage: previewImage,
                    onUserGestureEnded: {
                        aspect = .free
                        syncTextFromLive()
                    }
                )
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)

                controls
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Crop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        Haptics.selection()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Haptics.impact(.light)
                        applyLiveToBinding()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .tint(Theme.primary)
        .task(id: url) {
            previewImage = nil
            switch category {
            case .image, .animatedImage:
                previewImage = UIImage.firstFrame(from: url)
            case .video:
                previewImage = await UIImage.videoPosterFrame(from: url)
            case .audio:
                previewImage = nil
            }
        }
        .onAppear {
            if liveCrop.clamped(to: sourceDimensions) == nil,
               let full = CropRegion.fullFrame(source: sourceDimensions) {
                liveCrop = full
            }
            syncTextFromLive()
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CropAspectPreset.allCases) { preset in
                            Button {
                                Haptics.selection()
                                applyAspect(preset)
                            } label: {
                                Text(preset.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(aspect == preset ? Theme.onPrimary : Theme.text)
                                    .padding(.horizontal, 14)
                                    .frame(height: 34)
                                    .contentShape(Capsule())
                                    .glassSurface(
                                        Capsule(),
                                        tint: aspect == preset ? Theme.primary : nil,
                                        interactive: true,
                                        fallback: Theme.fill
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(aspect == preset ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
                }

                Button {
                    Haptics.selection()
                    if let full = CropRegion.fullFrame(source: sourceDimensions) {
                        aspect = .free
                        liveCrop = full
                        syncTextFromLive()
                    }
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                        .glassSurface(Circle(), interactive: true, fallback: Theme.fill)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.primary)
                .accessibilityLabel("Reset crop")
            }

            HStack(spacing: 8) {
                cropField("X", text: $xText)
                cropField("Y", text: $yText)
                cropField("W", text: $widthText)
                cropField("H", text: $heightText)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .background(Theme.surface)
    }

    private func applyLiveToBinding() {
        guard let clamped = liveCrop.clamped(to: sourceDimensions) else { return }
        cropRegion = clamped.isEffectivelyFullFrame(for: sourceDimensions) ? nil : clamped
    }

    private func applyAspect(_ preset: CropAspectPreset) {
        aspect = preset
        guard let ratio = preset.ratio(for: sourceDimensions) else { return }
        let sourceW = Double(sourceDimensions.width)
        let sourceH = Double(sourceDimensions.height)
        var width = sourceW
        var height = width / ratio
        if height > sourceH {
            height = sourceH
            width = height * ratio
        }
        let next = CropRegion(
            x: ((sourceW - width) / 2).rounded(),
            y: ((sourceH - height) / 2).rounded(),
            width: width.rounded(),
            height: height.rounded()
        )
        if let clamped = next.clamped(to: sourceDimensions) {
            withAnimation(.snappy(duration: 0.25)) {
                liveCrop = clamped
            }
            syncTextFromLive()
        }
    }

    private func cropField(_ title: String, text: Binding<String>) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.textMuted)
            TextField(title, text: text)
                .keyboardType(.numberPad)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Theme.text)
                .onChange(of: text.wrappedValue) { _, _ in
                    applyTextToLive()
                }
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .glassSurface(Capsule(), fallback: Theme.well)
        .accessibilityElement(children: .combine)
    }

    private func syncTextFromLive() {
        let crop = liveCrop.clamped(to: sourceDimensions) ?? liveCrop
        xText = "\(Int(crop.x.rounded()))"
        yText = "\(Int(crop.y.rounded()))"
        widthText = "\(Int(crop.width.rounded()))"
        heightText = "\(Int(crop.height.rounded()))"
    }

    private func applyTextToLive() {
        guard let x = Double(xText),
              let y = Double(yText),
              let width = Double(widthText),
              let height = Double(heightText),
              width > 0,
              height > 0,
              let next = CropRegion(x: x, y: y, width: width, height: height).clamped(to: sourceDimensions)
        else { return }
        liveCrop = next
    }
}

private enum CropAspectPreset: String, CaseIterable, Identifiable {
    case free, original, square, wide, tall, classic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .free: "Free"
        case .original: "Original"
        case .square: "1:1"
        case .wide: "16:9"
        case .tall: "9:16"
        case .classic: "4:3"
        }
    }

    func ratio(for source: CGSize) -> Double? {
        switch self {
        case .free: nil
        case .original: source.height > 0 ? Double(source.width / source.height) : nil
        case .square: 1
        case .wide: 16.0 / 9.0
        case .tall: 9.0 / 16.0
        case .classic: 4.0 / 3.0
        }
    }
}

// Fast dimming: four bands instead of even-odd fill each frame.
private struct CropShadeBands: View {
    let contentRect: CGRect
    let cropRect: CGRect
    var shadeColor: Color = .black
    var opacity: Double = 0.45

    var body: some View {
        let c = contentRect
        let r = cropRect
        ZStack(alignment: .topLeading) {
            if r.minY > c.minY + 0.5 {
                band(CGRect(x: c.minX, y: c.minY, width: c.width, height: r.minY - c.minY))
            }
            if c.maxY > r.maxY + 0.5 {
                band(CGRect(x: c.minX, y: r.maxY, width: c.width, height: c.maxY - r.maxY))
            }
            if r.minX > c.minX + 0.5 {
                let h = r.height
                band(CGRect(x: c.minX, y: r.minY, width: r.minX - c.minX, height: h))
            }
            if c.maxX > r.maxX + 0.5 {
                let h = r.height
                band(CGRect(x: r.maxX, y: r.minY, width: c.maxX - r.maxX, height: h))
            }
        }
    }

    private func band(_ r: CGRect) -> some View {
        shadeColor.opacity(opacity)
            .frame(width: max(0, r.width), height: max(0, r.height))
            .position(x: r.midX, y: r.midY)
    }
}

private struct CropCanvasView: View {
    let sourceDimensions: CGSize
    @Binding var liveCrop: CropRegion
    let previewImage: UIImage?
    var onUserGestureEnded: (() -> Void)? = nil

    @State private var activeDrag: ActiveCropDrag?

    private let minimumCropSize = 8.0

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let contentRect = CropLayout.aspectFitRect(source: sourceDimensions, in: bounds)
            let crop = liveCrop.clamped(to: sourceDimensions) ?? liveCrop
            let displayRect = CropLayout.displayRect(for: crop, source: sourceDimensions, in: contentRect)

            ZStack {
                Color.black

                if let previewImage {
                    Image(uiImage: previewImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: contentRect.width, height: contentRect.height)
                        .position(x: contentRect.midX, y: contentRect.midY)
                } else {
                    ProgressView()
                        .tint(Theme.textMuted)
                }

                CropShadeBands(contentRect: contentRect, cropRect: displayRect, opacity: 0.42)
                CropFrameChrome(displayRect: displayRect, crop: crop, showsHandles: true, usesThemeAccent: false)
            }
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0.5, coordinateSpace: .local)
                    .onChanged { value in
                        updateDrag(value, contentRect: contentRect, regionAtStart: crop)
                    }
                    .onEnded { _ in
                        activeDrag = nil
                        onUserGestureEnded?()
                    }
            )
        }
    }

    private func updateDrag(_ value: DragGesture.Value, contentRect: CGRect, regionAtStart: CropRegion) {
        let startPoint = pixelPoint(for: value.startLocation, in: contentRect)
        let currentPoint = pixelPoint(for: value.location, in: contentRect)

        if activeDrag == nil {
            let mode = dragMode(for: value.startLocation, contentRect: contentRect, region: regionAtStart)
            let startRegion = regionAtStart.clamped(to: sourceDimensions) ?? regionAtStart
            activeDrag = ActiveCropDrag(mode: mode, startPoint: startPoint, startRegion: startRegion)
        }

        guard let activeDrag else { return }
        let next: CropRegion
        switch activeDrag.mode {
        case .move:
            next = movedRegion(activeDrag.startRegion, start: activeDrag.startPoint, current: currentPoint)
        case .resize(let handle):
            next = resizedRegion(activeDrag.startRegion, handle: handle, start: activeDrag.startPoint, current: currentPoint)
        }

        if let clamped = next.clamped(to: sourceDimensions, minimumSize: minimumCropSize) {
            liveCrop = clamped
        }
    }

    private func pixelPoint(for point: CGPoint, in contentRect: CGRect) -> CGPoint {
        guard contentRect.width > 0, contentRect.height > 0 else { return .zero }
        let x = min(max(point.x, contentRect.minX), contentRect.maxX)
        let y = min(max(point.y, contentRect.minY), contentRect.maxY)
        return CGPoint(
            x: ((x - contentRect.minX) / contentRect.width) * sourceDimensions.width,
            y: ((y - contentRect.minY) / contentRect.height) * sourceDimensions.height
        )
    }

    private func dragMode(for point: CGPoint, contentRect: CGRect, region: CropRegion) -> CropDragMode {
        let displayRect = CropLayout.displayRect(for: region, source: sourceDimensions, in: contentRect)
        if let handle = resizeHandle(at: point, in: displayRect) {
            return .resize(handle)
        }
        return .move
    }

    private func resizeHandle(at point: CGPoint, in rect: CGRect) -> CropResizeHandle? {
        let cornerTolerance: CGFloat = 28
        let edgeTolerance: CGFloat = 18
        let corners: [(CropResizeHandle, CGPoint)] = [
            (.topLeft, CGPoint(x: rect.minX, y: rect.minY)),
            (.topRight, CGPoint(x: rect.maxX, y: rect.minY)),
            (.bottomLeft, CGPoint(x: rect.minX, y: rect.maxY)),
            (.bottomRight, CGPoint(x: rect.maxX, y: rect.maxY))
        ]
        for (handle, corner) in corners
            where abs(point.x - corner.x) <= cornerTolerance && abs(point.y - corner.y) <= cornerTolerance {
            return handle
        }
        if abs(point.y - rect.minY) <= edgeTolerance, point.x >= rect.minX, point.x <= rect.maxX { return .top }
        if abs(point.y - rect.maxY) <= edgeTolerance, point.x >= rect.minX, point.x <= rect.maxX { return .bottom }
        if abs(point.x - rect.minX) <= edgeTolerance, point.y >= rect.minY, point.y <= rect.maxY { return .left }
        if abs(point.x - rect.maxX) <= edgeTolerance, point.y >= rect.minY, point.y <= rect.maxY { return .right }
        return nil
    }

    private func movedRegion(_ region: CropRegion, start: CGPoint, current: CGPoint) -> CropRegion {
        CropRegion(
            x: region.x + Double(current.x - start.x),
            y: region.y + Double(current.y - start.y),
            width: region.width,
            height: region.height
        )
    }

    private func resizedRegion(_ region: CropRegion, handle: CropResizeHandle, start: CGPoint, current: CGPoint) -> CropRegion {
        let dx = Double(current.x - start.x)
        let dy = Double(current.y - start.y)
        let maxX = Double(sourceDimensions.width)
        let maxY = Double(sourceDimensions.height)

        var left = region.x
        var right = region.x + region.width
        var top = region.y
        var bottom = region.y + region.height

        if handle.movesLeft { left = min(max(0, left + dx), right - minimumCropSize) }
        if handle.movesRight { right = max(min(maxX, right + dx), left + minimumCropSize) }
        if handle.movesTop { top = min(max(0, top + dy), bottom - minimumCropSize) }
        if handle.movesBottom { bottom = max(min(maxY, bottom + dy), top + minimumCropSize) }

        return CropRegion(x: left, y: top, width: right - left, height: bottom - top)
    }
}

private struct CropFrameChrome: View {
    let displayRect: CGRect
    let crop: CropRegion
    var showsHandles: Bool
    var usesThemeAccent: Bool

    private var lineColor: Color { usesThemeAccent ? Theme.primary : .white }
    private var labelBackground: Color { usesThemeAccent ? Theme.surface : Color.black.opacity(0.6) }
    private var labelForeground: Color { usesThemeAccent ? Theme.text : .white }
    private var handleColor: Color { usesThemeAccent ? Theme.primary : .white }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: usesThemeAccent ? 6 : 0, style: .continuous)
                .stroke(lineColor, lineWidth: usesThemeAccent ? 2 : 1)
                .frame(width: displayRect.width, height: displayRect.height)
                .position(x: displayRect.midX, y: displayRect.midY)

            Text("\(Int(crop.width.rounded())) × \(Int(crop.height.rounded()))")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(labelForeground)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(labelBackground.opacity(usesThemeAccent ? 0.95 : 0.9), in: Capsule())
                .position(x: displayRect.midX, y: max(displayRect.minY - 12, 14))

            if showsHandles {
                CropGuides(rect: displayRect)
                    .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
                CropCornerBrackets(rect: displayRect, length: min(22, displayRect.width / 3, displayRect.height / 3))
                    .stroke(handleColor, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                    .shadow(color: .black.opacity(0.3), radius: 2)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct CropGuides: Shape {
    let rect: CGRect

    func path(in _: CGRect) -> Path {
        var path = Path()
        for i in 1...2 {
            let x = rect.minX + rect.width * CGFloat(i) / 3
            let y = rect.minY + rect.height * CGFloat(i) / 3
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}

private struct CropCornerBrackets: Shape {
    let rect: CGRect
    let length: CGFloat

    func path(in _: CGRect) -> Path {
        var path = Path()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: rect.minX, y: rect.minY), 1, 1),
            (CGPoint(x: rect.maxX, y: rect.minY), -1, 1),
            (CGPoint(x: rect.minX, y: rect.maxY), 1, -1),
            (CGPoint(x: rect.maxX, y: rect.maxY), -1, -1)
        ]
        for (corner, dx, dy) in corners {
            path.move(to: CGPoint(x: corner.x + dx * length, y: corner.y))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * length))
        }
        return path
    }
}

private struct ActiveCropDrag {
    let mode: CropDragMode
    let startPoint: CGPoint
    let startRegion: CropRegion
}

private enum CropDragMode {
    case move
    case resize(CropResizeHandle)
}

private enum CropResizeHandle {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    var movesLeft: Bool {
        self == .topLeft || self == .bottomLeft || self == .left
    }

    var movesRight: Bool {
        self == .topRight || self == .bottomRight || self == .right
    }

    var movesTop: Bool {
        self == .topLeft || self == .topRight || self == .top
    }

    var movesBottom: Bool {
        self == .bottomLeft || self == .bottomRight || self == .bottom
    }
}

private struct PreviewChrome: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .glassSurface(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        } else {
            content
        }
    }
}

private extension UIImage {
    static func firstFrame(from url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return UIImage(cgImage: image)
    }

    /// First frame of a video for inline previews (not for playback).
    static func videoPosterFrame(from url: URL) async -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        // Strict zero tolerances at t=0 often fail for HEVC (and some open-GOP H.264); allow the nearest
        // decodable frame. Try a few start times in case t=0 has no keyframe.
        generator.requestedTimeToleranceAfter = .positiveInfinity
        generator.requestedTimeToleranceBefore = .positiveInfinity
        let maxEdge: CGFloat = 1920
        generator.maximumSize = CGSize(width: maxEdge, height: maxEdge)

        let startTimes: [CMTime] = [
            .zero,
            CMTime(seconds: 0.1, preferredTimescale: 600),
            CMTime(seconds: 0.5, preferredTimescale: 600)
        ]
        for t in startTimes {
            do {
                let (cg, _) = try await generator.image(at: t)
                return UIImage(cgImage: cg)
            } catch {
                continue
            }
        }
        return nil
    }
}

private struct FullImagePreview: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()

            ZoomableImageView(image: image)
                .ignoresSafeArea()

            FullScreenCloseButton { dismiss() }
        }
    }
}

private struct FullVideoPlayer: View {
    let url: URL
    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()

            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            } else {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            FullScreenCloseButton { dismiss() }
        }
        .onAppear {
            PreviewAudioSession.configureForPlayback()
            if player == nil {
                let newPlayer = AVPlayer(url: url)
                newPlayer.allowsExternalPlayback = false
                newPlayer.usesExternalPlaybackWhileExternalScreenIsActive = false
                player = newPlayer
            }
            player?.play()
        }
        .onDisappear {
            player?.pause()
        }
    }
}

private struct FullAudioPlayer: View {
    let url: URL
    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()

            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            } else {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            FullScreenCloseButton { dismiss() }
        }
        .onAppear {
            PreviewAudioSession.configureForPlayback()
            if player == nil {
                let newPlayer = AVPlayer(url: url)
                newPlayer.allowsExternalPlayback = false
                newPlayer.usesExternalPlaybackWhileExternalScreenIsActive = false
                player = newPlayer
            }
            player?.play()
        }
        .onDisappear {
            player?.pause()
        }
    }
}

private enum PreviewAudioSession {
    static func configureForPlayback() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            assertionFailure("Unable to configure preview audio session: \(error)")
        }
    }
}

private enum VideoPreviewSupport {
    static func isPlayable(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        return (try? await asset.load(.isPlayable)) ?? false
    }

}

private struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.backgroundColor = .black
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 6
        scrollView.bouncesZoom = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.decelerationRate = .fast

        let imageView = context.coordinator.imageView
        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.frame = scrollView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        context.coordinator.scrollView = scrollView

        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.imageView.image = image
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let imageView = UIImageView()
        weak var scrollView: UIScrollView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        @objc func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let scrollView else { return }

            if scrollView.zoomScale > scrollView.minimumZoomScale {
                scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
                return
            }

            let location = recognizer.location(in: imageView)
            let zoomScale = min(scrollView.maximumZoomScale, 2.5)
            let width = scrollView.bounds.size.width / zoomScale
            let height = scrollView.bounds.size.height / zoomScale
            let zoomRect = CGRect(
                x: location.x - (width / 2),
                y: location.y - (height / 2),
                width: width,
                height: height
            )

            scrollView.zoom(to: zoomRect, animated: true)
        }
    }
}

private struct FullScreenCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            Image(systemName: "xmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .glassSurface(Circle(), interactive: true, fallback: .white.opacity(0.18))
        }
        .padding(.top, 12)
        .padding(.leading, 16)
        .accessibilityLabel("Close")
    }
}

/// Lightweight, non-interactive thumbnail for lists (no full-screen viewer attached).
struct MediaThumbnail: View {
    let url: URL
    let category: MediaCategory
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(category.tint.gradient)
                Image(systemName: category.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
            }
        }
        .clipped()
        .task(id: url) {
            switch category {
            case .image, .animatedImage:
                image = await Task.detached(priority: .utility) {
                    UIImage.thumbnail(from: url, maxPixel: 240)
                }.value
            case .video:
                image = await UIImage.videoPosterFrame(from: url)
            case .audio:
                image = nil
            }
        }
        .accessibilityHidden(true)
    }
}

private extension UIImage {
    static func thumbnail(from url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
