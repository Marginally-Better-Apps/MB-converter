import Foundation
import CoreGraphics
import UniformTypeIdentifiers

/// Controlled providers exercise the system callback contract, including a URL
/// that disappears immediately after the completion handler returns.
final class ClipboardTestProvider: NSItemProvider {
    let advertised: [String]
    var files: [String: URL]
    var requested: [String] = []
    var hold = false
    var pending: ((URL?, Error?) -> Void)?
    var deleteAfterCallback = false
    var failure = ClipboardTestProvider.unavailable
    init(types: [String], files: [String: URL] = [:]) {
        self.advertised = types
        self.files = files
        super.init()
        suggestedName = "original.heic"
    }
    required init?(coder: NSCoder) { fatalError("unused") }
    override var registeredTypeIdentifiers: [String] { advertised }
    override func loadFileRepresentation(
        forTypeIdentifier typeIdentifier: String,
        completionHandler: @escaping (URL?, Error?) -> Void
    ) -> Progress {
        requested.append(typeIdentifier)
        if hold { pending = completionHandler }
        else {
            let url = files[typeIdentifier]
            completionHandler(url, url == nil ? failure : nil)
            if deleteAfterCallback, let url { try? FileManager.default.removeItem(at: url) }
        }
        return Progress(totalUnitCount: 1)
    }
    static var unavailable: Error {
        NSError(domain: NSItemProvider.errorDomain, code: -1000,
                userInfo: [NSLocalizedDescriptionKey: "Cannot load representation of type public.heic"])
    }
    /// What iOS reports after "Don't Allow Paste".
    static var pasteDenied: Error {
        NSError(domain: NSItemProvider.errorDomain, code: -1000,
                userInfo: [NSUnderlyingErrorKey: NSError(domain: "PBErrorDomain", code: 13)])
    }
}

@main
struct ClipboardImportTests {
    @MainActor
    static func main() async throws {
        let board = UIPasteboard.general
        let service = ImportService()
        let heic = UTType.heic.identifier
        let png = UTType.png.identifier
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let data = UIImage(cgImage: context.makeImage()!).pngData()!
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.png")
        try data.write(to: source)

        // A failed HEIC file request must not hide readable image bytes.
        let unavailable = ClipboardTestProvider(types: [heic])
        board.reset(providers: [unavailable], data: [png: data])
        let fallbackURL = try await service.importFromPasteboard()
        precondition(fallbackURL.pathExtension == "png")
        precondition(fallbackURL.lastPathComponent.hasPrefix("Clipboard "), "Unnamed data needs a readable name")
        let fallbackData = try Data(contentsOf: fallbackURL)
        precondition(fallbackData == data)
        try FileManager.default.removeItem(at: fallbackURL)

        // A second file representation works even if the first advertises HEIC.
        let alternate = ClipboardTestProvider(types: [heic, png], files: [png: source])
        alternate.deleteAfterCallback = true
        board.reset(providers: [alternate])
        let alternateURL = try await service.importFromPasteboard()
        precondition(alternate.requested == [heic, png])
        precondition(alternateURL.lastPathComponent == "original.png") // not suggestedName's .heic
        let alternateData = try Data(contentsOf: alternateURL)
        precondition(alternateData == data)
        precondition(!FileManager.default.fileExists(atPath: source.path))
        try FileManager.default.removeItem(at: alternateURL)
        try data.write(to: source)

        // Offering the clipboard row must never load anything: any read shows the
        // system paste prompt, and only a tap may do that.
        let untouched = ClipboardTestProvider(types: [heic, png], files: [heic: source, png: source])
        board.reset(providers: [untouched])
        let model = HomeViewModel()
        model.refreshPasteboardIfNeeded()
        await settle()
        precondition(model.pasteboardImportLabel == "HEIC")
        precondition(untouched.requested.isEmpty, "The clipboard was read before the user asked to paste")
        precondition(board.contentReads == 0, "The clipboard was read before the user asked to paste")
        let pasted = await model.importFromPasteboard()
        precondition(pasted != nil && untouched.requested == [heic])
        ImportStorage.remove(pasted!.url)

        // Text and web links aren't media, so the row stays off.
        for (type, content) in [(UTType.url, "https://example.com/video.mp4"), (UTType.utf8PlainText, "video.mp4")] {
            board.reset(data: [type.identifier: Data(content.utf8)])
            if type == .url { board.url = URL(string: content) }
            model.refreshPasteboardIfNeeded()
            precondition(model.pasteboardImportLabel == nil)
        }
        precondition(board.contentReads == 0)

        // A copied file only advertises that it is one.
        board.reset()
        board.url = source
        model.refreshPasteboardIfNeeded()
        precondition(model.pasteboardImportLabel == "File" && board.contentReads == 0)
        let file = await model.importFromPasteboard()
        precondition(file != nil)
        ImportStorage.remove(file!.url)

        // An item that can't be read isn't offered again until something else is copied.
        board.reset(providers: [ClipboardTestProvider(types: [heic])])
        model.refreshPasteboardIfNeeded()
        precondition(model.pasteboardImportLabel == "HEIC")
        let failed = await model.importFromPasteboard()
        precondition(failed == nil && model.errorMessage != nil)
        precondition(model.pasteboardImportLabel == nil && !model.isPasteboardAccessDenied)
        model.refreshPasteboardIfNeeded()
        precondition(model.pasteboardImportLabel == nil)
        board.reset(data: [png: data])
        model.refreshPasteboardIfNeeded()
        precondition(model.pasteboardImportLabel == "PNG")

        // Declining the prompt keeps the row usable, asks once, and works on a retry.
        let denied = ClipboardTestProvider(types: [heic, png])
        denied.failure = ClipboardTestProvider.pasteDenied
        board.reset(providers: [denied])
        model.refreshPasteboardIfNeeded()
        let refused = await model.importFromPasteboard()
        precondition(refused == nil && model.isPasteboardAccessDenied && model.pasteboardImportLabel != nil)
        precondition(denied.requested == [heic], "A refusal must not trigger more prompts")
        precondition(model.errorMessage == ImportError.pasteNotAllowed.localizedDescription)
        denied.files = [heic: source, png: source]
        let retried = await model.importFromPasteboard()
        precondition(retried != nil && !model.isPasteboardAccessDenied)
        ImportStorage.remove(retried!.url)

        // The result of an old item can't change what is offered for a new one.
        let slow = ClipboardTestProvider(types: [png])
        slow.hold = true
        board.reset(providers: [slow])
        model.refreshPasteboardIfNeeded()
        let request = Task { await model.importFromPasteboard() }
        await waitUntil { slow.pending != nil }
        board.reset(data: [png: data])
        model.refreshPasteboardIfNeeded()
        slow.pending?(nil, ClipboardTestProvider.pasteDenied)
        _ = await request.value
        precondition(model.pasteboardImportLabel == "PNG" && !model.isPasteboardAccessDenied)

        // Cancelling a link download is quiet: no alert, no Error Log entry.
        RemoteFileDownloader.result = { try await Task.sleep(for: .seconds(60)); return source }
        let errorsBefore = DiagnosticsLog.shared.errorCount
        model.errorMessage = nil
        let download = Task { await model.importFromRemoteLink("https://example.com/video.mp4") }
        await waitUntil { model.remoteDownloadProgress?.bytesReceived == 1 }
        model.cancelDownload()
        let downloaded = await download.value
        precondition(downloaded == nil && model.errorMessage == nil && !model.isImporting)
        precondition(model.remoteDownloadProgress == nil)
        precondition(DiagnosticsLog.shared.errorCount == errorsBefore)

        // A file that arrives just as the user cancels isn't opened or left behind.
        let late = try ImportStorage.copyFile(at: source, originalName: "late.png", fallbackExtension: "png")
        RemoteFileDownloader.result = { withUnsafeCurrentTask { $0?.cancel() }; return late }
        let lateResult = await model.importFromRemoteLink("https://example.com/late.png")
        precondition(lateResult == nil && model.errorMessage == nil)
        precondition(!FileManager.default.fileExists(atPath: late.path))

        print("PASS: clipboard untouched until paste, fallback, alternate format, callback lifetime, failure caching, declined paste, stale results, and cancelled downloads")
    }

    @MainActor
    static func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }
        precondition(condition(), "Timed out waiting for clipboard callback")
    }

    static func settle() async {
        try? await Task.sleep(for: .milliseconds(20))
    }
}
