import Darwin
import Foundation

/// One copy in a set of byte-identical files.
public struct DuplicateFile: Sendable, Identifiable {
    public let candidate: CleanupCandidate
    public let allocatedBytes: Int64
    /// What removing this copy alone would really give back (a clone gives back almost nothing).
    public let privateBytes: Int64
    public let cloneID: UInt64?
    public let cloneRefCount: UInt32?
    public let modified: Date
    public var id: UUID { candidate.id }
    public var path: String { candidate.snapshot.path }
}

/// Files with exactly the same bytes. Hard links are one file, so only one of their names is listed.
public struct DuplicateGroup: Sendable, Identifiable {
    /// The content's SHA-256.
    public let id: String
    public let byteLength: Int64
    public let files: [DuplicateFile]

    /// Space really given back by removing these copies: each one's own blocks, plus the blocks a clone
    /// family shares when every member of that family is removed (and no member lives outside this group).
    public func reclaimableBytes(removing ids: some Collection<UUID>) -> Int64 {
        let removed = files.filter { ids.contains($0.id) }
        var total = removed.reduce(0) { $0 + $1.privateBytes }
        let families = Dictionary(grouping: files.filter { $0.cloneID != nil }, by: { $0.cloneID! })
        for (_, members) in families where members.count > 1 || (members.first?.cloneRefCount ?? 1) > 1 {
            let allGone = members.allSatisfy { ids.contains($0.id) }
            let noOutsiders = UInt32(members.count) == (members.first?.cloneRefCount ?? 0)
            guard allGone, noOutsiders, let first = members.first else { continue }
            total += max(0, first.allocatedBytes - first.privateBytes)
        }
        return total
    }
}

/// Finds byte-identical files in the folders it's given. Read-only: it reads files to compare them,
/// never follows a link, never opens a cloud-only file, and stays on the folder's own volume.
public struct DuplicateFinder: Sendable {
    public let minimumBytes: Int64

    public init(minimumBytes: Int64 = 1024) { self.minimumBytes = minimumBytes }

    public func find(in folders: [String], home: String, pathGuard: PathGuard,
                     progress: (@Sendable (Int) -> Void)? = nil) async -> [DuplicateGroup] {
        // 1. Every regular file big enough, one name per (device, inode), grouped by length.
        var bySize: [Int64: [String]] = [:]
        var seen = Set<FileIdentity>()
        var count = 0
        for folder in folders {
            FileWalk.regularFiles(under: folder, home: home, pathGuard: pathGuard, minimumBytes: minimumBytes) { path, info in
                guard seen.insert(FileIdentity(device: info.st_dev, inode: info.st_ino)).inserted else { return }
                bySize[Int64(info.st_size), default: []].append(path)
                count += 1
                if count % 500 == 0 { progress?(count) }
            }
            await Task.yield()
        }

        // 2. Same length → same first and last 64 KB → same SHA-256 → same bytes, read in full.
        var groups: [DuplicateGroup] = []
        for (length, paths) in bySize where paths.count > 1 {
            if Task.isCancelled { return [] }
            for sameEdges in Dictionary(grouping: paths, by: { FileHasher.edges(of: $0) }).compactMap({ $0.key == nil ? nil : $0.value })
            where sameEdges.count > 1 {
                for (hash, sameHash) in Dictionary(grouping: sameEdges, by: { FileHasher.sha256(of: $0) })
                where hash != nil && sameHash.count > 1 {
                    let confirmed = [sameHash[0]] + sameHash.dropFirst().filter { FileHasher.sameBytes(sameHash[0], $0) }
                    let files = confirmed.compactMap(duplicateFile(pathGuard: pathGuard))
                    if files.count > 1 { groups.append(DuplicateGroup(id: hash!, byteLength: length, files: files)) }
                }
            }
            await Task.yield()
        }
        return groups.sorted { $0.byteLength * Int64($0.files.count - 1) > $1.byteLength * Int64($1.files.count - 1) }
    }

    /// Makes the candidate through the one door, then reads how much of the file is its own.
    private func duplicateFile(pathGuard: PathGuard) -> (String) -> DuplicateFile? {
        { path in
            guard let candidate = try? CleanupCandidate.make(path: path, ruleID: "duplicate", guard: pathGuard),
                  let clone = CloneInfo.of(path: path) else { return nil }
            var info = stat()
            guard lstat(path, &info) == 0 else { return nil }
            return DuplicateFile(candidate: candidate, allocatedBytes: Int64(info.st_blocks) * 512,
                                 privateBytes: clone.privateBytes, cloneID: clone.cloneID, cloneRefCount: clone.cloneRefCount,
                                 modified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)))
        }
    }
}

private struct FileIdentity: Hashable {
    let device: dev_t
    let inode: ino_t
}
