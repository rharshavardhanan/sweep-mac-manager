import Foundation
import Synchronization
import Testing
@testable import SweepCore

@Suite("Scanner: parallel, progress, cancel")
struct ScannerConcurrencyTests {
    /// A scratch tree of `folders` folders holding `files` small files each.
    func makeTree(folders: Int, files: Int) throws -> String {
        let root = try scratch()
        for f in 0..<folders {
            for n in 0..<files { try makeFile("\(root)/folder-\(f)/file-\(n)", String(repeating: "x", count: 1 + n * 97)) }
        }
        return root
    }

    /// The whole tree as text, to compare two scans.
    func signature(_ node: ScanNode) -> String {
        "\(node.name):\(node.kind):\(node.allocatedBytes)[" + node.children.map(signature).joined(separator: ",") + "]"
    }

    @Test func progressCountsOnlyGrow() async throws {
        let root = try makeTree(folders: 20, files: 50)
        let reports = Mutex<[ScanProgress]>([])
        let tree = try await FolderScanner().scan(URL(fileURLWithPath: root)) { report in
            reports.withLock { $0.append(report) }
        }
        let seen = reports.withLock { $0 }
        #expect(!seen.isEmpty)
        #expect(seen.map(\.items) == seen.map(\.items).sorted())
        #expect(seen.map(\.bytes) == seen.map(\.bytes).sorted())
        #expect((seen.last?.bytes ?? 0) <= tree.allocatedBytes)
    }

    @Test(.timeLimit(.minutes(1))) func cancellationStopsPromptly() async throws {
        let root = try makeTree(folders: 40, files: 50)
        // The first progress report holds the scan until the test has cancelled it,
        // so the cancel always lands while most of the work is still ahead.
        let reached = AsyncStream<Void>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        let isFirst = Mutex(true)
        let scan = Task {
            try await FolderScanner().scan(URL(fileURLWithPath: root)) { _ in
                if isFirst.withLock({ first in defer { first = false }; return first }) {
                    reached.continuation.yield()
                    gate.wait()
                }
            }
        }
        for await _ in reached.stream { break }
        scan.cancel()
        let clock = ContinuousClock()
        let start = clock.now
        gate.signal()
        await #expect(throws: CancellationError.self) { try await scan.value }
        #expect(clock.now - start < .seconds(1))
    }

    @Test func parallelScanIsDeterministic() async throws {
        let root = try makeTree(folders: 30, files: 20)
        let first = try await FolderScanner().scan(URL(fileURLWithPath: root), progress: nil)
        let second = try await FolderScanner().scan(URL(fileURLWithPath: root), progress: nil)
        #expect(signature(first) == signature(second))
        #expect(first.allocatedBytes / 1024 == (try duKiB(root)))
    }
}
