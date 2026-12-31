// Minimal host adapters for UIKit and unrelated services. Never reads/writes the
// real macOS/iOS clipboard. ImportService and HomeViewModel compile unmodified
// apart from removing their UIKit import in the host runner.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

final class UIPasteboard {
    static let general = UIPasteboard()
    var changeCount = 0
    var itemProviders: [NSItemProvider] = []
    var payloads: [String: Data] = [:]
    /// Accesses that would show the paste prompt on iOS. Advertised types are free to read.
    private(set) var contentReads = 0
    private var storedImage: UIImage?
    private var storedURL: URL?
    var types: [String] {
        (storedURL?.isFileURL == true ? [UTType.fileURL.identifier] : [])
            + Array(payloads.keys).sorted() + itemProviders.flatMap(\.registeredTypeIdentifiers)
    }
    var hasImages: Bool { storedImage != nil || types.contains { UTType($0)?.conforms(to: .image) == true } }
    var image: UIImage? {
        get { contentReads += 1; return storedImage }
        set { storedImage = newValue }
    }
    var url: URL? {
        get { contentReads += 1; return storedURL }
        set { storedURL = newValue }
    }
    var urls: [URL]? { contentReads += 1; return storedURL.map { [$0] } }
    func data(forPasteboardType type: String) -> Data? { contentReads += 1; return payloads[type] }
    func reset(providers: [NSItemProvider] = [], data: [String: Data] = [:]) {
        itemProviders = providers
        payloads = data
        storedImage = nil
        storedURL = nil
        contentReads = 0
        changeCount += 1
    }
}

final class UIImage {
    let cgImage: CGImage
    var size: CGSize { CGSize(width: cgImage.width, height: cgImage.height) }
    let scale: CGFloat = 1
    init(cgImage: CGImage) { self.cgImage = cgImage }
    convenience init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        self.init(cgImage: image)
    }
    func pngData() -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, cgImage, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
enum MediaCategory: String, Sendable { case image, animatedImage, audio, video }
enum ConversionError: Error { case engineFailed(String), cancelled }
enum OutputFormat { case gif, mp4_h264, mp4_hevc, mov, webm, m4a, mp3, wav, aac, flac, ogg, opus, jpg, png, heic, webpImage, tiff }
struct MediaFile {
    let url: URL
    var category: MediaCategory = .image
    func attachingLivePhoto(movieURL: URL) -> MediaFile { self }
}
enum MediaInspector {
    static func inspect(url: URL) async throws -> MediaFile {
        guard UIImage(data: try Data(contentsOf: url)) != nil else { throw ImportError.unsupportedType }
        return MediaFile(url: url)
    }
}
enum CodecCapability {
    static func canEncode(_ format: OutputFormat) -> Bool { true }
    static func decodeIssue(for media: MediaFile) -> (codecLabel: String, reason: String)? { nil }
}
enum TempStorage { static func allowAccessWhileLocked(at url: URL) {} }
struct RemoteDownloadProgress { let bytesReceived: Int64; let totalBytes: Int64? }
struct RemoteFileDownloader {
    static let maxBytes: Int64 = 150_000_000
    static var result: () async throws -> URL = { throw ImportError.invalidRemoteURL }
    func download(_ string: String, progress: ((RemoteDownloadProgress) async -> Void)?) async throws -> URL {
        await progress?(RemoteDownloadProgress(bytesReceived: 1, totalBytes: 2))
        return try await Self.result()
    }
}
enum Haptics { static func success() {}; static func error() {} }
final class DiagnosticsLog {
    static let shared = DiagnosticsLog()
    private(set) var errorCount = 0
    func record(error: Error, context: String, metadata: [String: String]) { errorCount += 1 }
    func record(message: String, context: String, metadata: [String: String], details: String) {}
}
