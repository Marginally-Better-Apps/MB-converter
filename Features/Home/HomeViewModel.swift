import Foundation
import Observation
import PhotosUI
import SwiftUI
import UIKit

@MainActor
@Observable
final class HomeViewModel {
    var isImporting = false
    var errorMessage: String?
    var remoteDownloadProgress: RemoteDownloadProgress?

    private let importService = ImportService()

    /// Short label (e.g. "JPEG", "M4A") for supported clipboard content; `nil` disables the paste control.
    var pasteboardImportLabel: String?
    private var lastSeenPasteboardChangeCount: Int

    init() {
        lastSeenPasteboardChangeCount = UIPasteboard.general.changeCount
        refreshPasteboard()
    }

    func refreshPasteboard() {
        lastSeenPasteboardChangeCount = UIPasteboard.general.changeCount
        pasteboardImportLabel = importService.pasteboardImportLabel()
    }

    /// `UIPasteboard.changedNotification` can occasionally be delayed/missed until user interaction.
    /// Polling `changeCount` gives us immediate UI updates while Home is visible.
    func refreshPasteboardIfNeeded() {
        let current = UIPasteboard.general.changeCount
        guard current != lastSeenPasteboardChangeCount else { return }
        refreshPasteboard()
    }

    func importFromPhotos(_ item: PhotosPickerItem) async -> MediaFile? {
        await importFile {
            try await importService.importFromPhotos(item)
        }
    }

    func importFromFiles(_ url: URL) async -> MediaFile? {
        await importFile {
            try await importService.importFromFiles(at: url)
        }
    }

    func importFromPasteboard() async -> MediaFile? {
        await importFile {
            try await importService.importFromPasteboard()
        }
    }

    func importFromRemoteLink(_ linkString: String) async -> MediaFile? {
        remoteDownloadProgress = RemoteDownloadProgress(bytesReceived: 0, totalBytes: nil)
        return await importFile {
            try await importService.importFromRemoteURL(linkString) { [weak self] progress in
                await MainActor.run {
                    self?.remoteDownloadProgress = progress
                }
            }
        }
    }

    enum ImportedItem {
        case media(MediaFile)
        case files([ToolInputFile])
    }

    /// Routes any picked file: media goes to the converter, everything else to the tools hub.
    func importAny(_ url: URL) async -> ImportedItem? {
        guard let format = FileFormat(url: url) ?? FileIntake.sniffFormat(url) else {
            errorMessage = DocumentError.unsupportedFormat(url.pathExtension.isEmpty ? url.lastPathComponent : ".\(url.pathExtension)").localizedDescription
            Haptics.error()
            return nil
        }
        if FileIntake.opensInMediaConverter(format) {
            return await importFromFiles(url).map(ImportedItem.media)
        }
        return importFilesForTools([url]).map(ImportedItem.files)
    }

    func importFilesForTools(_ urls: [URL]) -> [ToolInputFile]? {
        do {
            let files = try urls.map(FileIntake.importFile(at:))
            Haptics.success()
            return files
        } catch {
            errorMessage = error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    func importPasteboardAny() async -> ImportedItem? {
        if pasteboardImportLabel != nil {
            return await importFromPasteboard().map(ImportedItem.media)
        }
        do {
            let files = try FileIntake.importPasteboard()
            Haptics.success()
            return .files(files)
        } catch {
            errorMessage = error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    func importAnyFromRemoteLink(_ linkString: String) async -> ImportedItem? {
        remoteDownloadProgress = RemoteDownloadProgress(bytesReceived: 0, totalBytes: nil)
        isImporting = true
        errorMessage = nil
        defer {
            isImporting = false
            remoteDownloadProgress = nil
        }
        do {
            let url = try await importService.importFromRemoteURL(linkString) { [weak self] progress in
                await MainActor.run { self?.remoteDownloadProgress = progress }
            }
            if let format = FileFormat(url: url), !FileIntake.opensInMediaConverter(format) {
                let file = try ToolInputFile(url: url, displayName: (URL(string: linkString)?.lastPathComponent).flatMap { $0.contains(".") ? $0 : nil } ?? url.lastPathComponent)
                Haptics.success()
                return .files([file])
            }
            let media = try await importService.validatedMediaFile(at: url)
            Haptics.success()
            return .media(media)
        } catch {
            errorMessage = error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    private func importFile(_ operation: () async throws -> URL) async -> MediaFile? {
        isImporting = true
        errorMessage = nil
        defer {
            isImporting = false
            remoteDownloadProgress = nil
        }

        do {
            let url = try await operation()
            let media = try await importService.validatedMediaFile(at: url)
            Haptics.success()
            return media
        } catch {
            errorMessage = error.localizedDescription
            Haptics.error()
            return nil
        }
    }
}
