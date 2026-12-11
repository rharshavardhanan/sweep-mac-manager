import Darwin

/// The identity of one item on disk at one moment, read with `lstat` (which
/// describes a symbolic link itself, never its target).
///
/// Sweep records this when it finds an item and reads it again right before
/// acting. If any of the five facts (path, device, inode, size, modification
/// time) differ, the item changed in between and is left alone.
public struct FileSnapshot: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Codable { case file, directory, symlink, other }

    public internal(set) var path: String
    public internal(set) var device: Int32
    public internal(set) var inode: UInt64
    public internal(set) var size: Int64
    public internal(set) var modifiedSeconds: Int64
    public internal(set) var modifiedNanoseconds: Int64
    public internal(set) var kind: Kind
    public internal(set) var linkCount: UInt16
    /// Space actually used on disk (blocks × 512), which is what freeing it gives back.
    public internal(set) var allocatedBytes: Int64

    public static func capture(_ path: CanonicalPath) throws -> FileSnapshot {
        var info = stat()
        guard lstat(path.path, &info) == 0 else {
            throw CanonicalPathError.unresolvable(path.path, errno: errno)
        }
        let kind: Kind = switch info.st_mode & S_IFMT {
        case S_IFREG: .file
        case S_IFDIR: .directory
        case S_IFLNK: .symlink
        default: .other
        }
        return FileSnapshot(
            path: path.path,
            device: info.st_dev,
            inode: info.st_ino,
            size: info.st_size,
            modifiedSeconds: Int64(info.st_mtimespec.tv_sec),
            modifiedNanoseconds: Int64(info.st_mtimespec.tv_nsec),
            kind: kind,
            linkCount: info.st_nlink,
            allocatedBytes: info.st_blocks * 512
        )
    }

    /// True only if the five identity facts (and the kind) all still match.
    public func sameFile(as other: FileSnapshot) -> Bool {
        path == other.path && device == other.device && inode == other.inode
            && size == other.size && modifiedSeconds == other.modifiedSeconds
            && modifiedNanoseconds == other.modifiedNanoseconds && kind == other.kind
    }
}
