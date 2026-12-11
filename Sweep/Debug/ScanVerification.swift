#if DEBUG
import AppKit
import Synchronization
import SweepCore

/// Debug builds only. Launch hooks that prove Phase 2's numbers on the real Mac; `scripts/verify-scan.sh` runs both.
///
/// - `-SweepVerifyScan <out.json>` scans the home folder and runs `/usr/bin/du` from inside Sweep, so both sides read
///   with Sweep's Full Disk Access, then writes both totals, folder by folder.
/// - Adding `-SweepCancelScanAfter <seconds>` instead starts the full Space Lens scan, cancels it after that long,
///   and writes how long the scan took to stop.
///
/// Both only read. Sweep quits when the JSON is written.
enum ScanVerification {
    /// `du` would make macOS download iCloud content, so these folders are left out on both sides.
    static let cloudFolders = ["Mobile Documents", "CloudStorage"]

    @MainActor
    static func runIfRequested() async {
        guard let path = UserDefaults.standard.string(forKey: "SweepVerifyScan") else { return }
        let cancelAfter = UserDefaults.standard.double(forKey: "SweepCancelScanAfter")
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let json = cancelAfter > 0
                ? try encoder.encode(await cancelTiming(after: cancelAfter))
                : try encoder.encode(try await compareWithDu())
            try json.write(to: URL(filePath: path))
        } catch {
            FileHandle.standardError.write(Data("SweepVerifyScan failed: \(error)\n".utf8))
        }
        NSApp.terminate(nil)
    }

    struct Comparison: Encodable {
        struct Row: Encodable {
            let name: String
            let sweepBytes: Int64
            let duBytes: Int64
        }
        let fullDiskAccess: Bool
        let sweepBytes: Int64
        let duBytes: Int64
        /// (Sweep − du) ÷ du. Phase 2 passes when this is within ±0.01.
        let difference: Double
        let sweepSeconds: Double
        let duSeconds: Double
        let rows: [Row]
        /// Top-level folders holding iCloud placeholders, which `du` must not open.
        let skipped: [String]
    }

    @concurrent
    private static func compareWithDu() async throws -> Comparison {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let clock = ContinuousClock()
        let scanStart = clock.now
        let tree = try await FolderScanner().scan(home, progress: nil)
        let sweepSeconds = seconds(clock.now - scanStart)

        let excluded = cloudFolders.compactMap { tree.descendant(at: "Library/" + $0) }
        let excludedIDs = Set(excluded.map(\.id))
        /// Whether `node` holds a folder that lives only in iCloud, outside the folders left out anyway.
        func holdsCloudFolder(_ node: ScanNode) -> Bool {
            !excludedIDs.contains(node.id) && (node.kind == .cloudFolder || node.children.contains(where: holdsCloudFolder))
        }
        let skipped = tree.children.filter(holdsCloudFolder).map(\.name)
        let names = try FileManager.default.contentsOfDirectory(atPath: home.path).filter { !skipped.contains($0) }

        let duStart = clock.now
        let du = duKiB(names.map { home.appending(component: $0).path })
        let duSeconds = seconds(clock.now - duStart)

        // Sweep's named tiles compare one to one. Small files share one tile, so they compare as a group.
        let named = Dictionary(tree.children.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let smallFiles = tree.children.first { if case .smallerFiles = $0.kind { true } else { false } }
        var rows: [Comparison.Row] = []
        var smallFilesDu: Int64 = 0
        for (path, kib) in du {
            let name = (path as NSString).lastPathComponent
            guard let node = named[name] else { smallFilesDu += kib * 1024; continue }
            let left = name == "Library" ? excluded.reduce(0) { $0 + $1.allocatedBytes } : 0
            rows.append(.init(name: name, sweepBytes: node.allocatedBytes - left, duBytes: kib * 1024))
        }
        rows.append(.init(name: "(small files at the top)", sweepBytes: smallFiles?.allocatedBytes ?? 0, duBytes: smallFilesDu))
        rows.sort { $0.duBytes > $1.duBytes }

        let sweepTotal = rows.reduce(0) { $0 + $1.sweepBytes }, duTotal = rows.reduce(0) { $0 + $1.duBytes }
        return Comparison(fullDiskAccess: FullDiskAccess.status() == .granted, sweepBytes: sweepTotal, duBytes: duTotal,
                          difference: duTotal > 0 ? Double(sweepTotal - duTotal) / Double(duTotal) : 0,
                          sweepSeconds: sweepSeconds, duSeconds: duSeconds, rows: rows, skipped: skipped)
    }

    /// `du -skx` on each path, in one run so a hard link shared between folders counts once, as in Sweep.
    /// Absolute executable path and an argument array: no shell (rule 2.6).
    private static func duKiB(_ paths: [String]) -> [(path: String, kib: Int64)] {
        let du = Process()
        du.executableURL = URL(filePath: "/usr/bin/du")
        du.arguments = ["-skx"] + cloudFolders.flatMap { ["-I", $0] } + paths
        let output = Pipe()
        du.standardOutput = output
        du.standardError = FileHandle.nullDevice
        guard (try? du.run()) != nil else { return [] }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        du.waitUntilExit()   // du exits 1 if it met an unreadable file; its totals are still complete for the rest
        return text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, let kib = Int64(parts[0]) else { return nil }
            return (String(parts[1]), kib)
        }
    }

    struct CancelTiming: Encodable {
        let cancelledAfterSeconds: Double
        /// From `cancel()` until the scan had really stopped. Phase 2 passes under 1 s.
        let stopSeconds: Double
        let stoppedWith: String
        let itemsCountedBeforeCancel: Int
    }

    @concurrent
    private static func cancelTiming(after delay: Double) async -> CancelTiming {
        let items = Mutex(0)
        let scan = Task {
            try await DiskReport.make(home: FileManager.default.homeDirectoryForCurrentUser) { progress in
                items.withLock { $0 = progress.items }
            }
        }
        try? await Task.sleep(for: .seconds(delay))
        let clock = ContinuousClock()
        let start = clock.now
        scan.cancel()
        let result = await scan.result
        let stop = seconds(clock.now - start)
        let stoppedWith = switch result {
        case .success: "finished before the cancel"
        case .failure(let error) where error is CancellationError: "CancellationError"
        case .failure(let error): "error: \(error)"
        }
        return CancelTiming(cancelledAfterSeconds: delay, stopSeconds: stop, stoppedWith: stoppedWith,
                            itemsCountedBeforeCancel: items.withLock { $0 })
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}
#endif
