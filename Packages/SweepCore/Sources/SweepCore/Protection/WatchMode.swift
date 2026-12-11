import Foundation

/// Watch mode: notices new launch items and new runnable downloads while Sweep is open, so they can be scanned and
/// the user told. It can't stop anything from running: blocking needs Apple's Endpoint Security entitlement.
///
/// Each folder is watched with a kernel file event on the folder itself (new names appear as writes to it), and the
/// listing is compared with the last one. Only a folder's own contents are watched, not its subfolders, which is
/// where launch agents and finished downloads land.
public final class WatchMode: @unchecked Sendable {   // all state is touched only on `queue`
    public enum FolderKind: Sendable { case launchItems, downloads }

    public struct Arrival: Sendable, Hashable {
        public enum Kind: Sendable { case launchItem, runnableDownload }
        public let path: String
        public let kind: Kind
    }

    private let folders: [(path: String, kind: FolderKind)]
    private let onArrival: @Sendable (Arrival) -> Void
    private let queue = DispatchQueue(label: "io.github.rharshavardhanan.Sweep.watch")
    private var sources: [DispatchSourceFileSystemObject] = []
    private var known: [String: Set<String>] = [:]

    public init(folders: [(path: String, kind: FolderKind)], onArrival: @escaping @Sendable (Arrival) -> Void) {
        self.folders = folders
        self.onArrival = onArrival
    }

    /// The folders Sweep watches on this Mac (or in a fixture's home).
    public static func standardFolders(home: String, systemLibrary: String) -> [(path: String, kind: FolderKind)] {
        [(home + "/Library/LaunchAgents", .launchItems), (systemLibrary + "/LaunchAgents", .launchItems),
         (systemLibrary + "/LaunchDaemons", .launchItems), (home + "/Downloads", .downloads)]
    }

    public func start() {
        queue.sync {
            guard sources.isEmpty else { return }
            for (path, kind) in folders {
                let descriptor = open(path, O_EVTONLY)
                guard descriptor >= 0 else { continue }
                known[path] = Self.names(in: path)
                let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename],
                                                                       queue: queue)
                source.setEventHandler { [weak self] in self?.changed(path, kind) }
                source.setCancelHandler { close(descriptor) }
                source.resume()
                sources.append(source)
            }
        }
    }

    public func stop() {
        queue.sync {
            sources.forEach { $0.cancel() }
            sources = []
            known = [:]
        }
    }

    deinit { sources.forEach { $0.cancel() } }

    private func changed(_ folder: String, _ kind: FolderKind) {
        let now = Self.names(in: folder)
        let new = now.subtracting(known[folder] ?? [])
        known[folder] = now
        for name in new.sorted() {
            if let arrival = Self.classify(path: folder + "/" + name, in: kind) { onArrival(arrival) }
        }
    }

    private static func names(in folder: String) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
    }

    /// Which new names matter: any launch plist, and downloads that can run or that carry programs (disk images,
    /// installers, archives, apps). Unfinished downloads are ignored; they appear again under their final name.
    static func classify(path: String, in kind: FolderKind) -> Arrival? {
        let name = (path as NSString).lastPathComponent
        guard !name.hasPrefix(".") else { return nil }
        let ext = (name as NSString).pathExtension.lowercased()
        switch kind {
        case .launchItems:
            return ext == "plist" ? Arrival(path: path, kind: .launchItem) : nil
        case .downloads:
            if ["crdownload", "download", "part", "partial", "tmp"].contains(ext) { return nil }
            if ["dmg", "pkg", "mpkg", "zip", "app", "command", "sh", "terminal", "scpt"].contains(ext) {
                return Arrival(path: path, kind: .runnableDownload)
            }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else { return nil }
            let head = FileHandle(forReadingAtPath: path).flatMap { handle in
                defer { try? handle.close() }
                return try? handle.read(upToCount: 8)
            }
            let runnable = FileManager.default.isExecutableFile(atPath: path) || MalwareScanner.looksRunnable(head ?? Data())
            return runnable ? Arrival(path: path, kind: .runnableDownload) : nil
        }
    }
}
