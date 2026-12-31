import CoreGraphics
import Foundation
import Observation

struct ResolutionOption: Identifiable, Hashable {
    let id: String
    let label: String
    let dimensions: CGSize?
}

struct FPSOption: Identifiable, Hashable {
    let id: String
    let label: String
    let value: Double?
}

/// Services with a well-known size limit, for people who know where a file is going but not how big it may be.
/// Limits checked December 2026.
enum SizeDestination: String, CaseIterable, Identifiable, Hashable {
    case email, discord, whatsApp

    var id: String { rawValue }

    var label: String {
        switch self {
        case .email: "Email"
        case .discord: "Discord"
        case .whatsApp: "WhatsApp"
        }
    }

    var megabytes: Int {
        switch self {
        // Mail allows 20 MB per message (iCloud) or 25 MB (Gmail), and attachments
        // grow by more than a third when they are encoded for sending.
        case .email: 14
        // Without Nitro.
        case .discord: 20
        // A video sent as a video rather than as a document.
        case .whatsApp: 64
        }
    }

    func accepts(_ format: OutputFormat) -> Bool {
        self != .whatsApp || format.category == .video
    }
}

/// One editable metadata field in the convert screen (backed by a `DiscoveredMetadataTag`).
struct MetadataFieldRowModel: Identifiable, Hashable {
    let id: String
    let tag: DiscoveredMetadataTag
    var value: String
    var isRemoved: Bool

    init(tag: DiscoveredMetadataTag) {
        self.id = tag.id
        self.tag = tag
        self.value = tag.value
        self.isRemoved = tag.defaultIsRemoved
    }
}

/// Output audio for video (or audio extracted from video). Values are never upsampled past the source in encoding.
enum VideoOutputAudioQualityPreset: String, CaseIterable, Identifiable, Hashable {
    case auto
    case k192, k160, k128, k96, k64, k48, k32

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto:   "Original"
        case .k192:   "192 kbps"
        case .k160:   "160 kbps"
        case .k128:   "128 kbps"
        case .k96:    "96 kbps"
        case .k64:    "64 kbps"
        case .k48:    "48 kbps"
        case .k32:    "32 kbps"
        }
    }

    var explicitKbps: Int? {
        switch self {
        case .auto:   return nil
        case .k192:   return 192
        case .k160:   return 160
        case .k128:   return 128
        case .k96:    return 96
        case .k64:    return 64
        case .k48:    return 48
        case .k32:    return 32
        }
    }

    static func closestPreset(for kbps: Int) -> VideoOutputAudioQualityPreset {
        allCases
            .filter { $0.explicitKbps != nil }
            .min { lhs, rhs in
                abs((lhs.explicitKbps ?? kbps) - kbps) < abs((rhs.explicitKbps ?? kbps) - kbps)
            } ?? .auto
    }
}

@MainActor
@Observable
final class OutputConfigViewModel {
    private(set) var input: MediaFile
    private let baseFormats: [OutputFormat]

    /// Live Photos add video exports of their movie once it has been inspected.
    var formats: [OutputFormat] {
        livePhotoMovie == nil ? baseFormats : baseFormats + FormatMatrix.livePhotoVideoOutputs
    }

    var selectedFormat: OutputFormat {
        didSet {
            // A GIF's size has nothing to do with the video's, so each keeps its own target.
            if selectedFormat == .gif, oldValue != .gif { fractionBeforeGIF = targetFraction }
            syncLivePhotoSource()
            // A resolution or frame rate the user locked still applies in the new format
            // when it is offered there. Everything else starts over.
            isApplyingAutoTarget = true
            if !isResolutionLocked || !resolutionOptions.contains(where: { $0.id == selectedResolutionID }) {
                selectedResolutionID = "original"
                isResolutionLocked = false
            }
            if !isFPSLocked || !fpsOptions.contains(where: { $0.value == selectedFPS }) {
                selectedFPS = nil
                isFPSLocked = false
            }
            if selectedFormat == .gif {
                applyGIFDefaults()
            } else if oldValue == .gif, let fractionBeforeGIF {
                targetFraction = fractionBeforeGIF
            }
            isApplyingAutoTarget = false
            clampTargetFractionToMinimum()
            refreshAutoTargetSelections()
        }
    }

    var operationMode: OutputOperationMode = .autoTarget {
        didSet {
            if operationMode == .autoTarget, !selectedFormat.supportsTargetSize {
                operationMode = .manual
                return
            }
            if selectedFormat == .gif, operationMode != oldValue {
                isApplyingAutoTarget = true
                applyGIFTargetDefault()
                isApplyingAutoTarget = false
            }
            clampTargetFractionToMinimum()
            refreshAutoTargetSelections()
        }
    }
    var isResolutionLocked = false {
        didSet {
            clampTargetFractionToMinimum()
            refreshAutoTargetSelections()
        }
    }
    var isFPSLocked = false {
        didSet {
            clampTargetFractionToMinimum()
            refreshAutoTargetSelections()
        }
    }
    var isAudioQualityLocked = false {
        didSet {
            clampTargetFractionToMinimum()
            refreshAutoTargetSelections()
        }
    }
    var selectedResolutionID = "original"
    var customWidthText = ""
    var customHeightText = ""
    /// Typing one custom dimension scales the other to the source's shape.
    var preservesCustomAspectRatio = true {
        didSet {
            if preservesCustomAspectRatio, !oldValue { updateCustomWidth(customWidthText) }
        }
    }
    var selectedFPS: Double? {
        didSet {
            guard !isApplyingAutoTarget else { return }
            if isAutoTargetMode, !isFPSLocked {
                isFPSLocked = true
            }
            clampTargetFractionToMinimum()
            refreshAutoTargetSelections()
        }
    }
    var cropRegion: CropRegion?
    var mediaRotation: MediaRotation = .none
    var isMirrored = false
    var audioEdits = AudioEditSettings() {
        didSet {
            clampTargetFractionToMinimum()
            refreshAutoTargetSelections()
        }
    }
    /// Video playback rate chosen in the video editor. Audio-only exports keep
    /// their own speed in `audioEdits`, so the two never desynchronize.
    var videoSpeed: Double = 1 {
        didSet {
            clampTargetFractionToMinimum()
            refreshAutoTargetSelections()
        }
    }

    var shouldShowAudioEditor: Bool {
        isAudioOutput && (input.category == .audio || input.audioCodec != nil)
            && (input.duration.map { $0.isFinite && $0 > 0 } ?? false)
    }

    var audioOutputDuration: Double? {
        input.duration.map { audioEdits.outputDuration(sourceDuration: $0) }
    }

    private var planningDuration: Double? {
        isAudioOutput ? audioOutputDuration : videoOutputDuration
    }

    /// Speed applies only when encoding a video into another video or a GIF.
    var effectiveVideoSpeed: Double {
        input.category == .video && selectedFormat.isMoving ? videoSpeed : 1
    }

    /// Output length after the video speed change; equals the source otherwise.
    var videoOutputDuration: Double? {
        input.duration.map { $0 / effectiveVideoSpeed }
    }
    var webpQuality: Double = 0.82
    // A size preset can exactly equal the end of the slider. That selection
    // still has a byte limit, unlike dragging the slider to maximum quality.
    private var explicitMaximumBytes: Int64?
    private var usesMaximumQuality: Bool {
        targetFraction == 1 && (explicitMaximumBytes == nil || explicitMaximumBytes != targetSizeSliderReferenceBytes)
    }

    var targetFraction: Double = 1.0 {
        didSet {
            explicitMaximumBytes = nil
            syncMegabytesText()
            refreshAutoTargetSelections()
        }
    }
    var megabytesText = ""
    var usesSinglePassVideoTargetEncode = true
    var videoOutputAudioQuality: VideoOutputAudioQualityPreset = .auto {
        didSet {
            guard !isApplyingAutoTarget else { return }
            if isAutoTargetMode, !isAudioQualityLocked {
                isAudioQualityLocked = true
            }
            clampTargetFractionToMinimum()
            refreshAutoTargetSelections()
        }
    }

    private var isApplyingAutoTarget = false
    private var fractionBeforeGIF: Double?
    private var sourceWasTrimmed = false
    private(set) var durationBeforeTrim: TimeInterval?
    private(set) var isTrimmingVideo = false

    private var pngBaseline: ImageConverter.PNGSizeBaseline?
    private var pngBaselineConfig: ConversionConfig?
    private var pngBaselineErrorConfig: ConversionConfig?

    var shouldShowPNGDimensions: Bool { selectedFormat == .png && effectiveSourceDimensions != nil }

    /// Dimension changes use arithmetic only; crop/rotation/metadata changes
    /// request a new full-resolution baseline.
    var pngBaselineRequest: ConversionConfig? {
        guard selectedFormat == .png, hasCompletedMetadataDiscovery else { return nil }
        var config = makeConfig()
        config.targetDimensions = nil
        return config
    }

    func preparePNGBaseline() async {
        guard let request = pngBaselineRequest, pngBaselineConfig != request else { return }
        do {
            try await Task.sleep(for: .milliseconds(300))
            let input = input
            let task = Task.detached(priority: .utility) {
                try await ImageConverter().measurePNGBaselineWithFallback(input: input, config: request)
            }
            let baseline = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: { task.cancel() }
            try Task.checkCancellation()
            guard pngBaselineRequest == request else { return }
            pngBaseline = baseline
            pngBaselineConfig = request
            pngBaselineErrorConfig = nil
        } catch is CancellationError {
            // The replacement task owns the estimate.
        } catch {
            guard !Task.isCancelled, pngBaselineRequest == request else { return }
            pngBaselineErrorConfig = request
        }
    }

    var pngDimensions: CGSize? { resolvedDimensions ?? effectiveSourceDimensions }

    var pngDimensionScale: Double {
        get {
            guard let source = effectiveSourceDimensions, let dimensions = pngDimensions else { return 1 }
            return min(1, max(pngMinimumScale, Double(max(dimensions.width, dimensions.height) / max(source.width, source.height))))
        }
        set {
            guard let source = effectiveSourceDimensions else { return }
            let scale = min(1, max(pngMinimumScale, newValue))
            if scale >= 1 {
                selectedResolutionID = "original"
            } else {
                selectedResolutionID = "custom"
                customWidthText = "\(max(1, Int((source.width * scale).rounded())))"
                customHeightText = "\(max(1, Int((source.height * scale).rounded())))"
            }
        }
    }

    var pngMinimumScale: Double {
        guard let source = effectiveSourceDimensions else { return 1 }
        return 1 / max(1, Double(max(source.width, source.height)))
    }

    var pngDimensionsLabel: String {
        guard let dimensions = pngDimensions else { return "Original" }
        return "\(Int(dimensions.width.rounded())) × \(Int(dimensions.height.rounded()))"
    }

    var pngEstimatedBytes: Int64? {
        guard let request = pngBaselineRequest, pngBaselineConfig == request,
              let baseline = pngBaseline, let dimensions = pngDimensions else { return nil }
        let ratio = Double(dimensions.width * dimensions.height / (baseline.dimensions.width * baseline.dimensions.height))
        return max(1, Int64((Double(baseline.bytes) * min(1, ratio)).rounded()))
    }

    var pngSizeEstimateLabel: String {
        if let bytes = pngEstimatedBytes {
            let size = bytes < 1_000 ? "\(bytes) bytes" : MetadataFormatter.bytes(bytes)
            return "Estimated size: \(size). Actual file size may vary."
        }
        if let request = pngBaselineRequest, pngBaselineErrorConfig == request {
            return "Size estimate unavailable. You can still convert."
        }
        return "Estimating size…"
    }

    // MARK: - Output metadata

    /// When `true`, strip all EXIF / container tags. When `false`, use per-field rows.
    var removeAllMetadata = false
    /// Starts as `true` so Convert cannot snapshot an empty retention policy before
    /// the view's metadata-discovery task gets its first opportunity to run.
    private(set) var isLoadingDiscoveredMetadata = true
    private(set) var hasCompletedMetadataDiscovery = false
    private(set) var discoveredMetadataTags: [DiscoveredMetadataTag] = []
    var metadataFieldRows: [MetadataFieldRowModel] = []
    private var metadataLoadToken = UUID()

    init(input: MediaFile) {
        self.input = input
        self.baseFormats = FormatMatrix.allowedOutputs(for: input.category)
        let livePhotoMovieURL = input.category == .image ? input.livePhoto?.movieURL : nil
        self.livePhotoMovieURL = livePhotoMovieURL
        if livePhotoMovieURL != nil {
            livePhotoOriginalStill = input
            livePhotoStill = input
        }
        self.selectedFormat = FormatMatrix.defaultOutput(for: input.category)
        if !baseFormats.contains(selectedFormat), let first = baseFormats.first {
            self.selectedFormat = first
        }
        syncCustomDimensionsFromOriginal()
        clampTargetFractionToMinimum()
        untouchedSettings = settingsWithoutMetadata
    }

    func loadDiscoveredMetadataIfNeeded() async {
        guard !hasCompletedMetadataDiscovery else { return }

        let token = UUID()
        metadataLoadToken = token
        isLoadingDiscoveredMetadata = true
        let tags = await MediaTagDiscovery.discover(for: input)
        guard token == metadataLoadToken else { return }
        discoveredMetadataTags = tags
        if metadataFieldRows.isEmpty {
            metadataFieldRows = tags.map { MetadataFieldRowModel(tag: $0) }
        }
        hasCompletedMetadataDiscovery = true
        isLoadingDiscoveredMetadata = false
    }

    /// Serialize saves on the model that owns the input, rather than a transient
    /// sheet callback. A cancelled or stale export never replaces the current input.
    @MainActor
    func trimVideo(
        sourceURL: URL,
        export: () async throws -> MediaFile
    ) async throws -> URL {
        guard !isTrimmingVideo else {
            throw ConversionError.invalidInput("A video trim is already being saved.")
        }
        guard input.url == sourceURL, input.category == .video else {
            throw ConversionError.invalidInput("Reopen the editor to trim the current video.")
        }
        isTrimmingVideo = true
        defer { isTrimmingVideo = false }
        let previousInput = input
        let inspected = try await export()
        let ownedURL = inspected.url
        do {
            try Task.checkCancellation()
            guard input.url == sourceURL, inspected.category == .video else {
                throw ConversionError.invalidInput("The trimmed video could not replace the current input.")
            }
            let trimmedMedia = MediaFile(
                id: previousInput.id,
                url: ownedURL,
                originalFilename: previousInput.originalFilename,
                category: inspected.category,
                sizeOnDisk: inspected.sizeOnDisk,
                dimensions: inspected.dimensions,
                duration: inspected.duration,
                fps: inspected.fps,
                bitrate: inspected.bitrate,
                audioBitrate: inspected.audioBitrate,
                videoCodec: inspected.videoCodec,
                videoColor: inspected.videoColor,
                audioCodec: inspected.audioCodec,
                containerFormat: inspected.containerFormat,
                original: previousInput.original ?? OriginalFileInfo(
                    sizeOnDisk: previousInput.sizeOnDisk, containerFormat: previousInput.containerFormat
                )
            )
            replaceInput(trimmedMedia)
            return ownedURL
        } catch {
            ImportStorage.remove(ownedURL)
            throw error
        }
    }

    /// Replaces the source after a video trim while preserving the user's
    /// output choices. The trimmed file becomes the source for the final export.
    func replaceInput(_ input: MediaFile) {
        guard input.category == self.input.category else { return }
        if input.category == .video, !sourceWasTrimmed {
            durationBeforeTrim = self.input.duration
        }
        self.input = input
        if livePhotoMovie != nil, input.category == .video {
            livePhotoMovie = input
        }
        audioEdits = AudioEditSettings()
        sourceWasTrimmed = true
        metadataLoadToken = UUID()
        isLoadingDiscoveredMetadata = true
        hasCompletedMetadataDiscovery = false
        discoveredMetadataTags = []
        metadataFieldRows = []
        pngBaseline = nil
        pngBaselineConfig = nil
        pngBaselineErrorConfig = nil
        clampTargetFractionToMinimum()
        refreshAutoTargetSelections()
    }

    // MARK: - Live Photo

    /// The movie imported with a Live Photo still; nil for other inputs.
    let livePhotoMovieURL: URL?
    /// The inspected movie. Video formats are offered once it is readable.
    private(set) var livePhotoMovie: MediaFile?
    /// Movie time of the photo's own key photo, when the movie records it.
    private(set) var livePhotoOriginalKeyPhotoTime: Double?
    /// Movie time of a different key photo; nil exports the original still.
    private(set) var livePhotoKeyPhotoTime: Double?
    /// The imported still, kept while a movie frame is the key photo.
    private(set) var livePhotoOriginalStill: MediaFile?
    /// The still exported for image formats: the original or a rendered movie frame.
    private var livePhotoStill: MediaFile?
    /// Discovered metadata per source kind, so switching between the still and
    /// the movie keeps each one's field choices.
    private var metadataByCategory: [MediaCategory: (tags: [DiscoveredMetadataTag], rows: [MetadataFieldRowModel])] = [:]

    var isLivePhoto: Bool { livePhotoMovieURL != nil }

    /// Files this conversion owns beyond the imported still.
    var livePhotoOwnedFileURLs: [URL] {
        [livePhotoMovieURL, livePhotoStill.map(\.url)]
            .compactMap { $0 }
            .filter { $0 != livePhotoOriginalStill?.url }
    }

    func attachLivePhotoMovie(_ movie: MediaFile, originalKeyPhotoTime: Double?) {
        guard let livePhotoMovieURL, let still = livePhotoOriginalStill, livePhotoMovie == nil,
              movie.url == livePhotoMovieURL, movie.category == .video, movie.dimensions != nil else { return }
        // Share the still's identity and name so results belong to this conversion.
        livePhotoMovie = MediaFile(
            id: still.id, url: movie.url, originalFilename: still.originalFilename, category: .video,
            sizeOnDisk: movie.sizeOnDisk, dimensions: movie.dimensions, duration: movie.duration,
            fps: movie.fps, bitrate: movie.bitrate, audioBitrate: movie.audioBitrate,
            videoCodec: movie.videoCodec, videoColor: movie.videoColor, audioCodec: movie.audioCodec,
            containerFormat: movie.containerFormat
        )
        livePhotoOriginalKeyPhotoTime = originalKeyPhotoTime
    }

    /// Exports a rendered movie frame as the still, or the original photo when
    /// `rendered` is nil. A previously rendered key photo is deleted.
    func useLivePhotoKeyPhoto(_ rendered: MediaFile?, at time: Double?) {
        guard let original = livePhotoOriginalStill else {
            if let rendered { ImportStorage.remove(rendered.url) }
            return
        }
        let previous = livePhotoStill
        let next: MediaFile
        if let rendered, let time {
            next = MediaFile(
                id: original.id, url: rendered.url, originalFilename: original.originalFilename,
                category: .image, sizeOnDisk: rendered.sizeOnDisk, dimensions: rendered.dimensions,
                containerFormat: rendered.containerFormat
            )
            livePhotoKeyPhotoTime = time
        } else {
            next = original
            livePhotoKeyPhotoTime = nil
        }
        livePhotoStill = next
        if input.category == .image {
            switchLivePhotoSource(to: next)
        }
        if let previous, previous.url != original.url, previous.url != next.url {
            ImportStorage.remove(previous.url)
        }
        clampTargetFractionToMinimum()
        refreshAutoTargetSelections()
    }

    private func syncLivePhotoSource() {
        guard let still = livePhotoStill else { return }
        switchLivePhotoSource(to: selectedFormat.isMoving ? (livePhotoMovie ?? still) : still)
    }

    private func switchLivePhotoSource(to next: MediaFile) {
        let previous = input
        guard next.url != previous.url else { return }
        // Keep the same framed region on the full-size still, a key frame, or the movie.
        if let crop = cropRegion, let from = previous.dimensions, let to = next.dimensions {
            cropRegion = crop.scaled(from: mediaRotation.applied(to: from), to: mediaRotation.applied(to: to))
        }
        if next.category != previous.category {
            // A key frame carries the photo's metadata; the movie has its own tags.
            if hasCompletedMetadataDiscovery {
                metadataByCategory[previous.category] = (discoveredMetadataTags, metadataFieldRows)
            }
            metadataLoadToken = UUID()
            if let cached = metadataByCategory[next.category] {
                discoveredMetadataTags = cached.tags
                metadataFieldRows = cached.rows
                hasCompletedMetadataDiscovery = true
                isLoadingDiscoveredMetadata = false
            } else {
                discoveredMetadataTags = []
                metadataFieldRows = []
                hasCompletedMetadataDiscovery = false
                isLoadingDiscoveredMetadata = true
            }
        }
        input = next
        customWidthText = ""
        customHeightText = ""
        syncCustomDimensionsFromOriginal()
        pngBaseline = nil
        pngBaselineConfig = nil
        pngBaselineErrorConfig = nil
    }

    /// Cache invalidation should begin only after discovery establishes the initial
    /// retention policy. The initial `nil` to populated transition is background
    /// model setup, not a user configuration edit.
    var cacheInvalidationConfig: ConversionConfig? {
        guard hasCompletedMetadataDiscovery else { return nil }
        return makeConfig()
    }

    var canConvert: Bool {
        !isTrimmingVideo && !isLoadingDiscoveredMetadata && !wouldProduceUnchangedOutput
    }

    /// Shown beside Convert when it is off because the output would match the source.
    var unchangedOutputMessage: String? {
        guard !isTrimmingVideo, !isLoadingDiscoveredMetadata, wouldProduceUnchangedOutput else { return nil }
        let choices = selectedFormat.supportsTargetSize ? "another format, a smaller size," : "another format"
        return "Already \(selectedFormat.displayName). Choose \(choices) or edit it first."
    }

    private var untouchedSettings: ConversionConfig?

    private var settingsWithoutMetadata: ConversionConfig {
        var config = makeConfig()
        config.metadata = .default
        return config
    }

    /// Whether leaving would lose edits or choices made for this file. Remove All Metadata is
    /// remembered for the next file, so it doesn't count.
    var hasUserChanges: Bool {
        sourceWasTrimmed || livePhotoKeyPhotoTime != nil || hasEditedMetadataFields
            || settingsWithoutMetadata != untouchedSettings
    }

    /// Compare the effective output with the source, so reverting edits also
    /// disables Convert. A different container or codec is still a conversion.
    private var wouldProduceUnchangedOutput: Bool {
        // A Live Photo's movie is never a file the user had; even an unchanged copy is new output.
        guard !sourceWasTrimmed,
              !(isLivePhoto && input.category == .video),
              selectedFormat.category == input.category,
              matchesSourceContainer,
              !hasMetadataChanges else { return false }

        switch input.category {
        case .video:
            return shouldShowRemuxBadgeOnTargetSize
                && (!shouldShowVideoOutputAudio || videoOutputAudioQuality == .auto)
        case .audio:
            return shouldShowRemuxBadgeOnTargetSize
        case .image:
            guard livePhotoKeyPhotoTime == nil,
                  normalizedCropRegion == nil,
                  mediaRotation == .none,
                  !isMirrored,
                  resolvedDimensions == nil || resolvedDimensions == input.dimensions else { return false }
            // WebP always applies its explicit quality setting. A smaller image
            // target can also change the output even at the slider's maximum.
            if selectedFormat == .webpImage { return false }
            return !selectedFormat.supportsTargetSize || targetSizeBytes >= input.sizeOnDisk
        case .animatedImage:
            return false
        }
    }

    private var matchesSourceContainer: Bool {
        let source = input.containerFormat.lowercased()
        switch selectedFormat {
        case .jpg: return source == "jpg" || source == "jpeg"
        case .tiff: return source == "tif" || source == "tiff"
        default: return source == selectedFormat.fileExtension
        }
    }

    private var hasMetadataChanges: Bool {
        removeAllMetadata || hasEditedMetadataFields
    }

    private var hasEditedMetadataFields: Bool {
        metadataFieldRows.contains { row in
            if row.isRemoved != row.tag.defaultIsRemoved { return true }
            return !row.isRemoved && row.value != row.tag.value
        }
    }

    /// Rebuilds rows from a fresh discovery (e.g. after changing the advanced preference).
    func resetMetadataRowsFromDiscovery() {
        metadataFieldRows = discoveredMetadataTags.map { MetadataFieldRowModel(tag: $0) }
    }

    func makeMetadataPolicy() -> MetadataExportPolicy {
        let streamIndices = Set(
            discoveredMetadataTags.compactMap { tag -> Int? in
                if case .ffprobeStream(let i) = tag.kind { return i }
                return nil
            }
        ).sorted()
        if removeAllMetadata {
            return MetadataExportPolicy(
                stripAll: true,
                retainedFormatTags: [:],
                retainedStreamTags: [:],
                retainedImageTags: [],
                sourceStreamIndicesForTagStrip: streamIndices
            )
        }
        var format: [String: String] = [:]
        var stream: [Int: [String: String]] = [:]
        var image: [ImageMetadataEntry] = []
        for row in metadataFieldRows where !row.isRemoved {
            switch row.tag.kind {
            case .ffprobeFormat:
                format[row.tag.tagKey] = row.value
            case .ffprobeStream(let index):
                var m = stream[index] ?? [:]
                m[row.tag.tagKey] = row.value
                stream[index] = m
            case .image(let entry):
                guard !row.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                var e = entry
                e.value = row.value
                image.append(e)
            }
        }
        return MetadataExportPolicy(
            stripAll: false,
            retainedFormatTags: format,
            retainedStreamTags: stream,
            retainedImageTags: image,
            sourceStreamIndicesForTagStrip: streamIndices
        )
    }

    var resolutionOptions: [ResolutionOption] {
        guard let source = effectiveSourceDimensions, shouldShowResolution else { return [] }
        if selectedFormat == .gif { return gifResolutionOptions(source: source) }
        let sourceShortEdge = min(source.width, source.height)
        var options = [ResolutionOption(id: "original", label: "Original", dimensions: nil)]
        let presets: [(String, CGFloat)] = [
            ("2K", 1440),
            ("1080p", 1080),
            ("720p", 720),
            ("480p", 480),
            ("360p", 360)
        ]

        for preset in presets where sourceShortEdge > preset.1 {
            let dimensions = scaledDimensions(presetShortEdge: preset.1, source: source)
            options.append(ResolutionOption(id: preset.0, label: preset.0, dimensions: dimensions))
        }

        options.append(ResolutionOption(id: "custom", label: "Custom", dimensions: customDimensions))
        return options
    }

    var fpsOptions: [FPSOption] {
        guard let sourceFPS = input.fps, shouldShowFPS else { return [] }
        if selectedFormat == .gif {
            let presets = GIFPlanner.fpsPresets.filter { $0 < sourceFPS - 0.01 }
                .map { FPSOption(id: "\(Int($0))", label: "\(Int($0))", value: $0) }
            guard sourceFPS <= GIFPlanner.maximumFPS else { return presets }
            return [FPSOption(id: "original", label: "\(fpsDisplayText(sourceFPS)) (Source)", value: nil)] + presets
        }
        var options = [FPSOption(id: "original", label: "\(fpsDisplayText(sourceFPS)) (Source)", value: nil)]
        for fps in [60.0, 30.0, 24.0, 15.0] where fps <= sourceFPS.rounded(.up) {
            if abs(fps - sourceFPS) < 0.01 {
                continue
            }
            options.append(FPSOption(id: "\(Int(fps))", label: "\(Int(fps))", value: fps))
        }
        return options
    }

    var videoAudioQualityOptions: [VideoOutputAudioQualityPreset] {
        guard shouldShowVideoOutputAudio else { return VideoOutputAudioQualityPreset.allCases }
        guard let sourceKbps = input.audioBitrate.map({ max(1, $0 / 1000) }) else {
            return VideoOutputAudioQualityPreset.allCases
        }
        return VideoOutputAudioQualityPreset.allCases.filter { preset in
            guard preset != .auto else { return true }
            guard let explicitKbps = preset.explicitKbps else { return false }
            return explicitKbps < sourceKbps
        }
    }

    var videoAudioQualitySelectionLabel: String {
        videoOutputAudioQuality.label
    }

    var videoAudioSourceLabel: String {
        if let sourceKbps = input.audioBitrate.map({ max(1, $0 / 1000) }) {
            return "\(sourceKbps) kbps (Source)"
        }
        return "(Source)"
    }

    var shouldShowResolution: Bool {
        selectedFormat.category != .audio && input.dimensions != nil
    }

    var shouldShowCrop: Bool {
        (input.category == .image || input.category == .video)
            && selectedFormat.category != .audio
            && input.dimensions != nil
    }

    /// Crop shown in the convert preview; hidden when uncropped/full-frame.
    var cropRectForDisplay: CropRegion? {
        normalizedCropRegion
    }

    /// Re-run size planning after the user finishes a crop (avoid doing this on every drag frame).
    func refreshAfterCropChange() {
        clampTargetFractionToMinimum()
        refreshAutoTargetSelections()
    }

    var shouldShowFPS: Bool {
        selectedFormat.isMoving && input.fps != nil
    }

    var shouldShowOperationMode: Bool {
        selectedFormat.supportsTargetSize && !usesVideoQualityFallback
    }

    var isAutoTargetMode: Bool {
        operationMode == .autoTarget && selectedFormat.supportsTargetSize && !usesVideoQualityFallback
    }

    var shouldShowTargetSize: Bool {
        selectedFormat.supportsTargetSize
    }

    var shouldShowSinglePassVideoTargetToggle: Bool {
        selectedFormat.supportsTwoPassVideoEncoding
            && selectedFormat.supportsTargetSize
            && !usesVideoQualityFallback
    }

    var usesTwoPassVideoEncoding: Bool {
        shouldShowSinglePassVideoTargetToggle && !usesSinglePassVideoTargetEncode
    }

    var shouldShowWebPQuality: Bool {
        selectedFormat == .webpImage
    }

    var shouldShowVideoOutputAudio: Bool {
        input.category == .video
            && input.audioCodec != nil
            && selectedFormat.category == .video
    }

    var shouldShowTargetSizeEstimate: Bool {
        selectedFormat.category == .audio || selectedFormat == .gif || !isAutoTargetMode || usesVideoQualityFallback
    }

    var isAudioOutput: Bool {
        selectedFormat.category == .audio
    }

    var usesVideoQualityFallback: Bool {
        input.category == .video
            && selectedFormat.category == .video
            && !hasKnownDuration(input)
    }

    var targetControlTitle: String {
        usesVideoQualityFallback ? "Quality" : "Target Size"
    }

    var targetControlValueLabel: String? {
        guard usesVideoQualityFallback else { return nil }
        return "Quality \(Int((targetFraction * 100).rounded()))%"
    }

    var targetControlMinimumLabel: String? {
        return usesVideoQualityFallback ? "Smaller file" : nil
    }

    var targetControlAccessibilityLabel: String {
        usesVideoQualityFallback ? "Encode quality" : "Target size"
    }

    var losslessNote: String? {
        if selectedFormat == .webpImage {
            return "WebP uses quality mode (single pass). Output size is not guaranteed."
        }
        return selectedFormat.supportsTargetSize ? nil : "\(selectedFormat.fileExtension.uppercased()) is lossless. Output size depends on dimensions."
    }

    var targetSizeBytes: Int64 {
        let ref = targetSizeSliderReferenceBytes
        return max(targetMinimumSizeBytes, Int64((Double(ref) * targetFraction).rounded(.toNearestOrEven)))
    }

    /// The closest common sizes below the input that these settings can reach.
    var suggestedTargetSizesMB: [Int] {
        let common = selectedFormat == .gif ? [1, 2, 5, 8, 10] : [1, 2, 5, 8, 10, 20, 25, 50, 100]
        let destinations = Set(targetSizeDestinations.map(\.megabytes))
        let sizes = common.filter { !destinations.contains($0) && canTarget(megabytes: $0) }
        return Array(sizes.suffix(destinations.isEmpty ? 3 : 2))
    }

    /// Places the file is too big for now but could be made to fit.
    var targetSizeDestinations: [SizeDestination] {
        SizeDestination.allCases.filter { $0.accepts(selectedFormat) && canTarget(megabytes: $0.megabytes) }
    }

    private func canTarget(megabytes: Int) -> Bool {
        guard shouldShowTargetSize, !usesVideoQualityFallback else { return false }
        let bytes = Int64(megabytes) * 1_000_000
        // A GIF is usually larger than the video it came from.
        return (bytes < input.sizeOnDisk || selectedFormat == .gif)
            && bytes >= targetMinimumSizeBytes && bytes <= targetSizeSliderReferenceBytes
    }

    func applyTargetSize(megabytes: Int) {
        guard canTarget(megabytes: megabytes) else { return }
        let bytes = Int64(megabytes) * 1_000_000
        let reference = targetSizeSliderReferenceBytes
        targetFraction = Double(bytes) / Double(reference)
        if bytes == reference { explicitMaximumBytes = bytes }
    }

    /// Upper bound for the target-size control (100% = this value). For audio from video, caps at a plausible max audio size, not the whole video.
    /// For still images, caps at a plausible max for the **output** format so the slider matches achievable sizes (e.g. PNG → HEIC is much smaller on disk than the source).
    var targetSizeSliderReferenceBytes: Int64 {
        guard input.sizeOnDisk > 0 else { return 1 }
        if selectedFormat.category == .audio, selectedFormat.supportsTargetSize {
            let fromDuration = maximumAudioTargetBytes(for: selectedFormat)
            return max(targetMinimumSizeBytes, min(input.sizeOnDisk, fromDuration))
        }
        if input.category == .image, selectedFormat.category == .image {
            let formatCap = estimatedMaximumImageTargetBytes(for: imageSliderReferenceDimensions)
            return max(targetMinimumSizeBytes, min(input.sizeOnDisk, formatCap))
        }
        if selectedFormat == .gif { return max(targetMinimumSizeBytes, largestGIFTargetBytes) }
        return input.sizeOnDisk
    }

    var targetMinimumSizeBytes: Int64 {
        guard selectedFormat.supportsTargetSize else { return 0 }
        let minimum = estimatedMinimumTargetBytes()
        return max(1, minimum)
    }

    var targetMinimumFraction: Double {
        let ref = targetSizeSliderReferenceBytes
        guard ref > 0 else { return 1 }
        return min(1, max(0, Double(targetMinimumSizeBytes) / Double(ref)))
    }

    var estimatedLabel: String {
        guard selectedFormat.supportsTargetSize else {
            return "Output size depends on the selected dimensions."
        }

        switch selectedFormat.category {
        case .animatedImage:
            return gifSummary
        case .video:
            if prefersRemuxWhenPossible {
                return shouldShowRemuxBadgeOnTargetSize
                    ? "Stream copy when possible"
                    : "These settings require re-encoding the video."
            }

            if usesVideoQualityFallback {
                let bitrate = qualityFallbackVideoBitrateKbps()
                return "Quality mode: higher values use more bitrate. Video \(MetadataFormatter.bitrateText(bitrate * 1000)); final size depends on stream length."
            }

            if isAutoTargetMode {
                let plan = currentAutoTargetVideoPlan()
                let resolution = resolutionLabel(for: plan.targetDimensions)
                let fps = fpsLabel(for: plan.targetFPS)
                let audioLine = includesVideoOutputAudio
                    ? " · audio \(plan.audioBitrateKbps) kbps"
                    : ""
                let reachability = plan.isTargetReachable ? "" : " · best effort"
                return "Auto: \(resolution), \(fps), video \(MetadataFormatter.bitrateText(plan.videoBitrateKbps * 1000))\(audioLine)\(reachability)\(singlePassVideoTargetSuffix)"
            }

            let duration = videoOutputDuration ?? 1
            let audio = videoAudioBitrateKbps(for: targetSizeBytes)
            let video = BitrateCalculator.videoBitrateKbps(
                targetBytes: targetSizeBytes,
                durationSec: duration,
                audioBitrateKbps: audio,
                minimumVideoBitrateKbps: minimumVideoBitrateKbps
            )
            let audioLine = input.audioCodec != nil
                ? " · audio \(effectiveAudioKbpsString(for: targetSizeBytes))"
                : ""
            return "Estimated video bitrate: \(MetadataFormatter.bitrateText(video * 1000))\(audioLine)\(singlePassVideoTargetSuffix)"
        case .audio:
            if shouldShowRemuxBadgeOnTargetSize {
                return "Stream copy when possible"
            }
            let planningBytes: Int64 = selectedFormat.supportsTargetSize ? targetSizeBytes : max(1, input.sizeOnDisk)
            return audioLossySummaryLabel(targetBytes: planningBytes)
        case .image:
            return "Image quality will be tuned for the target size."
        }
    }

    var shouldShowRemuxBadgeOnTargetSize: Bool {
        prefersRemuxWhenPossible && makeConfig().canAttemptStreamCopy(from: input)
    }

    func selectResolution(_ option: ResolutionOption) {
        selectedResolutionID = option.id
        if isAutoTargetMode, !isResolutionLocked {
            isResolutionLocked = true
        }
        if option.id == "custom" {
            syncCustomDimensionsFromOriginal()
        }
        clampTargetFractionToMinimum()
        refreshAutoTargetSelections()
    }

    /// Custom sizes can only scale down from the source (after cropping), and GIFs have a lower limit.
    var customDimensionLimit: CGSize? {
        selectedFormat == .gif ? effectiveSourceDimensions.map(GIFPlanner.largestDimensions) : effectiveSourceDimensions
    }

    var isCustomSizeLimitedByFormat: Bool { customDimensionLimit != effectiveSourceDimensions }

    func updateCustomWidth(_ text: String) {
        let source = effectiveSourceDimensions
        customWidthText = Self.customDimensionText(text, maximum: customDimensionLimit?.width)
        guard let width = Double(customWidthText), width > 0, let source else { return }
        if preservesCustomAspectRatio {
            customHeightText = "\(max(1, Int((width * source.height / source.width).rounded())))"
        }
        clampTargetFractionToMinimum()
        refreshAutoTargetSelections()
    }

    func updateCustomHeight(_ text: String) {
        let source = effectiveSourceDimensions
        customHeightText = Self.customDimensionText(text, maximum: customDimensionLimit?.height)
        guard let height = Double(customHeightText), height > 0, let source else { return }
        if preservesCustomAspectRatio {
            customWidthText = "\(max(1, Int((height * source.width / source.height).rounded())))"
        }
        clampTargetFractionToMinimum()
        refreshAutoTargetSelections()
    }

    /// Digits only, capped at `maximum` pixels.
    static func customDimensionText(_ text: String, maximum: CGFloat?) -> String {
        let digits = String(text.filter(\.isASCII).filter(\.isNumber).prefix(6))
        guard let value = Int(digits) else { return digits }
        guard let maximum else { return "\(value)" }
        return "\(min(value, max(1, Int(maximum.rounded()))))"
    }

    func applyMegabytesText() {
        guard let megabytes = Double(megabytesText), megabytes > 0 else {
            syncMegabytesText()
            return
        }
        let bytes = megabytes * 1_000_000
        let ref = Double(targetSizeSliderReferenceBytes)
        guard ref > 0 else { return }
        targetFraction = min(1.0, max(targetMinimumFraction, bytes / ref))
        if bytes == ref { explicitMaximumBytes = targetSizeSliderReferenceBytes }
    }

    func makeConfig() -> ConversionConfig {
        let mode: OutputOperationMode = isAutoTargetMode ? .autoTarget : .manual
        return ConversionConfig(
            outputFormat: selectedFormat,
            targetDimensions: resolvedDimensions,
            targetFPS: selectedFPS,
            targetSizeBytes: selectedFormat.supportsTargetSize && !hasUnlimitedGIFSize ? targetSizeBytes : nil,
            cropRegion: normalizedCropRegion,
            mediaRotation: shouldShowCrop ? mediaRotation : .none,
            isMirrored: (input.category == .image || input.category == .video) && isMirrored,
            imageQuality: selectedFormat == .webpImage ? webpQuality : nil,
            videoQuality: usesVideoQualityFallback ? targetFraction : nil,
            usesSinglePassVideoTargetEncode: !usesTwoPassVideoEncoding,
            frameTimeForExtraction: 0,
            preferredAudioBitrateKbps: preferredAudioKbpsForExport(),
            audioEdits: isAudioOutput ? audioEdits : videoTrackAudioEdits,
            videoSpeed: effectiveVideoSpeed,
            operationMode: mode,
            autoTargetLockPolicy: mode == .autoTarget ? currentAutoTargetLockPolicy : .manual,
            prefersRemuxWhenPossible: prefersRemuxWhenPossible,
            metadata: makeMetadataPolicy()
        )
    }

    private func preferredAudioKbpsForExport() -> Int? {
        guard shouldShowVideoOutputAudio else { return nil }
        if isAutoTargetMode, !isAudioQualityLocked {
            return nil
        }
        return videoAudioBitrateKbps(for: bytesForAudioPlanning())
    }

    private func bytesForAudioPlanning() -> Int64 {
        if selectedFormat.supportsTargetSize {
            return targetSizeBytes
        }
        return input.sizeOnDisk
    }

    private func effectiveAudioKbpsString(for targetBytes: Int64) -> String {
        let kbps = videoAudioBitrateKbps(for: targetBytes)
        return "\(kbps) kbps"
    }

    private var resolvedDimensions: CGSize? {
        guard shouldShowResolution else { return nil }
        if selectedResolutionID == "original" {
            return nil
        }
        if selectedResolutionID == "custom" {
            return customDimensions
        }
        return resolutionOptions.first { $0.id == selectedResolutionID }?.dimensions
    }

    private var customDimensions: CGSize? {
        guard let width = Double(customWidthText),
              let height = Double(customHeightText),
              width > 0,
              height > 0,
              let limit = customDimensionLimit else { return nil }
        return CGSize(width: min(width, limit.width), height: min(height, limit.height))
    }

    private var normalizedCropRegion: CropRegion? {
        guard shouldShowCrop,
              let source = editingSourceDimensions,
              let crop = cropRegion?.clamped(to: source),
              !crop.isEffectivelyFullFrame(for: source)
        else { return nil }
        return crop
    }

    private var effectiveSourceDimensions: CGSize? {
        normalizedCropRegion?.dimensions ?? editingSourceDimensions
    }

    private var editingSourceDimensions: CGSize? {
        guard let dimensions = input.dimensions else { return nil }
        return shouldShowCrop ? mediaRotation.applied(to: dimensions) : dimensions
    }

    private var mediaForPlanning: MediaFile {
        guard let dimensions = effectiveSourceDimensions else {
            return input
        }
        if let source = input.dimensions, dimensions == source, effectiveVideoSpeed == 1 {
            return input
        }

        return MediaFile(
            id: input.id,
            url: input.url,
            originalFilename: input.originalFilename,
            category: input.category,
            sizeOnDisk: input.sizeOnDisk,
            dimensions: dimensions,
            duration: videoOutputDuration,
            fps: input.fps,
            bitrate: input.bitrate,
            audioBitrate: input.audioBitrate,
            videoCodec: input.videoCodec,
            audioCodec: input.audioCodec,
            containerFormat: input.containerFormat
        )
    }

    private func syncMegabytesText() {
        let mb = Double(targetSizeBytes) / 1_000_000
        megabytesText = String(format: "%.1f", mb)
    }

    private func clampTargetFractionToMinimum() {
        let minimum = targetMinimumFraction
        if targetFraction < minimum {
            targetFraction = minimum
        } else {
            syncMegabytesText()
        }
    }

    private func estimatedMinimumTargetBytes() -> Int64 {
        let planningInput = mediaForPlanning
        switch selectedFormat.category {
        case .audio:
            if input.category == .video, input.audioCodec != nil, shouldShowVideoOutputAudio {
                return minimumAudioExtractionTargetBytes()
            }
            return minimumAudioTargetBytes(for: selectedFormat)
        case .video:
            if isAutoTargetMode {
                return AutoTargetPlanner.minimumVideoTargetBytes(
                    input: planningInput,
                    outputFormat: selectedFormat,
                    lockedDimensions: resolvedDimensions,
                    lockedFPS: selectedFPS,
                    preferredAudioBitrateKbps: isAudioQualityLocked
                        ? videoAudioBitrateKbps(for: max(1, input.sizeOnDisk))
                        : nil,
                    lockPolicy: currentAutoTargetLockPolicy,
                    includesAudio: includesVideoOutputAudio
                )
            }

            // Use original file size for the audio ceiling here — not `targetSizeBytes`.
            // `targetSizeBytes` depends on `targetMinimumSizeBytes`, which calls this method, so
            // passing `targetSizeBytes` into `videoAudioBitrateKbps` causes infinite recursion.
            return BitrateCalculator.minimumVideoTargetBytes(
                durationSec: videoOutputDuration ?? 0,
                includesAudio: input.audioCodec != nil,
                dimensions: effectiveVideoDimensions,
                fps: effectiveVideoFPS,
                outputFormat: selectedFormat,
                sourceVideoBitrateBps: sourceVideoBitrateBps,
                maximumAudioBitrateKbps: (input.audioCodec != nil)
                    ? videoAudioBitrateKbps(for: max(1, input.sizeOnDisk))
                    : nil
            )
        case .image:
            if isAutoTargetMode {
                return AutoTargetPlanner.minimumImageTargetBytes(
                    input: planningInput,
                    outputFormat: selectedFormat,
                    lockedDimensions: resolvedDimensions,
                    lockPolicy: currentAutoTargetLockPolicy
                )
            }
            return minimumImageTargetBytes()
        case .animatedImage:
            // Fewer colors than this looks broken on real footage.
            guard var smallest = gifSteps.last else { return 1 }
            smallest.colors = 64
            return GIFPlanner.bytes(for: smallest, duration: gifDuration)
        }
    }

    private func minimumImageTargetBytes(for dimensions: CGSize? = nil) -> Int64 {
        AutoTargetPlanner.minimumImageTargetBytes(
            input: mediaForPlanning,
            outputFormat: selectedFormat,
            lockedDimensions: dimensions ?? resolvedDimensions,
            lockPolicy: .manual
        )
    }

    /// Loose upper bound for lossy still-image output at ~full quality, used to cap the target slider so 100% is reachable for the selected format.
    private func estimatedMaximumImageTargetBytes(for dimensions: CGSize? = nil) -> Int64 {
        let imageDimensions = dimensions ?? resolvedDimensions ?? input.dimensions
        guard let imageDimensions else {
            return max(input.sizeOnDisk, minimumImageTargetBytes(for: nil))
        }

        let pixels = max(1.0, Double(imageDimensions.width * imageDimensions.height))
        let bytesPerPixel: Double
        switch selectedFormat {
        case .heic:
            bytesPerPixel = 0.55
        case .jpg:
            bytesPerPixel = 1.4
        default:
            bytesPerPixel = 0.12
        }

        let est = Int64((pixels * bytesPerPixel).rounded(.up)) + 16_384
        return max(est, minimumImageTargetBytes(for: imageDimensions))
    }

    private var imageSliderReferenceDimensions: CGSize? {
        if isAutoTargetMode, !isResolutionLocked {
            return effectiveSourceDimensions
        }
        return resolvedDimensions ?? effectiveSourceDimensions
    }

    private func syncCustomDimensionsFromOriginal() {
        guard let source = customDimensionLimit else { return }
        let isTooLarge = (Double(customWidthText) ?? 0) > source.width || (Double(customHeightText) ?? 0) > source.height
        guard customWidthText.isEmpty || customHeightText.isEmpty || isTooLarge else { return }
        customWidthText = "\(Int(source.width.rounded()))"
        customHeightText = "\(Int(source.height.rounded()))"
    }

    private var effectiveVideoDimensions: CGSize? {
        resolvedDimensions ?? effectiveSourceDimensions
    }

    private var effectiveVideoFPS: Double? {
        selectedFPS ?? input.fps
    }

    private var minimumVideoBitrateKbps: Int {
        BitrateCalculator.minimumVideoBitrateKbps(
            dimensions: effectiveVideoDimensions,
            fps: effectiveVideoFPS,
            outputFormat: selectedFormat,
            sourceVideoBitrateBps: sourceVideoBitrateBps
        )
    }

    private func qualityFallbackVideoBitrateKbps() -> Int {
        BitrateCalculator.qualityDrivenVideoBitrateKbps(
            quality: targetFraction,
            dimensions: effectiveVideoDimensions,
            fps: effectiveVideoFPS,
            outputFormat: selectedFormat,
            sourceVideoBitrateBps: sourceVideoBitrateBps
        )
    }

    private var sourceVideoBitrateBps: Int? {
        BitrateCalculator.sourceVideoBitrateBps(
            totalBitrateBps: input.bitrate,
            audioBitrateBps: input.audioBitrate
        )
    }

    private var singlePassVideoTargetSuffix: String {
        usesTwoPassVideoEncoding ? " · two passes" : " · single pass, size may vary"
    }

    private func videoAudioBitrateKbps(for targetBytes: Int64) -> Int {
        guard input.audioCodec != nil else { return 0 }
        let suggested = BitrateCalculator.suggestedAudioBitrate(
            for: targetBytes,
            durationSec: planningDuration ?? 1
        )
        let fromPreset: Int
        if let explicit = videoOutputAudioQuality.explicitKbps {
            fromPreset = explicit
        } else {
            fromPreset = input.audioBitrate.map { max(1, $0 / 1000) } ?? suggested
        }
        let capped = selectedFormat == .webm ? min(fromPreset, 128) : fromPreset
        return BitrateCalculator.capAudioEncodeKbps(
            requested: capped,
            sourceBps: input.audioBitrate
        )
    }

    private var includesVideoOutputAudio: Bool {
        input.category == .video
            && input.audioCodec != nil
            && selectedFormat.category == .video
    }

    private var videoTrackAudioEdits: AudioEditSettings {
        guard includesVideoOutputAudio else { return AudioEditSettings() }
        return audioEdits.videoTrackEdits
    }

    private var prefersRemuxWhenPossible: Bool {
        if input.category == .video, selectedFormat.category == .video {
            return usesMaximumQuality
        }
        if selectedFormat.category == .audio {
            return !selectedFormat.supportsTargetSize || usesMaximumQuality
        }
        return false
    }

    private func audioLossySummaryLabel(targetBytes: Int64) -> String {
        let kbps = audioExportEncodeBitrateKbps(targetBytes: targetBytes)
        if selectedFormat == .m4a || selectedFormat == .aac {
            return "Encodes as AAC (lossy) · \(kbps) kbps target"
        }
        return "Bitrate: \(kbps) kbps"
    }

    private var currentAutoTargetLockPolicy: AutoTargetLockPolicy {
        guard isAutoTargetMode else { return .manual }
        return AutoTargetLockPolicy(
            resolution: !shouldShowResolution || isResolutionLocked,
            fps: !shouldShowFPS || isFPSLocked,
            audioQuality: !shouldShowVideoOutputAudio || isAudioQualityLocked
        )
    }

    private func currentAutoTargetVideoPlan() -> AutoTargetVideoPlan {
        AutoTargetPlanner.videoPlan(
            input: mediaForPlanning,
            outputFormat: selectedFormat,
            targetBytes: targetSizeBytes,
            lockedDimensions: resolvedDimensions,
            lockedFPS: selectedFPS,
            preferredAudioBitrateKbps: isAudioQualityLocked
                ? videoAudioBitrateKbps(for: max(1, input.sizeOnDisk))
                : nil,
            lockPolicy: currentAutoTargetLockPolicy,
            includesAudio: includesVideoOutputAudio
        )
    }

    private func currentAutoTargetImagePlan() -> AutoTargetImagePlan {
        AutoTargetPlanner.imagePlan(
            input: mediaForPlanning,
            outputFormat: selectedFormat,
            targetBytes: targetSizeBytes,
            lockedDimensions: resolvedDimensions,
            lockPolicy: currentAutoTargetLockPolicy
        )
    }

    private func refreshAutoTargetSelections() {
        guard isAutoTargetMode, !isApplyingAutoTarget else { return }

        isApplyingAutoTarget = true
        defer {
            isApplyingAutoTarget = false
            syncMegabytesText()
        }

        switch selectedFormat.category {
        case .video:
            let plan = currentAutoTargetVideoPlan()
            if shouldShowResolution, !isResolutionLocked {
                applyAutoResolution(plan.targetDimensions)
            }
            if shouldShowFPS, !isFPSLocked {
                selectedFPS = plan.targetFPS
            }
        case .audio:
            // Video → audio: the selected format is `.audio`, so the video branch above does not run.
            // When quality is unlocked, pick a preset from the current target (same idea as auto resolution / FPS for video).
            guard input.category == .video, input.audioCodec != nil, shouldShowVideoOutputAudio else { return }
            if !isAudioQualityLocked {
                let next = autoTargetVideoToAudioQualityPreset()
                if videoOutputAudioQuality != next {
                    videoOutputAudioQuality = next
                }
            }
        case .image:
            let plan = currentAutoTargetImagePlan()
            if shouldShowResolution, !isResolutionLocked {
                applyAutoResolution(plan.targetDimensions)
            }
        case .animatedImage:
            guard let plan = currentGIFPlan else { return }
            if shouldShowResolution, !isResolutionLocked {
                applyAutoResolution(plan.dimensions == effectiveSourceDimensions ? nil : plan.dimensions)
            }
            if shouldShowFPS, !isFPSLocked {
                selectedFPS = fpsOptions.contains { $0.value == plan.fps } ? plan.fps : nil
            }
        }
    }

    // MARK: - GIF

    /// Streams that don't report a length are planned as a short clip; the encoder measures the real one.
    private var gifDuration: Double {
        hasKnownDuration(input) ? videoOutputDuration ?? 5 : 5
    }

    private var gifSteps: [GIFPlan] {
        guard let source = effectiveSourceDimensions else { return [] }
        return GIFPlanner.steps(
            source: source, sourceFPS: input.fps,
            lockedDimensions: !isAutoTargetMode || isResolutionLocked
                ? resolvedDimensions ?? GIFPlanner.largestDimensions(for: source) : nil,
            lockedFPS: !isAutoTargetMode || isFPSLocked ? selectedFPS ?? GIFPlanner.maximumFPS : nil,
            fine: false
        )
    }

    private var currentGIFPlan: GIFPlan? {
        GIFPlanner.plan(steps: gifSteps, targetBytes: targetSizeBytes, duration: gifDuration)
    }

    private var largestGIFTargetBytes: Int64 {
        guard let source = effectiveSourceDimensions else { return GIFPlanner.defaultTargetBytes }
        let best = GIFPlanner.steps(source: source, sourceFPS: input.fps, lockedDimensions: nil, lockedFPS: nil, fine: false)
        return min(GIFPlanner.maximumOfferedBytes, best.first.map { GIFPlanner.bytes(for: $0, duration: gifDuration) } ?? 1)
    }

    /// Someone who picked the resolution and frame rate, and left the size at its highest, wants exactly those.
    private var hasUnlimitedGIFSize: Bool {
        selectedFormat == .gif && !isAutoTargetMode && usesMaximumQuality
    }

    /// How sharp a GIF gets at a given size depends on the clip, which only encoding can tell.
    var gifSettingsAreEstimates: Bool {
        selectedFormat == .gif && isAutoTargetMode && !(isResolutionLocked && isFPSLocked)
    }

    private var gifSummary: String {
        if gifDuration > 15 {
            return "GIFs have no sound, and long ones get blurry. Trim the video to a few seconds for a sharper GIF."
        }
        if hasUnlimitedGIFSize { return "Full color at any size. GIFs have no sound." }
        if !isAutoTargetMode { return "Colors are reduced if needed to fit this size. GIFs have no sound." }
        return "GIFs have no sound. Resolution and frame rate adjust to fit this size."
    }

    private func gifResolutionOptions(source: CGSize) -> [ResolutionOption] {
        let shortEdge = Double(min(source.width, source.height))
        let presets = GIFPlanner.resolutionPresets.filter { $0 < shortEdge }.map { edge in
            ResolutionOption(id: "\(Int(edge))p", label: "\(Int(edge))p",
                             dimensions: GIFPlanner.scaled(source, toShortEdge: edge))
        }
        let original = shortEdge <= GIFPlanner.maximumShortEdge
            ? [ResolutionOption(id: "original", label: "Original", dimensions: nil)] : []
        return original + presets + [ResolutionOption(id: "custom", label: "Custom", dimensions: customDimensions)]
    }

    private func applyGIFDefaults() {
        let options = resolutionOptions
        if !isResolutionLocked {
            selectedResolutionID = options.contains { $0.id == "480p" } ? "480p" : options.first?.id ?? "original"
        }
        if !isFPSLocked {
            selectedFPS = fpsOptions.contains { $0.value == 15 } ? 15 : nil
        }
        applyGIFTargetDefault()
    }

    private func applyGIFTargetDefault() {
        targetFraction = isAutoTargetMode
            ? min(1, Double(GIFPlanner.defaultTargetBytes) / Double(targetSizeSliderReferenceBytes))
            : 1
    }

    private func applyAutoResolution(_ dimensions: CGSize?) {
        guard shouldShowResolution else { return }
        guard let dimensions else {
            selectedResolutionID = "original"
            return
        }

        if let option = resolutionOptions.first(where: { option in
            guard let optionDimensions = option.dimensions else { return false }
            return Int(optionDimensions.width.rounded()) == Int(dimensions.width.rounded())
                && Int(optionDimensions.height.rounded()) == Int(dimensions.height.rounded())
        }) {
            selectedResolutionID = option.id
        } else {
            selectedResolutionID = "custom"
            customWidthText = "\(Int(dimensions.width.rounded()))"
            customHeightText = "\(Int(dimensions.height.rounded()))"
        }
    }

    private func resolutionLabel(for dimensions: CGSize?) -> String {
        guard let dimensions else { return "original resolution" }
        if let option = resolutionOptions.first(where: { option in
            guard let optionDimensions = option.dimensions else { return false }
            return Int(optionDimensions.width.rounded()) == Int(dimensions.width.rounded())
                && Int(optionDimensions.height.rounded()) == Int(dimensions.height.rounded())
        }) {
            return option.label
        }
        return MetadataFormatter.dimensionsText(dimensions)
    }

    private func fpsLabel(for fps: Double?) -> String {
        guard let fps else { return "original FPS" }
        return fpsDisplayText(fps)
    }

    private func fpsDisplayText(_ fps: Double) -> String {
        let rounded = fps.rounded()
        if abs(fps - rounded) < 0.01 {
            return "\(Int(rounded)) fps"
        }
        return String(format: "%.1f fps", fps)
    }

    private func hasKnownDuration(_ media: MediaFile) -> Bool {
        guard let duration = media.duration else { return false }
        return duration.isFinite && duration > 0
    }

    private func scaledDimensions(presetShortEdge: CGFloat, source: CGSize) -> CGSize {
        let shortEdge = min(source.width, source.height)
        guard shortEdge > 0 else { return source }
        let scale = min(1, presetShortEdge / shortEdge)
        return CGSize(
            width: (source.width * scale).rounded(),
            height: (source.height * scale).rounded()
        )
    }

    /// Suggested quality row for video → lossy audio in auto target when the row is **unlocked** (follows the target size slider, like auto resolution / FPS for video).
    private func autoTargetVideoToAudioQualityPreset() -> VideoOutputAudioQualityPreset {
        let duration = planningDuration ?? 0
        guard duration > 0 else { return .auto }
        var kbps = BitrateCalculator.audioBitrateKbps(
            targetBytes: targetSizeBytes,
            durationSec: duration
        )
        kbps = BitrateCalculator.capAudioEncodeKbps(
            requested: kbps,
            sourceBps: input.audioBitrate
        )
        kbps = max(AudioExportParameters.minimumBitrateKbps(for: selectedFormat), kbps)
        let candidate = VideoOutputAudioQualityPreset.closestPreset(for: kbps)
        let options = videoAudioQualityOptions
        if options.contains(candidate) {
            return candidate
        }
        if let sourceKbps = input.audioBitrate.map({ max(1, $0 / 1000) }),
           abs(kbps - sourceKbps) <= 12 {
            return .auto
        }
        let withExplicit: [(VideoOutputAudioQualityPreset, Int)] = options.compactMap { p in
            guard let e = p.explicitKbps else { return nil }
            return (p, e)
        }
        guard !withExplicit.isEmpty else { return .auto }
        if let atOrBelow = withExplicit.filter({ $0.1 <= kbps }).max(by: { $0.1 < $1.1 }) {
            return atOrBelow.0
        }
        return withExplicit.min(by: { abs($0.1 - kbps) < abs($1.1 - kbps) })?.0 ?? .auto
    }

    private func selectedAudioQualityOverrideKbps(for targetBytes: Int64) -> Int? {
        guard shouldShowVideoOutputAudio else { return nil }
        if isAutoTargetMode, !isAudioQualityLocked {
            return nil
        }
        let planBytes = selectedFormat.supportsTargetSize ? targetBytes : max(1, input.sizeOnDisk)
        return videoAudioBitrateKbps(for: planBytes)
    }

    private func audioExportEncodeBitrateKbps(targetBytes: Int64) -> Int {
        AudioExportParameters.bitrateKbps(
            format: selectedFormat, sourceBps: input.category == .video ? input.audioBitrate : input.bitrate,
            duration: planningDuration ?? 1, targetBytes: targetBytes, preferSourceQuality: prefersRemuxWhenPossible,
            override: selectedAudioQualityOverrideKbps(for: targetBytes)
        )
    }

    private func maximumAudioTargetBytes(for format: OutputFormat) -> Int64 {
        let maxKbps = AudioExportParameters.bitrateKbps(
            format: format, sourceBps: input.category == .video ? input.audioBitrate : input.bitrate,
            duration: planningDuration ?? 0, targetBytes: nil, preferSourceQuality: true, override: nil
        )
        return BitrateCalculator.maximumAudioTargetBytes(
            durationSec: planningDuration ?? 0,
            maxBitrateKbps: maxKbps
        )
    }

    /// Smallest lossy file size (video → audio) using encoder + source floor, aligned with `audioExportEncodeBitrateKbps` at the low end.
    private func minimumAudioExtractionTargetBytes() -> Int64 {
        let duration = planningDuration ?? 0
        guard duration > 0 else { return 1 }
        let minKbps: Int
        if let override = selectedAudioQualityOverrideKbps(for: max(1, input.sizeOnDisk)) {
            minKbps = max(
                AudioExportParameters.minimumBitrateKbps(for: selectedFormat),
                BitrateCalculator.capAudioEncodeKbps(
                    requested: override,
                    sourceBps: input.audioBitrate
                )
            )
        } else {
            minKbps = max(
                AudioExportParameters.minimumBitrateKbps(for: selectedFormat),
                BitrateCalculator.capAudioEncodeKbps(
                    requested: BitrateCalculator.minAudioBitrateKbps,
                    sourceBps: input.audioBitrate
                )
            )
        }
        return BitrateCalculator.estimatedSize(
            videoBitrateKbps: 0,
            audioBitrateKbps: minKbps,
            durationSec: duration
        )
    }

    private func minimumAudioTargetBytes(for format: OutputFormat) -> Int64 {
        guard let duration = planningDuration, duration > 0 else { return 1 }
        return BitrateCalculator.maximumAudioTargetBytes(
            durationSec: duration, maxBitrateKbps: AudioExportParameters.minimumBitrateKbps(for: format)
        )
    }
}
