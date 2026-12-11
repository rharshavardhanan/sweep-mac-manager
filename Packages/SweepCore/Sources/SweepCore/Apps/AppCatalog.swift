import CoreServices
import Foundation

/// Finds the apps in the given folders (and one level of subfolders, like /Applications/Utilities).
/// Read-only: it reads each app's Info.plist and signature, and asks Spotlight when it was last opened.
public enum AppCatalog {
    /// - Parameter brewApps: app bundle names ("Docker.app") installed by a Homebrew cask, with the cask's name.
    public static func apps(in folders: [String], brewApps: [String: String] = [:]) -> [AppInfo] {
        var found: [AppInfo] = []
        for folder in folders {
            for name in contents(of: folder) {
                let path = folder + "/" + name
                if name.hasSuffix(".app") {
                    if let app = read(path, brewApps: brewApps) { found.append(app) }
                } else if isFolder(path) {
                    for inner in contents(of: path) where inner.hasSuffix(".app") {
                        if let app = read(path + "/" + inner, brewApps: brewApps) { found.append(app) }
                    }
                }
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func read(_ path: String, brewApps: [String: String]) -> AppInfo? {
        guard isFolder(path),
              let data = FileManager.default.contents(atPath: path + "/Contents/Info.plist"),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { return nil }
        let signature = AppSignature.read(path: path)
        let feed = (info["SUFeedURL"] as? String).flatMap(URL.init(string:))
        let fileName = (path as NSString).lastPathComponent
        let source: AppInfo.Source =
            if FileManager.default.fileExists(atPath: path + "/Contents/_MASReceipt") { .appStore }
            else if let cask = brewApps[fileName] { .homebrew(cask: cask) }
            else if feed != nil { .sparkle }
            else { .other }
        return AppInfo(path: path, bundleID: bundleID,
                       name: String(fileName.dropLast(".app".count)),
                       version: info["CFBundleShortVersionString"] as? String, build: info["CFBundleVersion"] as? String,
                       teamID: signature.teamID, groups: signature.groups, source: source, feedURL: feed,
                       isApple: bundleID.lowercased().hasPrefix("com.apple."),
                       lastUsed: MDItemCreate(nil, path as CFString).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date })
    }

    private static func contents(of folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
    }

    /// A real folder, never a symbolic link to one.
    private static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
}
