import Foundation

/// Hands one file from the share extension to the app through their shared App Group folder.
///
/// It holds a single file because the app converts one at a time; sharing another replaces it.
/// Compiled into both targets, so it depends on nothing else in the app.
struct SharedImportInbox {
    /// Opens the app, which then looks in the inbox. The link itself carries nothing.
    static let openURL = URL(string: "mbconverter://shared")!

    /// `nil` when the build isn't signed with the App Group, as with some sideloaded copies.
    static let shared: SharedImportInbox? = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier(
            inProfile: Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
                .flatMap { try? Data(contentsOf: $0) }))
        .map { SharedImportInbox(directory: $0.appendingPathComponent("Shared Import", isDirectory: true)) }

    /// The App Group this copy is signed with. Sideloading tools such as AltStore add the user's team to its name,
    /// which only the provisioning profile records. App Store copies have no profile and keep the original name.
    static func groupIdentifier(inProfile profile: Data?) -> String {
        let original = "group.com.marginallybetter.converter"
        // The profile is a signed message with a property list inside.
        guard let profile,
              let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: profile[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String],
              !groups.contains(original) else { return original }
        return groups.first { $0.contains("com.marginallybetter.converter") } ?? original
    }

    let directory: URL

    /// Copies `source` in under its own name. The file only becomes visible to the app once it is complete.
    func store(_ source: URL) throws {
        let manager = FileManager.default
        let staging = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: staging) }
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        try manager.copyItem(at: source, to: staging.appendingPathComponent(source.lastPathComponent))
        clear()
        try manager.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.moveItem(at: staging, to: directory)
    }

    var pendingFile: URL? {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))?.first
    }

    func clear() {
        try? FileManager.default.removeItem(at: directory)
    }
}
