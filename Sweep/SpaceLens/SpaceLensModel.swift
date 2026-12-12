import Foundation
import Observation
import SweepCore

/// Space Lens's state: the running or finished scan, and which folder is open.
/// Lives as long as the window, so switching sidebar pages keeps the map.
@Observable @MainActor
final class SpaceLensModel {
    enum Phase {
        case idle
        case scanning
        case ready(DiskReport)
        case failed(String)
    }

    /// The two maps "This Mac" opens into.
    enum Tree { case home, other }

    private(set) var phase: Phase = .idle {
        didSet {
            #if DEBUG
            SelfSnapshot.busy = isScanning
            #endif
        }
    }
    private(set) var progress: ScanProgress?
    /// How much the Data volume uses: about what the scan will count, so progress can show a fraction.
    private(set) var expectedBytes: Int64?
    private(set) var finishedAt: Date?
    /// A one-line message for the idle screen, such as "Scan cancelled".
    private(set) var note: String?
    /// Whether Full Disk Access was on when the scan started. Without it more space is unexplained.
    private(set) var hadFullDiskAccess = true
    private(set) var tree: Tree = .home
    /// The folders opened so far, outermost first. Empty means the "This Mac" level.
    private(set) var trail: [ScanNode] = []

    private var task: Task<Void, Never>?
    /// When the counters last changed. They change at most 4 times a second, so each number can be read.
    private var progressShownAt = ContinuousClock.now
    /// Bumped by every scan and cancel, so a stopped scan can never overwrite a newer one.
    private var generation = 0

    let homeURL: URL

    /// `home` is the real home folder, or a Debug fixture's fake one, so pictures taken in fixture mode show no real folder names.
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        homeURL = home
    }
    private static let dataRoot = URL(fileURLWithPath: "/System/Volumes/Data")

    var report: DiskReport? { if case .ready(let report) = phase { report } else { nil } }
    var isScanning: Bool { if case .scanning = phase { true } else { false } }
    var folder: ScanNode? { trail.last }

    // MARK: Scanning

    func scan() {
        task?.cancel()
        generation += 1
        let current = generation
        phase = .scanning
        progress = nil
        expectedBytes = nil
        note = nil
        trail = []
        hadFullDiskAccess = FullDiskAccess.status() == .granted
        task = Task {
            expectedBytes = await Self.dataVolumeInUse()
            do {
                let report = try await DiskReport.make(home: homeURL) { progress in
                    Task { @MainActor in
                        guard self.generation == current, ContinuousClock.now - self.progressShownAt >= .milliseconds(250) else { return }
                        self.progress = progress
                        self.progressShownAt = .now
                    }
                }
                guard generation == current else { return }
                phase = .ready(report)
                finishedAt = .now
                #if DEBUG
                openRequestedLevel()
                #endif
            } catch {
                guard generation == current else { return }
                phase = error is CancellationError ? .idle : .failed(error.localizedDescription)
            }
        }
    }

    /// Stops the scan at once. The scan only reads, so stopping leaves nothing half-done.
    func cancel() {
        task?.cancel()
        generation += 1
        phase = .idle
        note = "Scan cancelled. Nothing was changed."
    }

    @concurrent private static func dataVolumeInUse() async -> Int64? {
        try? APFSContainer.boot().dataVolume?.bytesInUse
    }

    // MARK: Progress, in words

    /// How far the scan has got, if the Data volume's size is known. Never shows done before it is.
    var progressFraction: Double? {
        guard let expected = expectedBytes, expected > 0, let bytes = progress?.bytes else { return nil }
        return min(0.99, Double(bytes) / Double(expected))
    }

    var progressStage: String {
        guard let path = progress?.currentFolder else { return "Starting…" }
        return path.hasPrefix(homeURL.path) ? "Measuring your home folder" : "Measuring the rest of the disk"
    }

    var progressCounts: String {
        "\((progress?.items ?? 0).formatted()) items · \((progress?.bytes ?? 0).bytesText)"
    }

    /// The folder being read, with the home folder shortened to ~.
    var progressFolder: String {
        guard let path = progress?.currentFolder else { return " " }
        let home = homeURL.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    // MARK: Moving around

    func open(_ tree: Tree) {
        guard let report else { return }
        self.tree = tree
        trail = [tree == .home ? report.home : report.other]
    }

    /// Opens the last folder of `chain`, which runs from just inside the open folder down to it.
    func open(_ chain: [ScanNode]) {
        guard chain.last?.canOpen == true else { return }
        trail += chain
    }

    func goUp() {
        if !trail.isEmpty { trail.removeLast() }
    }

    /// Keeps the first `count` folders of the trail; 0 goes back to "This Mac".
    func goBack(to count: Int) {
        trail = Array(trail.prefix(count))
    }

    func title(ofTrailAt index: Int) -> String {
        index == 0 ? (tree == .home ? "Home" : "Applications and other") : trail[index].name
    }

    /// Where `chain`'s last item is on disk. Nil for tiles that stand for several files.
    func url(for chain: [ScanNode]) -> URL? {
        if let last = chain.last, case .smallerFiles = last.kind { return nil }
        let base = tree == .home ? homeURL : Self.dataRoot
        return (trail.dropFirst() + chain).reduce(base) { url, node in url.appending(component: node.name) }
    }

    // MARK: Debug

    #if DEBUG
    private var autoStarted = false

    /// Debug builds only: `-SweepSpaceLens thisMac|home|other` starts a scan when Space Lens appears and opens that
    /// level when it finishes, so verification screenshots show real data.
    func startIfRequested() {
        guard !autoStarted, UserDefaults.standard.string(forKey: "SweepSpaceLens") != nil else { return }
        autoStarted = true
        scan()
    }

    private func openRequestedLevel() {
        switch UserDefaults.standard.string(forKey: "SweepSpaceLens") {
        case "home": open(.home)
        case "other": open(.other)
        default: break
        }
    }
    #endif
}
