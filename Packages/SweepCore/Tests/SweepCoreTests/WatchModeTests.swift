import Foundation
import Synchronization
import Testing
@testable import SweepCore

@Suite struct WatchModeTests {
    @Test func classifiesNewNames() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sweep-watch-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: URL(fileURLWithPath: folder + "/tool"))
        try Data("hello".utf8).write(to: URL(fileURLWithPath: folder + "/notes.txt"))
        #expect(WatchMode.classify(path: folder + "/tool", in: .downloads)?.kind == .runnableDownload)
        #expect(WatchMode.classify(path: folder + "/notes.txt", in: .downloads) == nil)
        #expect(WatchMode.classify(path: folder + "/Setup.dmg", in: .downloads)?.kind == .runnableDownload)
        #expect(WatchMode.classify(path: folder + "/Setup.dmg.crdownload", in: .downloads) == nil)
        #expect(WatchMode.classify(path: folder + "/com.x.agent.plist", in: .launchItems)?.kind == .launchItem)
        #expect(WatchMode.classify(path: folder + "/.DS_Store", in: .launchItems) == nil)
    }

    @Test func reportsANewLaunchAgentAndARunnableDownload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sweep-watch-\(UUID().uuidString)").path
        let agents = root + "/LaunchAgents", downloads = root + "/Downloads"
        for folder in [agents, downloads] { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try Data("old".utf8).write(to: URL(fileURLWithPath: downloads + "/already-here.sh"))

        let seen = Mutex<[WatchMode.Arrival]>([])
        let watch = WatchMode(folders: [(agents, .launchItems), (downloads, .downloads)]) { arrival in
            seen.withLock { $0.append(arrival) }
        }
        watch.start()
        defer { watch.stop() }
        try Data("<plist/>".utf8).write(to: URL(fileURLWithPath: agents + "/com.example.new.plist"))
        try Data("#!/bin/sh\n".utf8).write(to: URL(fileURLWithPath: downloads + "/installer"))
        try Data("text".utf8).write(to: URL(fileURLWithPath: downloads + "/readme.txt"))

        let deadline = ContinuousClock.now + .seconds(5)
        while seen.withLock({ $0.count }) < 2, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(300))   // anything extra would arrive by now
        let arrivals = Set(seen.withLock { $0 })
        #expect(arrivals == [.init(path: agents + "/com.example.new.plist", kind: .launchItem),
                             .init(path: downloads + "/installer", kind: .runnableDownload)])
    }
}
