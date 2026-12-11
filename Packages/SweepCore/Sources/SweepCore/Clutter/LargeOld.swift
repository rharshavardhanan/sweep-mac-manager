import Darwin
import Foundation

/// A large file that hasn't been used for a while.
public struct LargeOldItem: Sendable, Identifiable {
    public let item: CleanupItem
    public let kind: FileKind
    /// When it was last opened, or last changed if Spotlight never saw it opened.
    public let lastUsed: Date
    public var id: UUID { item.id }
}

/// Large & Old: big files in your home folder (not in Library) that you haven't used for months.
/// Read-only, and nothing is ticked.
public enum LargeOld {
    public static func find(home: String, minimumBytes: Int64, unusedDays: Int, now: Date, rules: CleanupRules,
                            pathGuard: PathGuard, useSpotlight: Bool) -> [LargeOldItem] {
        guard let rule = rules.rules.first(where: { $0.id == "large-old" }) else { return [] }
        let unusedFor = TimeInterval(unusedDays) * 86_400
        let homeURL = URL(fileURLWithPath: home)
        let found = (useSpotlight ? LargeOldFiles.find(home: homeURL, now: now, minimumBytes: minimumBytes, unusedFor: unusedFor) : nil)
            ?? crawl(home: home, minimumBytes: minimumBytes, cutoff: now.addingTimeInterval(-unusedFor), pathGuard: pathGuard)
        let library = home.lowercased() + "/library/"
        return found.compactMap { file -> LargeOldItem? in
            guard !file.path.lowercased().hasPrefix(library),
                  let candidate = try? CleanupCandidate.make(path: file.path, ruleID: rule.id, guard: pathGuard) else { return nil }
            return LargeOldItem(item: .listed(candidate, rule: rule, bytes: file.allocatedBytes),
                                kind: .of(file.path), lastUsed: file.lastUsed)
        }
        .sorted { $0.item.bytes > $1.item.bytes }
    }

    /// For folders Spotlight doesn't index: the same filter, with the modification date as "last used".
    static func crawl(home: String, minimumBytes: Int64, cutoff: Date, pathGuard: PathGuard) -> [LargeOldFile] {
        var found: [LargeOldFile] = []
        let homeURL = URL(fileURLWithPath: home)
        FileWalk.regularFiles(under: home, home: home, pathGuard: pathGuard, minimumBytes: minimumBytes) { path, info in
            let allocated = Int64(info.st_blocks) * 512
            let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
            guard LargeOldFiles.isLargeAndOld(allocatedBytes: allocated, lastUsed: nil, modified: modified, isDataless: false,
                                              path: path, home: homeURL, cutoff: cutoff, minimumBytes: minimumBytes)
            else { return }
            found.append(LargeOldFile(path: path, allocatedBytes: allocated, lastUsed: modified))
        }
        return found
    }
}
