import Foundation

/// Temporary storage for imported source files, kept separate from conversion outputs.
enum ImportStorage {
    static var directory: URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("imports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        TempStorage.allowAccessWhileLocked(at: dir)
        return dir
    }

    /// A fresh location for an imported file. People see the file's name on the settings,
    /// result and History screens and in anything they share, so each import gets its own
    /// folder and keeps that name. Pass a `kind` such as "Photo" for sources that may only
    /// offer a machine-generated name; files the user named themselves are never renamed.
    static func url(originalName: String?, fallbackExtension: String, kind: String? = nil) -> URL {
        let ext = originalName.map { ($0 as NSString).pathExtension }
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? fallbackExtension
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        TempStorage.allowAccessWhileLocked(at: folder)
        return folder.appendingPathComponent("\(baseName(for: originalName, kind: kind)).\(ext)")
    }

    /// The original name without its extension, or "Photo 2026-12-28 at 14.25.10" when there
    /// is no usable one.
    static func baseName(for originalName: String?, kind: String?, now: Date = Date()) -> String {
        var base = originalName.map { ($0 as NSString).deletingPathExtension } ?? ""
        base = base.components(separatedBy: .controlCharacters).joined()
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            // FFmpeg reads "%d" or "%03d" in an image path as an image sequence.
            .replacingOccurrences(of: "%(?=[0-9]*d)", with: "-", options: .regularExpression)
        // Leave room under the 255-byte filename limit for a longer output extension.
        while base.utf8.count > 200 { base.removeLast() }

        guard base.isEmpty || (kind != nil && isGenerated(base)) else { return base }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "\(kind ?? "File") \(formatter.string(from: now))"
    }

    private static func isGenerated(_ base: String) -> Bool {
        base.range(of: "^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}", options: .regularExpression) != nil
    }

    /// Copies an imported file into app-owned temporary storage without loading
    /// the file contents into memory. The source URL may only be valid for the
    /// duration of a picker or item-provider callback, so callers must copy it
    /// before returning from that callback.
    static func copyFile(
        at sourceURL: URL,
        originalName: String? = nil,
        fallbackExtension: String = "dat",
        kind: String? = nil
    ) throws -> URL {
        let outputURL = url(
            originalName: originalName ?? sourceURL.lastPathComponent,
            fallbackExtension: fallbackExtension,
            kind: kind
        )

        do {
            try FileManager.default.copyItem(at: sourceURL, to: outputURL)
            TempStorage.allowAccessWhileLocked(at: outputURL)
            return outputURL
        } catch {
            remove(outputURL)
            throw ImportError.copyFailed(error.localizedDescription)
        }
    }

    /// Deletes an imported file along with the folder created for it.
    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        let folder = url.deletingLastPathComponent()
        guard UUID(uuidString: folder.lastPathComponent) != nil,
              folder.deletingLastPathComponent().lastPathComponent == "imports",
              (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    static func cleanAll() {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return }

        for url in contents {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
