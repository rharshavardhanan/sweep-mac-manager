/// One tile in Space Lens: a folder, a file, an app package, or a group of
/// small files. Immutable once built, so it can be shared across threads.
public final class ScanNode: Sendable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case folder
        case file
        /// An app, Photos library, Xcode project and so on: sized, but shown whole.
        case package
        case symlink
        /// Files too small to draw one by one, merged into one tile.
        case smallerFiles(Int)
        /// A folder whose contents live only in iCloud or another cloud provider.
        case cloudFolder
        /// A folder Sweep isn't allowed to read.
        case unreadable
        /// A folder on another disk, which a scan never enters.
        case otherVolume
    }

    public let name: String
    public let kind: Kind
    /// Disk space used, including everything inside.
    public let allocatedBytes: Int64
    /// How many items are inside (0 for a single file).
    public let itemCount: Int
    /// How many items inside are only in the cloud, not on this Mac.
    public let cloudOnlyCount: Int
    public let category: FileCategory
    /// Largest first.
    public let children: [ScanNode]

    public var id: ObjectIdentifier { ObjectIdentifier(self) }

    init(name: String, kind: Kind, allocatedBytes: Int64, itemCount: Int = 0, cloudOnlyCount: Int = 0,
         category: FileCategory = .other, children: [ScanNode] = []) {
        self.name = name
        self.kind = kind
        self.allocatedBytes = allocatedBytes
        self.itemCount = itemCount
        self.cloudOnlyCount = cloudOnlyCount
        self.category = category
        self.children = children
    }
}

/// A live report from a running scan.
public struct ScanProgress: Sendable, Equatable {
    public let items: Int
    public let bytes: Int64
    public let currentFolder: String
}
