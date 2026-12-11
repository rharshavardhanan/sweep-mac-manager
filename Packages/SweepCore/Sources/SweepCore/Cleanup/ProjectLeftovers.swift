import Darwin
import Foundation

/// Finds rebuildable folders (node_modules, __pycache__, virtualenvs) in projects nobody has touched
/// for months. Read-only and fast: it only lists folders and reads dates; the scanner measures sizes.
public enum ProjectLeftovers {
    public struct Leftover: Sendable, Equatable {
        public let path: String
        public let ruleID: String
    }

    static let projectMarkers = ["package.json", "pyproject.toml", "requirements.txt", "setup.py", ".git"]
    static let maxDepth = 6

    /// Each root is a container (like ~/Projects), never a project itself. A folder holding `pyvenv.cfg` is a
    /// virtualenv: never entered, and listed only when it sits inside a project.
    public static func locate(roots: [String], now: Date, oldAfterDays: Int = 90) -> [Leftover] {
        let cutoff = now.addingTimeInterval(-TimeInterval(oldAfterDays) * 86_400)
        var found: [Leftover] = []
        for root in roots {
            var rootInfo = stat()
            guard lstat(root, &rootInfo) == 0, rootInfo.st_mode & S_IFMT == S_IFDIR else { continue }
            var stack = subfolders(of: root, device: rootInfo.st_dev).map { ($0, 1) }
            while let (folder, depth) = stack.popLast() {
                if isVirtualenv(folder) || (folder as NSString).lastPathComponent == "Library" { continue }
                if isProject(folder) {
                    found += leftovers(inProject: folder, device: rootInfo.st_dev, cutoff: cutoff)
                } else if depth < maxDepth {
                    stack += subfolders(of: folder, device: rootInfo.st_dev).map { ($0, depth + 1) }
                }
            }
        }
        return found
    }

    /// The project's leftovers if no file outside them (and outside .git) changed after `cutoff`.
    private static func leftovers(inProject project: String, device: dev_t, cutoff: Date) -> [Leftover] {
        var found: [Leftover] = []
        var stack = [project]
        while let folder = stack.popLast() {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { continue }
            for name in names {
                let path = folder + "/" + name
                var info = stat()
                guard lstat(path, &info) == 0, info.st_dev == device else { continue }
                switch info.st_mode & S_IFMT {
                case S_IFREG:
                    if Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)) > cutoff { return [] }
                case S_IFDIR:
                    if name == ".git" { continue }
                    if name == "node_modules" { found.append(Leftover(path: path, ruleID: "old-node-modules")) }
                    else if name == "__pycache__" { found.append(Leftover(path: path, ruleID: "old-pycache")) }
                    else if isVirtualenv(path) { found.append(Leftover(path: path, ruleID: "old-virtualenv")) }
                    else { stack.append(path) }
                default:
                    continue  // links and anything else: never followed
                }
            }
        }
        return found
    }

    private static func subfolders(of folder: String, device: dev_t) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).compactMap { name in
            let path = folder + "/" + name
            var info = stat()
            guard name != ".git", lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_dev == device else { return nil }
            return path
        }
    }

    private static func isProject(_ folder: String) -> Bool {
        projectMarkers.contains { FileManager.default.fileExists(atPath: folder + "/" + $0) }
    }

    private static func isVirtualenv(_ folder: String) -> Bool {
        var info = stat()
        return lstat(folder + "/pyvenv.cfg", &info) == 0 && info.st_mode & S_IFMT == S_IFREG
    }
}
