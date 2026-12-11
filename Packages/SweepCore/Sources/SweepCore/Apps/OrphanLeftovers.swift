import Foundation

/// Support files named after one app that isn't installed any more.
public struct OrphanGroup: Sendable, Identifiable {
    public let bundleID: String
    public let items: [CleanupItem]
    public var id: String { bundleID }
    public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
}

/// Finds leftovers of deleted apps in the same Library places an uninstall looks in. Conservative: a name must
/// look like a bundle ID, no installed app may own it or a shorter prefix of it (`com.microsoft.VSCode.ShipIt`
/// belongs to VS Code), it's never Apple's, and an app group any installed app uses is never one.
/// Read-only; everything is listed for review and nothing is ticked.
public enum OrphanLeftovers {
    public static func find(home: String, isInstalled: (String) -> Bool, groupsInUse: Set<String>,
                            rules: CleanupRules, pathGuard: PathGuard) async -> [OrphanGroup] {
        guard let rule = rules.rules.first(where: { $0.id == "orphan-leftover" }) else { return [] }
        let library = home + "/Library"
        let inUse = Set(groupsInUse.map { $0.lowercased() })
        var byID: [String: (name: String, paths: [String])] = [:]
        func add(_ id: String, _ path: String) {
            byID[id.lowercased(), default: (id, [])].paths.append(path)
        }

        for (folder, suffix) in AppLeftovers.exactPlaces {
            for name in AppLeftovers.entries(library + "/" + folder) where name.lowercased().hasSuffix(suffix.lowercased()) {
                let id = String(name.dropLast(suffix.count))
                if isOrphan(id, isInstalled) { add(id, library + "/" + folder + "/" + name) }
            }
        }
        for name in AppLeftovers.entries(library + "/Preferences/ByHost") where name.lowercased().hasSuffix(".plist") {
            let id = (name.dropLast(".plist".count) as Substring).split(separator: ".").dropLast().joined(separator: ".")
            if isOrphan(id, isInstalled) { add(id, library + "/Preferences/ByHost/" + name) }
        }
        for name in AppLeftovers.entries(library + "/Group Containers")
        where !inUse.contains(name.lowercased()) && !name.lowercased().contains("com.apple") {
            // "group.com.example.app" names its app; a team-prefixed group ("ABCDE12345.name") is listed under its own name.
            let id = name.lowercased().hasPrefix("group.") ? String(name.dropFirst("group.".count)) : name
            if !looksLikeBundleID(id) || isOrphan(id, isInstalled) { add(id, library + "/Group Containers/" + name) }
        }

        var groups: [OrphanGroup] = []
        for (_, entry) in byID {
            var items: [CleanupItem] = []
            for path in entry.paths {
                guard let candidate = try? CleanupCandidate.make(path: path, ruleID: rule.id, ownerBundleID: entry.name, guard: pathGuard)
                else { continue }
                let bytes = await AppLeftovers.size(of: candidate)
                if bytes > 0 { items.append(.listed(candidate, rule: rule, bytes: bytes)) }
            }
            if !items.isEmpty { groups.append(OrphanGroup(bundleID: entry.name, items: items)) }
        }
        return groups.sorted { $0.bytes > $1.bytes }
    }

    /// Looks like a bundle ID, isn't Apple's, and neither it nor a shorter prefix (3+ parts) is an installed app.
    static func isOrphan(_ id: String, _ isInstalled: (String) -> Bool) -> Bool {
        guard looksLikeBundleID(id), !id.lowercased().hasPrefix("com.apple.") else { return false }
        var parts = id.split(separator: ".")
        while parts.count >= 3 {
            if isInstalled(parts.joined(separator: ".")) { return false }
            parts.removeLast()
        }
        return true
    }

    /// Reverse-DNS with 3+ parts: "com.example.app". The first part is letters only; the rest are
    /// letters, digits, "-" or "_".
    static func looksLikeBundleID(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, let first = parts.first, !first.isEmpty, first.allSatisfy(\.isLetter) else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }
    }
}
