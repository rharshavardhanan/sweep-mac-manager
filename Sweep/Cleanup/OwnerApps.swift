import AppKit
import SweepCore

/// Turns an owner's bundle ID into the app's name and icon, as Finder shows them.
/// `com.microsoft.VSCode.ShipIt` isn't an app, so it also tries the shorter
/// `com.microsoft.VSCode`, which is.
@MainActor
enum OwnerApps {
    private static var found: [String: URL?] = [:]

    static func url(for owner: String) -> URL? {
        if let cached = found[owner] { return cached }
        var parts = owner.split(separator: ".").map(String.init)
        var url: URL?
        while url == nil, parts.count >= 3 {
            url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: parts.joined(separator: "."))
            parts.removeLast()
        }
        found[owner] = url
        return url
    }

    /// "Visual Studio Code", or nil if no installed app owns it.
    static func name(for owner: String) -> String? {
        url(for: owner).map { FileManager.default.displayName(atPath: $0.path).replacing(/\.app$/, with: "") }
    }

    /// The owner app's icon, or Finder's icon for the item itself.
    static func icon(owner: String?, path: String) -> NSImage {
        NSWorkspace.shared.icon(forFile: owner.flatMap(url(for:))?.path ?? path)
    }
}

extension RemovalEngine.SkipReason {
    /// What the user is told when an item was left alone.
    @MainActor var text: String {
        switch self {
        case .outsideFixture: "Outside the test folder."
        case .denied(let reason): reason.explanation
        case .changedSinceScan: "Changed since the scan, so it was left alone."
        case .ownerAppRunning(let owner): "\(OwnerApps.name(for: owner) ?? owner) is open. Quit it to clean this."
        case .hardLinkOutsideSelection: "Another name for this file is elsewhere (a hard link), so it was left alone."
        case .protectedItemInside(let reason): "Contains something protected: \(reason.explanation)"
        case .crossesDevice: "Part of it is on another disk."
        case .contentsDiffer: "It no longer has the same contents as the copy being kept, so it was left alone."
        case .failed(let message): "Couldn't move it: \(message)"
        }
    }
}
