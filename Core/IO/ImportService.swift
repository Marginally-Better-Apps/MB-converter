import CoreTransferable
import Foundation
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A file-backed Photos transfer. `ReceivedTransferredFile.file` is temporary,
/// so each representation copies it into app-owned storage inside the import
/// callback instead of materializing the whole asset as `Data`.
private struct ImportedPhotoLibraryFile: Transferable {
    let url: URL
    let usedFallbackExtension: Bool

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try copy(received.file, fallbackExtension: "heic", kind: "Photo")
        }
        FileRepresentation(importedContentType: .movie) { received in
            try copy(received.file, fallbackExtension: "mov", kind: "Video")
        }
    }

    private static func copy(_ sourceURL: URL, fallbackExtension: String, kind: String) throws -> Self {
        let sourceExtension = sourceURL.pathExtension
        let outputURL = try ImportStorage.copyFile(
            at: sourceURL,
            fallbackExtension: fallbackExtension,
            kind: kind
        )
        return Self(url: outputURL, usedFallbackExtension: sourceExtension.isEmpty)
    }
}

struct ImportService {
    /// Maximum size for a file downloaded from a remote link (bytes).
    static let maxRemoteImportBytes = RemoteFileDownloader.maxBytes

    private struct PasteboardImageType {
        let identifier: String
        let fileExtension: String
        let displayName: String
    }

    private struct PasteboardImageRepresentation {
        let data: Data
        let fileExtension: String
        let displayName: String
    }

    private struct PasteboardBinaryMediaRepresentation {
        let data: Data
        let fileExtension: String
        let displayName: String
        let typeIdentifier: String
    }

    private static let pasteboardImageTypeOverrides: [String: (fileExtension: String, displayName: String)] = {
        var overrides: [String: (fileExtension: String, displayName: String)] = [:]
        overrides[UTType.heic.identifier] = ("heic", "HEIC")
        overrides[UTType.heif.identifier] = ("heif", "HEIF")
        overrides[UTType.jpeg.identifier] = ("jpg", "JPEG")
        overrides[UTType.png.identifier] = ("png", "PNG")
        overrides[UTType.gif.identifier] = ("gif", "GIF")
        overrides[UTType.webP.identifier] = ("webp", "WebP")
        overrides[UTType.tiff.identifier] = ("tiff", "TIFF")
        overrides[UTType.bmp.identifier] = ("bmp", "BMP")
        overrides["com.microsoft.bmp"] = ("bmp", "BMP")
        return overrides
    }()

    /// A short name for the media the clipboard advertises, such as "HEIC". `nil` when there is none.
    ///
    /// Looks at advertised types only. Reading contents shows the system paste prompt,
    /// so that waits until the user asks to paste.
    func pasteboardMediaLabel() -> String? {
        let pasteboard = UIPasteboard.general
        if let representation = Self.pasteboardFileRepresentations(in: pasteboard).first {
            return Self.labelForMediaFileExtension(representation.fallbackExtension)
        }
        if let mediaType = Self.preferredPasteboardBinaryMediaType(in: pasteboard) { return mediaType.displayName }
        if let imageType = Self.preferredPasteboardImageType(in: pasteboard) { return imageType.displayName }
        if pasteboard.hasImages { return "Image" }
        return Self.advertisesFileURL(pasteboard) ? "File" : nil
    }

    func importFromPhotos(_ item: PhotosPickerItem) async throws -> URL {
        guard let imported = try await item.loadTransferable(type: ImportedPhotoLibraryFile.self) else {
            throw ImportError.unsupportedType
        }
        if imported.usedFallbackExtension,
           let preferredExtension = item.supportedContentTypes.lazy.compactMap(\.preferredFilenameExtension).first {
            return try replaceFilenameExtension(of: imported.url, with: preferredExtension)
        }
        return imported.url
    }

    /// Live Photos also carry a short movie. Copy it beside the still so video
    /// outputs and key photo choices can use it. Regular photos return nil.
    func importLivePhotoMovie(from item: PhotosPickerItem) async -> URL? {
        #if os(iOS)
        // Only Live Photos provide this representation; a still fails immediately.
        guard let livePhoto = try? await item.loadTransferable(type: PHLivePhoto.self) else { return nil }
        let resources = PHAssetResource.assetResources(for: livePhoto)
        // An edited Live Photo's full-size movie matches the edited still.
        guard let movie = resources.first(where: { $0.type == .fullSizePairedVideo })
                ?? resources.first(where: { $0.type == .pairedVideo }) else { return nil }
        let outputURL = ImportStorage.url(originalName: movie.originalFilename, fallbackExtension: "mov")
        do {
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            try await PHAssetResourceManager.default().writeData(for: movie, toFile: outputURL, options: options)
            TempStorage.allowAccessWhileLocked(at: outputURL)
            return outputURL
        } catch {
            ImportStorage.remove(outputURL)
            // The still still imports; only the video options are unavailable.
            DiagnosticsLog.shared.record(error: error, context: "Import Live Photo movie",
                                         metadata: ["Filename": movie.originalFilename])
            return nil
        }
        #else
        return nil
        #endif
    }

    func importFromFiles(at url: URL) async throws -> URL {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer {
            if hasAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let detectedCategory = FormatMatrix.detectCategory(from: url)

        guard detectedCategory != nil else {
            throw ImportError.unsupportedType
        }

        return try ImportStorage.copyFile(
            at: url,
            originalName: url.lastPathComponent,
            fallbackExtension: url.pathExtension.isEmpty ? "dat" : url.pathExtension
        )
    }

    /// Takes over the file the share extension left in the App Group folder.
    func importSharedFile(at url: URL) throws -> URL {
        guard FormatMatrix.detectCategory(from: url) != nil else { throw ImportError.unsupportedType }
        let outputURL = ImportStorage.url(originalName: url.lastPathComponent, fallbackExtension: url.pathExtension, kind: "Shared")
        do {
            try FileManager.default.moveItem(at: url, to: outputURL)
            TempStorage.allowAccessWhileLocked(at: outputURL)
            return outputURL
        } catch {
            ImportStorage.remove(outputURL)
            throw ImportError.copyFailed(error.localizedDescription)
        }
    }

    func importFromPasteboard() async throws -> URL {
        let pasteboard = UIPasteboard.general
        if let fileURL = Self.firstSupportedMediaFileURL(in: pasteboard) {
            return try await importFromFiles(at: fileURL)
        }
        let changeCount = pasteboard.changeCount
        var providerError: Error?
        for representation in Self.pasteboardFileRepresentations(in: pasteboard) {
            try Task.checkCancellation()
            guard pasteboard.changeCount == changeCount else {
                throw ImportError.noSupportedMediaInPasteboard
            }
            do {
                return try await importPasteboardFileRepresentation(representation)
            } catch let error as PasteboardRepresentationUnavailable {
                if Self.isPasteDenied(error.underlying) { throw ImportError.pasteNotAllowed }
                providerError = error.underlying
            }
        }
        try Task.checkCancellation()
        guard pasteboard.changeCount == changeCount else {
            throw ImportError.noSupportedMediaInPasteboard
        }
        if let binary = Self.preferredPasteboardBinaryMediaRepresentation(in: pasteboard) {
            let outputURL = ImportStorage.url(
                originalName: nil,
                fallbackExtension: binary.fileExtension,
                kind: "Clipboard"
            )
            try write(binary.data, to: outputURL)
            return outputURL
        }
        guard let representation = Self.preferredPasteboardImageRepresentation(in: pasteboard) else {
            if let providerError { throw ImportError.copyFailed(providerError.localizedDescription) }
            throw ImportError.noSupportedMediaInPasteboard
        }

        let outputURL = ImportStorage.url(
            originalName: nil,
            fallbackExtension: representation.fileExtension,
            kind: "Clipboard"
        )
        try write(representation.data, to: outputURL)
        return outputURL
    }

    /// Downloads a supported media candidate; `validatedMediaFile` inspects its contents before navigation.
    func importFromRemoteURL(
        _ string: String,
        progress: ((RemoteDownloadProgress) async -> Void)? = nil
    ) async throws -> URL {
        try await RemoteFileDownloader().download(string, progress: progress)
    }

    func validatedMediaFile(at url: URL) async throws -> MediaFile {
        let media = try await MediaInspector.inspect(url: url)
        if let issue = CodecCapability.decodeIssue(for: media) {
            throw ImportError.codecNotDecodable(
                codecLabel: issue.codecLabel,
                reason: issue.reason
            )
        }
        return media
    }

    private static func preferredPasteboardImageRepresentation(in pasteboard: UIPasteboard) -> PasteboardImageRepresentation? {
        var fallback: PasteboardImageRepresentation?
        for type in preferredConcreteImageTypes(in: pasteboard) {
            guard let data = pasteboard.data(forPasteboardType: type.identifier),
                  !data.isEmpty else { continue }
            let representation = PasteboardImageRepresentation(
                data: data,
                fileExtension: type.fileExtension,
                displayName: type.displayName
            )
            if CGImageSourceCreateWithData(data as CFData, nil) != nil { return representation }
            // Keep the native representation preference while allowing FFmpeg-only still images.
            if fallback == nil { fallback = representation }
        }

        guard let image = pasteboard.image,
              let data = image.pngData() else {
            return fallback
        }
        return PasteboardImageRepresentation(
            data: data,
            fileExtension: "png",
            displayName: "PNG"
        )
    }

    private static func preferredPasteboardImageType(in pasteboard: UIPasteboard) -> PasteboardImageType? {
        preferredConcreteImageTypes(in: pasteboard).first
    }

    private struct PasteboardFileRepresentation {
        let provider: NSItemProvider
        let typeIdentifier: String
        let fallbackExtension: String
        let suggestedName: String?
    }

    /// Requests a temporary file from the item provider. Even data-backed
    /// pasteboard entries are written to a file by the provider, keeping the
    /// app from receiving the full payload as one `Data` allocation.
    private static func pasteboardFileRepresentations(
        in pasteboard: UIPasteboard
    ) -> [PasteboardFileRepresentation] {
        var representations: [PasteboardFileRepresentation] = []
        for provider in pasteboard.itemProviders {
            for identifier in provider.registeredTypeIdentifiers {
                guard let ext = mediaFileExtension(forPasteboardTypeIdentifier: identifier),
                      FormatMatrix.detectCategory(
                          from: URL(fileURLWithPath: "clipboard.\(ext)")
                      ) != nil else {
                    continue
                }
                representations.append(PasteboardFileRepresentation(
                    provider: provider,
                    typeIdentifier: identifier,
                    fallbackExtension: ext,
                    suggestedName: provider.suggestedName
                ))
            }
        }
        return representations
    }

    private struct PasteboardRepresentationUnavailable: Error {
        let underlying: Error
    }

    /// Item providers wrap the pasteboard's "Operation not authorized" error.
    private static func isPasteDenied(_ error: Error?) -> Bool {
        guard let error = error as NSError? else { return false }
        if error.domain == "PBErrorDomain", error.code == 13 { return true }
        return isPasteDenied(error.userInfo[NSUnderlyingErrorKey] as? Error)
    }

    /// The provider's name with the extension of the representation actually loaded. Only a real
    /// file extension is replaced, so "Take 1.5" keeps its ending. Empty when there is no name.
    private static func pasteboardFilename(_ suggestedName: String?, fileExtension: String) -> String {
        guard let name = suggestedName?.replacingOccurrences(of: "/", with: "-"), !name.isEmpty else { return "" }
        let hasMediaExtension = FormatMatrix.detectCategory(from: URL(fileURLWithPath: "/\(name)")) != nil
        let base = hasMediaExtension ? (name as NSString).deletingPathExtension : name
        return "\(base).\(fileExtension)"
    }

    private func importPasteboardFileRepresentation(
        _ representation: PasteboardFileRepresentation
    ) async throws -> URL {
        let suggestedName = representation.suggestedName
        let fallbackExtension = representation.fallbackExtension
        return try await withCheckedThrowingContinuation { continuation in
            representation.provider.loadFileRepresentation(
                forTypeIdentifier: representation.typeIdentifier
            ) { sourceURL, error in
                guard let sourceURL else {
                    continuation.resume(
                        throwing: PasteboardRepresentationUnavailable(
                            underlying: error ?? ImportError.noSupportedMediaInPasteboard
                        )
                    )
                    return
                }

                do {
                    let outputURL = try ImportStorage.copyFile(
                        at: sourceURL,
                        originalName: Self.pasteboardFilename(suggestedName, fileExtension: fallbackExtension),
                        fallbackExtension: fallbackExtension,
                        kind: "Clipboard"
                    )
                    continuation.resume(returning: outputURL)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func preferredPasteboardBinaryMediaRepresentation(in pasteboard: UIPasteboard) -> PasteboardBinaryMediaRepresentation? {
        guard let mediaType = preferredPasteboardBinaryMediaType(in: pasteboard) else {
            return nil
        }
        let identifier = mediaType.identifier
        let ext = mediaType.fileExtension
        guard let data = pasteboard.data(forPasteboardType: identifier), !data.isEmpty else {
            return nil
        }
        return PasteboardBinaryMediaRepresentation(
            data: data,
            fileExtension: ext,
            displayName: mediaType.displayName,
            typeIdentifier: identifier
        )
    }

    private static func preferredPasteboardBinaryMediaType(in pasteboard: UIPasteboard) -> (identifier: String, fileExtension: String, displayName: String)? {
        for identifier in pasteboard.types {
            guard let ext = mediaFileExtension(forPasteboardTypeIdentifier: identifier),
                  let category = FormatMatrix.detectCategory(from: URL(fileURLWithPath: "clipboard.\(ext)")),
                  category == .audio || category == .video || category == .animatedImage else {
                continue
            }
            return (identifier, ext, labelForMediaFileExtension(ext))
        }
        return nil
    }

    private static func mediaFileExtension(forPasteboardTypeIdentifier identifier: String) -> String? {
        let identifierOverrides: [String: String] = [
            "com.apple.m4a-audio": "m4a",
            "public.mpeg-4-audio": "m4a"
        ]
        if let override = identifierOverrides[identifier] {
            return override
        }
        guard let type = UTType(identifier),
              let preferredExt = type.preferredFilenameExtension?.lowercased(),
              !preferredExt.isEmpty else {
            return nil
        }
        return preferredExt
    }

    private static func preferredConcreteImageTypes(in pasteboard: UIPasteboard) -> [PasteboardImageType] {
        pasteboard.types.compactMap(concreteImageType(for:))
    }

    private static func concreteImageType(for identifier: String) -> PasteboardImageType? {
        if let override = pasteboardImageTypeOverrides[identifier] {
            return PasteboardImageType(
                identifier: identifier,
                fileExtension: override.fileExtension,
                displayName: override.displayName
            )
        }

        guard let type = UTType(identifier),
              type.conforms(to: .image),
              type != .image,
              let fileExtension = type.preferredFilenameExtension?.lowercased(),
              !fileExtension.isEmpty else {
            return nil
        }

        return PasteboardImageType(
            identifier: identifier,
            fileExtension: fileExtension,
            displayName: imageDisplayName(forExtension: fileExtension)
        )
    }

    private static func imageDisplayName(forExtension fileExtension: String) -> String {
        switch fileExtension.lowercased() {
        case "jpg", "jpeg":
            "JPEG"
        case "heic":
            "HEIC"
        case "heif":
            "HEIF"
        case "png":
            "PNG"
        case "gif":
            "GIF"
        case "webp":
            "WebP"
        case "tif", "tiff":
            "TIFF"
        case "bmp":
            "BMP"
        default:
            fileExtension.uppercased()
        }
    }

    /// File-backed clipboard entries (e.g. from Files) — checked before image data.
    private static func allFileURLs(in pasteboard: UIPasteboard) -> [URL] {
        // Copied text and web links also answer `url`, but reading them would
        // show the paste prompt for something that can't be imported.
        guard advertisesFileURL(pasteboard) else { return [] }
        var seen = Set<String>()
        var ordered: [URL] = []
        func add(_ u: URL) {
            guard u.isFileURL else { return }
            let key = u.standardizedFileURL.path
            guard !key.isEmpty, !seen.contains(key) else { return }
            seen.insert(key)
            ordered.append(u)
        }
        if let u = pasteboard.url {
            add(u)
        }
        for u in pasteboard.urls ?? [] {
            add(u)
        }
        return ordered
    }

    private static func advertisesFileURL(_ pasteboard: UIPasteboard) -> Bool {
        let fileURL = UTType.fileURL.identifier
        return pasteboard.types.contains(fileURL)
            || pasteboard.itemProviders.contains { $0.registeredTypeIdentifiers.contains(fileURL) }
    }

    private static func firstSupportedMediaFileURL(in pasteboard: UIPasteboard) -> URL? {
        let fileURLs = allFileURLs(in: pasteboard)
        for url in fileURLs {
            if FormatMatrix.detectCategory(from: url) != nil {
                return url
            }
        }
        return nil
    }

    private static func labelForMediaFileExtension(_ ext: String) -> String {
        switch ext.lowercased() {
        case "jpg", "jpeg": return "JPEG"
        case "m4a": return "M4A"
        case "mp3": return "MP3"
        case "mp4", "m4v": return "MP4"
        case "mov": return "MOV"
        case "webm": return "WebM"
        case "mkv": return "MKV"
        case "wav": return "WAV"
        case "aac": return "AAC"
        case "flac": return "FLAC"
        case "ogg": return "OGG"
        case "opus": return "OPUS"
        case "heic", "heif": return "HEIC"
        case "alac": return "ALAC"
        case "avif": return "AVIF"
        default: return ext.uppercased()
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            ImportStorage.remove(url)
            throw ImportError.copyFailed(error.localizedDescription)
        }
    }

    private func replaceFilenameExtension(of url: URL, with fileExtension: String) throws -> URL {
        let outputURL = url.deletingPathExtension().appendingPathExtension(fileExtension)
        do {
            try FileManager.default.moveItem(at: url, to: outputURL)
            return outputURL
        } catch {
            ImportStorage.remove(url)
            throw ImportError.copyFailed(error.localizedDescription)
        }
    }

}
