import Darwin
import Foundation

/// The hard wall. Given a canonical path, says whether Sweep may ever act on
/// it, and if not, why. Nothing here reads file contents except an app's
/// Info.plist, and nothing here changes anything.
///
/// Checked when a scanner finds an item and again right before removal.
/// Rules only ever add protection: no setting, rule or user choice can turn
/// one off.
public struct PathGuard: Sendable {
    public enum Reason: String, Sendable, Codable, CaseIterable {
        case systemArea, structuralFolder, otherUser, volumeRoot, credentials, iCloud, personalStore,
             versionControl, insideAppBundle, appleApp, unidentifiedApp, sweepItself, runningApp, trash,
             excludedByYou

        /// What the user is told when an item is protected.
        public var explanation: String {
            switch self {
            case .systemArea: "Part of macOS itself."
            case .structuralFolder: "A top-level folder that macOS or your account depends on."
            case .otherUser: "Belongs to another user account on this Mac."
            case .volumeRoot: "The top of a disk or volume."
            case .credentials: "Keys, passwords or other credentials."
            case .iCloud: "Managed by iCloud Drive or a cloud storage provider."
            case .personalStore: "Your Photos, Mail or Messages library."
            case .versionControl: "Version-control history (Git, Mercurial or Subversion)."
            case .insideAppBundle: "Inside an app. Apps are only ever removed whole."
            case .appleApp: "An app made by Apple. Sweep leaves those to macOS and the App Store."
            case .unidentifiedApp: "An app whose identity couldn't be read."
            case .sweepItself: "Sweep's own app or data."
            case .runningApp: "Part of an app that's running right now."
            case .trash: "Already in the Trash."
            case .excludedByYou: "In a folder you excluded in Settings."
            }
        }
    }

    public enum Verdict: Sendable, Equatable {
        case allowed
        case denied(Reason)
    }

    private static let systemAreas = ["/System", "/usr", "/bin", "/sbin", "/private/etc",
                                      "/private/var/db", "/private/var/protected", "/Library/Apple"]
    private static let versionControlNames: Set<String> = [".git", ".hg", ".svn"]

    /// The home folder this guard protects; `RemovalEngine.removeSweepData` finds Sweep's folder from it.
    let home: CanonicalPath
    private let users = CanonicalPath(trusted: "/Users")
    private let systemAreas: [CanonicalPath]
    /// Folders whose direct sub-folders are themselves structural.
    private let structuralParents: Set<String>
    private let credentialFolders: [CanonicalPath]
    private let cloudFolders: [CanonicalPath]
    private let personalFolders: [CanonicalPath]
    private let trash: CanonicalPath
    private let sweepPaths: [CanonicalPath]
    /// Folders the user excluded in Settings. A folder that no longer resolves is simply dropped.
    private let excluded: [CanonicalPath]
    private let runningAppBundles: @Sendable () -> [String]

    /// - Parameters:
    ///   - home: the user's home folder (a fixture's fake home in tests).
    ///   - sweepBundle: Sweep's own .app, which is never touched.
    ///   - runningAppBundles: asked on every check for the .app paths of running apps.
    ///   - excluded: folders the user excluded in Settings; nothing at or under them is ever touched.
    public init(home: String, sweepBundle: String?,
                runningAppBundles: @escaping @Sendable () -> [String] = { [] }, excluded: [String] = []) throws {
        let home = try CanonicalPath.resolvingAll(home)
        func inHome(_ relative: String) -> CanonicalPath { CanonicalPath(trusted: home.path + "/" + relative) }

        self.home = home
        systemAreas = Self.systemAreas.map(CanonicalPath.init(trusted:))
        structuralParents = Set(["/Library", "/private", "/private/var", home.path, home.path + "/Library"]
            .map(CanonicalPath.comparisonKey))
        credentialFolders = ["Library/Keychains", ".ssh", ".gnupg", ".aws", ".kube", ".config/gh"].map(inHome)
            + [CanonicalPath(trusted: "/Library/Keychains")]
        cloudFolders = ["Library/Mobile Documents", "Library/CloudStorage"].map(inHome)
        personalFolders = ["Library/Mail", "Library/Messages"].map(inHome)
        trash = inHome(".Trash")
        sweepPaths = [inHome("Library/Application Support/Sweep")] + (try sweepBundle.map { [try CanonicalPath($0)] } ?? [])
        self.runningAppBundles = runningAppBundles
        self.excluded = excluded.compactMap { try? CanonicalPath.resolvingAll($0) }
    }

    /// The first protected thing inside a folder, or nil if there is none. Never follows links.
    /// Items inside an app don't count: an app inside the folder would move whole with it.
    /// It is the check RemovalEngine makes before moving a folder, so a scanner can know in advance.
    public func firstDenial(inside folder: CanonicalPath) -> Reason? {
        var toVisit = [folder]
        while let current = toVisit.popLast() {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: current.path) else { continue }
            for name in names {
                let child = CanonicalPath(trusted: current.path + "/" + name)
                if case .denied(let reason) = check(child), reason != .insideAppBundle { return reason }
                var info = stat()
                if lstat(child.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { toVisit.append(child) }
            }
        }
        return nil
    }

    public func check(_ path: CanonicalPath) -> Verdict {
        denialReason(path).map(Verdict.denied) ?? .allowed
    }

    /// The first rule that protects `path`, in a fixed order, or nil.
    private func denialReason(_ path: CanonicalPath) -> Reason? {
        let names = path.key.split(separator: "/").map(String.init)
        let parentKey = (path.key as NSString).deletingLastPathComponent

        if parentKey == "/" || path.key == home.key { return .structuralFolder }      // "/", "/Users", "/tmp", …
        if systemAreas.contains(where: path.isAtOrUnder) { return .systemArea }
        if path.isAtOrUnder(users) && !path.isAtOrUnder(home) { return .otherUser }
        if names.count == 2 && names[0] == "volumes" { return .volumeRoot }
        if credentialFolders.contains(where: path.isAtOrUnder) || names.contains(where: Self.isCredentialName) {
            return .credentials
        }
        if cloudFolders.contains(where: path.isAtOrUnder) { return .iCloud }
        if names.contains(where: { $0.hasSuffix(".photoslibrary") }) || personalFolders.contains(where: path.isAtOrUnder) {
            return .personalStore
        }
        if names.contains(where: Self.versionControlNames.contains) { return .versionControl }
        if path.isAtOrUnder(trash) || names.contains(".trashes") { return .trash }
        if sweepPaths.contains(where: path.isAtOrUnder) { return .sweepItself }
        if excluded.contains(where: path.isAtOrUnder) { return .excludedByYou }
        if runningAppBundles().contains(where: { path.isAtOrUnder(CanonicalPath(trusted: $0)) }) { return .runningApp }
        // Generic rule last, so a named reason ("credentials") wins over "structural".
        if structuralParents.contains(parentKey) && Self.isFolderOrUnknown(path) { return .structuralFolder }
        if let app = names.firstIndex(where: { $0.hasSuffix(".app") }) {
            if app < names.count - 1 { return .insideAppBundle }
            guard let bundleID = Self.bundleIdentifier(ofApp: path.path) else { return .unidentifiedApp }
            if bundleID.lowercased().hasPrefix("com.apple.") { return .appleApp }
        }
        return nil
    }

    private static func isCredentialName(_ name: String) -> Bool {
        name.hasSuffix(".pem") || name.hasSuffix(".key") || name.hasPrefix("id_")
    }

    /// A folder, or something that can't be inspected, which is treated as a folder.
    private static func isFolderOrUnknown(_ path: CanonicalPath) -> Bool {
        var info = stat()
        return lstat(path.path, &info) != 0 || info.st_mode & S_IFMT == S_IFDIR
    }

    /// Reads `CFBundleIdentifier` straight from the app's Info.plist.
    /// (`Bundle(path:)` caches per process, so it could report a stale identity.)
    static func bundleIdentifier(ofApp path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path + "/Contents/Info.plist"),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return plist["CFBundleIdentifier"] as? String
    }
}
