import CryptoKit
import Darwin
import Foundation

/// Reads files to compare their contents, safely: never through a link, never a cloud-only file
/// (reading one would download it), and without filling the disk cache.
public enum FileHasher {
    static let chunk = 1 << 20

    /// A SHA-256 of the first and last 64 KB (the whole file when it's smaller): a cheap first test
    /// that tells most same-size files apart without reading them in full.
    static func edges(of path: String, edge: Int = 65_536) -> Data? {
        withFile(path) { descriptor, size in
            var hasher = SHA256()
            guard let head = read(descriptor, at: 0, count: min(edge, Int(size))) else { return nil }
            hasher.update(data: head)
            if size > Int64(edge) {
                let start = max(Int64(edge), size - Int64(edge))
                guard let tail = read(descriptor, at: start, count: Int(size - start)) else { return nil }
                hasher.update(data: tail)
            }
            return Data(hasher.finalize())
        }
    }

    /// The whole file's SHA-256 as lowercase hex, read in 1 MB pieces.
    public static func sha256(of path: String) -> String? {
        withFile(path) { descriptor, size in
            var hasher = SHA256()
            var offset: Int64 = 0
            while offset < size {
                guard let piece = read(descriptor, at: offset, count: min(chunk, Int(size - offset))) else { return nil }
                hasher.update(data: piece)
                offset += Int64(piece.count)
            }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }

    /// True only when both are readable regular files with exactly the same bytes.
    public static func sameBytes(_ a: String, _ b: String) -> Bool {
        withFile(a) { first, size -> Bool? in
            withFile(b) { second, otherSize -> Bool? in
                guard size == otherSize else { return false }
                var offset: Int64 = 0
                while offset < size {
                    let count = min(chunk, Int(size - offset))
                    guard let x = read(first, at: offset, count: count), let y = read(second, at: offset, count: count),
                          x == y else { return false }
                    offset += Int64(count)
                }
                return true
            }
        } ?? false
    }

    /// Opens a regular, local (not cloud-only) file without following links, and hands over its size.
    private static func withFile<T>(_ path: String, _ body: (Int32, Int64) -> T?) -> T? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        _ = fcntl(descriptor, F_NOCACHE, 1)
        var opened = stat()
        // Still the same file it was a moment ago (not swapped between the check and the open).
        guard fstat(descriptor, &opened) == 0, opened.st_ino == info.st_ino, opened.st_dev == info.st_dev else { return nil }
        return body(descriptor, Int64(opened.st_size))
    }

    private static func read(_ descriptor: Int32, at offset: Int64, count: Int) -> Data? {
        var data = Data(count: count)
        var done = 0
        while done < count {
            let n = data.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress?.advanced(by: done), count - done, offset + Int64(done)) }
            guard n > 0 else { return nil }
            done += n
        }
        return data
    }
}
