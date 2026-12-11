import AppKit
import SweepCore

/// Everything the Performance page shows: login items (with Disable, reversible), a live monitor, and an honest
/// maintenance list. Shares Cleanup's place and journal, so History lists Disable and restores it.
///
/// While Dry run is on (always, in Debug) every change on this Mac is a dry run: Disable goes through the preview
/// engine, and maintenance tasks show the named helper operation and its exact command.
@Observable @MainActor
final class PerformanceModel {
    enum Tab: String, CaseIterable, Identifiable {
        case loginItems, monitor, maintenance
        var id: Self { self }
        var title: String {
            switch self {
            case .loginItems: "Login Items"
            case .monitor: "Monitor"
            case .maintenance: "Maintenance"
            }
        }
    }

    let cleanup: CleanupModel
    let helper = HelperClient()
    var tab: Tab = .loginItems

    init(cleanup: CleanupModel) {
        self.cleanup = cleanup
        #if DEBUG
        // `-SweepPerformanceTab monitor` opens that tab, for screenshots.
        if let raw = UserDefaults.standard.string(forKey: "SweepPerformanceTab"), let tab = Tab(rawValue: raw) { self.tab = tab }
        #endif
    }
    private(set) var busy: Set<Tab> = [] {
        didSet {
            #if DEBUG
            SelfSnapshot.busy = !busy.isEmpty
            #endif
        }
    }
    /// The last action's result, in words, for the banner.
    private(set) var message: String?
    func dismissMessage() { message = nil }

    // MARK: Login Items

    /// The user's own launch agents (Phase 7's audit, read-only).
    private(set) var agents: [PersistenceItem]?
    /// The system's list of login and background items, read by the helper; nil until asked.
    private(set) var systemItems: [BackgroundTaskRecords.Record]?

    /// Where Disable keeps plists: Sweep's own folder, or the fixture's.
    var disabledFolder: String {
        cleanup.fixtureRoot.map { $0 + "/Disabled" } ?? NSHomeDirectory() + "/Library/Application Support/Sweep/Disabled"
    }

    func loadAgents() async {
        guard !busy.contains(.loginItems) else { return }
        busy.insert(.loginItems)
        defer { busy.remove(.loginItems) }
        let all = await Persistence.audit(home: cleanup.home, systemLibrary: cleanup.systemLibrary, runCommands: false)
        agents = all.filter { $0.source == .userAgent }
        #if DEBUG
        // `-SweepDisable <label>` disables that agent once, in the fixture, for the round trip.
        if let label = UserDefaults.standard.string(forKey: "SweepDisable"), cleanup.fixtureRoot != nil,
           let agent = agents?.first(where: { $0.name == label }) {
            UserDefaults.standard.removeObject(forKey: "SweepDisable")
            await disable(agent)
        }
        #endif
    }

    func loadSystemItems() async {
        let (ok, text) = await helper.call { proxy, reply in proxy.dumpBackgroundItems(reply: reply) }
        if ok { systemItems = BackgroundTaskRecords.parse(text) } else { message = text }
    }

    /// Moves the agent's plist into the Disabled folder through `RemovalEngine` (on this Mac, a preview).
    func disable(_ agent: PersistenceItem) async {
        do {
            let pathGuard = try cleanup.pathGuard(runningBundles: cleanup.runningApps().bundles)
            let candidate = try CleanupCandidate.make(path: agent.path, ruleID: RemovalEngine.disableRuleID, guard: pathGuard)
            let outcome = await (try cleanup.engine(dryRun: false)).disable([candidate], folder: disabledFolder, label: agent.name)[candidate.id]
            switch outcome {
            case .quarantined?:
                message = "Disabled \(agent.name). It stops at your next login; put it back from History."
                cleanup.loadHistory()
                await loadAgents()
            case .wouldQuarantine?:
                message = "Dry run: \(agent.name) would be unloaded and its plist moved to Sweep's Disabled folder. \(SweepSettings.previewNote)"
            case .skipped(let reason)?:
                message = "\(agent.name) was left alone. \(reason.text)"
            default:
                message = "Nothing happened to \(agent.name)."
            }
        } catch {
            message = "Sweep won't touch \(agent.name): \(error.localizedDescription)"
        }
    }

    // MARK: Monitor

    struct Row: Identifiable {
        let process: ProcessMonitor.Process
        let cpu: Double
        var id: Int32 { process.pid }
    }

    private(set) var topCPU: [Row] = []
    private(set) var topMemory: [Row] = []
    /// Bytes a second, summed over the user's processes.
    private(set) var diskRead: Double?
    private(set) var diskWritten: Double?
    private(set) var uptime: TimeInterval?
    private(set) var memoryFree: Int?
    private(set) var pressure: SystemLoad.Pressure?
    private(set) var apps: [NSRunningApplication] = []
    private var last: (date: Date, processes: [ProcessMonitor.Process])?

    /// Samples every two seconds while the Monitor tab is open; stops when the task is cancelled.
    func monitor() async {
        while !Task.isCancelled {
            await sampleOnce()
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func sampleOnce() async {
        let now = Date()
        let processes = await Self.sample()
        if let last {
            let seconds = now.timeIntervalSince(last.date)
            let cpu = ProcessMonitor.cpuPercent(from: last.processes, to: processes, seconds: seconds)
            let rows = processes.map { Row(process: $0, cpu: cpu[$0.pid] ?? 0) }
            topCPU = Array(rows.sorted { $0.cpu > $1.cpu }.prefix(8))
            let before = Dictionary(last.processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            func rate(_ value: KeyPath<ProcessMonitor.Process, UInt64>) -> Double {
                Double(processes.reduce(UInt64(0)) { total, process in
                    guard let old = before[process.pid], process[keyPath: value] >= old[keyPath: value] else { return total }
                    return total + process[keyPath: value] - old[keyPath: value]
                }) / max(seconds, 0.1)
            }
            diskRead = rate(\.diskRead)
            diskWritten = rate(\.diskWritten)
        }
        topMemory = Array(processes.sorted { $0.memory > $1.memory }.prefix(8).map { Row(process: $0, cpu: 0) })
        last = (now, processes)
        uptime = ProcessMonitor.uptime()
        memoryFree = SystemLoad.memoryFreePercent()
        pressure = SystemLoad.pressure()
        apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    @concurrent private static func sample() async -> [ProcessMonitor.Process] { ProcessMonitor.sample() }

    /// Only after the user confirmed: the app loses anything unsaved.
    func forceQuit(_ app: NSRunningApplication) {
        let name = app.localizedName ?? "the app"
        message = app.forceTerminate() ? "Force quit \(name)." : "\(name) didn't quit."
    }

    // MARK: Maintenance

    struct Chore: Identifiable {
        let id: String
        let title: String
        let what: String
        let when: String
        /// Nil for Rebuild Launch Services, which runs as the user and needs no helper.
        let operation: HelperOperation?
    }

    static let lsregister = HelperOperation.Command(
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
        ["-kill", "-r", "-domain", "local", "-domain", "system", "-domain", "user"])

    let chores: [Chore] = [
        Chore(id: "dns", title: "Flush DNS cache",
             what: "Forgets the addresses macOS has looked up, so the next visit asks again.",
             when: "a site moved, or you changed DNS settings, and pages still don't load.", operation: .flushDNS),
        Chore(id: "spotlight", title: "Rebuild Spotlight index",
             what: "Erases this disk's search index; Spotlight rebuilds it over the next hour or so.",
             when: "search misses files you know are there, or shows ones that are gone.",
             operation: .reindexSpotlight(volume: "/")),
        Chore(id: "launchservices", title: "Rebuild Launch Services",
             what: "Rebuilds the list of which app opens which kind of file.",
             when: "Open With shows duplicates, or files open in the wrong app.", operation: nil),
        Chore(id: "thin", title: "Thin local snapshots",
             what: "Asks Time Machine to remove local snapshots to free up to 10 GB, as macOS does when space runs low.",
             when: "you need space now and can't wait for macOS to do it.", operation: .thinLocalSnapshots(volume: "/")),
    ]

    private(set) var snapshots: [LocalSnapshots.Snapshot]?
    /// Readable sizes of the root-owned junk folders (Addendum A).
    private(set) var systemJunk: [(title: String, bytes: Int64)]?

    func loadMaintenance() async {
        guard !busy.contains(.maintenance) else { return }
        busy.insert(.maintenance)
        defer { busy.remove(.maintenance) }
        helper.refresh()
        snapshots = await Self.listSnapshots(fixture: cleanup.fixtureRoot != nil)
        systemJunk = await Self.measureSystemJunk(fixture: cleanup.fixtureRoot != nil)
    }

    @concurrent private static func listSnapshots(fixture: Bool) async -> [LocalSnapshots.Snapshot] {
        fixture ? [] : LocalSnapshots.list()
    }

    /// What Sweep can read of each folder; some contents are readable only by root.
    @concurrent private static func measureSystemJunk(fixture: Bool) async -> [(title: String, bytes: Int64)] {
        guard !fixture else { return [] }
        var result: [(title: String, bytes: Int64)] = []
        for (title, path) in [("System caches", "/Library/Caches"), ("System logs", "/Library/Logs")] {
            let bytes = (try? await FolderScanner(detail: .foldersOnly).scan(URL(fileURLWithPath: path), progress: nil))?.allocatedBytes ?? 0
            result.append((title, bytes))
        }
        let rotated = SystemPathGuard()
        let logs = (try? FileManager.default.contentsOfDirectory(atPath: "/private/var/log")) ?? []
        let bytes = logs.map { "/private/var/log/" + $0 }.filter { path in (try? CanonicalPath(path)).map(rotated.allows) ?? false }.reduce(Int64(0)) {
            $0 + (((try? FileManager.default.attributesOfItem(atPath: $1))?[.size] as? NSNumber)?.int64Value ?? 0)
        }
        result.append(("Old system logs", bytes))
        return result
    }

    /// Runs a maintenance task: through the helper when it's installed, else a local dry run showing the command.
    /// Both stay dry runs until the user turns Dry run off (Release builds only).
    func run(_ task: Chore) async {
        let live = SweepSettings.realRuns
        guard let operation = task.operation else {
            // Rebuilding Launch Services needs no root, so Sweep runs it itself.
            guard live else {
                message = "Dry run: would run \(Self.lsregister). \(SweepSettings.previewNote)"
                return
            }
            message = await Self.runLocally(Self.lsregister) ? "Ran \(Self.lsregister)" : "\(Self.lsregister.executable) didn't finish."
            return
        }
        helper.refresh()
        if helper.status == .enabled {
            let result = await helper.call { proxy, reply in
                switch operation {
                case .flushDNS: proxy.flushDNS(live: live, reply: reply)
                case .reindexSpotlight(let volume): proxy.reindexSpotlight(volume: volume, live: live, reply: reply)
                case .thinLocalSnapshots(let volume): proxy.thinLocalSnapshots(volume: volume, live: live, reply: reply)
                default: reply(false, "Not a maintenance task.")
                }
            }
            message = result.message
        } else {
            message = dryRun(operation)
        }
    }

    func deleteSnapshot(_ snapshot: LocalSnapshots.Snapshot) async {
        if helper.status == .enabled {
            let live = SweepSettings.realRuns
            message = await helper.call { proxy, reply in proxy.deleteLocalSnapshot(date: snapshot.date, live: live, reply: reply) }.message
        } else {
            message = dryRun(.deleteLocalSnapshot(date: snapshot.date))
        }
    }

    /// The exact commands, checked as the helper would check them, without running anything.
    private func dryRun(_ operation: HelperOperation) -> String {
        do {
            let commands = try operation.commands().map(\.description).joined(separator: ", then ")
            return "Dry run: the helper would run \(commands). " + (SweepSettings.realRuns ? "Install the helper under Maintenance to run it." : SweepSettings.previewNote)
        } catch {
            return "\(operation.title) can't run: \(error)"
        }
    }

    /// Runs one fixed command as the user (absolute path, argument array) and says whether it succeeded.
    private nonisolated static func runLocally(_ command: HelperOperation.Command) async -> Bool {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: command.executable)
            process.arguments = command.arguments
            do { try process.run() } catch { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }.value
    }
}
