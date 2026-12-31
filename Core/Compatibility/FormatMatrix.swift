import Foundation
import UniformTypeIdentifiers

/// Source of truth for what conversions are allowed.
/// Add new mappings here when expanding format support.
enum FormatMatrix {
    static let supportedVideoFilenameExtensions: [String] = [
        "mjpeg", "mjpg",
        "webm", "mkv", "ts", "mts", "m2ts", "3gp", "hevc",
        "mp4", "m4v", "mov", "avi", "mpeg", "mpg", "f4v", "flv", "m2v",
        "mxf", "ogv", "vob", "asf", "wmv", "wtv", "swf"
    ]
    static let supportedAudioFilenameExtensions: [String] = [
        "mp3", "m4a", "wav", "aac", "flac", "ogg", "opus", "alac"
    ]

    private static let supportedVideoFilenameExtensionSet = Set(supportedVideoFilenameExtensions)
    private static let supportedAudioFilenameExtensionSet = Set(supportedAudioFilenameExtensions)

    /// Candidate outputs, filtered against the encoders and muxers in this app build.
    static func allowedOutputs(for category: MediaCategory) -> [OutputFormat] {
        let formats: [OutputFormat] = switch category {
        case .video:
            [
                // Same-category
                .mp4_h264, .mp4_hevc, .mov, .webm,
                .gif,
                // Audio extraction
                .m4a, .mp3, .wav, .aac, .flac, .ogg, .opus
            ]
        case .audio:
            [.m4a, .mp3, .wav, .aac, .flac, .ogg, .opus]
        case .image:
            [.jpg, .png, .heic, .webpImage, .tiff]
        case .animatedImage:
            [
                // Animated to video
                .mp4_h264, .mp4_hevc,
                // First-frame extraction
                .jpg, .png, .heic, .tiff
            ]
        }
        return formats.filter { CodecCapability.canEncode($0) }
    }

    /// Exports offered for a Live Photo's movie, beside its still formats.
    static var livePhotoVideoOutputs: [OutputFormat] {
        [OutputFormat.mp4_h264, .mp4_hevc, .mov, .webm, .gif].filter { CodecCapability.canEncode($0) }
    }

    /// Detects the input category from a file URL.
    /// Returns nil if the file type is unknown or unsupported.
    static func detectCategory(from url: URL) -> MediaCategory? {
        let ext = url.pathExtension.lowercased()
        // Motion JPEG (extension-only container) is video for conversion; do not treat as a still image.
        if supportedVideoFilenameExtensionSet.contains(ext) {
            return .video
        }
        guard let type = UTType(filenameExtension: ext) else {
            return categoryByExtension(ext)
        }
        // GIF is animated image, distinct from still image
        if type.conforms(to: .gif) { return .animatedImage }
        if type.conforms(to: .movie) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .image) { return .image }
        // Fall back to extension-based detection for formats UTType doesn't know
        return categoryByExtension(ext)
    }

    /// Types offered in the Files picker. Many supported containers (MKV, MTS, VOB, WTV…) aren't
    /// movie or audio types to iOS, which greys them out unless each one is listed.
    static let importContentTypes: [UTType] = [.image, .movie, .audio]
        + (supportedVideoFilenameExtensions + supportedAudioFilenameExtensions)
            .compactMap { UTType(filenameExtension: $0) }

    /// Fallback for formats UTType doesn't recognize (e.g. webm on some iOS versions).
    private static func categoryByExtension(_ ext: String) -> MediaCategory? {
        switch ext {
        case _ where supportedVideoFilenameExtensionSet.contains(ext):
            .video
        case _ where supportedAudioFilenameExtensionSet.contains(ext):
            .audio
        case "webp", "avif": .image
        case "gif": .animatedImage
        default: nil
        }
    }

    /// Suggested default output for a given input category (for initial UI state).
    static func defaultOutput(for category: MediaCategory) -> OutputFormat {
        switch category {
        case .video: .mp4_h264
        case .audio: .m4a
        case .image: .jpg
        case .animatedImage: .mp4_h264
        }
    }
}
