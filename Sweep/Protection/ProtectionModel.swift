import AppKit
import SweepCore
import UserNotifications

/// Everything the Protection page shows: Malware Check, Background Items, the Mac's security settings, and
/// Privacy (browser history and cookies).
///
/// It works in the same place as Cleanup (the real Mac, or in Debug builds the same test fixture). Every check
/// only reads. Quarantine and the Privacy cleanup go through `RemovalEngine`, which on the real Mac only previews
/// while Dry run is on. The network is used only by VirusTotal and the macOS update check, each behind its own switch.
@Observable @MainActor
final class ProtectionModel: ReviewRunner {
    enum Tab: String, CaseIterable, Identifiable {
        case malware, background, security, privacy
        var id: Self { self }
        var title: String {
            switch self {
            case .malware: "Malware Check"
            case .background: "Background Items"
            case .security: "Security"
            case .privacy: "Privacy"
            }
        }
    }

    let cleanup: CleanupModel
    var tab: Tab = .malware
    private(set) var busy: Set<Tab> = [] {
        didSet {
            #if DEBUG
            SelfSnapshot.busy = !busy.isEmpty
            #endif
        }
    }
    private(set) var problem: String?
    private(set) var scannedAt: [Tab: Date] = [:]

    // MARK: Malware Check

    /// Nil before the first check.
    private(set) var findings: [MalwareScanner.Finding]?
    private(set) var malwareProgress: (scanned: Int, current: String)?
    private(set) var malwareSummary: MalwareScanner.Summary?
    private(set) var lastMode: MalwareScanner.Mode?
    private(set) var ruleCount = 0
    /// Rule files that didn't compile, by name: reported, never silently dropped.
    private(set) var ruleProblems: [YaraRules.CompileError] = []
    private var malwareTask: Task<Void, Never>?
    /// The finding or background item the inspector shows.
    var focusedFinding: MalwareScanner.Finding.ID?

    // MARK: Background Items

    private(set) var persistence: [PersistenceItem]?
    var focusedItem: PersistenceItem.ID?

    // MARK: Security

    private(set) var security: SecurityStatus?
    /// Pending macOS updates; nil until checked.
    private(set) var systemUpdates: [String]?
    var checkSystemUpdates = UserDefaults.standard.bool(forKey: ProtectionModel.key(.softwareUpdate)) {
        didSet {
            UserDefaults.standard.set(checkSystemUpdates, forKey: Self.key(.softwareUpdate))
            if checkSystemUpdates { Task { await loadSystemUpdates() } } else { systemUpdates = nil }
        }
    }
    var useVirusTotal = UserDefaults.standard.bool(forKey: ProtectionModel.key(.virusTotal)) {
        didSet { UserDefaults.standard.set(useVirusTotal, forKey: Self.key(.virusTotal)) }
    }
    private(set) var hasVirusTotalKey = KeychainSecret.virusTotal.read() != nil
    /// VirusTotal's answer for each hash asked about, in words.
    private(set) var verdicts: [String: String] = [:]

    nonisolated static func key(_ feature: NetworkGate.Feature) -> String { "SweepNetwork." + feature.rawValue }
    private let gate = NetworkGate { feature in UserDefaults.standard.bool(forKey: ProtectionModel.key(feature)) }

    // MARK: Watch mode

    struct Arrival: Identifiable {
        let id = UUID()
        let path: String
        let kind: WatchMode.Arrival.Kind
        let date: Date
        /// The rules it matched, or nil when nothing matched.
        let matches: [String]?
    }

    /// Off by default. Remembered, but only active while Sweep is open.
    private(set) var watching = false
    private(set) var arrivals: [Arrival] = []
    private var watcher: WatchMode?
    private var watchRules: YaraRules?
    static let watchKey = "SweepWatchMode"

    // MARK: Privacy

    private(set) var privacyItems: [CleanupItem]?
    var selection: Set<UUID> = []

    // MARK: Quarantine

    /// What the last quarantine did, in words, for the banner.
    private(set) var quarantineMessage: String?

    init(cleanup: CleanupModel) {
        self.cleanup = cleanup
        #if DEBUG
        // `-SweepProtectionTab background` opens that tab, for screenshots.
        if let raw = UserDefaults.standard.string(forKey: "SweepProtectionTab"), let tab = Tab(rawValue: raw) { self.tab = tab }
        #endif
        if UserDefaults.standard.bool(forKey: Self.watchKey) { Task { await setWatching(true) } }
    }

    // MARK: Loading

    func loadIfNeeded(_ tab: Tab) async {
        switch tab {
        case .malware:
            #if DEBUG
            // `-SweepMalware quick|deep` starts that check once, for screenshots.
            if findings == nil, let raw = UserDefaults.standard.string(forKey: "SweepMalware"),
               let mode = MalwareScanner.Mode(rawValue: raw) { checkMalware(mode) }
            #endif
        case .background where persistence == nil: await scanBackground()
        case .security where security == nil: await loadSecurity()
        case .privacy where privacyItems == nil: await scanPrivacy()
        default: break
        }
    }

    func refresh(_ tab: Tab) async {
        switch tab {
        case .malware: checkMalware(lastMode ?? .quick)
        case .background: await scanBackground()
        case .security: await loadSecurity()
        case .privacy: await scanPrivacy()
        }
    }

    private func finished(_ tab: Tab) {
        scannedAt[tab] = .now
        problem = nil
    }

    // MARK: Malware Check

    var isCheckingMalware: Bool { malwareTask != nil }

    func checkMalware(_ mode: MalwareScanner.Mode) {
        malwareTask?.cancel()
        malwareTask = Task { await runMalwareCheck(mode) }
    }

    func stopMalwareCheck() { malwareTask?.cancel() }

    private func runMalwareCheck(_ mode: MalwareScanner.Mode) async {
        busy.insert(.malware)
        malwareProgress = (0, "Reading XProtect's rules")
        defer { busy.remove(.malware); malwareProgress = nil; malwareTask = nil }
        await addFixtureSamples()
        guard let rules = await Self.compileRules() else {
            problem = "Sweep couldn't read any malware rules, so nothing was checked."
            return
        }
        ruleCount = rules.ruleCount
        ruleProblems = rules.errors
        watchRules = rules
        let fixture = cleanup.fixtureRoot != nil
        let targets = MalwareScanner.targets(mode, home: cleanup.home, systemLibrary: cleanup.systemLibrary,
                                             applications: cleanup.applicationFolders,
                                             removableVolumes: fixture ? [] : MalwareScanner.removableVolumes())
        // The programs launch items run, wherever they live.
        let programs = (persistence ?? []).compactMap(\.program)
        findings = []
        malwareSummary = nil
        lastMode = mode
        for await event in MalwareScanner.scan(targets, extraFiles: programs, rules: rules) {
            if Task.isCancelled { break }
            switch event {
            case .progress(let scanned, let current): malwareProgress = (scanned, current)
            case .finding(let finding): findings?.append(finding)
            case .finished(let summary): malwareSummary = summary
            }
        }
        if Task.isCancelled { malwareSummary?.cancelled = true }
        finished(.malware)
    }

    /// XProtect's rules plus Sweep's EICAR test rule, compiled away from the main thread.
    @concurrent private static func compileRules() async -> YaraRules? {
        YaraRules.compile(YaraRules.xprotectSources() + [YaraRules.testRule].compactMap(\.self))
    }

    /// The fixture's harmless test threats, made the first time they're needed (building a disk image takes a moment).
    private func addFixtureSamples() async {
        #if DEBUG
        guard let fixture = cleanup.fixture,
              !FileManager.default.fileExists(atPath: fixture.path("Downloads/sample-threat.zip")) else { return }
        await Self.makeSamples(fixture)
        #endif
    }

    #if DEBUG
    @concurrent private static func makeSamples(_ fixture: Fixture) async {
        try? FixtureFactory.addSampleThreats(to: fixture)
        try? FixtureFactory.addPrivacySamples(to: fixture)
    }
    #endif

    var focusedFindingValue: MalwareScanner.Finding? { findings?.first { $0.id == focusedFinding } }

    // MARK: Background Items

    func scanBackground() async {
        guard !busy.contains(.background) else { return }
        busy.insert(.background)
        defer { busy.remove(.background) }
        // On the real Mac this also reads crontab, profiles and system extensions; a fixture has none of its own.
        persistence = await Persistence.audit(home: cleanup.home, systemLibrary: cleanup.systemLibrary,
                                              runCommands: cleanup.fixtureRoot == nil)
        finished(.background)
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "SweepProtectionSelect") {
            focusedItem = persistence?.first { $0.name == name }?.id
        }
        #endif
    }

    var flaggedItems: [PersistenceItem] { (persistence ?? []).filter { !$0.flags.isEmpty } }

    /// The list's sections: flagged items first, then the rest by kind.
    var backgroundGroups: [(title: String, items: [PersistenceItem])] {
        let items = persistence ?? []
        let rest = PersistenceItem.Source.allCases.map { source in
            (title: source.title, items: items.filter { $0.source == source && $0.flags.isEmpty })
        }
        return ([(title: "Worth a look", items: flaggedItems)] + rest).filter { !$0.items.isEmpty }
    }
    var focusedItemValue: PersistenceItem? { persistence?.first { $0.id == focusedItem } }

    /// Only things that are files of the user's own: launch items and their programs. Profiles, extensions and the
    /// rest are removed in System Settings or by their app.
    func canQuarantine(_ item: PersistenceItem) -> Bool {
        [.userAgent, .systemAgent, .systemDaemon].contains(item.source) && !item.path.isEmpty
            && item.signature?.kind != .apple
    }

    // MARK: Security

    func loadSecurity() async {
        guard !busy.contains(.security) else { return }
        busy.insert(.security)
        defer { busy.remove(.security) }
        security = await Self.readSecurity()
        if checkSystemUpdates { await loadSystemUpdates() }
        finished(.security)
    }

    @concurrent private static func readSecurity() async -> SecurityStatus { SecurityStatus.current() }

    /// Asks Apple's servers, through the gate, only while the switch is on.
    func loadSystemUpdates() async {
        do { systemUpdates = try await gate.pendingSystemUpdates() } catch { systemUpdates = nil; problem = Self.text(for: error) }
    }

    /// Saves (or, when empty, forgets) the user's VirusTotal key in the Keychain.
    func saveVirusTotalKey(_ key: String) {
        do {
            try KeychainSecret.virusTotal.save(key.trimmingCharacters(in: .whitespacesAndNewlines))
            hasVirusTotalKey = KeychainSecret.virusTotal.read() != nil
        } catch {
            problem = "Couldn't save the key in your Keychain: \(error.localizedDescription)"
        }
    }

    /// Sends only the SHA-256, and only when the user asks.
    func askVirusTotal(sha256: String) async {
        guard let key = KeychainSecret.virusTotal.read() else { return }
        verdicts[sha256] = "Asking VirusTotal…"
        do {
            verdicts[sha256] = switch try await VirusTotal.lookup(sha256: sha256, key: key, gate: gate) {
            case .unknown: "VirusTotal has never seen this file."
            case .known(let malicious, let suspicious, let engines):
                malicious + suspicious == 0 ? "None of \(engines) engines flag it."
                    : "\(malicious) of \(engines) engines call it malicious, \(suspicious) suspicious."
            }
        } catch {
            verdicts[sha256] = Self.text(for: error)
        }
    }

    private static func text(for error: any Error) -> String {
        switch error {
        case NetworkGate.Refusal.featureOff: "Its switch is off, so Sweep didn't connect."
        case VirusTotal.Problem.badKey: "VirusTotal didn't accept the key."
        case VirusTotal.Problem.rateLimited: "VirusTotal's free limit is reached. Try again in a minute."
        default: "Couldn't ask: \(error.localizedDescription)"
        }
    }

    // MARK: Watch mode

    /// Turning it on asks for notification permission (only then), and watches the launch folders and Downloads
    /// while Sweep is open.
    func setWatching(_ on: Bool) async {
        UserDefaults.standard.set(on, forKey: Self.watchKey)
        watcher?.stop()
        watcher = nil
        watching = on
        guard on else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        if watchRules == nil { watchRules = await Self.compileRules() }
        let watcher = WatchMode(folders: WatchMode.standardFolders(home: cleanup.home, systemLibrary: cleanup.systemLibrary)) { [weak self] arrival in
            Task { @MainActor in self?.arrived(arrival) }
        }
        watcher.start()
        self.watcher = watcher
    }

    private func arrived(_ arrival: WatchMode.Arrival) {
        let matches: [String]? = switch watchRules?.scan(file: arrival.path) {
        case .success(let found)? where !found.isEmpty: found.map(\.rule)
        default: nil
        }
        arrivals.insert(Arrival(path: arrival.path, kind: arrival.kind, date: .now, matches: matches), at: 0)
        let content = UNMutableNotificationContent()
        let name = (arrival.path as NSString).lastPathComponent
        if let matches {
            content.title = "Possible malware: \(name)"
            content.body = "It matches \(matches.joined(separator: ", ")). Open Sweep to quarantine it."
        } else {
            content.title = arrival.kind == .launchItem ? "New background item: \(name)" : "New program downloaded: \(name)"
            content.body = "No known malware matched. Open Sweep's Protection page to look at it."
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // MARK: Privacy

    func scanPrivacy() async {
        guard !busy.contains(.privacy) else { return }
        busy.insert(.privacy)
        defer { busy.remove(.privacy) }
        await addFixtureSamples()
        do {
            let running = cleanup.runningApps()
            let scanner = CleanupScanner(rules: try CleanupRules.load(), home: cleanup.home, temporary: NSTemporaryDirectory(),
                                         pathGuard: try cleanup.pathGuard(runningBundles: running.bundles),
                                         runningApps: { running.ids }, category: "privacy")
            privacyItems = try await Self.findItems(scanner)
            selection = []   // never ticked for you
            finished(.privacy)
        } catch {
            problem = error.localizedDescription
        }
    }

    @concurrent private static func findItems(_ scanner: CleanupScanner) async throws -> [CleanupItem] {
        try await scanner.findItems()
    }

    func canSelect(_ item: CleanupItem) -> Bool { cleanup.canSelect(item) }
    func isSelected(_ item: CleanupItem) -> Bool { selection.contains(item.id) }
    func setSelected(_ item: CleanupItem, _ on: Bool) {
        guard canSelect(item) else { return }
        if on { selection.insert(item.id) } else { selection.remove(item.id) }
    }

    var selectedItems: [CleanupItem] { privacyItems?.filter { selection.contains($0.id) } ?? [] }

    // MARK: Run (Privacy)

    private(set) var lastRun: (items: [CleanupItem], outcomes: [UUID: RemovalEngine.Outcome])?
    private(set) var isRunning = false
    var canMoveForReal: Bool { cleanup.canMoveForReal }

    func run(dryRun: Bool) async {
        let items = selectedItems
        guard !items.isEmpty, !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        do {
            lastRun = (items, await (try cleanup.engine(dryRun: dryRun)).remove(items.map(\.candidate)))
        } catch {
            problem = error.localizedDescription
        }
    }

    func finishRun() async {
        let moved = lastRun?.outcomes.values.contains { if case .movedToTrash = $0 { true } else { false } } ?? false
        lastRun = nil
        guard moved else { return }
        cleanup.loadHistory()
        await scanPrivacy()
    }

    // MARK: Quarantine

    /// Sweep's vault: its own folder on the Mac, or the fixture's.
    var vault: String {
        cleanup.fixtureRoot.map { $0 + "/Quarantine" } ?? NSHomeDirectory() + "/Library/Application Support/Sweep/Quarantine"
    }

    /// The files quarantining this item moves: the launch plist and, unless it's part of macOS, the program it runs.
    func quarantineFiles(_ item: PersistenceItem) -> [String] {
        var files = [item.path]
        if let program = item.program, item.signature?.kind != .apple, FileManager.default.fileExists(atPath: program) {
            files.append(program)
        }
        return files
    }

    /// Moves the files into the vault through `RemovalEngine`. On the real Mac the engine only previews.
    func quarantine(_ paths: [String], label: String) async {
        var outcomes: [RemovalEngine.Outcome] = []
        var refused: [String] = []
        do {
            let pathGuard = try cleanup.pathGuard(runningBundles: cleanup.runningApps().bundles)
            var candidates: [CleanupCandidate] = []
            for path in paths {
                do {
                    candidates.append(try CleanupCandidate.make(path: path, ruleID: RemovalEngine.quarantineRuleID, guard: pathGuard))
                } catch {
                    refused.append((path as NSString).lastPathComponent)
                }
            }
            outcomes = Array(await (try cleanup.engine(dryRun: false)).quarantine(candidates, vault: vault, label: label).values)
        } catch {
            problem = error.localizedDescription
            return
        }
        let done = outcomes.filter { if case .quarantined = $0 { true } else { false } }.count
        let would = outcomes.filter { $0 == .wouldQuarantine }.count
        let skipped = outcomes.count - done - would + refused.count
        var message = done > 0 ? "Quarantined \(done.filesText) of \(label). Restore them from the Quarantine page."
            : would > 0 ? "Dry run: \(would.filesText) of \(label) would be quarantined. \(SweepSettings.previewNote)"
            : "Nothing of \(label) was quarantined."
        if skipped > 0 { message += " \(skipped.filesText) left alone: changed since the scan, or protected." }
        quarantineMessage = message
        guard done > 0 else { return }
        cleanup.loadHistory()
        findings?.removeAll { paths.contains($0.path) }
        if persistence != nil { await scanBackground() }
    }

    func dismissQuarantineMessage() { quarantineMessage = nil }
}

private extension Int {
    var filesText: String { self == 1 ? "1 file" : "\(formatted()) files" }
}
