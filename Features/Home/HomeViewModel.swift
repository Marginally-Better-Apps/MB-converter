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
    private var downloadTask: Task<MediaFile?, Never>?

    private let importService = ImportService()

    /// Short label (e.g. "JPEG", "M4A") for the media the clipboard advertises; `nil` disables the paste control.
    /// Nothing is read until the user taps it, because reading shows the system paste prompt.
    private(set) var pasteboardImportLabel: String?
    /// The user declined the system paste prompt for this clipboard item.
    private(set) var isPasteboardAccessDenied = false
    private var lastSeenPasteboardChangeCount: Int?

    init() {
        refreshPasteboardIfNeeded()
    }

    /// Runs on clipboard notifications, on activation, and on a timer while Home is visible,
    /// because `UIPasteboard.changedNotification` can be delayed or missed.
    func refreshPasteboardIfNeeded() {
        let changeCount = UIPasteboard.general.changeCount
        guard changeCount != lastSeenPasteboardChangeCount else { return }
        lastSeenPasteboardChangeCount = changeCount
        pasteboardImportLabel = importService.pasteboardMediaLabel()
        isPasteboardAccessDenied = false
    }

    func importFromPhotos(_ item: PhotosPickerItem) async -> MediaFile? {
        await importFile(
            context: "Import from Photos",
            livePhotoMovie: { [importService] in await importService.importLivePhotoMovie(from: item) }
        ) {
            try await importService.importFromPhotos(item)
        }
    }

    func importFromFiles(_ url: URL) async -> MediaFile? {
        await importFile(
            context: "Import from Files",
            metadata: ["Selected file": url.lastPathComponent]
        ) {
            try await importService.importFromFiles(at: url)
        }
    }

    /// Imports what the share extension left behind, if anything. A file that can't be used is not offered again.
    func importSharedFile(from inbox: SharedImportInbox? = .shared) async -> MediaFile? {
        guard !isImporting, let inbox, let url = inbox.pendingFile else { return nil }
        return await importFile(
            context: "Import from share sheet",
            metadata: ["Shared file": url.lastPathComponent]
        ) {
            defer { inbox.clear() }
            return try importService.importSharedFile(at: url)
        }
    }

    func importFromPasteboard() async -> MediaFile? {
        let changeCount = UIPasteboard.general.changeCount
        var isDenied = false
        let media = await importFile(context: "Import from clipboard") {
            do {
                return try await importService.importFromPasteboard()
            } catch ImportError.pasteNotAllowed {
                isDenied = true
                throw ImportError.pasteNotAllowed
            }
        }
        guard UIPasteboard.general.changeCount == changeCount else { return media }
        isPasteboardAccessDenied = isDenied
        if media == nil, !isDenied {
            // Advertised types are only candidates. Don't keep offering an item
            // that couldn't be read until something else is copied.
            pasteboardImportLabel = nil
        }
        return media
    }

    func importFromRemoteLink(_ linkString: String) async -> MediaFile? {
        let task = Task { await downloadRemoteLink(linkString) }
        downloadTask = task
        defer { downloadTask = nil }
        return await task.value
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    private func downloadRemoteLink(_ linkString: String) async -> MediaFile? {
        remoteDownloadProgress = RemoteDownloadProgress(bytesReceived: 0, totalBytes: nil)
        let parsedURL = URL(string: linkString.trimmingCharacters(in: .whitespacesAndNewlines))
        let source = [parsedURL?.scheme, parsedURL?.host]
            .compactMap { $0 }
            .joined(separator: "://")
        return await importFile(
            context: "Import from link",
            metadata: source.isEmpty ? [:] : ["Remote source": source]
        ) {
            try await importService.importFromRemoteURL(linkString) { [weak self] progress in
                await MainActor.run {
                    self?.remoteDownloadProgress = progress
                }
            }
        }
    }

    private func importFile(
        context: String,
        metadata: [String: String] = [:],
        livePhotoMovie: (() async -> URL?)? = nil,
        _ operation: () async throws -> URL
    ) async -> MediaFile? {
        isImporting = true
        errorMessage = nil
        defer {
            isImporting = false
            remoteDownloadProgress = nil
        }

        do {
            let url = try await operation()
            do {
                var media = try await importService.validatedMediaFile(at: url)
                // Keep the Live Photo movie with its still for video exports.
                if media.category == .image, let movieURL = await livePhotoMovie?() {
                    media = media.attachingLivePhoto(movieURL: movieURL)
                }
                try Task.checkCancellation()
                Haptics.success()
                return media
            } catch {
                // Imported picker/provider files are app-owned copies. Remove a
                // potentially very large copy when validation cannot use it.
                ImportStorage.remove(url)
                throw error
            }
        } catch is CancellationError {
            return nil
        } catch {
            errorMessage = error.localizedDescription
            // Declining the paste prompt is a choice, not a fault to report.
            if case ImportError.pasteNotAllowed = error {} else {
                DiagnosticsLog.shared.record(error: error, context: context, metadata: metadata)
            }
            Haptics.error()
            return nil
        }
    }
}
