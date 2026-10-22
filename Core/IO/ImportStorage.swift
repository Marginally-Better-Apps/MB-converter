import Foundation

/// Temporary storage for imported source files, kept separate from conversion outputs.
enum ImportStorage {
    static var directory: URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("imports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Each import gets its own folder so the user's original filename survives
    /// (it's what the convert screen, rename default, and History show).
    static func url(originalName: String?, fallbackExtension: String) -> URL {
        let ext = originalName.flatMap { URL(fileURLWithPath: $0).pathExtension }
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? fallbackExtension
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(baseName(from: originalName)).\(ext)")
    }

    private static func baseName(from originalName: String?) -> String {
        let base = originalName
            .map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }?
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let base, !base.isEmpty, base != "." {
            return base
        }
        return "IMG_" + timestampFormatter.string(from: Date())
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter
    }()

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
