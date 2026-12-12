import AppKit
import SweepCore

/// Everything the Cleanup page, the review sheet and History share: where
/// Sweep is cleaning, what the last scan found, and what is ticked.
///
/// On the real Mac it only ever previews (Phase 4). In Debug builds,
/// `-SweepFixtureHome YES` points it at a fresh test fixture instead, the one
/// place a real run is allowed.
@Observable @MainActor
final class CleanupModel: ReviewRunner {
    enum Place {
        case realMac
        #if DEBUG
        case fixture(Fixture)
        #endif
    }

    let place: Place
    private(set) var result: CleanupScanResult?
    private(set) var isScanning = false
    /// While items are measured: how many are done, of how many, and which one is being measured.
    private(set) var progress: (done: Int, total: Int, current: String)?
    /// True while the tool rules (uv, Docker…) are still being measured, after the list is ready.
    private(set) var isMeasuringTools = false
    private(set) var scannedAt: Date?
    private(set) var problem: String?
    /// The ticked items.
    var selection: Set<UUID> = []

    init() {
        #if DEBUG
        // `-SweepFixtureHome YES` makes a fresh fixture (`volume`: on its own disk image); `<fixture folder>` reopens one,
        // so a later launch can restore what an earlier one moved.
        let flag = UserDefaults.standard.string(forKey: "SweepFixtureHome") ?? ""
        var fixture: Fixture?
        if flag.hasPrefix("/") {
            fixture = try? FixtureFactory.open(root: flag)
        } else if flag == "volume" {
            // A fixture on its own disk image: real runs and restores there never reach the real Trash.
            fixture = try? FixtureFactory.make(onDiskImage: true)
        } else if UserDefaults.standard.bool(forKey: "SweepFixtureHome") {
            fixture = try? FixtureFactory.make()
        }
        if let fixture {
            place = .fixture(fixture)
            return
        }
        #endif
        place = .realMac
    }

    // MARK: Where

    /// The fixture's folder, or nil on the real Mac.
    var fixtureRoot: String? {
        switch place {
        case .realMac: nil
        #if DEBUG
        case .fixture(let fixture): fixture.root.path
        #endif
        }
    }

    #if DEBUG
    var fixture: Fixture? {
        if case .fixture(let fixture) = place { fixture } else { nil }
    }
    #endif

    var home: String {
        switch place {
        case .realMac: NSHomeDirectory()
        #if DEBUG
        case .fixture(let fixture): fixture.home
        #endif
        }
    }

    /// Where the journal lives. On the real Mac it is created only by a real run (Dry run off, Release build).
    private var journalDirectory: URL {
        switch place {
        case .realMac: URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Sweep/History", isDirectory: true)
        #if DEBUG
        case .fixture(let fixture): fixture.journalDirectory
        #endif
        }
    }

    private var temporary: String {
        switch place {
        case .realMac: NSTemporaryDirectory()
        #if DEBUG
        case .fixture(let fixture): fixture.temporary
        #endif
        }
    }

    /// Where apps are listed from: both Applications folders, or the fixture's.
    var applicationFolders: [String] {
        fixtureRoot == nil ? ["/Applications", home + "/Applications"] : [home + "/Applications"]
    }

    /// The Library shared by every account (LaunchDaemons, helper tools), or the fixture's stand-in.
    var systemLibrary: String { fixtureRoot == nil ? "/Library" : home + "/System Library" }

    /// Plug-in switch records. While toggles are dry runs on the real Mac, their record goes to a temporary folder,
    /// so a preview never creates Sweep's Application Support folder.
    var pluginJournal: URL {
        switch place {
        case .realMac: SweepSettings.realRuns ? journalDirectory.appendingPathComponent("plugins.jsonl")
                                              : URL(fileURLWithPath: NSTemporaryDirectory() + "SweepDryRun/plugins.jsonl")
        #if DEBUG
        case .fixture(let fixture): fixture.journalDirectory.appendingPathComponent("plugins.jsonl")
        #endif
        }
    }

    /// Running apps right now: their bundle IDs (for owners) and their .app folders (for PathGuard).
    func runningApps() -> (ids: Set<String>, bundles: [String]) {
        let apps = NSWorkspace.shared.runningApplications
        return (Set(apps.compactMap(\.bundleIdentifier)), apps.compactMap { $0.bundleURL?.path })
    }

    func pathGuard(runningBundles: [String]) throws -> PathGuard {
        switch place {
        case .realMac:
            try PathGuard(home: home, sweepBundle: Bundle.main.bundlePath, runningAppBundles: { runningBundles },
                          excluded: SweepSettings.excluded)
        #if DEBUG
        case .fixture(let fixture):
            try fixture.pathGuard(runningApps: runningBundles)
        #endif
        }
    }

    // MARK: Scan

    /// Looks in every rule's places again. Ticks what is safe and not in use.
    /// The list is ready as soon as its items are measured; the tool sizes
    /// (measured at the same time, and slower) fill in after.
    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false; progress = nil }
        do {
            let running = runningApps()
            let scanner = CleanupScanner(rules: try CleanupRules.load(), home: home, temporary: temporary,
                                         pathGuard: try pathGuard(runningBundles: running.bundles),
                                         runningApps: { running.ids })
            isMeasuringTools = true
            defer { isMeasuringTools = false }
            async let tools = Self.measureTools(scanner)
            let items = try await Self.findItems(scanner) { [weak self] done, total, current in
                Task { @MainActor in
                    guard let self, self.isScanning, done >= (self.progress?.done ?? 0) else { return }
                    self.progress = (done, total, current)
                }
            }
            result = CleanupScanResult(items: items, tools: result?.tools ?? [])
            selection = Set(items.filter(\.isPreselected).map(\.id))
            scannedAt = .now
            problem = nil
            result = CleanupScanResult(items: items, tools: try await tools)
        } catch is CancellationError {
            return
        } catch {
            problem = error.localizedDescription
        }
    }

    func scanIfNeeded() async {
        if result == nil { await scan() }
    }

    @concurrent private static func findItems(_ scanner: CleanupScanner,
                                              progress: @escaping CleanupScanner.Progress) async throws -> [CleanupItem] {
        try await scanner.findItems(progress: progress)
    }

    @concurrent private static func measureTools(_ scanner: CleanupScanner) async throws -> [ToolFinding] {
        try await scanner.measureTools()
    }

    // MARK: Selection

    var selectedItems: [CleanupItem] { result?.items.filter { selection.contains($0.id) } ?? [] }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.bytes } }

    /// Items that can be ticked: not while their app is open, and never when something inside is protected.
    func canSelect(_ item: CleanupItem) -> Bool { !item.ownerIsRunning && item.protectedInside == nil }

    func isSelected(_ item: CleanupItem) -> Bool { selection.contains(item.id) }

    func setSelected(_ item: CleanupItem, _ on: Bool) {
        guard canSelect(item) else { return }
        if on { selection.insert(item.id) } else { selection.remove(item.id) }
    }

    /// Never Clean This: the item joins Settings' excluded folders, which PathGuard refuses at every scan and every
    /// removal, and it leaves this list now. Settings › Safety takes it off again.
    func exclude(_ item: CleanupItem) {
        let paths = Array(Set(SweepSettings.excluded + [item.path])).sorted()
        UserDefaults.standard.set(paths, forKey: SweepSettings.excludedKey)
        selection.remove(item.id)
        if let result {
            self.result = CleanupScanResult(items: result.items.filter { $0.id != item.id }, tools: result.tools)
        }
    }

    // MARK: Run

    /// The items the last run was given, and what happened to each.
    private(set) var lastRun: (items: [CleanupItem], outcomes: [UUID: RemovalEngine.Outcome])?
    private(set) var isRunning = false

    /// Whether a run may really move files: never while Dry run is on; on the real Mac only in a Release build.
    var canMoveForReal: Bool {
        guard !SweepSettings.dryRun else { return false }
        return fixtureRoot != nil || SweepSettings.realRuns
    }

    /// Sends the ticked items through `RemovalEngine`, the one door that can move files.
    /// It checks each item again (PathGuard, identity, owner app) just before acting.
    func run(dryRun: Bool) async {
        let items = selectedItems
        guard !items.isEmpty, !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        do {
            let outcomes = try await engine(dryRun: dryRun).remove(items.map(\.candidate))
            lastRun = (items, outcomes)
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Clears the last run. If anything moved, the list is out of date, so it scans again.
    func finishRun() async {
        let moved = lastRun?.outcomes.values.contains { if case .movedToTrash = $0 { true } else { false } } ?? false
        lastRun = nil
        if moved { await scan() }
    }

    // MARK: History

    /// Every item Sweep acted on here, newest first, each in its latest state.
    private(set) var history: [JournalEntry] = []

    /// Reads the journal without creating it.
    func loadHistory() {
        let latest = (try? Journal.existing(directory: journalDirectory)?.latest()) ?? nil
        history = latest?.values.sorted { $0.timestamp > $1.timestamp } ?? []
    }

    /// Puts items back through RemovalEngine, which first checks each is still the very file it moved.
    /// Returns, for each item that couldn't come back, why.
    func restore(_ ids: [UUID]) async -> [UUID: String] {
        var problems: [UUID: String] = [:]
        do {
            let engine = try engine(dryRun: false)
            for id in ids {
                do { try await engine.restore(entryID: id) } catch { problems[id] = Self.text(for: error) }
            }
        } catch {
            for id in ids { problems[id] = error.localizedDescription }
        }
        loadHistory()
        // What came back is junk again: the Cleanup list should show it.
        if problems.count < ids.count, result != nil { Task { await scan() } }
        return problems
    }

    private static func text(for error: any Error) -> String {
        switch error as? RemovalEngine.RestoreError {
        case .notFound?: "Sweep has no record of this item."
        case .notRestorable?: "It isn't in the Trash."
        case .outsideScope?: "Not while Dry run is on. \(SweepSettings.previewNote)"
        case .originalOccupied?: "Something else is now where it used to be."
        case .trashItemChanged?: "It's no longer in the Trash as Sweep left it. It may have been emptied or moved."
        case .originalChanged?: "The file in its place has changed since Sweep made it a clone, so it was left as it is."
        case .failed(let message)?: "Couldn't put it back: \(message)"
        case nil: error.localizedDescription
        }
    }

    func engine(dryRun: Bool) throws -> RemovalEngine {
        let running = runningApps()
        let ids = running.ids
        let isAppRunning: @Sendable (String) -> Bool = { CacheOwner.isRunning($0, among: ids) }
        switch place {
        case .realMac:
            #if !DEBUG
            // The real-data gate: only a Release build, and only once the user has turned Dry run off.
            if SweepSettings.realRuns {
                return RemovalEngine(scope: .realDisk, mode: mode(dryRun: dryRun),
                                     pathGuard: try pathGuard(runningBundles: running.bundles),
                                     journal: try Journal(directory: journalDirectory), isAppRunning: isAppRunning)
            }
            #endif
            // The preview engine has no scope that allows moving and no journal: it can only say what would happen.
            return .preview(pathGuard: try pathGuard(runningBundles: running.bundles), isAppRunning: isAppRunning)
        #if DEBUG
        case .fixture(let fixture):
            return RemovalEngine(scope: .fixture(root: fixture.root), mode: mode(dryRun: dryRun),
                                 pathGuard: try fixture.pathGuard(runningApps: running.bundles),
                                 journal: try Journal(directory: fixture.journalDirectory), isAppRunning: isAppRunning)
        #endif
        }
    }

    /// Dry run (asked for, or on in Settings), else Trash, else, if the user chose it in Settings, permanent.
    private func mode(dryRun: Bool) -> RemovalEngine.Mode {
        if dryRun || SweepSettings.dryRun { return .dryRun }
        return SweepSettings.permanent ? .deletePermanently : .moveToTrash
    }

    /// Deletes for good items Sweep moved to the Trash or a holding folder, after checking each is still the very
    /// file it moved. Returns, for each item that couldn't be deleted, why.
    func deletePermanently(_ ids: [UUID]) async -> [UUID: String] {
        var problems: [UUID: String] = [:]
        do {
            let engine = try engine(dryRun: false)
            for id in ids {
                do { try await engine.deletePermanently(entryID: id) } catch { problems[id] = Self.text(for: error) }
            }
        } catch {
            for id in ids { problems[id] = error.localizedDescription }
        }
        loadHistory()
        return problems
    }
}
