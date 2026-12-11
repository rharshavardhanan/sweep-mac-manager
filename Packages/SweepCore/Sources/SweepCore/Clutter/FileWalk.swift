import Darwin
import Foundation

/// The one way My Clutter walks your folders: local regular files only, never through a link, never onto
/// another volume, never into a cloud-only file, and never inside places whose files aren't yours to tidy.
enum FileWalk {
    /// Folders never looked inside: other tools' data and version-control history.
    static let skippedNames: Set<String> = [".git", ".hg", ".svn", "node_modules", ".Trash"]

    /// Visits every local regular file under `root` with lstat, never following links or crossing volumes.
    static func regularFiles(under root: String, home: String, pathGuard: PathGuard, minimumBytes: Int64,
                             visit: (String, stat) -> Void) {
        var rootInfo = stat()
        guard lstat(root, &rootInfo) == 0, rootInfo.st_mode & S_IFMT == S_IFDIR else { return }
        let library = (home as NSString).appendingPathComponent("Library").lowercased()
        var stack = [root]
        while let folder = stack.popLast() {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { continue }
            for name in names {
                let path = (folder as NSString).appendingPathComponent(name)
                var info = stat()
                guard lstat(path, &info) == 0, info.st_dev == rootInfo.st_dev else { continue }
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    let lowered = name.lowercased()
                    guard !skippedNames.contains(name), !lowered.hasSuffix(".photoslibrary"),
                          path.lowercased() != library,
                          !isPackage(path),
                          mayLookInside(path, pathGuard) else { continue }
                    stack.append(path)
                case S_IFREG:
                    guard Int64(info.st_size) >= minimumBytes, info.st_flags & UInt32(SF_DATALESS) == 0 else { continue }
                    visit(path, info)
                default:
                    continue // links, sockets, devices: never
                }
            }
        }
    }

    /// A folder that may not be *removed* only because it's structural (Desktop, Documents) can still be
    /// looked inside; every other protected place (keychains, Photos, version control…) is never entered.
    private static func mayLookInside(_ path: String, _ pathGuard: PathGuard) -> Bool {
        switch pathGuard.check(CanonicalPath(trusted: path)) {
        case .allowed, .denied(.structuralFolder): true
        case .denied: false
        }
    }

    /// Apps, bundles and documents that look like one file in Finder are compared as wholes, never opened up.
    private static func isPackage(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
    }
}
