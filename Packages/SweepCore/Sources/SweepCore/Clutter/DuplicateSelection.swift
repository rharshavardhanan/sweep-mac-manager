import Foundation

/// Which copy auto-select keeps.
public enum KeepRule: Sendable, Equatable {
    case oldest
    case shortestPath
    /// The copy inside this folder (say, an "Originals" folder); the oldest if no copy is there.
    case inside(String)
}

/// The only place Sweep picks what to remove for the user. It ticks; it never removes anything.
public enum DuplicateSelection {
    /// Ticks every copy except the one the rule keeps, skipping copies in protected places.
    /// The kept copy is never ticked, so no group can lose every copy.
    public static func autoSelect(_ groups: [DuplicateGroup], keep: KeepRule) -> Set<UUID> {
        var ticked = Set<UUID>()
        for group in groups {
            guard let keeper = keeper(of: group, keep) else { continue }
            for file in group.files where file.id != keeper.id && !isProtected(file.path) {
                ticked.insert(file.id)
            }
        }
        return ticked
    }

    /// Whether a person may tick this copy now: it's in the group, not protected, and not the last unticked copy.
    public static func canTick(_ id: UUID, in group: DuplicateGroup, ticked: Set<UUID>) -> Bool {
        guard let file = group.files.first(where: { $0.id == id }), !isProtected(file.path) else { return false }
        return group.files.contains { $0.id != id && !ticked.contains($0.id) }
    }

    /// Photos libraries, iCloud Drive and other cloud folders (in any Library), and git working trees.
    public static func isProtected(_ path: String) -> Bool {
        let lowered = path.lowercased()
        if lowered.contains(".photoslibrary/") || lowered.contains("/library/mobile documents/")
            || lowered.contains("/library/cloudstorage/") { return true }
        return isInGitWorkingTree(path)
    }

    /// Any folder above the file holds a `.git` entry.
    private static func isInGitWorkingTree(_ path: String) -> Bool {
        var folder = (path as NSString).deletingLastPathComponent
        while folder.count > 1 {
            if FileManager.default.fileExists(atPath: folder + "/.git") { return true }
            folder = (folder as NSString).deletingLastPathComponent
        }
        return false
    }

    private static func keeper(of group: DuplicateGroup, _ rule: KeepRule) -> DuplicateFile? {
        let oldestFirst: (DuplicateFile, DuplicateFile) -> Bool = {
            $0.modified != $1.modified ? $0.modified < $1.modified : $0.path.count < $1.path.count
        }
        switch rule {
        case .oldest:
            return group.files.min(by: oldestFirst)
        case .shortestPath:
            return group.files.min { $0.path.count != $1.path.count ? $0.path.count < $1.path.count : oldestFirst($0, $1) }
        case .inside(let folder):
            let prefix = folder.lowercased() + "/"
            return group.files.filter { $0.path.lowercased().hasPrefix(prefix) }.min(by: oldestFirst)
                ?? group.files.min(by: oldestFirst)
        }
    }
}
