import CoreServices
import Darwin
import Foundation

/// A big file in the home folder that hasn't been opened for months.
public struct LargeOldFile: Sendable, Equatable {
    public let path: String
    public let allocatedBytes: Int64
    /// When it was last opened, or last changed if Spotlight never saw it opened.
    public let lastUsed: Date
}

/// Finds large, long-unused files with Spotlight, so it takes a fraction of a second
/// instead of a full disk scan. Read-only: it never opens or downloads a file.
public enum LargeOldFiles {
    static let minimumBytes: Int64 = 500_000_000
    static let unusedFor: TimeInterval = 182 * 86_400
    /// iCloud and other cloud providers' folders, and the Trash, are never listed.
    static let skippedFolders = ["Library/Mobile Documents", "Library/CloudStorage", ".Trash"]

    /// The filter on its own, so it can be tested without Spotlight.
    static func isLargeAndOld(allocatedBytes: Int64, lastUsed: Date?, modified: Date, isDataless: Bool,
                              path: String, home: URL, cutoff: Date, minimumBytes: Int64) -> Bool {
        guard allocatedBytes >= minimumBytes, !isDataless, (lastUsed ?? modified) < cutoff else { return false }
        let lowered = path.lowercased()
        return !skippedFolders.contains { lowered.hasPrefix((home.path + "/" + $0 + "/").lowercased()) }
    }

    /// Large files not used for 6 months (or the given size and age), largest first. Nil if Spotlight couldn't be asked.
    public static func find(home: URL, now: Date, minimumBytes: Int64 = 500_000_000,
                            unusedFor: TimeInterval = 182 * 86_400) -> [LargeOldFile]? {
        // -0 separates paths with NUL, because a file name can contain a newline.
        guard let data = try? ExternalCommand.run("/usr/bin/mdfind",
                                                  ["-0", "-onlyin", home.path, "kMDItemFSSize > \(minimumBytes)"])
        else { return nil }
        let cutoff = now.addingTimeInterval(-unusedFor)
        let paths = data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        return paths.compactMap { path -> LargeOldFile? in
            var info = stat()
            // lstat reads the file's own record: it doesn't follow links or download anything.
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            let allocated = Int64(info.st_blocks) * 512
            let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
            let lastUsed = MDItemCreate(nil, path as CFString).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
            guard isLargeAndOld(allocatedBytes: allocated, lastUsed: lastUsed, modified: modified,
                                isDataless: info.st_flags & UInt32(SF_DATALESS) != 0, path: path, home: home,
                                cutoff: cutoff, minimumBytes: minimumBytes)
            else { return nil }
            return LargeOldFile(path: path, allocatedBytes: allocated, lastUsed: lastUsed ?? modified)
        }
        .sorted { $0.allocatedBytes > $1.allocatedBytes }
    }
}
