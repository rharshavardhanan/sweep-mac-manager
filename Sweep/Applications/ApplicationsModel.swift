import AppKit
import CoreServices
import SweepCore

/// Everything the Applications page shows: installed apps with their leftovers, leftovers of deleted apps,
/// updates, and extensions.
///
/// It works in the same place as Cleanup (the real Mac, or in Debug builds the same test fixture) and moves
/// things through the same engine and journal, so History lists and restores its runs. Every scan is read-only.
/// The network is used only by the Sparkle check, through `NetworkGate`, and only while its switch is on.
@Observable @MainActor
final class ApplicationsModel: ReviewRunner {
    enum Tab: String, CaseIterable, Identifiable {
        case apps, leftovers, updates, extensions
        var id: Self { self }
        var title: String {
            switch self {
            case .apps: "Apps"
            case .leftovers: "Leftovers"
            case .updates: "Updates"
            case .extensions: "Extensions"
            }
        }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case size, name, lastOpened
        var id: Self { self }
        var title: String {
            switch self {
            case .size: "Size"
            case .name: "Name"
            case .lastOpened: "Last Opened"
            }
        }
    }

    /// What Review does: remove the selected app and its ticked leftovers, only the leftovers, or ticked
    /// leftovers of deleted apps.
    enum Pending { case uninstall, reset, orphans }

    /// One app's removable parts, measured after the list appears.
    struct Detail {
        /// The app as an item, or nil with the reason it can't be removed.
        var bundle: CleanupItem?
        var refusal: String?
        var bundleBytes: Int64
        var leftovers: [AppLeftover]
        /// The app plus the leftovers that are surely its own.
        var bytes: Int64 { bundleBytes + leftovers.filter(\.ticked).reduce(0) { $0 + $1.item.bytes } }
    }

    let cleanup: CleanupModel
    var tab: Tab = .apps

    // MARK: Apps

    private(set) var apps: [AppInfo]?
    private(set) var details: [String: Detail] = [:]
    var sort: Sort = .size
    /// Not opened for this many months (or never); nil lists every app.
    var unusedMonths: Int?
    static let monthChoices = [3, 6, 12]
    /// The selected app's path.
    var focus: String?

    // MARK: Leftovers

    private(set) var orphans: [OrphanGroup]?

    // MARK: Updates

    /// Homebrew's outdated casks; nil before the check, or when Homebrew isn't installed.
    private(set) var brew: [BrewOutdated.Outdated]?
    private(set) var hasHomebrew = BrewOutdated.executable() != nil
    /// Sparkle apps with a newer release in their feed, by app path.
    private(set) var sparkle: [String: (version: String, build: String?)] = [:]
    private(set) var sparkleChecked = 0
    private(set) var sparkleFailed: [String] = []
    /// Off by default. While off, `NetworkGate` refuses before any request exists.
    var checkFeeds = UserDefaults.standard.bool(forKey: ApplicationsModel.feedsKey) {
        didSet {
            UserDefaults.standard.set(checkFeeds, forKey: Self.feedsKey)
            if checkFeeds { Task { await checkSparkle() } } else { sparkle = [:]; sparkleChecked = 0; sparkleFailed = [] }
        }
    }
    nonisolated static let feedsKey = "SweepNetwork.sparkleFeeds"
    private let gate = NetworkGate { feature in
        feature == .sparkleFeeds && UserDefaults.standard.bool(forKey: ApplicationsModel.feedsKey)
    }

    // MARK: Extensions

    private(set) var extensions: [ExtensionInfo]?
    /// The last plug-in switch, for the banner that says what ran (or would have).
    private(set) var pluginResult: (ext: ExtensionInfo, enabled: Bool, result: PluginSwitch.Result)?

    // MARK: State

    private(set) var busy: Set<Tab> = [] {
        didSet {
            #if DEBUG
            SelfSnapshot.busy = !busy.isEmpty
            #endif
        }
    }
    private(set) var problem: String?
    private(set) var scannedAt: [Tab: Date] = [:]
    var selection: Set<UUID> = []
    var pending: Pending = .uninstall

    init(cleanup: CleanupModel) {
        self.cleanup = cleanup
        #if DEBUG
        // `-SweepAppsTab updates` opens that tab; `-SweepAppSelect <name>` selects that app, for screenshots.
        if let raw = UserDefaults.standard.string(forKey: "SweepAppsTab"), let tab = Tab(rawValue: raw) { self.tab = tab }
        // `-SweepAppsUnused 6` opens the Apps tab filtered to apps not opened for that many months.
        let months = UserDefaults.standard.integer(forKey: "SweepAppsUnused")
        if months > 0 { unusedMonths = months }
        #endif
    }

    // MARK: Scans

    func loadIfNeeded(_ tab: Tab) async {
        switch tab {
        case .apps where apps == nil: await scanApps()
        case .leftovers where orphans == nil: await scanOrphans()
        case .updates where brew == nil && hasHomebrew: await scanUpdates()
        case .extensions where extensions == nil: await scanExtensions()
        default: break
        }
    }

    func scan(_ tab: Tab) async {
        switch tab {
        case .apps: await scanApps()
        case .leftovers: await scanOrphans()
        case .updates: await scanUpdates()
        case .extensions: await scanExtensions()
        }
    }

    /// Lists the apps at once, then measures each one and finds its leftovers, filling in as it goes.
    func scanApps() async {
        guard !busy.contains(.apps) else { return }
        busy.insert(.apps)
        defer { busy.remove(.apps) }
        do {
            let rules = try CleanupRules.load()
            let pathGuard = try cleanup.pathGuard(runningBundles: cleanup.runningApps().bundles)
            let found = await Self.catalog(cleanup.applicationFolders, fixture: cleanup.fixtureRoot != nil)
            apps = found
            #if DEBUG
            if let name = UserDefaults.standard.string(forKey: "SweepAppSelect"), focus == nil {
                focus = found.first { $0.name == name }?.path
            }
            #endif
            var measured: [String: Detail] = [:]
            // The selected app first, so its inspector fills in before the rest.
            for app in found.filter({ $0.path == focus }) + found.filter({ $0.path != focus }) {
                guard !Task.isCancelled else { return }
                let detail = await Self.detail(of: app, installed: found, home: cleanup.home,
                                               systemLibrary: cleanup.systemLibrary, rules: rules, pathGuard: pathGuard)
                measured[app.path] = detail
                details[app.path] = detail
                // Ticked by default: the app's own leftovers, named exactly after it.
                selection.formUnion(detail.leftovers.filter(\.ticked).map(\.id))
            }
            details = measured
            finished(.apps)
        } catch {
            problem = error.localizedDescription
        }
    }

    @concurrent private static func catalog(_ folders: [String], fixture: Bool) async -> [AppInfo] {
        AppCatalog.apps(in: folders, brewApps: fixture ? [:] : BrewOutdated.installedApps())
    }

    @concurrent private static func detail(of app: AppInfo, installed: [AppInfo], home: String, systemLibrary: String,
                                           rules: CleanupRules, pathGuard: PathGuard) async -> Detail {
        let leftovers = await AppLeftovers.find(for: app, installed: installed, home: home, systemLibrary: systemLibrary,
                                                rules: rules, pathGuard: pathGuard)
        do {
            let bundle = try await AppLeftovers.bundleItem(for: app, rules: rules, pathGuard: pathGuard)
            return Detail(bundle: bundle, refusal: nil, bundleBytes: bundle.bytes, leftovers: leftovers)
        } catch {
            // Not removable (made by Apple, or open), but its size still counts.
            let bytes = (try? await FolderScanner(detail: .foldersOnly).scan(URL(fileURLWithPath: app.path), progress: nil))?.allocatedBytes ?? 0
            let reason = (error as? CandidateError).flatMap { if case .denied(let reason) = $0 { reason } else { nil } }
            return Detail(bundle: nil, refusal: reason?.explanation ?? "Sweep couldn't read this app.", bundleBytes: bytes, leftovers: leftovers)
        }
    }

    /// Support files of apps that are gone, grouped by the bundle ID they're named after. Nothing is ticked.
    func scanOrphans() async {
        guard !busy.contains(.leftovers) else { return }
        busy.insert(.leftovers)
        defer { busy.remove(.leftovers) }
        do {
            let rules = try CleanupRules.load()
            let pathGuard = try cleanup.pathGuard(runningBundles: cleanup.runningApps().bundles)
            let installed = await Self.catalog(cleanup.applicationFolders, fixture: cleanup.fixtureRoot != nil)
            if apps == nil { apps = installed }
            orphans = await Self.findOrphans(home: cleanup.home, installed: installed, askSystem: cleanup.fixtureRoot == nil,
                                             rules: rules, pathGuard: pathGuard)
            finished(.leftovers)
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Largest first. On the real Mac, Launch Services also knows apps outside the Applications folders.
    @concurrent private static func findOrphans(home: String, installed: [AppInfo], askSystem: Bool,
                                                rules: CleanupRules, pathGuard: PathGuard) async -> [OrphanGroup] {
        let ids = Set(installed.map { $0.bundleID.lowercased() })
        return await OrphanLeftovers.find(
            home: home,
            isInstalled: { id in
                ids.contains(id.lowercased())
                    || (askSystem && LSCopyApplicationURLsForBundleIdentifier(id as CFString, nil)?.takeRetainedValue() != nil)
            },
            groupsInUse: Set(installed.flatMap(\.groups)), rules: rules, pathGuard: pathGuard)
        .sorted { $0.bytes > $1.bytes }
    }

    /// An installed app from the same developer (sharing the first two parts of the ID), as a hint only.
    func sameDeveloper(as group: OrphanGroup) -> AppInfo? {
        let prefix = group.bundleID.lowercased().split(separator: ".").prefix(2).joined(separator: ".") + "."
        guard prefix.split(separator: ".").count == 2 else { return nil }
        return apps?.first { $0.bundleID.lowercased().hasPrefix(prefix) }
    }

    /// Homebrew, offline. Sparkle only if its switch is on.
    func scanUpdates() async {
        guard !busy.contains(.updates) else { return }
        busy.insert(.updates)
        defer { busy.remove(.updates) }
        if apps == nil { apps = await Self.catalog(cleanup.applicationFolders, fixture: cleanup.fixtureRoot != nil) }
        if cleanup.fixtureRoot == nil { brew = await BrewOutdated.run() } else { brew = [] }
        if checkFeeds { await checkSparkle() }
        finished(.updates)
    }

    /// Reads each Sparkle app's feed through the gate (https only, nothing sent but the request).
    func checkSparkle() async {
        let feeds = (apps ?? []).filter { $0.source == .sparkle }.compactMap { app in app.feedURL.map { (app, $0) } }
        sparkleChecked = 0
        sparkleFailed = []
        var newer: [String: (version: String, build: String?)] = [:]
        for (app, url) in feeds {
            guard checkFeeds else { return }
            do {
                let data = try await gate.get(url, for: .sparkleFeeds)
                if let latest = Appcast.latest(in: data), Self.isNewer(latest, than: app) { newer[app.path] = latest }
            } catch {
                sparkleFailed.append(app.name)
            }
            sparkleChecked += 1
        }
        sparkle = newer
    }

    /// Sparkle's own rule: compare builds (`CFBundleVersion`) when both are known, else the shown versions.
    private static func isNewer(_ latest: (version: String, build: String?), than app: AppInfo) -> Bool {
        if let build = latest.build, let installed = app.build { return Version.isNewer(build, than: installed) }
        return Version.isNewer(latest.version, than: app.version ?? "0")
    }

    func scanExtensions() async {
        guard !busy.contains(.extensions) else { return }
        busy.insert(.extensions)
        defer { busy.remove(.extensions) }
        extensions = await Extensions.list(home: cleanup.home)
        finished(.extensions)
        #if DEBUG
        // `-SweepPluginOff <bundle ID>` presses that extension's switch once, for the dry-run screenshot.
        if let id = UserDefaults.standard.string(forKey: "SweepPluginOff"), pluginResult == nil,
           let ext = extensions?.first(where: { $0.bundleID == id && $0.canToggle }) {
            await setExtension(ext, enabled: false)
        }
        #endif
    }

    /// Turns a Quick Look or Spotlight extension on or off. While Dry run is on it records and shows the command,
    /// and changes nothing.
    func setExtension(_ ext: ExtensionInfo, enabled: Bool) async {
        let runner: any PluginRunner = SweepSettings.realRuns ? LivePluginRunner() : DryRunPluginRunner()
        let plugins = PluginSwitch(journalURL: cleanup.pluginJournal, runner: runner)
        pluginResult = (ext, enabled, await plugins.set(ext, enabled: enabled))
    }

    func dismissPluginResult() { pluginResult = nil }

    private func finished(_ tab: Tab) {
        scannedAt[tab] = .now
        problem = nil
    }

    // MARK: Apps list

    var shownApps: [AppInfo] {
        let kept = unusedMonths.map(unused(months:)) ?? apps ?? []
        return switch sort {
        case .name: kept
        case .size: kept.sorted { (details[$0.path]?.bytes ?? -1) > (details[$1.path]?.bytes ?? -1) }
        case .lastOpened: kept.sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
        }
    }

    var focusedApp: AppInfo? { apps?.first { $0.path == focus } }

    /// Apps not opened for this many months, or never opened as far as Spotlight knows.
    func unused(months: Int) -> [AppInfo] {
        let cutoff = Calendar.current.date(byAdding: .month, value: -months, to: .now) ?? .now
        return (apps ?? []).filter { app in app.lastUsed.map { $0 < cutoff } ?? true }
    }

    /// The Apps tab's "Not opened for 6 months" count, for Overview and Smart Care.
    var unusedCount: Int? { apps == nil ? nil : unused(months: 6).count }

    /// Updates known so far: Homebrew's casks and Sparkle's newer releases.
    var updateCount: Int? { brew.map { $0.count + sparkle.count } }

    // MARK: Selection

    func canTick(_ leftover: AppLeftover) -> Bool {
        switch leftover.match {
        case .exact, .nameOnly: true
        case .sharedGroup, .needsHelper: false
        }
    }

    func isSelected(_ id: UUID) -> Bool { selection.contains(id) }

    func setSelected(_ id: UUID, _ on: Bool) {
        if on { selection.insert(id) } else { selection.remove(id) }
    }

    /// The ticked leftovers of deleted apps.
    var tickedOrphans: [CleanupItem] { (orphans ?? []).flatMap(\.items).filter { selection.contains($0.id) } }

    var selectedItems: [CleanupItem] {
        switch pending {
        case .orphans: return tickedOrphans
        case .uninstall, .reset:
            guard let focus, let detail = details[focus] else { return [] }
            let leftovers = detail.leftovers.filter { canTick($0) && selection.contains($0.id) }.map(\.item)
            if pending == .reset { return leftovers }
            return detail.bundle.map { [$0] + leftovers } ?? []
        }
    }

    // MARK: Run

    private(set) var lastRun: (items: [CleanupItem], outcomes: [UUID: RemovalEngine.Outcome])?
    private(set) var isRunning = false
    var canMoveForReal: Bool { cleanup.canMoveForReal }

    /// Sends the items through `RemovalEngine`, which checks each one again just before acting.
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

    /// Clears the last run. If anything moved, the lists are out of date, so they're read again.
    func finishRun() async {
        let moved = lastRun?.outcomes.values.contains { if case .movedToTrash = $0 { true } else { false } } ?? false
        lastRun = nil
        guard moved else { return }
        selection = []
        cleanup.loadHistory()
        if focusedApp.map({ !FileManager.default.fileExists(atPath: $0.path) }) ?? false { focus = nil }
        await scanApps()
        if orphans != nil { await scanOrphans() }
    }
}

extension AppInfo.Source {
    var title: String {
        switch self {
        case .appStore: "App Store"
        case .homebrew: "Homebrew"
        case .sparkle: "Updates itself"
        case .other: "Downloaded"
        }
    }
}

extension ExtensionInfo.Point {
    var title: String {
        switch self {
        case .safari: "Safari"
        case .quickLook: "Quick Look"
        case .spotlight: "Spotlight"
        case .prefPane: "Settings Panes"
        case .internetPlugin: "Internet Plug-ins"
        }
    }
}
