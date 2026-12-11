import Darwin
import Foundation
import Synchronization

/// Measures how much disk space a folder uses, building a tree for Space Lens.
/// It only reads: it never opens a file's contents, never follows a symbolic
/// link, never steps onto another disk and never makes the cloud download.
public struct FolderScanner: Sendable {
    public enum Detail: Sendable {
        /// Folders plus their largest files as tiles.
        case full
        /// Folders only. Files are summed into one tile per folder.
        case foldersOnly
    }

    /// The most files one folder shows as separate tiles; the rest merge.
    public static let fileTileLimit = 100
    /// How many top-level sub-folders are measured at the same time: up to 8,
    /// leaving two processor cores free for the rest of the app.
    static let parallelism = min(8, max(2, ProcessInfo.processInfo.activeProcessorCount - 2))

    public let detail: Detail

    public init(detail: Detail = .full) { self.detail = detail }

    /// Measures `root`. `progress` is called at most about ten times a second.
    /// Cancelling the calling task stops the scan and throws `CancellationError`.
    public func scan(_ root: URL, progress: (@Sendable (ScanProgress) -> Void)?) async throws -> ScanNode {
        DatalessPolicy.forbidDownloads()
        var info = stat()
        guard lstat(root.path, &info) == 0 else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: root.path])
        }
        let walk = Walk(tileLimit: detail == .full ? Self.fileTileLimit : 0, device: info.st_dev, progress: progress)
        return try await walk.root(at: root, parallelism: Self.parallelism)
    }
}

extension FolderScanner {
    /// No `ubiquitous…` key: asking it sends every file through File Provider, which took about 70 % of a full-home
    /// scan (Phase 9 profile). Cloud-only items are found from the kernel's dataless flag instead (`isCloudOnly`).
    static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
                                            .totalFileAllocatedSizeKey, .linkCountKey, .fileIdentifierKey]

    /// In the cloud, not on this Mac: macOS marks such an item dataless (`SF_DATALESS`), which is what iCloud's
    /// "not downloaded" status is read from. A dataless file uses no disk blocks, so only folders and empty-on-disk
    /// files need the one `lstat`; it never opens the item, so nothing downloads.
    static func isCloudOnly(_ url: URL, _ values: URLResourceValues?) -> Bool {
        guard values?.isSymbolicLink != true, values?.isDirectory == true || (values?.totalFileAllocatedSize ?? 0) == 0 else {
            return false
        }
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }
}

/// One scan's shared state: the volume it stays on, the hard-linked files it
/// has already counted, and the running totals for progress reports.
private final class Walk: Sendable {

    /// A listed folder, before its sub-folders are measured.
    struct Contents {
        let name: String
        let ownBytes: Int64
        let entryCount: Int
        let files: [ScanNode]
        let subfolders: [(url: URL, isPackage: Bool)]
        let cloudOnly: Int
        /// What everything inside inherits: this folder's or an ancestor's category.
        let inherited: FileCategory?
    }

    enum Listing {
        /// Finished already: unreadable, on another disk, or a cloud placeholder.
        case tile(ScanNode)
        case contents(Contents)
    }

    struct Tally {
        var items = 0
        var bytes: Int64 = 0
        var lastReport: ContinuousClock.Instant?
    }

    let tileLimit: Int
    let device: dev_t
    let progress: (@Sendable (ScanProgress) -> Void)?
    private let countedLinks = Mutex<Set<UInt64>>([])
    private let tally = Mutex(Tally())

    init(tileLimit: Int, device: dev_t, progress: (@Sendable (ScanProgress) -> Void)?) {
        self.tileLimit = tileLimit
        self.device = device
        self.progress = progress
    }

    /// The top folder: its sub-folders are measured side by side, a few at a time.
    func root(at url: URL, parallelism: Int) async throws -> ScanNode {
        try Task.checkCancellation()
        let contents: Contents
        switch list(url, isPackage: false, inherited: nil) {
        case .tile(let node): return node
        case .contents(let listed): contents = listed
        }
        let folders = try await withThrowingTaskGroup(of: ScanNode.self) { group in
            var waiting = contents.subfolders[...]
            var done: [ScanNode] = []
            for _ in 0..<parallelism {
                guard let next = waiting.popFirst() else { break }
                group.addTask {
                    try self.folder(at: next.url, keepTiles: !next.isPackage, isPackage: next.isPackage, inherited: contents.inherited)
                }
            }
            while let node = try await group.next() {
                done.append(node)
                if let next = waiting.popFirst() {
                    group.addTask {
                        try self.folder(at: next.url, keepTiles: !next.isPackage, isPackage: next.isPackage, inherited: contents.inherited)
                    }
                }
            }
            return done
        }
        return assemble(contents, folders: folders, keepTiles: true, isPackage: false)
    }

    /// Any folder below the top, measured one after another on this thread.
    /// `keepTiles` is false inside a package, where only the total matters.
    func folder(at url: URL, keepTiles: Bool, isPackage: Bool, inherited: FileCategory?) throws -> ScanNode {
        try Task.checkCancellation()
        switch list(url, isPackage: isPackage, inherited: inherited) {
        case .tile(let node):
            return node
        case .contents(let contents):
            let folders = try contents.subfolders.map {
                try folder(at: $0.url, keepTiles: keepTiles && !$0.isPackage, isPackage: $0.isPackage,
                           inherited: contents.inherited)
            }
            return assemble(contents, folders: folders, keepTiles: keepTiles, isPackage: isPackage)
        }
    }

    /// Lists one folder and sizes its files, without going deeper.
    private func list(_ url: URL, isPackage: Bool, inherited: FileCategory?) -> Listing {
        let name = url.lastPathComponent
        let passedDown = (isPackage ? FileCategory.forPackage(named: name) : FileCategory.forFolder(named: name)) ?? inherited
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return .tile(ScanNode(name: name, kind: .unreadable, allocatedBytes: 0)) }
        guard info.st_dev == device else { return .tile(ScanNode(name: name, kind: .otherVolume, allocatedBytes: 0)) }
        let ownBytes = Int64(info.st_blocks) * 512

        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(FolderScanner.keys))
        } catch {
            let isCloudPlaceholder = info.st_flags & UInt32(SF_DATALESS) != 0
            return .tile(ScanNode(name: name, kind: isCloudPlaceholder ? .cloudFolder : .unreadable, allocatedBytes: ownBytes))
        }

        var files: [ScanNode] = [], subfolders: [(url: URL, isPackage: Bool)] = []
        var cloudOnly = 0
        for entry in entries {
            let values = try? entry.resourceValues(forKeys: FolderScanner.keys)
            if FolderScanner.isCloudOnly(entry, values) { cloudOnly += 1 }
            if values?.isSymbolicLink == true {
                files.append(ScanNode(name: entry.lastPathComponent, kind: .symlink, allocatedBytes: size(of: values),
                                      category: passedDown ?? .other))
            } else if values?.isDirectory == true {
                subfolders.append((entry, values?.isPackage == true))
            } else {
                let category = passedDown ?? FileCategory.forFile(named: entry.lastPathComponent)
                files.append(ScanNode(name: entry.lastPathComponent, kind: .file, allocatedBytes: size(of: values),
                                      category: category))
            }
        }
        report(items: entries.count, bytes: ownBytes + files.reduce(0) { $0 + $1.allocatedBytes }, folder: url.path)
        return .contents(Contents(name: name, ownBytes: ownBytes, entryCount: entries.count, files: files,
                                  subfolders: subfolders, cloudOnly: cloudOnly, inherited: passedDown))
    }

    /// Builds the folder's tile once all its sub-folders are measured.
    private func assemble(_ contents: Contents, folders: [ScanNode], keepTiles: Bool, isPackage: Bool) -> ScanNode {
        let total = contents.ownBytes + folders.reduce(0) { $0 + $1.allocatedBytes }
            + contents.files.reduce(0) { $0 + $1.allocatedBytes }
        let children = keepTiles ? folders + tiles(for: contents.files, category: contents.inherited) : []
        let category = contents.inherited ?? FileCategory.dominant(in: folders + contents.files)
        return ScanNode(name: contents.name, kind: isPackage ? .package : .folder, allocatedBytes: total,
                        itemCount: contents.entryCount + folders.reduce(0) { $0 + $1.itemCount },
                        cloudOnlyCount: contents.cloudOnly + folders.reduce(0) { $0 + $1.cloudOnlyCount },
                        category: category, children: children.sorted(by: Self.largestFirst))
    }

    /// The largest files as tiles, and the rest merged into one tile.
    private func tiles(for files: [ScanNode], category: FileCategory?) -> [ScanNode] {
        let sorted = files.sorted(by: Self.largestFirst)
        let rest = sorted.dropFirst(tileLimit)
        guard !rest.isEmpty else { return sorted }
        let merged = ScanNode(name: "\(rest.count) smaller files", kind: .smallerFiles(rest.count),
                              allocatedBytes: rest.reduce(0) { $0 + $1.allocatedBytes }, itemCount: rest.count,
                              category: category ?? .other)
        return Array(sorted.prefix(tileLimit)) + [merged]
    }

    /// A file's disk space, or 0 if another name for the same hard-linked
    /// file was already counted (as `du` does).
    private func size(of values: URLResourceValues?) -> Int64 {
        let bytes = Int64(values?.totalFileAllocatedSize ?? 0)
        guard (values?.linkCount ?? 1) > 1, let inode = values?.fileIdentifier else { return bytes }
        let isFirstSighting = countedLinks.withLock { $0.insert(inode).inserted }
        return isFirstSighting ? bytes : 0
    }

    /// Adds to the running totals and, at most ten times a second, reports
    /// them. Reporting inside the lock keeps the numbers in order.
    private func report(items: Int, bytes: Int64, folder: String) {
        tally.withLock { tally in
            tally.items += items
            tally.bytes += bytes
            let now = ContinuousClock.now
            if let last = tally.lastReport, now - last < .milliseconds(100) { return }
            tally.lastReport = now
            progress?(ScanProgress(items: tally.items, bytes: tally.bytes, currentFolder: folder))
        }
    }

    private static func largestFirst(_ a: ScanNode, _ b: ScanNode) -> Bool {
        a.allocatedBytes != b.allocatedBytes ? a.allocatedBytes > b.allocatedBytes : a.name < b.name
    }
}
