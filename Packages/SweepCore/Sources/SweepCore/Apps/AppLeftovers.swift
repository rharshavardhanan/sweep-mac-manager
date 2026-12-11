import Darwin
import Foundation

/// One thing an app left in Library, and how sure Sweep is that it's the app's.
public struct AppLeftover: Sendable, Identifiable {
    public enum Match: Sendable, Equatable {
        /// Named exactly after the app's bundle ID (or its own app group): ticked for Uninstall and Reset.
        case exact
        /// Named after the app's name only, so it might belong to something else: listed, never ticked.
        case nameOnly
        /// An app group another installed app also uses: listed, can't be ticked.
        case sharedGroup(with: String)
        /// A system-wide place only the privileged helper may change (Phase 8): listed, can't be ticked.
        case needsHelper
    }

    public let item: CleanupItem
    /// The Library folder it's in, as people say it ("Caches", "Group Containers").
    public let place: String
    public let match: Match

    public var id: UUID { item.id }
    public var ticked: Bool { match == .exact }
}

/// Finds one app's leftovers by its exact bundle ID and its app groups. Read-only: it lists folders and reads
/// launch-agent property lists; every item is made through `CleanupCandidate.make`, so PathGuard checks it.
public enum AppLeftovers {
    /// Library folders whose entries are named after a bundle ID, and how each entry's name ends.
    static let exactPlaces: [(folder: String, suffix: String)] = [
        ("Application Support", ""), ("Caches", ""), ("HTTPStorages", ""), ("HTTPStorages", ".binarycookies"),
        ("WebKit", ""), ("Logs", ""), ("Containers", ""), ("Preferences", ".plist"),
        ("Saved Application State", ".savedState"), ("Cookies", ".binarycookies"),
    ]
    static let namePlaces = ["Application Support", "Caches", "Logs"]

    /// - Parameters:
    ///   - installed: every installed app, to tell whether another one shares an app group.
    ///   - systemLibrary: `/Library` (tests pass a fixture folder); only listed, for the helper.
    public static func find(for app: AppInfo, installed: [AppInfo], home: String, systemLibrary: String = "/Library",
                            rules: CleanupRules, pathGuard: PathGuard) async -> [AppLeftover] {
        guard !app.isApple else { return [] }
        let id = app.bundleID.lowercased()
        let library = home + "/Library"
        var found: [(path: String, place: String, match: AppLeftover.Match)] = []

        for (folder, suffix) in exactPlaces {
            for name in entries(library + "/" + folder) where name.lowercased() == id + suffix.lowercased() {
                found.append((library + "/" + folder + "/" + name, folder, .exact))
            }
        }
        // ByHost preferences are "<bundle ID>.<this Mac's ID>.plist".
        for name in entries(library + "/Preferences/ByHost") where name.lowercased().hasSuffix(".plist") {
            let stem = (name.dropLast(".plist".count) as Substring).split(separator: ".").dropLast().joined(separator: ".")
            if stem.lowercased() == id { found.append((library + "/Preferences/ByHost/" + name, "Preferences", .exact)) }
        }
        for name in entries(library + "/Group Containers") {
            guard app.groups.contains(where: { $0.lowercased() == name.lowercased() }) else { continue }
            let other = installed.first { $0.path != app.path && $0.groups.contains { $0.lowercased() == name.lowercased() } }
            found.append((library + "/Group Containers/" + name, "Group Containers", other.map { .sharedGroup(with: $0.name) } ?? .exact))
        }
        for name in entries(library + "/LaunchAgents") where launchItem(library + "/LaunchAgents/" + name, belongsTo: app) {
            found.append((library + "/LaunchAgents/" + name, "LaunchAgents", .exact))
        }
        for folder in namePlaces {
            for name in entries(library + "/" + folder)
            where name.lowercased() == app.name.lowercased() && name.lowercased() != id {
                found.append((library + "/" + folder + "/" + name, folder, .nameOnly))
            }
        }
        for name in entries(systemLibrary + "/LaunchDaemons") where launchItem(systemLibrary + "/LaunchDaemons/" + name, belongsTo: app) {
            found.append((systemLibrary + "/LaunchDaemons/" + name, "LaunchDaemons", .needsHelper))
        }
        for name in entries(systemLibrary + "/PrivilegedHelperTools") where named(name, after: id) {
            found.append((systemLibrary + "/PrivilegedHelperTools/" + name, "PrivilegedHelperTools", .needsHelper))
        }

        var leftovers: [AppLeftover] = []
        for (path, place, match) in found {
            let ruleID = match == .nameOnly ? "app-maybe-leftover" : "app-leftover"
            guard let rule = rules.rules.first(where: { $0.id == ruleID }),
                  let candidate = try? CleanupCandidate.make(path: path, ruleID: ruleID, ownerBundleID: app.bundleID, guard: pathGuard)
            else { continue }
            let bytes = await size(of: candidate)
            guard bytes > 0 else { continue }
            leftovers.append(AppLeftover(item: .listed(candidate, rule: rule, bytes: bytes), place: place, match: match))
        }
        return leftovers
    }

    /// The app bundle itself, as an item for Uninstall (rule `app-bundle`). Throws PathGuard's reason when the app
    /// may not be removed (made by Apple, or running), so the page can say why.
    public static func bundleItem(for app: AppInfo, rules: CleanupRules, pathGuard: PathGuard) async throws -> CleanupItem {
        guard let rule = rules.rules.first(where: { $0.id == "app-bundle" }) else { throw CocoaError(.featureUnsupported) }
        let candidate = try CleanupCandidate.make(path: app.path, ruleID: rule.id, ownerBundleID: app.bundleID, guard: pathGuard)
        return .listed(candidate, rule: rule, bytes: await size(of: candidate))
    }

    /// A launch agent or daemon is the app's when its label is the bundle ID (or starts with it and a dot),
    /// or the program it runs is inside the app.
    static func launchItem(_ path: String, belongsTo app: AppInfo) -> Bool {
        guard path.hasSuffix(".plist"), let data = FileManager.default.contents(atPath: path),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }
        if let label = plist["Label"] as? String, named(label, after: app.bundleID.lowercased()) { return true }
        let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first
        return program.map { $0.lowercased().hasPrefix(app.path.lowercased() + "/") } ?? false
    }

    /// `name` is the ID itself, or the ID followed by a dot ("com.example.fake.agent"), never a longer ID.
    static func named(_ name: String, after id: String) -> Bool {
        let name = name.lowercased()
        return name == id || name.hasPrefix(id + ".")
    }

    static func entries(_ folder: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    }

    /// Disk space an item uses, a folder with everything in it.
    static func size(of candidate: CleanupCandidate) async -> Int64 {
        guard candidate.snapshot.kind == .directory else { return candidate.snapshot.allocatedBytes }
        return (try? await FolderScanner(detail: .foldersOnly).scan(URL(fileURLWithPath: candidate.snapshot.path), progress: nil)
            .allocatedBytes) ?? candidate.snapshot.allocatedBytes
    }
}
