import Foundation
import Photos

extension OutputFormat {
    /// How Photos stores this format, or `nil` when the Photos app can't show it.
    var photoLibraryResourceType: PHAssetResourceType? {
        switch self {
        case .mp4_h264, .mp4_hevc, .mov: .video
        case .jpg, .png, .heic, .webpImage, .tiff, .gif: .photo
        case .webm, .mp3, .m4a, .wav, .aac, .flac, .ogg, .opus: nil
        }
    }
}

/// Adds finished photos and videos to the Photos app. Add-only access: the app never sees the library.
enum PhotoLibrarySaver {
    struct NotAllowed: LocalizedError {
        var errorDescription: String? {
            "MB Converter isn’t allowed to add to your photo library. You can allow it in Settings > Privacy & Security > Photos."
        }
    }

    static func save(_ url: URL, as type: PHAssetResourceType, filename: String) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw NotAllowed() }
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = filename
            PHAssetCreationRequest.forAsset().addResource(with: type, fileURL: url, options: options)
        }
    }
}
