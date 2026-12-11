import Darwin
import Foundation

public enum CanonicalPathError: Error, Equatable, Sendable {
    case notAbsolute(String)
    case unresolvable(String, errno: Int32)
}

/// One true spelling of a location on disk.
///
/// Every folder on the way is resolved with `realpath` (so `..`, `.`, `/tmp`
/// and symbolic links in parent folders are gone), but the **last** component
/// is kept exactly as written: if it is a symbolic link it stays a link, so
/// Sweep acts on the link and never on whatever it points to.
public struct CanonicalPath: Sendable, Hashable, CustomStringConvertible {
    /// The resolved path, as it is spelled on disk.
    public let path: String
    /// The path folded for comparison: Unicode NFC and case-insensitive, the
    /// way APFS usually matches names. Only ever used to *compare*.
    public let key: String

    public var description: String { path }

    public init(_ raw: String) throws {
        guard raw.hasPrefix("/") else { throw CanonicalPathError.notAbsolute(raw) }
        var trimmed = raw
        while trimmed.count > 1, trimmed.hasSuffix("/") { trimmed.removeLast() }
        if trimmed == "/" { self.init(trusted: "/"); return }

        let last = (trimmed as NSString).lastPathComponent
        if last == "." || last == ".." {
            // "dir/.." names a folder, never a link: resolve all of it.
            self.init(trusted: try Self.realPath(trimmed, reporting: raw))
            return
        }
        let parent = try Self.realPath((trimmed as NSString).deletingLastPathComponent, reporting: raw)
        self.init(trusted: parent == "/" ? "/" + last : parent + "/" + last)
    }

    /// For a path that is already canonical, such as a child name appended to
    /// a canonical folder during a walk that never follows links.
    init(trusted path: String) {
        self.path = path
        self.key = Self.comparisonKey(path)
    }

    /// Resolves every component, the last one included. Only for folders that
    /// anchor rules (such as the home folder), never for removal candidates.
    static func resolvingAll(_ raw: String) throws -> CanonicalPath {
        CanonicalPath(trusted: try realPath(raw, reporting: raw))
    }

    /// True when this path is `other` itself or somewhere inside it. Matching
    /// is by whole folder names: `/a/.sshx` is not inside `/a/.ssh`.
    public func isAtOrUnder(_ other: CanonicalPath) -> Bool {
        if other.key == "/" { return true }
        return key == other.key || key.hasPrefix(other.key + "/")
    }

    public static func comparisonKey(_ path: String) -> String {
        path.folding(options: .caseInsensitive, locale: nil).precomposedStringWithCanonicalMapping
    }

    private static func realPath(_ path: String, reporting raw: String) throws -> String {
        guard let resolved = realpath(path, nil) else {
            throw CanonicalPathError.unresolvable(raw, errno: errno)
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
