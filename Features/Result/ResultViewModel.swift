import Foundation
import Observation
import UIKit

enum SaveDestination: Hashable {
    case photos
    case files

    var confirmation: String {
        switch self {
        case .photos: "Saved to Photos"
        case .files: "Saved to Files"
        }
    }
}

struct ResultSizeComparison: Hashable {
    enum Direction: Hashable {
        case smaller
        case larger
        case unchanged
        case unavailable
    }

    let before: String
    let after: String
    let change: String
    let direction: Direction
}

@MainActor
@Observable
final class ResultViewModel {
    let input: MediaFile
    let config: ConversionConfig
    let result: ConversionResult
    var errorMessage: String?
    var isCopyingToPasteboard = false
    var didCopyToPasteboard = false
    var isSavingToPhotos = false
    /// Where the file was just saved; shown on the Save button for a moment.
    private(set) var savedDestination: SaveDestination?
    var editableBaseName: String

    init(input: MediaFile, config: ConversionConfig, result: ConversionResult, baseName: String? = nil) {
        self.input = input
        self.config = config
        self.result = result
        self.editableBaseName = baseName ?? ResultViewModel.defaultBaseName(input: input, result: result)
    }

    var sizeComparison: ResultSizeComparison {
        // After a trim, compare with the file the user chose rather than the trimmed working copy.
        let inputBytes = input.original?.sizeOnDisk ?? input.sizeOnDisk
        let before = MetadataFormatter.bytes(inputBytes)
        let after = MetadataFormatter.bytes(result.sizeOnDisk)

        guard inputBytes > 0 else {
            return ResultSizeComparison(
                before: before,
                after: after,
                change: "Not available",
                direction: .unavailable
            )
        }

        let change = 1 - (Double(result.sizeOnDisk) / Double(inputBytes))
        let percentage = Int(abs(change) * 100)

        // A few stray bytes aren't worth a warning color when both sizes read the same.
        if percentage == 0, before == after {
            return ResultSizeComparison(before: before, after: after, change: "Same size", direction: .unchanged)
        }

        if change > 0 {
            return ResultSizeComparison(
                before: before,
                after: after,
                change: percentage == 0 ? "Less than 1% smaller" : "\(percentage)% smaller",
                direction: .smaller
            )
        }

        return ResultSizeComparison(
            before: before,
            after: after,
            change: percentage == 0 ? "Less than 1% larger" : "\(percentage)% larger",
            direction: .larger
        )
    }

    /// Shown when the encoder could not get under the size that was asked for.
    var missedTargetNote: String? {
        guard let target = config.targetSizeBytes, target > 0,
              !config.prefersRemuxWhenPossible, config.videoQuality == nil,
              result.sizeOnDisk > target else { return nil }
        let advice = switch result.outputFormat.category {
        case .audio: "Trim it to go smaller."
        case .image: "Choose a lower resolution to go smaller."
        case .video, .animatedImage: "Choose a lower resolution or trim it to go smaller."
        }
        let excess = result.sizeOnDisk - target
        let over = excess < 1_000
            ? ByteCountFormatter.string(fromByteCount: excess, countStyle: .file)
            : MetadataFormatter.bytes(excess)
        return "This file is \(over) over the \(MetadataFormatter.bytes(target)) limit. \(advice)"
    }

    var canCopyToPasteboard: Bool {
        result.outputFormat.supportsClipboardCopy
    }

    var canSaveToPhotos: Bool {
        result.outputFormat.photoLibraryResourceType != nil
    }

    /// Copying and saving can take a moment for large files; other actions wait for them.
    var isBusy: Bool { isCopyingToPasteboard || isSavingToPhotos }

    func saveToPhotos() async {
        guard !isBusy, let type = result.outputFormat.photoLibraryResourceType else { return }
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }
        do {
            try await PhotoLibrarySaver.save(result.url, as: type, filename: exportFilename)
            confirmSave(to: .photos)
        } catch let error as PhotoLibrarySaver.NotAllowed {
            errorMessage = error.localizedDescription
            Haptics.error()
        } catch {
            errorMessage = "Photos couldn’t add this file. Try Save to Files instead."
            DiagnosticsLog.shared.record(error: error, context: "Save converted file to Photos",
                                         metadata: diagnosticMetadata)
            Haptics.error()
        }
    }

    func confirmSave(to destination: SaveDestination) {
        savedDestination = destination
        Haptics.success()
        Task {
            try? await Task.sleep(for: .seconds(2))
            if savedDestination == destination { savedDestination = nil }
        }
    }

    var exportFilename: String {
        "\(sanitizedBaseName(from: editableBaseName)).\(result.outputFormat.fileExtension)"
    }

    func applyFilenameEdit(_ proposedName: String) {
        let trimmed = proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Drop an extension only when it is this file's own; "Trip 1.5" is a complete name.
        let fileExtension = "." + result.outputFormat.fileExtension
        let withoutExtension = trimmed.lowercased().hasSuffix(fileExtension.lowercased())
            ? String(trimmed.dropLast(fileExtension.count))
            : trimmed
        editableBaseName = sanitizedBaseName(from: withoutExtension.isEmpty ? trimmed : withoutExtension)
    }

    func prepareShareFileURL() throws -> URL {
        try ShareFileStaging.stage(sourceURL: result.url, filename: exportFilename)
    }

    func copyToPasteboard() async {
        guard result.outputFormat.supportsClipboardCopy else { return }
        isCopyingToPasteboard = true
        defer { isCopyingToPasteboard = false }

        let outputFileSize = await Task.detached(priority: .userInitiated) { [url = result.url] in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            return (attributes?[.size] as? NSNumber)?.int64Value
        }.value

        guard let outputFileSize, outputFileSize > 0 else {
            errorMessage = "Couldn't copy the file to the clipboard."
            DiagnosticsLog.shared.record(
                message: "The converted output is missing or empty.",
                context: "Copy converted file to clipboard",
                metadata: diagnosticMetadata
            )
            Haptics.error()
            return
        }

        let filename = exportFilename
        let stagedURL: URL
        do {
            stagedURL = try PasteboardFileStaging.stage(sourceURL: result.url, filename: filename)
        } catch {
            errorMessage = "Couldn't prepare the file for clipboard copy."
            DiagnosticsLog.shared.record(
                error: error,
                context: "Stage converted file for clipboard",
                metadata: diagnosticMetadata
            )
            Haptics.error()
            return
        }

        UIPasteboard.general.setItemProviders(
            [pasteboardItemProvider(stagedURL: stagedURL, filename: filename)],
            localOnly: false,
            expirationDate: nil
        )
        didCopyToPasteboard = true
        Haptics.success()
        Task {
            try? await Task.sleep(for: .seconds(2))
            didCopyToPasteboard = false
        }
    }

    private func sanitizedBaseName(from proposedName: String) -> String {
        let filtered = proposedName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return filtered.isEmpty ? "converted" : filtered
    }

    private static func defaultBaseName(input: MediaFile, result: ConversionResult) -> String {
        let fallbackBaseName = result.url.deletingPathExtension().lastPathComponent
        let originalBaseName = input.originalFilename.isEmpty
            ? fallbackBaseName
            : (input.originalFilename as NSString).deletingPathExtension
        return originalBaseName.isEmpty ? "converted" : originalBaseName
    }

    private func pasteboardItemProvider(stagedURL: URL, filename: String) -> NSItemProvider {
        let provider = NSItemProvider()
        let diagnosticMetadata = diagnosticMetadata
        provider.suggestedName = filename
        provider.registerObject(stagedURL as NSURL, visibility: .all)
        provider.registerFileRepresentation(
            forTypeIdentifier: result.outputFormat.pasteboardTypeIdentifier,
            fileOptions: [],
            visibility: .all
        ) { completion in
            do {
                let loadURL = try PasteboardFileStaging.makeLoadCopy(from: stagedURL, filename: filename)
                completion(loadURL, false, nil)
            } catch {
                DiagnosticsLog.shared.record(
                    error: error,
                    context: "Provide converted file to clipboard",
                    metadata: diagnosticMetadata
                )
                completion(nil, false, error)
            }
            return nil
        }
        return provider
    }

    private var diagnosticMetadata: [String: String] {
        [
            "Export filename": exportFilename,
            "Output format": result.outputFormat.displayName,
            "Output bytes": String(result.sizeOnDisk),
            "Output exists": String(FileManager.default.fileExists(atPath: result.url.path))
        ]
    }
}

private enum ShareFileStaging {
    private static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("share", isDirectory: true)
    }

    static func stage(sourceURL: URL, filename: String) throws -> URL {
        try? FileManager.default.removeItem(at: directory)
        let destinationDirectory = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let destinationURL = destinationDirectory.appendingPathComponent(filename)
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        return destinationURL
    }
}

private enum PasteboardFileStaging {
    private static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("pasteboard", isDirectory: true)
    }

    static func stage(sourceURL: URL, filename: String) throws -> URL {
        try? FileManager.default.removeItem(at: directory)
        let destinationDirectory = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let destinationURL = destinationDirectory.appendingPathComponent(filename)
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        return destinationURL
    }

    static func makeLoadCopy(from stagedURL: URL, filename: String) throws -> URL {
        let loadDirectory = directory
            .appendingPathComponent("loads", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: loadDirectory, withIntermediateDirectories: true)
        let loadURL = loadDirectory.appendingPathComponent(filename)
        try FileManager.default.copyItem(at: stagedURL, to: loadURL)
        return loadURL
    }
}
