import Darwin
import Foundation

/// Everything on this Mac's disk, added up honestly: macOS and its support
/// volumes, the home folder, Applications and other folders, the named parts
/// of System Data, whatever Sweep couldn't attribute, and free space.
public struct DiskReport: Sendable {
    public enum SegmentKind: String, Sendable, CaseIterable {
        case macOS, macOSSupport, home, applicationsAndOther, systemData, unexplained, free
    }

    public struct Segment: Sendable, Identifiable {
        public let kind: SegmentKind
        public let bytes: Int64
        public var id: SegmentKind { kind }
    }

    public struct MeasuredPart: Sendable, Identifiable {
        public let part: SystemDataPart
        public let bytes: Int64
        /// False when none of the part's folders exist or could be read.
        public let found: Bool
        public var id: String { part.id }
    }

    public let container: APFSContainer
    /// Space macOS can free on its own (cached iCloud files and the like), already inside "used".
    public let purgeableBytes: Int64
    /// Time Machine local snapshots, or nil if they couldn't be listed.
    public let snapshotCount: Int?
    public let home: ScanNode
    /// The Data volume's other top-level folders, sizes only.
    public let other: ScanNode
    public let parts: [MeasuredPart]
    public let unexplainedBytes: Int64
    /// How much more Sweep counted than the Data volume uses (APFS clones share space).
    public let overcountBytes: Int64
    /// The disk bar, left to right. Adds up to the volumes in use plus free space.
    public let segments: [Segment]
    /// Home and the other folders by file category, leaving out the System Data parts, so each byte
    /// counts once. Adds up to the Home and "Applications and other" segments.
    public let categoryBytes: [FileCategory: Int64]

    public func segment(_ kind: SegmentKind) -> Int64 { segments.first { $0.kind == kind }?.bytes ?? 0 }

    /// Measures this Mac: reads the volumes, scans the home folder, then the
    /// rest of the Data volume (sizes only). Read-only throughout. Always runs
    /// off the caller's actor, so a long scan never blocks the window.
    @concurrent public static func make(home homeURL: URL, progress: (@Sendable (ScanProgress) -> Void)?) async throws -> DiskReport {
        let container = try APFSContainer.boot()
        let purgeable = purgeableBytes()
        let home = try await FolderScanner().scan(homeURL, progress: progress)
        let other = try await scanOutsideHome(skipping: homeURL.lastPathComponent,
                                              progress: continuing(progress, after: home.itemCount, home.allocatedBytes))
        return assemble(container: container, purgeableBytes: purgeable, snapshotCount: localSnapshotCount(),
                        home: home, other: other, userTempPath: userTempPath())
    }

    /// Space macOS can free on its own: what it offers for important use minus what is plainly free.
    public static func purgeableBytes() -> Int64 {
        let space = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityKey,
                                                                           .volumeAvailableCapacityForImportantUsageKey])
        return max(0, (space?.volumeAvailableCapacityForImportantUsage ?? 0) - Int64(space?.volumeAvailableCapacity ?? 0))
    }

    /// Puts the measurements together. Separate from `make` so it can be tested with made-up trees.
    static func assemble(container: APFSContainer, purgeableBytes: Int64, snapshotCount: Int?, home: ScanNode,
                         other: ScanNode, userTempPath: String) -> DiskReport {
        var partsInHome: Int64 = 0, partsOutside: Int64 = 0
        var partNodes = Set<ObjectIdentifier>()
        let parts = SystemDataPart.all.map { part in
            var bytes: Int64 = 0, found = false
            for location in part.locations {
                let node: ScanNode? = switch location {
                case .home(let path): home.descendant(at: path)
                case .data(let path): other.descendant(at: path)
                case .userTemp: other.descendant(at: userTempPath)
                }
                guard let node else { continue }
                found = true
                partNodes.insert(node.id)
                bytes += node.allocatedBytes
                if case .home = location { partsInHome += node.allocatedBytes } else { partsOutside += node.allocatedBytes }
            }
            return MeasuredPart(part: part, bytes: bytes, found: found)
        }

        let measured = home.allocatedBytes + other.allocatedBytes
        let (unexplainedBytes, overcount) = unexplained(dataInUse: container.dataVolume?.bytesInUse ?? 0, measured: measured)
        let systemVolume = container.volumes.filter { $0.roles.contains("System") }.reduce(0) { $0 + $1.bytesInUse }
        let support = container.volumes.filter { !$0.roles.contains("System") && !$0.roles.contains("Data") }
            .reduce(0) { $0 + $1.bytesInUse }
        let segments = [
            Segment(kind: .macOS, bytes: systemVolume),
            Segment(kind: .macOSSupport, bytes: support),
            Segment(kind: .home, bytes: home.allocatedBytes - partsInHome),
            Segment(kind: .applicationsAndOther, bytes: other.allocatedBytes - partsOutside),
            Segment(kind: .systemData, bytes: partsInHome + partsOutside),
            Segment(kind: .unexplained, bytes: unexplainedBytes),
            Segment(kind: .free, bytes: container.free),
        ]

        // Each folder's own files (its size minus its subfolders') go to its category.
        var categoryBytes: [FileCategory: Int64] = [:]
        func add(_ node: ScanNode) {
            guard !partNodes.contains(node.id) else { return }
            categoryBytes[node.category, default: 0] += max(0, node.allocatedBytes - node.children.reduce(0) { $0 + $1.allocatedBytes })
            node.children.forEach(add)
        }
        add(home)
        add(other)
        return DiskReport(container: container, purgeableBytes: purgeableBytes, snapshotCount: snapshotCount, home: home,
                          other: other, parts: parts, unexplainedBytes: unexplainedBytes, overcountBytes: overcount,
                          segments: segments, categoryBytes: categoryBytes)
    }

    /// What's left of the Data volume after everything Sweep measured. Never
    /// negative: if Sweep counted more than the volume uses, that excess is returned separately.
    static func unexplained(dataInUse: Int64, measured: Int64) -> (bytes: Int64, overcount: Int64) {
        dataInUse >= measured ? (dataInUse - measured, 0) : (0, measured - dataInUse)
    }

    /// Sizes the Data volume's top-level folders, except the users' homes, and
    /// other users' folders except `skipping` (the home folder, scanned in full).
    /// Uses the Data volume's own paths so nothing is counted twice.
    static func scanOutsideHome(skipping homeName: String, progress: (@Sendable (ScanProgress) -> Void)?) async throws -> ScanNode {
        let dataRoot = URL(fileURLWithPath: "/System/Volumes/Data")
        let scanner = FolderScanner(detail: .foldersOnly)
        var rootInfo = stat()
        guard lstat(dataRoot.path, &rootInfo) == 0 else { throw POSIXError(.ENOENT) }

        /// Folders directly inside `folder` that are on the Data volume itself.
        func subfolders(of folder: URL) throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { entry in
                var info = stat()
                return lstat(entry.path, &info) == 0 && info.st_dev == rootInfo.st_dev && info.st_mode & S_IFMT == S_IFDIR
            }
        }

        var folders: [ScanNode] = []
        var items = 0, bytes: Int64 = 0
        /// Scans one folder, adding its progress to what earlier folders counted.
        func measure(_ folder: URL) async throws -> ScanNode {
            let node = try await scanner.scan(folder, progress: continuing(progress, after: items, bytes))
            items += node.itemCount
            bytes += node.allocatedBytes
            return node
        }
        for entry in try subfolders(of: dataRoot) {
            if entry.lastPathComponent == "Users" {
                var users: [ScanNode] = []
                for user in try subfolders(of: entry) where user.lastPathComponent != homeName {
                    users.append(try await measure(user))
                }
                folders.append(group("Users", users))
            } else {
                folders.append(try await measure(entry))
            }
        }
        return group("Applications and other", folders)
    }

    /// A folder Sweep builds from separately scanned ones. It adds them up the way the
    /// scanner does: its own entries plus everything inside them, largest first.
    static func group(_ name: String, _ folders: [ScanNode]) -> ScanNode {
        ScanNode(name: name, kind: .folder, allocatedBytes: folders.reduce(0) { $0 + $1.allocatedBytes },
                 itemCount: folders.count + folders.reduce(0) { $0 + $1.itemCount },
                 children: folders.sorted { $0.allocatedBytes > $1.allocatedBytes })
    }

    /// Wraps `progress` so a scan that starts after others reports one running
    /// total: it adds the items and bytes the earlier scans already counted.
    static func continuing(_ progress: (@Sendable (ScanProgress) -> Void)?, after items: Int,
                           _ bytes: Int64) -> (@Sendable (ScanProgress) -> Void)? {
        guard let progress else { return nil }
        return { progress(ScanProgress(items: items + $0.items, bytes: bytes + $0.bytes, currentFolder: $0.currentFolder)) }
    }

    /// This account's folder in /private/var/folders, relative to the top of the Data volume.
    /// `realpath`, not `resolvingSymlinksInPath()`: Foundation strips the leading `/private`,
    /// which gives `/var/folders/…`, a path the Data volume doesn't have.
    static func userTempPath() -> String {
        guard let resolved = realpath(FileManager.default.temporaryDirectory.path, nil) else { return "" }
        defer { free(resolved) }
        let temporary = String(cString: resolved)   // /private/var/folders/xx/yyyy/T
        return String((temporary as NSString).deletingLastPathComponent.drop { $0 == "/" })
    }

    static func localSnapshotCount() -> Int? {
        guard let output = try? ExternalCommand.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"]) else { return nil }
        return String(decoding: output, as: UTF8.self).split(separator: "\n").filter { $0.hasPrefix("com.apple.TimeMachine") }.count
    }
}

extension ScanNode {
    /// The folder at `path` ("Library/Caches") below this one, if it was kept in the tree.
    public func descendant(at path: String) -> ScanNode? {
        path.split(separator: "/").reduce(Optional(self)) { node, name in node?.children.first { $0.name == name } }
    }
}
