import Darwin
import Foundation

/// Counts the background items (launch agents and daemons) that start with the Mac.
public enum LaunchItems {
    /// The `.plist` files directly inside the given folders. A missing folder counts as none.
    public static func count(in folders: [URL]) -> Int {
        folders.reduce(0) { total, folder in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return total + names.filter { name in
                var info = stat()
                return name.hasSuffix(".plist") && lstat(folder.path + "/" + name, &info) == 0
                    && info.st_mode & S_IFMT != S_IFDIR
            }.count
        }
    }

    /// Where launchd looks for items that aren't part of macOS itself.
    public static func standardFolders(home: URL) -> [URL] {
        [home.appending(path: "Library/LaunchAgents"),
         URL(fileURLWithPath: "/Library/LaunchAgents"),
         URL(fileURLWithPath: "/Library/LaunchDaemons")]
    }
}
