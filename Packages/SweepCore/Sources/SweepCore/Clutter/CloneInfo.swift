import Darwin

/// How much of a file is really its own on APFS.
///
/// A byte copy owns every block it uses, so moving it to the Trash (and emptying it) gives all of them back.
/// An APFS clone shares blocks with its original, so removing it gives back almost nothing, even though
/// Finder shows the full size. `privateBytes` is what you'd really get back.
public struct CloneInfo: Sendable, Equatable {
    /// Bytes no other file shares (`ATTR_CMNEXT_PRIVATESIZE`).
    public let privateBytes: Int64
    /// Files cloned from the same original share this ID (`ATTR_CMNEXT_CLONEID`), when the volume reports it.
    public let cloneID: UInt64?
    /// How many files share this clone family's blocks (`ATTR_CMNEXT_CLONE_REFCNT`), when the volume reports it.
    public let cloneRefCount: UInt32?

    /// Nil for anything that isn't a regular file, or when the volume can't say (it never follows a link).
    public static func of(path: String) -> CloneInfo? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }

        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        // With FSOPT_ATTR_CMN_EXTENDED, the fork group carries the "common extended" attributes.
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE | ATTR_CMNEXT_CLONEID | ATTR_CMNEXT_CLONE_REFCNT)
        let options = UInt32(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED | FSOPT_PACK_INVAL_ATTRS)

        // Layout: length (4) · returned attribute set (5 × 4) · private size (off_t, 8) · clone ID (UInt64, 8)
        // · clone reference count (UInt32, 4), in bit order.
        var buffer = [UInt8](repeating: 0, count: 64)
        let result = buffer.withUnsafeMutableBytes { getattrlist(path, &request, $0.baseAddress, $0.count, options) }
        guard result == 0 else { return nil }
        return buffer.withUnsafeBytes { bytes -> CloneInfo? in
            let returnedFork = bytes.loadUnaligned(fromByteOffset: 4 + 16, as: UInt32.self)
            guard returnedFork & UInt32(ATTR_CMNEXT_PRIVATESIZE) != 0 else { return nil }
            let privateSize = bytes.loadUnaligned(fromByteOffset: 24, as: Int64.self)
            let cloneID = bytes.loadUnaligned(fromByteOffset: 32, as: UInt64.self)
            let refCount = bytes.loadUnaligned(fromByteOffset: 40, as: UInt32.self)
            return CloneInfo(privateBytes: privateSize,
                             cloneID: returnedFork & UInt32(ATTR_CMNEXT_CLONEID) != 0 ? cloneID : nil,
                             cloneRefCount: returnedFork & UInt32(ATTR_CMNEXT_CLONE_REFCNT) != 0 ? refCount : nil)
        }
    }
}
