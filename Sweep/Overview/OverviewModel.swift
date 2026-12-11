import AppKit
import Foundation
import Observation
import SweepCore

/// The Overview's live readings. The quick checks run each time the page opens; memory and CPU
/// are sampled every 10 seconds (the busiest process every 30) while the page is showing and Sweep isn't hidden. Everything here only reads.
@Observable @MainActor
final class OverviewModel {
    /// The readings that take about a second, gathered in one go.
    struct Quick: Sendable {
        let security: SecurityStatus
        let battery: BatteryHealth?
        let launchItems: Int
        /// Nil when the Trash couldn't be read.
        let trash: ScanNode?
        let lastCleanup: LastCleanup?
        let container: APFSContainer?
        let purgeable: Int64
    }

    private(set) var quick: Quick?
    /// Memory in use, in percent, oldest first: the last four minutes of samples.
    private(set) var memoryUsed: [Int] = []
    private(set) var pressure: SystemLoad.Pressure?
    private(set) var topProcess: TopProcess?

    private var sampler: Task<Void, Never>?
    /// How many visible pages want samples. Overview and Smart Care both do, and one may appear before the other disappears.
    private var watchers = 0
    private var refreshing = false
    static let samplesKept = 24

    func refreshQuick() async {
        guard !refreshing else { return }
        refreshing = true
        quick = await Self.readQuick(home: FileManager.default.homeDirectoryForCurrentUser)
        refreshing = false
    }

    func startSampling() {
        watchers += 1
        guard sampler == nil else { return }
        sampler = Task {
            var tick = 0
            while !Task.isCancelled {
                // Nothing to draw while every window is hidden (or the screen is locked), so no work then, except the
                // first sample: without it the memory tile would keep its loading pulse, which redraws forever.
                let visible = NSApp.occlusionState.contains(.visible)
                if visible || memoryUsed.isEmpty {
                    // The busiest process costs a `ps` launch, so it is read every third sample (30 seconds).
                    let withTop = visible && tick % 3 == 0
                    let (free, pressure, top) = await Self.sampleLoad(withTop: withTop)
                    if let free { memoryUsed = (memoryUsed + [100 - free]).suffix(Self.samplesKept) }
                    self.pressure = pressure
                    if withTop { topProcess = top }
                    tick += 1
                }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    func stopSampling() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        sampler?.cancel()
        sampler = nil
    }

    @concurrent private static func readQuick(home: URL) async -> Quick {
        // The removal journal's folder (README, Safety model). Reading it never creates it.
        let history = home.appending(path: "Library/Application Support/Sweep/History")
        return Quick(security: SecurityStatus.current(),
                     battery: BatteryHealth.current(),
                     launchItems: LaunchItems.count(in: LaunchItems.standardFolders(home: home)),
                     trash: try? await FolderScanner().scan(home.appending(path: ".Trash"), progress: nil),
                     lastCleanup: LastCleanup.read(historyDirectory: history),
                     container: try? APFSContainer.boot(),
                     purgeable: DiskReport.purgeableBytes())
    }

    @concurrent private static func sampleLoad(withTop: Bool) async -> (Int?, SystemLoad.Pressure?, TopProcess?) {
        (SystemLoad.memoryFreePercent(), SystemLoad.pressure(), withTop ? TopProcess.current() : nil)
    }
}
